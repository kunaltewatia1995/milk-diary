
const fs = require("fs");
const path = require("path");

const url = process.env.SUPABASE_URL;
const key = process.env.SUPABASE_KEY;

if (!url || !key) {
  throw new Error("Missing SUPABASE_URL or SUPABASE_KEY");
}

const source = fs.readFileSync("index.html", "utf8");

const html = source
  .replace("__SUPABASE_URL__", JSON.stringify(url))
  .replace("__SUPABASE_KEY__", JSON.stringify(key));

const outputDir = path.join(__dirname, "dist");

fs.mkdirSync(outputDir, { recursive: true });
fs.writeFileSync(path.join(outputDir, "index.html"), html);

console.log("Website built successfully.");
