import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmodSync, cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import {
  archiveArgs,
  assertListing,
  checkListing,
  ensureInfraDeps,
  stopsBeforeBuild,
  exportArgs,
  landBumpCommit,
  recoverUploadedBump,
  uploadLandPoll,
  bumpBuildNumber,
  createFailures,
  marketingVersion,
  parseArgs,
  redact,
  reviewNotes,
  TERMS_LINE,
  keptCopyLines,
} from "./release-lib.mjs";

const yaml = readFileSync(new URL("../project.yml", import.meta.url), "utf8");

test("parseArgs accepts submit, products, and --dry-run", () => {
  assert.deepEqual(parseArgs(["--dry-run"]), { dryRun: true, submit: false, products: false, help: false, build: null });
  assert.deepEqual(parseArgs(["submit"]), { dryRun: false, submit: true, products: false, help: false, build: null });
  assert.deepEqual(parseArgs(["submit", "--dry-run"]), { dryRun: true, submit: true, products: false, help: false, build: null });
  assert.deepEqual(parseArgs(["products", "--dry-run"]), { dryRun: true, submit: false, products: true, help: false, build: null });
});

test("parseArgs takes --build N to reuse a processed build (TKL-1129)", () => {
  assert.equal(parseArgs(["--", "--build", "35"]).build, "35");
  assert.equal(parseArgs(["--build=35", "--dry-run"]).build, "35");
  assert.throws(() => parseArgs(["--build"]), /--build needs a build number/);
  assert.throws(() => parseArgs(["--build", "abc"]), /--build needs a build number/);
});

test("build number increments and the marketing version is readable", () => {
  const sample = `    MARKETING_VERSION: "1.0"\n    CURRENT_PROJECT_VERSION: "9"\n`;
  assert.equal(marketingVersion(sample), "1.0");
  const once = bumpBuildNumber(sample);
  assert.equal(once.from, "9");
  assert.equal(once.to, "10");
  assert.match(once.yaml, /CURRENT_PROJECT_VERSION: "10"/);
  assert.equal(marketingVersion(yaml), "1.0");
  assert.match(bumpBuildNumber(yaml).from, /^\d+$/);
});

test("listing files fit the App Store and end with the terms line", () => {
  const description = readFileSync(new URL("../appstore/metadata/description.txt", import.meta.url), "utf8").trim();
  const promotional = readFileSync(new URL("../appstore/metadata/promotional.txt", import.meta.url), "utf8").trim();
  const whatsNew = readFileSync(new URL("../appstore/metadata/whats-new.txt", import.meta.url), "utf8").trim();
  const keywords = readFileSync(new URL("../appstore/metadata/keywords.txt", import.meta.url), "utf8").trim();
  assertListing({ description, promotional, whatsNew, keywords });
  assert.equal(description.trimEnd().endsWith(TERMS_LINE), true);
});

test("TKL-439: the listing leads with the lifter hero, and the subtitle fits", () => {
  const description = readFileSync(new URL("../appstore/metadata/description.txt", import.meta.url), "utf8").trim();
  const promotional = readFileSync(new URL("../appstore/metadata/promotional.txt", import.meta.url), "utf8").trim();
  const { subtitle } = JSON.parse(readFileSync(new URL("../appstore/metadata/urls.json", import.meta.url), "utf8"));
  const hero = "A real program for your gym and your week, free. Log your sets, and next week moves up.";
  assert.equal(description.startsWith(hero), true);
  assert.equal(promotional, hero);
  assert.match(subtitle, /free/i);
  assert.doesNotThrow(() => assertListing({ description, promotional, subtitle }));
  assert.throws(() => assertListing({ description, subtitle: "x".repeat(31) }), /subtitle is 31 characters/);
  assert.doesNotMatch(description + promotional + subtitle, /TrueCoach|Everything you pay/);
});

test("TKL-442: Lifter Pro leads with the week designed around how last week went, at the same price", () => {
  const description = readFileSync(new URL("../appstore/metadata/description.txt", import.meta.url), "utf8").trim();
  const line = "A week designed around how last week went";
  const paragraphs = description.split(/\n\s*\n/);
  assert.equal(paragraphs[1].startsWith("Lifter Pro: a week designed around how last week went"), true, paragraphs[1]);
  const subs = JSON.parse(readFileSync(new URL("../appstore/subscriptions.json", import.meta.url), "utf8"));
  const lifter = subs.groups.find((g) => g.displayName === "Lifter Pro").products;
  assert.deepEqual(lifter.map((p) => p.priceUSD), ["5.99", "39.99"]);
  for (const p of lifter) {
    assert.equal(p.localization.description, line);
    assert.ok(p.localization.description.length <= 55);
  }
  const storekit = readFileSync(new URL("../AICoach.storekit", import.meta.url), "utf8");
  assert.doesNotMatch(storekit, /AI-designed training weeks/);
  assert.equal(storekit.split(`"description": "${line}"`).length - 1, 2);
});

