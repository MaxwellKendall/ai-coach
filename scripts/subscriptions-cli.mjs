// npm run subscriptions [-- --dry-run]: appstore/subscriptions.json against App Store Connect, through the shared
// @studio/appstore command (TKL-1180). `npm run release -- products` still writes them as part of a release.
// Real writes serialize with `npm run release` on the per-bundle lock in scripts/release-lock.py.
import { spawnSync } from "node:child_process";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { runSubscriptions } from "../packages/studio-appstore/src/run.mjs";
import { loadSecrets } from "./load-env.mjs";

const root = resolve(fileURLToPath(new URL("..", import.meta.url)));
const argv = process.argv.slice(2);
const readOnly = argv.some((arg) => arg === "--dry-run" || arg === "--help" || arg === "-h");

if (!readOnly && process.env.RELEASE_LOCK_PID !== String(process.pid)) {
  const run = spawnSync("python3", [resolve(root, "scripts/release-lock.py"), "--script", "scripts/subscriptions-cli.mjs", ...argv], {
    stdio: "inherit",
  });
  if (run.error) console.error(run.error.message);
  process.exitCode = run.status ?? 1;
} else {
  process.chdir(root);
  loadSecrets(root);
  process.exitCode = (await runSubscriptions({ bundleId: "com.maxwellkendall.aicoach", argv })).code;
}
