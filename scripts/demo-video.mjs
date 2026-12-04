// FIT-431: record the review path on the iPhone 17 Pro simulator (a disposable copy with --disposable, TKL-1246).
// Credentials are the standing test logins (CLAUDE.md, Test credentials), compiled into the UI test for that one
// build, and the stub is restored after.
// Output is redacted. The compressed file is build/review/demo.mp4.
import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { loadSecrets } from "./load-env.mjs";
import { redact } from "./release-lib.mjs";
import { statusBarOverride } from "./paywall-shots-lib.mjs";
import { demoSimulatorPlan, demoVideoLockCommand, restoreOnStop, reviewDemoXcodeArgs, startRecorder } from "./demo-video-lib.mjs";
import { xcodeCommand } from "./xcode-run.mjs";

const root = resolve(fileURLToPath(new URL("..", import.meta.url)));
const secretsPath = resolve(root, "Tests/UITests/Secrets.swift");
// Always written back, even if this process started while a previous run had left credentials in the file.
const stub = `import Foundation

/// The review demo reads its logins from the environment. scripts/demo-video.mjs replaces this
/// file for one recording and writes this stub back afterwards. Do not put a password here.
enum ReviewDemoSecrets {
    static let clientEmail = ProcessInfo.processInfo.environment["DEMO_CLIENT_EMAIL"] ?? ""
    static let coachEmail = ProcessInfo.processInfo.environment["DEMO_COACH_EMAIL"] ?? ""
    static let password = ProcessInfo.processInfo.environment["DEMO_PASSWORD"] ?? ""
}
`;
const outDir = resolve(root, "build/review");
const rawPath = resolve(outDir, "raw.mp4");
const outPath = resolve(outDir, "demo.mp4");
// FIT-458: the UI test writes each screen it shows here; scripts/screen-coverage.mjs checks it against the inventory.
const shownPath = resolve(outDir, "screens-shown.txt");
// Until the demo covers every screen (FIT-459, FIT-460), a gap is reported but doesn't fail the run or the release.
const requireCoverage = process.argv.includes("--require-coverage");

// TKL-1246: hold one Xcode lock from the build through the recording, so another checkout's ReviewDemo build can't
// swap the shared DerivedData products in between. Runs before anything is written, so the outer process has
// nothing to restore.
const relaunch = demoVideoLockCommand({ script: fileURLToPath(import.meta.url), argv: process.argv.slice(2) });
if (relaunch) {
  const child = spawn(relaunch.command, relaunch.args, { cwd: root, env: process.env, stdio: "inherit" });
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) process.on(signal, () => child.kill(signal));
  child.on("error", (error) => { console.error(`Could not take the Xcode lock: ${error.message}`); process.exit(1); });
  child.on("close", (code, signal) => process.exit(code ?? (signal ? 1 : 0)));
  await new Promise(() => {});
}

loadSecrets(root); // the repo .env, then ~/dev/.secrets.env, so a worktree without a .env still has the logins (TKL-1003)
const clientEmail = process.env.DEMO_CLIENT_EMAIL || "";
const coachEmail = process.env.DEMO_COACH_EMAIL || "";
const password = process.env.DEMO_PASSWORD || "";
if (!clientEmail || !coachEmail || !password) {
  console.error("DEMO_CLIENT_EMAIL, DEMO_COACH_EMAIL and DEMO_PASSWORD must be set. See RELEASE.md.");
  process.exit(1);
}
const hidden = [password, Buffer.from(password, "utf8").toString("base64")];

let keyboardWas;
let recorder;
let disposableUdid;
let activeChild;
function restore() {
  recorder?.interrupt();
  // A stopped run takes its xcodebuild (and the Xcode lock it holds) down with it (TKL-1246).
  if (activeChild && activeChild.exitCode === null && activeChild.signalCode === null) activeChild.kill("SIGTERM");
  if (disposableUdid) {
    spawnSync("xcrun", ["simctl", "shutdown", disposableUdid]);
    spawnSync("xcrun", ["simctl", "delete", disposableUdid]);
    disposableUdid = undefined;
  }
  writeFileSync(secretsPath, stub);
  if (keyboardWas !== undefined) {
    spawnSync("defaults", ["write", "com.apple.iphonesimulator", "ConnectHardwareKeyboard", "-bool", keyboardWas]);
    keyboardWas = undefined;
  }
}
// On exit and on SIGINT/SIGTERM/SIGHUP, so a stopped run never leaves the logins in Secrets.swift (TKL-908).
restoreOnStop(restore);

function scrub(text) {
  return redact(String(text), hidden);
}

function exec(command, args, { allowFailure = false } = {}) {
  const result = spawnSync(command, args, { encoding: "utf8" });
  if (result.error) throw result.error;
  if (!allowFailure && result.status !== 0) {
    throw new Error(`${command} ${args.join(" ")} failed\n${scrub(result.stderr || result.stdout || "")}`);
  }
  return result.stdout || "";
}

