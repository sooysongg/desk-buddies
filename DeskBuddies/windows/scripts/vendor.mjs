// Copies the Supabase client into ui/vendor so the app works without a CDN.
import { copyFileSync, mkdirSync, existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const dist = join(root, "node_modules/@supabase/supabase-js/dist/umd");
const from = ["supabase.min.js", "supabase.js"].map((f) => join(dist, f)).find(existsSync);
if (!from) throw new Error("supabase-js UMD build not found; run npm install first");
mkdirSync(join(root, "ui/vendor"), { recursive: true });
copyFileSync(from, join(root, "ui/vendor/supabase.min.js"));
console.log("Copied", from);
