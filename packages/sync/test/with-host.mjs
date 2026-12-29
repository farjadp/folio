// Runs a command beside a Folio server on this computer: node packages/sync/test/with-host.mjs swift test --package-path apple/FolioKit
// The command finds the server in FOLIO_SYNC_HOST. Without a command the server runs until Ctrl-C.
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { runnerImport } from "vite";

const { module } = await runnerImport(fileURLToPath(new URL("./host.ts", import.meta.url)));
const host = await module.startHost({ port: Number(process.env.PORT ?? 0) });
const [command, ...args] = process.argv.slice(2);
if (!command) {
  console.log(host.url);
  process.on("SIGINT", () => host.stop().then(() => process.exit(0)));
  process.on("SIGTERM", () => host.stop().then(() => process.exit(0)));
} else {
  // TEST_RUNNER_ is how xcodebuild hands a variable to the tests.
  const env = { ...process.env, FOLIO_SYNC_HOST: host.url, TEST_RUNNER_FOLIO_SYNC_HOST: host.url };
  const code = await new Promise((done) => spawn(command, args, { stdio: "inherit", env }).on("exit", (c) => done(c ?? 1)).on("error", () => done(1)));
  await host.stop();
  process.exit(code);
}