test("review notes are filled from the caller and keep no placeholder", () => {
  const template = readFileSync(new URL("../appstore/metadata/review-notes.txt", import.meta.url), "utf8");
  const notes = reviewNotes(template, {
    VIDEO_URL: "https://barbrabell.com/review/demo.mp4",
    CLIENT_EMAIL: "client@example.com",
    CLIENT_PASSWORD: "secret-value",
    COACH_EMAIL: "coach@example.com",
    INVITE_CODES: "ABC234 (12d)",
  });
  assert.equal(notes.includes("{{"), false);
  assert.match(notes, /client@example.com/);
  assert.match(notes, /ABC234/);
});

test("redact removes a secret without touching the rest of the line", () => {
  assert.equal(redact("Password: secret-value\nok", ["secret-value"]), "Password: ••••\nok");
});

test("review notes tell Apple how to reach each paywall and include the reply", () => {
  const template = readFileSync(new URL("../appstore/metadata/review-notes.txt", import.meta.url), "utf8");
  assert.match(template, /Lifter Pro/);
  assert.match(template, /Coach Pro/);
  assert.match(template, /Terms of Use link to the description and the paywall/);
  assert.equal(template.includes("sells nothing"), false);
});

test("the committed demo secrets file has no password", () => {
  const source = readFileSync(new URL("../Tests/UITests/Secrets.swift", import.meta.url), "utf8");
  assert.match(source, /environment\["DEMO_PASSWORD"\]/);
  assert.equal(source.includes("base64"), false);
});

test("archive and export sign with the Xcode account, not the API key (TKL-760)", () => {
  for (const args of [archiveArgs(), exportArgs()]) {
    assert.ok(args.includes("-allowProvisioningUpdates"));
    assert.equal(args.filter((arg) => arg.startsWith("-authenticationKey")).length, 0);
  }
  assert.equal(archiveArgs()[0], "archive");
  assert.equal(exportArgs()[0], "-exportArchive");
  assert.ok(exportArgs().includes("build/ExportOptions.plist"));
});

// TKL-774: a run that uploaded a build but never landed its bump left main one build behind,
// and the next release failed at upload. The bump now lands through a PR right after the upload.
function fakeGit(results = {}) {
  const calls = [];
  const exec = (command, args) => {
    calls.push([command, ...args].join(" "));
    const key = Object.keys(results).find((prefix) => calls.at(-1).startsWith(prefix));
    return key ? results[key] : { code: 0, stdout: "", stderr: "" };
  };
  return { calls, exec };
}

test("landBumpCommit pushes a branch, squash-merges its PR, and moves HEAD to the merged main", () => {
  const { calls, exec } = fakeGit();
  const result = landBumpCommit("20", exec);
  assert.equal(result.landed, true);
  assert.deepEqual(calls, [
    "git push origin HEAD:refs/heads/release/build-20",
    "gh pr create --base main --head release/build-20 --title Build 20: project.yml matches the upload --body npm run release uploaded build 20 to App Store Connect. This lands its CURRENT_PROJECT_VERSION bump so the next release starts from 20.",
    "gh pr merge release/build-20 --squash --delete-branch",
    "git fetch --quiet origin main",
    "git diff --quiet HEAD origin/main",
    "git reset --keep origin/main",
  ]);
});

test("landBumpCommit leaves HEAD alone when the merged main differs from it", () => {
  const { calls, exec } = fakeGit({ "git diff --quiet": { code: 1, stdout: "", stderr: "" } });
  const result = landBumpCommit("20", exec);
  assert.equal(result.landed, true);
  assert.ok(!calls.some((call) => call.startsWith("git reset")));
});

test("landBumpCommit stops at the first failed step and says how to land it by hand", () => {
  const { calls, exec } = fakeGit({ "gh pr merge": { code: 1, stdout: "", stderr: "checks pending" } });
  const result = landBumpCommit("20", exec);
  assert.equal(result.landed, false);
  assert.equal(calls.length, 3);
  assert.match(result.message, /checks pending/);
  assert.match(result.message, /gh pr merge release\/build-20 --squash --delete-branch/);
  assert.match(result.message, /build 20 is uploaded/i);
});

function sequence({ uploadError, pollError, landed = true } = {}) {
  const steps = [];
  return {
    steps,
    upload: async () => { steps.push("upload"); if (uploadError) throw new Error(uploadError); },
    land: () => { steps.push("land"); return { landed, message: landed ? "landed" : "not landed" }; },
    poll: async () => { steps.push("poll"); if (pollError) throw new Error(pollError); return "build-id"; },
  };
}

test("uploadLandPoll lands the bump right after the upload, before processing is polled", async () => {
  const s = sequence();
  const result = await uploadLandPoll(s);
  assert.deepEqual(s.steps, ["upload", "land", "poll"]);
  assert.deepEqual(result, { buildId: "build-id", landing: { landed: true, message: "landed" }, error: undefined });
});

