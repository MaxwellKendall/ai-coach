/** Pure pieces of `npm run release` (FIT-431). No network, no secrets printed. */
import { accessSync, constants } from "node:fs";
import { join } from "node:path";

export const TERMS_LINE = "Terms of Use: https://barbrabell.com/terms";

export const EDITABLE_VERSION_STATES = new Set([
  "PREPARE_FOR_SUBMISSION",
  "DEVELOPER_REJECTED",
  "REJECTED",
  "METADATA_REJECTED",
  "INVALID_BINARY",
]);

const LIMITS = { subtitle: 30, description: 4000, promotional: 170, whatsNew: 4000, keywords: 100 };

export function parseArgs(argv) {
  const args = argv.filter((a) => a !== "--");
  let build = null;
  const at = args.findIndex((a) => a === "--build" || a.startsWith("--build="));
  if (at >= 0) {
    build = args[at].includes("=") ? args[at].split("=")[1] : args[at + 1];
    if (!/^\d+$/.test(build || "")) throw new Error("--build needs a build number, e.g. --build 35.");
  }
  return {
    dryRun: args.includes("--dry-run"),
    submit: args.includes("submit"),
    products: args.includes("products"),
    help: args.includes("--help") || args.includes("-h"),
    build,
  };
}

/** The id of build `number` when it is processed (VALID) and not expired; throws otherwise (`--build N`, TKL-1129). Reads only. */
export async function findProcessedBuild(client, appId, number) {
  const found = await client.get(`/v1/builds?filter[app]=${appId}&filter[version]=${encodeURIComponent(number)}&limit=5`);
  const build = found.data?.[0];
  if (!build) throw new Error(`No build ${number} on App Store Connect.`);
  const state = build.attributes?.processingState;
  if (state !== "VALID") throw new Error(`Build ${number} is ${state}, not VALID.`);
  if (build.attributes?.expired) throw new Error(`Build ${number} has expired.`);
  return build.id;
}

/** The command the run prints for submitting: with --build N it keeps --build N, so following it never uploads again (TKL-1129). */
export function submitCommand(reuseBuild) {
  return reuseBuild ? `npm run release -- --build ${reuseBuild} submit` : "npm run release -- submit";
}

/** What the run says about subscription copy App Store Connect kept locked (409 UNMODIFIABLE). Not a failure (TKL-1129). */
export function keptCopyLines(locked, { buildNumber, buildId } = {}) {
  if (!locked?.length) return [];
  const lines = ["Subscription copy App Store Connect would not change (kept as it is there):"];
  for (const item of locked) lines.push(`- ${item.productId}: ${item.fields.join(", ")} (${item.action})`);
  lines.push(buildId
    ? `The listing still gets build ${buildNumber} (${buildId}); the version can be prepared without another upload.`
    : "No processed build from this run; reuse one with npm run release -- --build N.");
  return lines;
}

export function marketingVersion(yaml) {
  const match = yaml.match(/^ {4}MARKETING_VERSION: "([^"]+)"/m);
  if (!match) throw new Error("MARKETING_VERSION is missing from project.yml");
  return match[1];
}

/** Increment CURRENT_PROJECT_VERSION. The widgets read the same setting. */
export function bumpBuildNumber(yaml) {
  const pattern = /^( {4}CURRENT_PROJECT_VERSION: ")(\d+)(")\s*$/m;
  const match = yaml.match(pattern);
  if (!match) throw new Error("CURRENT_PROJECT_VERSION is missing from project.yml");
  const from = match[2];
  const to = String(Number(from) + 1);
  return { yaml: yaml.replace(pattern, `$1${to}$3`), from, to };
}

export function assertListing(listing) {
  for (const [key, max] of Object.entries(LIMITS)) {
    const value = listing[key] ?? "";
    if (value.length > max) throw new Error(`${key} is ${value.length} characters; the App Store limit is ${max}`);
  }
  if (!listing.description.trimEnd().endsWith(TERMS_LINE)) {
    throw new Error(`description must end with "${TERMS_LINE}" (FIT-386)`);
  }
}

// A listing that breaks the limits is not written later (the listing step goes dry on any failure),
// but it never stops the TestFlight build: blocksUpload is false (TKL-795).
export function checkListing(listing, fail) {
  try {
    assertListing(listing);
    return true;
  } catch (error) {
    fail(`Preflight: ${error.message}`, { blocksUpload: false });
    return false;
  }
}

// A real run stops before building only for failures that block the upload; a dry run never stops early.
export function stopsBeforeBuild(failures, dryRun) {
  return !dryRun && failures.blocksUpload();
}

