// The App Store Connect client and subscriptions code are the shared @studio/appstore package (TKL-1180),
// vendored from studio-platform. A hand edit to the copy fails here: change it upstream and re-vendor.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { fileURLToPath } from "node:url";
import * as shared from "../packages/studio-appstore/src/index.mjs";
import { checkVendored } from "../packages/studio-appstore/src/vendored.mjs";
import * as asc from "./asc.mjs";
import * as subscriptions from "./subscriptions.mjs";

const root = fileURLToPath(new URL("..", import.meta.url));

test("packages/studio-appstore matches its VENDORED.json", () => {
  assert.deepEqual(checkVendored(`${root}packages/studio-appstore`), { ok: true, changed: [], missing: [], extra: [] });
});

test("scripts/asc.mjs and scripts/subscriptions.mjs are the shared package", () => {
  assert.equal(asc.Asc, shared.Asc);
  assert.equal(asc.loadAscEnv, shared.loadAscEnv);
  for (const name of ["planSubscriptions", "applySubscriptionPlan", "loadRemote", "withTiers", "reviewSubmissionPlan"]) {
    assert.equal(subscriptions[name], shared[name], name);
  }
});

test("npm run subscriptions runs the shared command for barbrabell's bundle id through the release lock", () => {
  const pkg = JSON.parse(readFileSync(`${root}package.json`, "utf8"));
  assert.equal(pkg.scripts.subscriptions, "python3 scripts/release-lock.py --script scripts/subscriptions-cli.mjs");
  const cli = readFileSync(`${root}scripts/subscriptions-cli.mjs`, "utf8");
  const { bundleId } = JSON.parse(readFileSync(`${root}appstore/review.json`, "utf8"));
  assert.match(cli, /runSubscriptions\(/);
  assert.ok(cli.includes(bundleId), `subscriptions-cli.mjs names ${bundleId}`);
  assert.match(pkg.scripts["test:release"], /scripts\/studio-appstore\.test\.mjs/);
});
