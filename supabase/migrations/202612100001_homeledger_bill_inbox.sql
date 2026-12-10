-- HomeLedger Bill Inbox foundation
-- Apply ONLY to the homeledger-dev Supabase project.
-- This migration creates a review queue. It does not connect to Gmail or read email.
begin;

create table public.homeledger_bill_imports (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.homeledger_households(id) on delete restrict,
  source_type text not null default 'gmail'
    check (source_type in ('gmail','manual')),
  source_provider text not null default 'gmail',
  source_account text,
  source_gmail_message_id text,
  source_gmail_thread_id text,
  source_sender text,
  source_subject text,
  source_received_at timestamptz,
  source_snippet text,
  source_attachment_names jsonb not null default '[]'::jsonb
    check (jsonb_typeof(source_attachment_names)='array'),
  provider_name text,
  service_id uuid,
  provider_id uuid,
  bill_number text,
  billing_period_start date,
  billing_period_end date,
  bill_date date,
  due_date date,
  total_amount numeric(12,2) check (total_amount is null or total_amount > 0),
  extracted_data jsonb not null default '{}'::jsonb
    check (jsonb_typeof(extracted_data)='object'),
  extraction_confidence numeric(5,4)
    check (extraction_confidence is null or extraction_confidence between 0 and 1),
  review_status text not null default 'pending_review'
    check (review_status in ('pending_review','approved','dismissed','duplicate','failed')),
  review_notes text,
  bill_id uuid,
  created_by uuid not null default auth.uid() references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  archived_at timestamptz,
  foreign key (service_id, household_id)
    references public.homeledger_services(id, household_id) on delete restrict,
  foreign key (provider_id, service_id)
    references public.homeledger_service_providers(id, service_id) on delete restrict,
  foreign key (household_id, bill_id)
    references public.homeledger_bills(household_id, id) on delete restrict,
  check (billing_period_start is null or billing_period_end is null
    or billing_period_end >= billing_period_start)
);

create unique index homeledger_bill_imports_gmail_message_uidx
  on public.homeledger_bill_imports(household_id, source_gmail_message_id)
  where source_gmail_message_id is not null and archived_at is null;
create index homeledger_bill_imports_status_idx
  on public.homeledger_bill_imports(household_id, review_status, created_at desc)
  where archived_at is null;

create trigger homeledger_bill_imports_updated_at
before update on public.homeledger_bill_imports
for each row execute function public.homeledger_set_updated_at();

create trigger homeledger_bill_imports_scope_immutable
before update on public.homeledger_bill_imports
for each row execute function public.homeledger_prevent_scope_change();

alter table public.homeledger_bill_imports enable row level security;

create policy homeledger_bill_import_read
on public.homeledger_bill_imports for select to authenticated
using (public.homeledger_is_member(household_id));

create policy homeledger_bill_import_insert
on public.homeledger_bill_imports for insert to authenticated
with check (
  public.homeledger_can_write(household_id)
  and created_by = (select auth.uid())
);

create policy homeledger_bill_import_update
on public.homeledger_bill_imports for update to authenticated
using (public.homeledger_can_write(household_id))
with check (
  public.homeledger_can_write(household_id)
  and created_by = (select auth.uid())
);

revoke all on public.homeledger_bill_imports from anon;
grant select, insert, update on public.homeledger_bill_imports to authenticated;

-- Approve a reviewed draft and create its bill atomically.
create function public.homeledger_approve_bill_import(
  p_import_id uuid,
  p_service_id uuid,
  p_provider_id uuid default null,
  p_bill_number text default null,
  p_bill_date date default null,
  p_due_date date default null,
  p_total_amount numeric default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_import public.homeledger_bill_imports%rowtype;
  v_bill_id uuid;
  v_amount numeric(12,2);
  v_bill_date date;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;

  select * into v_import
  from public.homeledger_bill_imports
  where id = p_import_id and archived_at is null
  for update;

  if not found then raise exception 'Bill import draft not found'; end if;
  if not public.homeledger_can_write(v_import.household_id) then
    raise exception 'Not permitted';
  end if;
  if v_import.review_status <> 'pending_review' then
    raise exception 'Only pending drafts can be approved';
  end if;

  v_amount := coalesce(p_total_amount, v_import.total_amount);
  v_bill_date := coalesce(p_bill_date, v_import.bill_date, current_date);
  if v_amount is null or v_amount <= 0 then
    raise exception 'A valid bill amount is required';
  end if;

  if not exists (
    select 1 from public.homeledger_services s
    where s.id = p_service_id
      and s.household_id = v_import.household_id
      and s.archived_at is null
  ) then raise exception 'Choose an active service in this household'; end if;

  if p_provider_id is not null and not exists (
    select 1 from public.homeledger_service_providers p
    where p.id = p_provider_id
      and p.service_id = p_service_id
      and p.household_id = v_import.household_id
      and p.archived_at is null
  ) then raise exception 'Provider does not belong to the selected service'; end if;

  insert into public.homeledger_bills(
    household_id, service_id, provider_id, bill_number,
    billing_period_start, billing_period_end, bill_date, due_date,
    total_amount, notes, created_by
  ) values (
    v_import.household_id, p_service_id, p_provider_id,
    coalesce(nullif(trim(p_bill_number),''),v_import.bill_number),
    v_import.billing_period_start, v_import.billing_period_end,
    v_bill_date, coalesce(p_due_date,v_import.due_date),
    v_amount, coalesce(nullif(trim(p_notes),''),v_import.review_notes), auth.uid()
  ) returning id into v_bill_id;

  update public.homeledger_bill_imports
  set service_id=p_service_id, provider_id=p_provider_id,
      bill_number=coalesce(nullif(trim(p_bill_number),''),v_import.bill_number),
      bill_date=v_bill_date, due_date=coalesce(p_due_date,v_import.due_date),
      total_amount=v_amount, review_status='approved',
      bill_id=v_bill_id, updated_at=now()
  where id=p_import_id;

  return v_bill_id;
end;
$$;

revoke all on function public.homeledger_approve_bill_import(uuid,uuid,uuid,text,date,date,numeric,text) from public;
grant execute on function public.homeledger_approve_bill_import(uuid,uuid,uuid,text,date,date,numeric,text) to authenticated;

commit;