test("uploadLandPoll awaits the checkpoint after upload and before polling", async () => {
  const s = sequence();
  s.checkpoint = async () => {
    await Promise.resolve();
    s.steps.push("checkpoint");
  };
  await uploadLandPoll(s);
  assert.deepEqual(s.steps, ["upload", "checkpoint", "land", "poll"]);
});

test("uploadLandPoll skips the checkpoint on upload failure and skips polling on checkpoint failure", async () => {
  const failedUpload = sequence({ uploadError: "upload failed" });
  failedUpload.checkpoint = async () => assert.fail("no build was uploaded");
  await uploadLandPoll(failedUpload);
  assert.deepEqual(failedUpload.steps, ["upload"]);

  const s = sequence();
  s.checkpoint = async () => { throw new Error("Linear unavailable"); };
  const result = await uploadLandPoll(s);
  assert.deepEqual(s.steps, ["upload", "land"]);
  assert.equal(result.landing.landed, true);
  assert.match(result.error, /Linear unavailable/);
});

test("uploadLandPoll still lands the bump when processing fails or times out (TKL-774 verify)", async () => {
  const s = sequence({ pollError: "Build 20 was not VALID after 40 minutes." });
  const result = await uploadLandPoll(s);
  assert.deepEqual(s.steps, ["upload", "land", "poll"]);
  assert.equal(result.landing.landed, true);
  assert.equal(result.buildId, undefined);
  assert.match(result.error, /not VALID after 40 minutes/);
});

test("uploadLandPoll neither lands nor polls when the upload fails", async () => {
  const s = sequence({ uploadError: "xcodebuild -exportArchive failed." });
  const result = await uploadLandPoll(s);
  assert.deepEqual(s.steps, ["upload"]);
  assert.equal(result.landing, undefined);
  assert.match(result.error, /exportArchive failed/);
});

test("uploadLandPoll still polls when landing fails, and reports the landing", async () => {
  const s = sequence({ landed: false });
  const result = await uploadLandPoll(s);
  assert.deepEqual(s.steps, ["upload", "land", "poll"]);
  assert.equal(result.landing.landed, false);
  assert.equal(result.buildId, "build-id");
});

test("uploadLandPoll counts a throwing land step as not landed and keeps going", async () => {
  const s = sequence();
  s.land = () => { s.steps.push("land"); throw new Error("spawn gh ENOENT"); };
  const result = await uploadLandPoll(s);
  assert.deepEqual(s.steps, ["upload", "land", "poll"]);
  assert.equal(result.landing.landed, false);
  assert.match(result.landing.message, /ENOENT/);
});

test("release uses uploadLandPoll on a real run, so the bump lands before polling", () => {
  const source = readFileSync(new URL("./release.mjs", import.meta.url), "utf8");
  const call = source.indexOf("await uploadLandPoll(");
  assert.ok(call > 0, "release.mjs calls uploadLandPoll");
  assert.ok(!/await archiveAndUpload\(buildNumber\);\s*store\.uploadedBuildId = await pollBuild/.test(source), "no poll straight after upload");
  // TKL-1129: `--build N` reuses a processed build, so the real-run upload block is also gated on !reuseBuild.
  const realRun = source.lastIndexOf("if (!reuseBuild && !dryRun && !failures.blocksUpload()) {", call);
  assert.ok(realRun > 0 && source.indexOf("} else", realRun) > call, "inside the real-run upload block");
});

test("TKL-450: the listing names the ready programs lifters search for, and the keywords carry them", () => {
  const description = readFileSync(new URL("../appstore/metadata/description.txt", import.meta.url), "utf8");
  const keywords = readFileSync(new URL("../appstore/metadata/keywords.txt", import.meta.url), "utf8").trim().split(",");
  const programs = JSON.parse(readFileSync(new URL("../Resources/Seed/programs.json", import.meta.url), "utf8"));
  // The search terms each program answers: descriptive only, no trademarked program names (Maxwell, 2026-11-17).
  const searched = { "push-pull-legs": ["ppl", "push", "pull", "legs"], "upper-lower-4": ["upper", "lower"], "tiered-linear": ["linear", "progression"] };
  const named = programs.filter((p) => description.includes(p.name) && searched[p.slug]);
  assert.ok(named.length >= 2, `named in the description: ${named.map((p) => p.name)}`);
  for (const p of named) for (const term of searched[p.slug]) assert.ok(keywords.includes(term), `${p.slug}: keyword ${term}`);
  assert.doesNotMatch(description + keywords.join(","), /5\/3\/1|531|GZCL|nSuns|Starting Strength|StrongLifts|PHUL|PHAT/i);
});

