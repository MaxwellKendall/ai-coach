// npm run subscriptions [-- --dry-run]: appstore/subscriptions.json against App Store Connect, through the shared
// @studio/appstore command (TKL-1180). `npm run release -- products` still writes them as part of a release.
import { runSubscriptions } from "../packages/studio-appstore/src/run.mjs";
import { loadSecrets } from "./load-env.mjs";

loadSecrets();
process.exitCode = (await runSubscriptions({ bundleId: "com.maxwellkendall.aicoach" })).code;