function run(command, args) {
  console.log(`\n$ ${scrub([command, ...args].join(" "))}`);
  const resolved = command === "xcodebuild" ? xcodeCommand(args) : { command, args };
  return new Promise((resolvePromise, reject) => {
    const child = spawn(resolved.command, resolved.args, { cwd: root, env: process.env, stdio: ["ignore", "pipe", "pipe"] });
    activeChild = child;
    let out = "";
    let err = "";
    const take = (pending, chunk, write) => {
      const text = pending + chunk;
      const end = text.lastIndexOf("\n");
      if (end < 0) return text;
      write(scrub(text.slice(0, end + 1)));
      return text.slice(end + 1);
    };
    child.stdout.on("data", (chunk) => { out = take(out, String(chunk), (line) => process.stdout.write(line)); });
    child.stderr.on("data", (chunk) => { err = take(err, String(chunk), (line) => process.stderr.write(line)); });
    child.on("error", reject);
    child.on("close", (code) => {
      if (out) process.stdout.write(scrub(out));
      if (err) process.stderr.write(scrub(err));
      resolvePromise(code ?? 1);
    });
  });
}

function b64(value) {
  return Buffer.from(value, "utf8").toString("base64");
}

const deviceList = JSON.parse(exec("xcrun", ["simctl", "list", "devices", "available", "-j"]));
// DEMO_SIMULATOR (a name or UDID) records on a simulator of its own, so another run's tests can't take the screen.
// --disposable (release --dry-run, TKL-1246) creates a new simulator for this run and deletes it afterwards, so the
// shared iPhone 17 Pro's app and keychain are never reset.
let plan;
try {
  plan = demoSimulatorPlan(deviceList, { wanted: process.env.DEMO_SIMULATOR, disposable: process.argv.includes("--disposable") });
} catch (error) {
  console.error(error.message);
  process.exit(1);
}
const deviceName = plan.name;
let udid = plan.udid;
if (plan.kind === "disposable") {
  udid = exec("xcrun", ["simctl", "create", plan.name, plan.deviceType, plan.runtime]).trim();
  disposableUdid = udid;
  console.log(`Created disposable simulator ${plan.name} (${udid}); it is deleted when the run ends.`);
}

mkdirSync(outDir, { recursive: true });
writeFileSync(secretsPath, `import Foundation

/// Generated by scripts/demo-video.mjs for one recording. The environment stub is restored after the run.
enum ReviewDemoSecrets {
    static let clientEmail = String(decoding: Data(base64Encoded: "${b64(clientEmail)}")!, as: UTF8.self)
    static let coachEmail = String(decoding: Data(base64Encoded: "${b64(coachEmail)}")!, as: UTF8.self)
    static let password = String(decoding: Data(base64Encoded: "${b64(password)}")!, as: UTF8.self)
}
`);
console.log(`Recording on ${deviceName}. The password is not printed.`);

try {
  const current = exec("defaults", ["read", "com.apple.iphonesimulator", "ConnectHardwareKeyboard"], { allowFailure: true }).trim();
  keyboardWas = current === "1" || current === "true" ? "true" : "false";
} catch {
  keyboardWas = "false";
}
exec("defaults", ["write", "com.apple.iphonesimulator", "ConnectHardwareKeyboard", "-bool", "false"]);

if (await run("xcodegen", ["generate"]) !== 0) process.exit(1);

console.log(`Installing a fresh ${deviceName} copy so the recording starts at the first launch.`);
exec("xcrun", ["simctl", "boot", udid], { allowFailure: true });
exec("xcrun", ["simctl", "bootstatus", udid, "-b"]);
exec("xcrun", ["simctl", "keychain", udid, "reset"]);
exec("xcrun", ["simctl", "uninstall", udid, "com.maxwellkendall.aicoach"], { allowFailure: true });
exec("xcrun", statusBarOverride(udid), { allowFailure: true });

const destination = `platform=iOS Simulator,id=${udid}`;
if (await run("xcodebuild", reviewDemoXcodeArgs("build-for-testing", destination)) !== 0) {
  console.error("ReviewDemo failed to build.");
  process.exit(1);
}

rmSync(shownPath, { force: true });
process.env.TEST_RUNNER_DEMO_SCREENS = shownPath;
recorder = startRecorder("xcrun", ["simctl", "io", udid, "recordVideo", "--codec", "h264", "--force", rawPath]);
let testCode;
try {
  await recorder.waitForStart();
  testCode = await run("xcodebuild", reviewDemoXcodeArgs("test-without-building", destination));
  if (testCode !== 0) console.error("The review demo UI test failed.");
  await recorder.stop();
  recorder = undefined;
} catch (error) {
  console.error(scrub(error.message));
  process.exit(1);
}

if (await run("ffmpeg", [
  "-y", "-i", rawPath, "-vf", "scale=886:-2:flags=lanczos,fps=30",
  "-c:v", "libx264", "-profile:v", "high", "-pix_fmt", "yuv420p",
  "-crf", "26", "-preset", "medium", "-movflags", "+faststart", "-an", outPath,
]) !== 0) {
  console.error(`ffmpeg failed. The raw recording is still at ${rawPath}`);
  process.exit(1);
}
const duration = exec("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", outPath]).trim();
console.log(`Demo video: ${outPath}`);
console.log(`Duration: ${Number(duration).toFixed(1)}s`);
restore();

const fresh = await run("node", ["scripts/screen-inventory.mjs", "--check"]);
const covered = await run("node", ["scripts/screen-coverage.mjs", shownPath]);
if (fresh !== 0 || covered !== 0) {
  console.log(requireCoverage ? "The demo does not cover every screen." : "Coverage gaps are reported only; pass --require-coverage to fail on them.");
}
process.exit(testCode || (requireCoverage && (fresh || covered)) ? 1 : 0);
