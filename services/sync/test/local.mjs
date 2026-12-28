// Starts the services on this computer (docker), runs local.test.ts against them, and stops them again.
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const cwd = fileURLToPath(new URL("..", import.meta.url));
const supabase = (...args) => spawnSync("supabase", args, { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "inherit"] });
const started = supabase("start");
let code = started.status ?? 1;
try {
  if (code === 0) {
    const s = JSON.parse(supabase("status", "-o", "json").stdout);
    const env = { ...process.env, SYNC_URL: s.API_URL, SYNC_KEY: s.PUBLISHABLE_KEY ?? s.ANON_KEY, SYNC_MAIL: s.MAILPIT_URL ?? s.INBUCKET_URL };
    if (new URL(env.SYNC_URL).hostname !== "127.0.0.1") throw new Error("not a local server");
    code = spawnSync("npx", ["vitest", "run", "test/local.test.ts"], { cwd, env, stdio: "inherit" }).status ?? 1;
  }
} finally {
  // Only this project's containers. --no-backup also removes its test data.
  if (!process.env.KEEP) supabase("stop", "--no-backup");
}
process.exit(code);