// TKL-795: a 409 on a subscription in review stopped the run before the bump and upload.
test("subscription and listing failures are reported but never block the bump and upload", () => {
  const f = createFailures();
  f.add("App Store Connect: 409 UNMODIFIABLE", { blocksUpload: false });
  f.add("Listing: refused", { blocksUpload: false });
  assert.equal(f.all.length, 2);
  assert.equal(f.blocksUpload(), false);
  f.add("Preflight: the working tree is not clean.");
  assert.equal(f.blocksUpload(), true);
  assert.equal(f.all.length, 3);
});

test("release plans subscriptions before the upload but writes them only after it (TKL-795)", () => {
  const source = readFileSync(new URL("./release.mjs", import.meta.url), "utf8");
  const upload = source.indexOf("await uploadLandPoll(");
  const prepareBody = source.slice(source.indexOf("async function prepareSubscriptions("), source.indexOf("async function applyStoreSubscriptions("));
  assert.ok(prepareBody.length > 0);
  assert.doesNotMatch(prepareBody, /applySubscriptionPlan/, "prepareSubscriptions no longer writes before the bump");
  const realApply = source.indexOf("await applyStoreSubscriptions(");
  assert.ok(realApply > upload, "subscriptions are written after the upload");
  const bump = source.indexOf("const bumped = bumpBuildNumber(");
  const gate = source.lastIndexOf("if (", bump);
  assert.match(source.slice(gate, bump), /!failures\.blocksUpload\(\)/, "the bump is gated only on upload blockers");
  const uploadGate = source.lastIndexOf("if (", upload);
  assert.match(source.slice(uploadGate, upload), /!failures\.blocksUpload\(\)/, "the upload is gated only on upload blockers");
  const prepare = source.slice(source.indexOf("subscriptionPlan = await prepareSubscriptions("), source.indexOf("const bumped = bumpBuildNumber("));
  assert.match(prepare, /blocksUpload: false/, "a subscription read or plan failure does not block the upload");
});

