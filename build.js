
const fs = require("fs");
const path = require("path");

const productionConfig = {
  url: "https://zdsimrfhmarkmftvbjcj.supabase.co",
  key: "YOUR_EXISTING_PRODUCTION_PUBLISHABLE_KEY"
};

const config = {
  url: process.env.SUPABASE_URL || productionConfig.url,
  key: process.env.SUPABASE_KEY || productionConfig.key
};

if (!config.url || !config.key) {
  throw new Error("Supabase configuration is missing.");
}

const source = fs.readFileSync("index.html", "utf8");

const html = source
  .replace("__SUPABASE_URL__", JSON.stringify(config.url))
  .replace("__SUPABASE_KEY__", JSON.stringify(config.key));

const outputDir = path.join(__dirname, "dist");

fs.mkdirSync(outputDir, { recursive: true });
fs.writeFileSync(path.join(outputDir, "index.html"), html);

console.log("Website built successfully.");