function defaultHasInfraTsx(infraDir) {
  try {
    accessSync(join(infraDir, "node_modules", ".bin", "tsx"), constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

/**
 * TKL-1265: `npm run release` runs `review-invites` and `review-account` in `infra/`, which
 * execute via `tsx`. A fresh worktree has no `infra/node_modules`, so preflight ensures it is
 * installed with `npm ci` before building, bumping or uploading; any failure blocks the upload.
 */
export async function ensureInfraDeps({
  infraDir,
  hasTsx = defaultHasInfraTsx,
  install,
  log = console.log,
  fail,
}) {
  if (hasTsx(infraDir)) {
    log("Preflight: infra/node_modules ready.");
    return true;
  }
  log("Preflight: infra/node_modules is missing; running `npm ci --include=dev` in infra/.");
  let code = 1;
  let errorMessage = "";
  try {
    code = await install("npm", ["ci", "--include=dev"], { cwd: infraDir });
  } catch (error) {
    errorMessage = error?.message || String(error);
  }
  if (code !== 0) {
    const detail = errorMessage ? ` (${errorMessage})` : ` (exit ${code})`;
    fail(`Preflight: infra/node_modules is missing and \`npm ci --include=dev\` in infra/ failed${detail}. Run \`npm --prefix infra ci --include=dev\` and retry.`);
    return false;
  }
  if (!hasTsx(infraDir)) {
    fail("Preflight: `npm ci --include=dev` in infra/ exited 0, but infra/node_modules/.bin/tsx is still missing. Run `npm --prefix infra ci --include=dev` and retry.");
    return false;
  }
  log("Preflight: infra/node_modules installed.");
  return true;
}

export function reviewNotes(template, fields) {
  let notes = template;
  for (const [key, value] of Object.entries(fields)) notes = notes.replaceAll(`{{${key}}}`, value ?? "");
  const left = notes.match(/\{\{[A-Z0-9_]+\}\}/);
  if (left) throw new Error(`review notes still have ${left[0]}`);
  if (notes.length > 4000) throw new Error(`review notes are ${notes.length} characters; the App Store limit is 4000`);
  return notes;
}

export function redact(text, secrets) {
  let out = text;
  for (const secret of secrets) {
    if (secret && secret.length >= 4) out = out.split(secret).join("••••");
  }
  return out;
}

export function videoHostingNote() {
  return [
    "Hosting: https://barbrabell.com/review/demo.mp4 is not a route yet.",
    "CloudFront serves files only at /cards/*, /exercises/*, and /app/* (infra/lib/stack.ts).",
    "Nothing in the repo uploads /review/, so this command does not deploy the video.",
    "The manual step, once a /review/* behavior exists, is in RELEASE.md.",
  ].join("\n");
}

// Signing uses the Apple ID signed in to Xcode on this Mac (TKL-760): the release
// API key has no cloud-signing access, so it is kept for App Store Connect API calls only.
export function archiveArgs(archivePath = "build/AICoach.xcarchive") {
  return ["archive", "-scheme", "AICoach", "-configuration", "Release", "-destination", "generic/platform=iOS", "-archivePath", archivePath, "-allowProvisioningUpdates"];
}

export function exportArgs(archivePath = "build/AICoach.xcarchive") {
  return ["-exportArchive", "-archivePath", archivePath, "-exportPath", "build/export", "-exportOptionsPlist", "build/ExportOptions.plist", "-allowProvisioningUpdates"];
}

/**
 * Land the build-number bump on origin/main through a squash-merged PR (TKL-774).
 * Runs right after App Store Connect has the build: if the bump stays on this machine,
 * main says the old number and the next release fails at upload. `exec` is spawnSync-like:
 * (command, args) => { code, stdout, stderr }. Never force-pushes; HEAD moves to the merged
 * main only when their trees match, so nothing but the bump commit is replaced.
 */
export function landBumpCommit(number, exec) {
  const branch = `release/build-${number}`;
  const steps = [
    ["git", ["push", "origin", `HEAD:refs/heads/${branch}`]],
    ["gh", ["pr", "create", "--base", "main", "--head", branch,
      "--title", `Build ${number}: project.yml matches the upload`,
      "--body", `npm run release uploaded build ${number} to App Store Connect. This lands its CURRENT_PROJECT_VERSION bump so the next release starts from ${number}.`]],
    ["gh", ["pr", "merge", branch, "--squash", "--delete-branch"]],
    ["git", ["fetch", "--quiet", "origin", "main"]],
  ];
  for (let i = 0; i < steps.length; i++) {
    const [command, args] = steps[i];
    const result = exec(command, args);
    if (result.code !== 0) {
      const rest = steps.slice(i).map(([c, a]) => `  ${c} ${a.map((x) => (/\s/.test(x) ? JSON.stringify(x) : x)).join(" ")}`);
      return {
        landed: false,
        message: `Build ${number} is uploaded, but its bump did not land on origin/main: \`${command} ${args.slice(0, 2).join(" ")}\` failed.\n`
          + `${String(result.stderr || result.stdout).trim()}\n`
          + `Land it before the next release (it fails at upload otherwise):\n${rest.join("\n")}`,
      };
    }
  }
  if (exec("git", ["diff", "--quiet", "HEAD", "origin/main"]).code === 0) exec("git", ["reset", "--keep", "origin/main"]);
  return { landed: true, message: `Build ${number} landed on origin/main through ${branch}.` };
}

/**
 * Finish landing the bump identified by a confirmed upload checkpoint.
 * The release worktree may be gone; the archived commit can live in any
 * checkout of this repository. This operation never changes its HEAD.
 */
export function recoverUploadedBump(number, sha, exec) {
  if (!/^[1-9][0-9]*$/.test(number) || !/^[0-9a-f]{40}$/.test(sha)) {
    throw new Error("Expected the build number and full archive SHA from the upload checkpoint.");
  }
  function run(command, args) {
    const result = exec(command, args);
    if (result.code !== 0) {
      throw new Error(`${command} ${args.join(" ")} failed: ${String(result.stderr || result.stdout || "").trim()}`);
    }
    return result.stdout;
  }
  function mainBuild() {
    run("git", ["fetch", "--quiet", "origin", "main"]);
    return Number(bumpBuildNumber(run("git", ["show", "origin/main:project.yml"])).from);
  }
  if (mainBuild() >= Number(number)) return;

  const archived = run("git", ["show", `${sha}:project.yml`]);
  const previous = run("git", ["show", `${sha}^:project.yml`]);
  const expected = bumpBuildNumber(previous);
  const changed = run("git", ["diff-tree", "--no-commit-id", "--name-only", "-r", sha]).trim();
  if (changed !== "project.yml" || expected.to !== number || expected.yaml !== archived) {
    throw new Error(`Archive ${sha} is not the isolated build ${number} bump.`);
  }

  const branch = `release/build-${number}`;
  run("git", ["push", "origin", `${sha}:refs/heads/${branch}`]);
  const existing = run("gh", ["pr", "list", "--base", "main", "--head", branch,
    "--json", "number", "--jq", ".[0].number // empty"]).trim();
  if (!existing) {
    run("gh", ["pr", "create", "--base", "main", "--head", branch,
      "--title", `Build ${number}: project.yml matches the upload`,
      "--body", `Recover the build-number bump for the confirmed App Store Connect upload of build ${number} (${sha}).`]);
  }
  run("gh", ["pr", "merge", existing || branch, "--squash", "--delete-branch"]);
  if (mainBuild() < Number(number)) {
    throw new Error(`Build ${number} is uploaded but its bump is still missing from origin/main.`);
  }
}

/**
 * TKL-774: the upload consumes the build number, so the bump lands right after it, before
 * processing is polled; a poll error or timeout must not leave origin/main one build behind.
 * The optional async checkpoint runs after upload. The bump is landed even if it fails.
 * Upload, checkpoint and poll throw on failure; land returns { landed, message }.
 * Returns { buildId, landing, error }: landing is undefined only when the upload failed.
 */
export async function uploadLandPoll({ upload, land, checkpoint, poll }) {
  try {
    await upload();
  } catch (error) {
    return { buildId: undefined, landing: undefined, error: error.message };
  }
  let checkpointError;
  try {
    await checkpoint?.();
  } catch (error) {
    checkpointError = error;
  }
  let landing;
  try {
    landing = land();
  } catch (error) {
    landing = { landed: false, message: `The build is uploaded, but landing its bump threw: ${error.message}` };
  }
  try {
    if (checkpointError) throw checkpointError;
    return { buildId: await poll(), landing, error: undefined };
  } catch (error) {
    return { buildId: undefined, landing, error: error.message };
  }
}

/**
 * Every failure the run reports, and which of them stop the build bump, archive and upload.
 * Subscription and listing failures are App Store Connect metadata: they are reported and
 * fail the run, but never keep a TestFlight build from shipping (TKL-795).
 */
export function createFailures() {
  const all = [];
  const blocking = [];
  return {
    all,
    add(message, { blocksUpload = true } = {}) {
      all.push(message);
      if (blocksUpload) blocking.push(message);
    },
    blocksUpload: () => blocking.length > 0,
    get length() { return all.length; },
  };
}