test("a dry run with no upload blockers says which build it would bump to (TKL-795)", () => {
  const source = readFileSync(new URL("./release.mjs", import.meta.url), "utf8");
  assert.match(source, /else if \(dryRun && !failures\.blocksUpload\(\)\) \{\n\s+console\.log\(`\\nWould bump build \$\{buildNumber\} → \$\{bumpBuildNumber\(yaml\)\.to\}/);
});

// [verify] round 1: an over-limit listing went through fail() with the blocking default and exited before the bump.
test("a listing that breaks the App Store limits is reported but does not stop the build (TKL-795)", () => {
  const failures = createFailures();
  const listing = { description: `${"x".repeat(4001)}\n${TERMS_LINE}`, promotional: "", whatsNew: "", keywords: "" };
  const messages = [];
  assert.equal(checkListing(listing, (message, options) => { messages.push(message); failures.add(message, options); }), false);
  assert.match(messages[0], /^Preflight: description is \d+ characters/);
  assert.equal(failures.length, 1);
  assert.equal(failures.blocksUpload(), false);
  assert.equal(stopsBeforeBuild(failures, false), false, "a real run goes on to the build, bump and upload");
  failures.add("Preflight: the working tree is not clean.");
  assert.equal(stopsBeforeBuild(failures, false), true, "a dirty tree still stops a real run");
  assert.equal(stopsBeforeBuild(failures, true), false, "a dry run never exits early");
});

test("checkListing passes the shipped listing", () => {
  const read = (name) => readFileSync(new URL(`../appstore/metadata/${name}`, import.meta.url), "utf8").trim();
  const listing = { description: read("description.txt"), promotional: read("promotional.txt"), whatsNew: read("whats-new.txt"), keywords: read("keywords.txt") };
  assert.equal(checkListing(listing, () => assert.fail("the shipped listing fails its own check")), true);
});

test("release.mjs checks the listing with checkListing and exits early only on upload blockers (TKL-795)", () => {
  const source = readFileSync(new URL("./release.mjs", import.meta.url), "utf8");
  assert.match(source, /checkListing\(listing, fail\)/);
  assert.doesNotMatch(source, /assertListing\(/, "no direct assertListing call that would block the upload");
  assert.doesNotMatch(source, /failures\.length && !dryRun\) process\.exit/, "no early exit on non-blocking failures");
  const exits = source.match(/if \(stopsBeforeBuild\(failures, dryRun\)\) process\.exit\(1\);/g) || [];
  assert.equal(exits.length, 2, "both preflight exits use stopsBeforeBuild");
});

test("resume after a saved upload checkpoint lands the archived bump without using HEAD", () => {
  const sha = "a".repeat(40);
  const release = spawnSync(process.execPath, ["--input-type=module", "-e", `
    import { writeSync } from "node:fs";
    import { uploadLandPoll } from ${JSON.stringify(new URL("./release-lib.mjs", import.meta.url).href)};
    await uploadLandPoll({
      upload: async () => {},
      checkpoint: () => { writeSync(1, "20 ${sha}"); process.exit(75); },
      land: () => { throw new Error("unexpected landing"); },
      poll: () => { throw new Error("unexpected poll"); },
    });
  `], { encoding: "utf8" });
  assert.equal(release.status, 75);
  const [build, archivedSha] = release.stdout.split(" ");
  assert.deepEqual([build, archivedSha], ["20", sha]);
  const calls = [];
  let current = 19;
  let openPR = false;
  const exec = (command, args) => {
    calls.push([command, ...args]);
    if (args[0] === "show") {
      let version = 20;
      if (args[1].startsWith("origin/main:")) version = current;
      if (args[1].includes("^:")) version = 19;
      return { code: 0, stdout: `    CURRENT_PROJECT_VERSION: "${version}"` };
    }
    if (args[0] === "diff-tree") return { code: 0, stdout: "project.yml\n" };
    if (args[1] === "list") return { code: 0, stdout: openPR ? "42\n" : "" };
    if (args[1] === "create") openPR = true;
    if (args[1] === "merge") { current = 20; openPR = false; }
    return { code: 0, stdout: "" };
  };
  recoverUploadedBump(build, archivedSha, exec);
  assert.ok(calls.some((call) => call.join(" ") === `git push origin ${sha}:refs/heads/release/build-20`));
  assert.equal(current, 20);
  const writes = () => calls.filter((call) => ["push", "reset"].includes(call[1]) || (call[0] === "gh" && ["create", "merge"].includes(call[2])));
  assert.equal(writes().length, 3);
  recoverUploadedBump(build, archivedSha, exec);
  assert.equal(writes().length, 3, "a retry after merge performs no writes");

  current = 19;
  openPR = true;
  recoverUploadedBump(build, archivedSha, exec);
  assert.equal(writes().length, 5, "a retry with an open PR skips creation");
  assert.equal(current, 20);
});

// TKL-1129: a 409 UNMODIFIABLE on subscription copy after the upload failed the run, so the listing step
// ran as a preview and never attached the processed build.
test("locked subscription copy is reported with the fields, and the processed build stays attached", () => {
  const lines = keptCopyLines(
    [{ productId: "com.maxwellkendall.aicoach.pro.monthly", action: "setLocalization", fields: ["NAME", "DESCRIPTION"] }],
    { buildNumber: "35", buildId: "5aa66366" },
  );
  assert.match(lines.join("\n"), /com\.maxwellkendall\.aicoach\.pro\.monthly/);
  assert.match(lines.join("\n"), /NAME, DESCRIPTION/);
  assert.match(lines.join("\n"), /build 35 \(5aa66366\)/);
  assert.deepEqual(keptCopyLines([], { buildNumber: "35", buildId: "b" }), []);
});

// TKL-1129 (verify round 1): exercise the 409 itself, and check the listing attaches the same processed build.
function lockedCopyClient() {
  const calls = [];
  const client = {
    dryRun: false,
    calls,
    async patch(path, body) {
      calls.push({ method: "PATCH", path, body });
      if (path === "/v1/subscriptionLocalizations/044be73f") {
        const errors = [
          { status: "409", code: "ENTITY_ERROR.ATTRIBUTE.INVALID.UNMODIFIABLE", detail: "The attribute 'name' can not be modified.", source: { pointer: "/data/attributes/name" } },
          { status: "409", code: "ENTITY_ERROR.ATTRIBUTE.INVALID.UNMODIFIABLE", detail: "The attribute 'description' can not be modified." },
        ];
        const error = new Error(`PATCH ${path} failed: 409`);
        error.status = 409;
        error.body = { errors };
        throw error;
      }
      return { data: body.data };
    },
    async post(path, body) { calls.push({ method: "POST", path, body }); return { data: { id: "new", ...body.data } }; },
    async get(path) {
      calls.push({ method: "GET", path });
      if (path.endsWith("/appStoreVersionLocalizations")) return { data: [{ id: "vl", attributes: { locale: "en-US" } }] };
      if (path.includes("/appInfos")) return { data: [], included: [{ id: "ail", type: "appInfoLocalizations", attributes: { locale: "en-US" } }] };
      if (path.endsWith("/appStoreReviewDetail")) return { data: { id: "rd", attributes: { contactPhone: "+1 555" } } };
      return { data: [] };
    },
  };
  return client;
}

test("a 409 on subscription copy keeps the run going and the listing attaches the processed build (TKL-1129)", async () => {
  const { writeSubscriptions, syncListing } = await import("./store-writes.mjs");
  const client = lockedCopyClient();
  const build = { number: "35", id: "5aa66366-5211-4466-afa0-49c27e9204e7" };
  const plan = {
    actions: [{ type: "setLocalization", id: "m", productId: "com.maxwellkendall.aicoach.pro.monthly", localizationId: "044be73f", localizationName: "Lifter Pro", localizationDescription: "d" }],
    submit: [],
  };
  const kept = await writeSubscriptions(client, plan, { appId: "app", groupIds: new Map(), build });
  assert.match(kept.join("\n"), /pro\.monthly: NAME, DESCRIPTION/);
  assert.match(kept.join("\n"), /build 35 \(5aa66366-5211-4466-afa0-49c27e9204e7\)/);

  const store = { app: { id: "app" }, versions: [{ id: "v1", attributes: { versionString: "1.0", appStoreState: "REJECTED" } }] };
  await syncListing({
    client, preview: false, store, versionString: "1.0",
    copy: { description: "d", keywords: "k", promotional: "p", whatsNew: "w" },
    links: { supportUrl: "s", marketingUrl: "m", name: "n", subtitle: "st", privacyPolicyUrl: "pp" },
    notes: "notes", build,
    reviewer: { contact: { firstName: "A", lastName: "B", email: "e" }, demoEmail: "c@x", demoPassword: "pw", phone: "" },
  });
  const attach = client.calls.find((call) => call.method === "PATCH" && call.path === "/v1/appStoreVersions/v1");
  assert.ok(attach, "the version gets a build relationship PATCH");
  assert.deepEqual(attach.body.data.relationships.build.data, { type: "builds", id: "5aa66366-5211-4466-afa0-49c27e9204e7" });
});

test("release hands one build to the subscriptions and the listing, and --build writes no prices (TKL-1129)", () => {
  const source = readFileSync(new URL("./release.mjs", import.meta.url), "utf8");
  assert.match(source, /applyStoreSubscriptions\(asc, subscriptionPlan, store\.app\.id, releaseBuild\)/, "subscriptions get releaseBuild");
  assert.match(source, /writeSubscriptions\(client, plan, \{[^}]*build \}\)/, "and pass it on to writeSubscriptions");
  assert.match(source, /syncListing\(\{[^]*?build: releaseBuild[^]*?\}\)/, "the listing gets the same releaseBuild");
  const reuse = source.slice(source.indexOf("if (reuseBuild)"), source.indexOf("await uploadLandPoll("));
  assert.match(reuse, /findProcessedBuild\(/);
  assert.match(source, /withoutPriceChanges\(/, "--build writes no prices or offers");
  assert.match(source, /submitCommand\(reuseBuild\)/, "the closing hint keeps --build");
});

test("only --build skips the price-point lookup; products mode keeps it (TKL-1133)", () => {
  const source = readFileSync(new URL("./release.mjs", import.meta.url), "utf8");
  const prepare = source.slice(source.indexOf("async function prepareSubscriptions("), source.indexOf("async function applyStoreSubscriptions("));
  assert.match(prepare, /withTiers\(client, catalog, remote, \{ lookup: !reuseBuild \}\)/);
  const productsMode = source.slice(source.indexOf("const priced = await withTiers(asc"), source.indexOf("function failProducts("));
  assert.match(productsMode, /withTiers\(asc, catalog, remote\);/, "products mode still looks up tiers");
});

test("the submit hint keeps --build, so following it never uploads again (TKL-1129)", async () => {
  const { submitCommand } = await import("./release-lib.mjs");
  assert.equal(submitCommand("35"), "npm run release -- --build 35 submit");
  assert.equal(submitCommand(null), "npm run release -- submit");
});

test("findProcessedBuild returns a VALID build and refuses one still processing or missing", async () => {
  const { findProcessedBuild } = await import("./release-lib.mjs");
  const client = (rows) => ({ async get(path) { assert.match(path, /filter\[version\]=35/); return { data: rows }; } });
  assert.equal(await findProcessedBuild(client([{ id: "b35", attributes: { processingState: "VALID", expired: false } }]), "app", "35"), "b35");
  await assert.rejects(findProcessedBuild(client([{ id: "b35", attributes: { processingState: "PROCESSING" } }]), "app", "35"), /PROCESSING/);
  await assert.rejects(findProcessedBuild(client([{ id: "b35", attributes: { processingState: "VALID", expired: true } }]), "app", "35"), /expired/);
  await assert.rejects(findProcessedBuild(client([]), "app", "35"), /No build 35/);
});

// TKL-1265: a fresh worktree lacks infra/node_modules, so review-invites failed on `tsx: command not found`
// AFTER TestFlight upload and flipped the listing step to preview. Preflight now ensures infra/node_modules
// (via `npm ci` in infra/) before building, bumping or uploading.
test("ensureInfraDeps skips npm ci when infra/node_modules/.bin/tsx is already executable (TKL-1265)", async (t) => {
  const infraDir = mkdtempSync(join(tmpdir(), "release-infra-ready-"));
  t.after(() => rmSync(infraDir, { recursive: true, force: true }));
  const binDir = join(infraDir, "node_modules", ".bin");
  mkdirSync(binDir, { recursive: true });
  writeFileSync(join(binDir, "tsx"), "#!/bin/sh\nexit 0\n");
  chmodSync(join(binDir, "tsx"), 0o755);

  const failures = createFailures();
  const logs = [];
  let installed = false;
  const ok = await ensureInfraDeps({
    infraDir,
    install: async () => { installed = true; return 0; },
    log: (line) => logs.push(line),
    fail: (message, options) => failures.add(message, options),
  });
  assert.equal(ok, true);
  assert.equal(installed, false);
  assert.equal(failures.length, 0);
  assert.match(logs.join("\n"), /infra\/node_modules ready/);
});

test("ensureInfraDeps installs with npm ci when infra/node_modules is missing or partial (TKL-1265)", async (t) => {
  for (const mode of ["missing", "partial"]) {
    const infraDir = mkdtempSync(join(tmpdir(), `release-infra-${mode}-`));
    t.after(() => rmSync(infraDir, { recursive: true, force: true }));
    if (mode === "partial") mkdirSync(join(infraDir, "node_modules"), { recursive: true });

    const calls = [];
    const failures = createFailures();
    const ok = await ensureInfraDeps({
      infraDir,
      install: async (command, args, options) => {
        calls.push({ command, args, cwd: options.cwd });
        mkdirSync(join(infraDir, "node_modules", ".bin"), { recursive: true });
        writeFileSync(join(infraDir, "node_modules", ".bin", "tsx"), "#!/bin/sh\nexit 0\n");
        chmodSync(join(infraDir, "node_modules", ".bin", "tsx"), 0o755);
        return 0;
      },
      log: () => {},
      fail: (message, options) => failures.add(message, options),
    });
    assert.equal(ok, true, mode);
    assert.deepEqual(calls, [{ command: "npm", args: ["ci", "--include=dev"], cwd: infraDir }]);
    assert.equal(failures.length, 0);
  }
});

test("ensureInfraDeps fails preflight (blocking upload) when npm ci fails, throws, or leaves tsx missing (TKL-1265)", async (t) => {
  const cases = [
    { name: "non-zero exit", install: async () => 1, match: /npm ci.*failed.*exit 1/ },
    { name: "spawn error", install: async () => { throw new Error("spawn npm ENOENT"); }, match: /ENOENT/ },
    { name: "tsx still missing", install: async () => 0, match: /tsx is still missing/ },
  ];
  for (const c of cases) {
    const infraDir = mkdtempSync(join(tmpdir(), "release-infra-fail-"));
    t.after(() => rmSync(infraDir, { recursive: true, force: true }));
    const failures = createFailures();
    const ok = await ensureInfraDeps({
      infraDir,
      install: c.install,
      log: () => {},
      fail: (message, options) => failures.add(message, options),
    });
    assert.equal(ok, false, c.name);
    assert.equal(failures.length, 1, c.name);
    assert.equal(failures.blocksUpload(), true, `${c.name} must block upload`);
    assert.equal(stopsBeforeBuild(failures, false), true, `${c.name} stops a real run before build/archive`);
    assert.equal(stopsBeforeBuild(failures, true), false, `${c.name} lets dry-run keep reporting`);
    assert.match(failures.all[0], c.match, c.name);
  }
});

test("release.mjs runs ensureInfraDeps in preflight before stopping for build/archive (TKL-1265)", () => {
  const source = readFileSync(new URL("./release.mjs", import.meta.url), "utf8");
  const call = source.indexOf("await ensureInfraDeps(");
  const firstStop = source.indexOf("if (stopsBeforeBuild(failures, dryRun)) process.exit(1);");
  const testRun = source.indexOf("Preflight: build and unit tests.");
  const bump = source.indexOf("const bumped = bumpBuildNumber(");
  assert.ok(call > 0, "release.mjs calls ensureInfraDeps");
  assert.ok(call < firstStop && firstStop < testRun && testRun < bump, "runs in preflight before tests, bump and upload");
  assert.match(source.slice(call, firstStop), /resolve\(root, "infra"\)/);
});

function makeFreshReleaseFixture(t) {
  const dir = mkdtempSync(join(tmpdir(), "release-fresh-wt-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const repo = join(dir, "repo");
  const bin = join(dir, "bin");
  mkdirSync(repo, { recursive: true });
  mkdirSync(bin, { recursive: true });
  mkdirSync(join(repo, "appstore", "metadata"), { recursive: true });
  mkdirSync(join(repo, "infra"), { recursive: true });

  for (const rel of ["package.json", "project.yml", "appstore/review.json"]) {
    cpSync(new URL(`../${rel}`, import.meta.url), join(repo, rel));
  }
  cpSync(new URL("../appstore/metadata", import.meta.url), join(repo, "appstore/metadata"), { recursive: true });
  cpSync(new URL("../scripts", import.meta.url), join(repo, "scripts"), { recursive: true });
  cpSync(new URL("../packages", import.meta.url), join(repo, "packages"), { recursive: true });
  cpSync(new URL("../infra/package.json", import.meta.url), join(repo, "infra/package.json"));
  cpSync(new URL("../infra/.gitignore", import.meta.url), join(repo, "infra/.gitignore"));

  const git = (args) => {
    const res = spawnSync("git", args, {
      cwd: repo,
      env: {
        ...process.env,
        GIT_AUTHOR_NAME: "Test",
        GIT_AUTHOR_EMAIL: "test@example.com",
        GIT_COMMITTER_NAME: "Test",
        GIT_COMMITTER_EMAIL: "test@example.com",
      },
      encoding: "utf8",
    });
    assert.equal(res.status, 0, `git ${args.join(" ")}: ${res.stderr}`);
  };
  git(["init", "-b", "main"]);
  git(["add", "."]);
  git(["commit", "-m", "initial"]);
  git(["update-ref", "refs/remotes/origin/main", "HEAD"]);
  return { dir, repo, bin };
}

test("release.mjs in a fresh worktree without infra/node_modules installs via npm ci or exits before xcodebuild (TKL-1265)", (t) => {
  // 1. When npm ci fails, release.mjs exits 1 in preflight before xcodegen/xcodebuild ever runs.
  const failing = makeFreshReleaseFixture(t);
  const callsLog = join(failing.dir, "calls.log");
  writeFileSync(join(failing.bin, "npm"), `#!/bin/sh\necho "npm $*" >> ${JSON.stringify(callsLog)}\nexit 1\n`, { mode: 0o755 });
  writeFileSync(join(failing.bin, "xcodegen"), `#!/bin/sh\necho "xcodegen $*" >> ${JSON.stringify(callsLog)}\nexit 0\n`, { mode: 0o755 });
  writeFileSync(join(failing.bin, "xcodebuild"), `#!/bin/sh\necho "xcodebuild $*" >> ${JSON.stringify(callsLog)}\nexit 0\n`, { mode: 0o755 });

  const failRes = spawnSync(process.execPath, ["scripts/release.mjs"], {
    cwd: failing.repo,
    env: { ...process.env, HOME: failing.dir, PATH: `${failing.bin}:${process.env.PATH}` },
    encoding: "utf8",
    timeout: 30000,
  });
  assert.equal(failRes.status, 1, `stdout:\n${failRes.stdout}\nstderr:\n${failRes.stderr}`);
  assert.match(failRes.stderr, /Preflight: infra\/node_modules is missing and `npm ci --include=dev` in infra\/ failed/);
  const failCalls = readFileSync(callsLog, "utf8").trim().split("\n");
  assert.deepEqual(failCalls, ["npm ci --include=dev"]);

  // 2. When npm ci succeeds and populates infra/node_modules/.bin/tsx, preflight proceeds to xcodegen (stopped there by fake xcodegen).
  const passing = makeFreshReleaseFixture(t);
  const passLog = join(passing.dir, "calls.log");
  writeFileSync(
    join(passing.bin, "npm"),
    `#!/bin/sh\necho "npm $* ($PWD)" >> ${JSON.stringify(passLog)}\nmkdir -p node_modules/.bin\nprintf '#!/bin/sh\\nexit 0\\n' > node_modules/.bin/tsx\nchmod +x node_modules/.bin/tsx\nexit 0\n`,
    { mode: 0o755 },
  );
  writeFileSync(join(passing.bin, "xcodegen"), `#!/bin/sh\necho "xcodegen $*" >> ${JSON.stringify(passLog)}\nexit 1\n`, { mode: 0o755 });
  writeFileSync(join(passing.bin, "xcodebuild"), `#!/bin/sh\necho "xcodebuild $*" >> ${JSON.stringify(passLog)}\nexit 0\n`, { mode: 0o755 });

  const passRes = spawnSync(process.execPath, ["scripts/release.mjs"], {
    cwd: passing.repo,
    env: { ...process.env, HOME: passing.dir, PATH: `${passing.bin}:${process.env.PATH}` },
    encoding: "utf8",
    timeout: 30000,
  });
  assert.equal(passRes.status, 1);
  assert.match(passRes.stdout, /Preflight: infra\/node_modules installed\./);
  assert.match(passRes.stderr, /Preflight: xcodegen failed\./);
  const passCalls = readFileSync(passLog, "utf8").trim().split("\n");
  assert.equal(passCalls.length, 2);
  assert.match(passCalls[0], /^npm ci --include=dev \(.*\/infra\)$/);
  assert.equal(passCalls[1], "xcodegen generate");

  // 3. Re-running once infra/node_modules/.bin/tsx is present skips npm ci.
  writeFileSync(passLog, "");
  const cachedRes = spawnSync(process.execPath, ["scripts/release.mjs"], {
    cwd: passing.repo,
    env: { ...process.env, HOME: passing.dir, PATH: `${passing.bin}:${process.env.PATH}` },
    encoding: "utf8",
    timeout: 30000,
  });
  assert.equal(cachedRes.status, 1);
  assert.match(cachedRes.stdout, /Preflight: infra\/node_modules ready\./);
  assert.deepEqual(readFileSync(passLog, "utf8").trim().split("\n"), ["xcodegen generate"]);
});
