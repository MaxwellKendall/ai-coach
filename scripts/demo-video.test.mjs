// TKL-908: demo-video.mjs compiles the demo logins into Tests/UITests/Secrets.swift for one recording. A run the
// factory stops (SIGTERM at its timeout) or someone interrupts (SIGINT) must still write the stub back.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const lib = fileURLToPath(new URL("./demo-video-lib.mjs", import.meta.url));

for (const signal of ["SIGTERM", "SIGINT", "SIGHUP"]) {
  test(`a ${signal} mid-recording restores the secrets stub and exits non-zero`, async () => {
    const dir = mkdtempSync(join(tmpdir(), "demo-video-"));
    const file = join(dir, "Secrets.swift");
    const script = `
      import { writeFileSync } from "node:fs";
      import { restoreOnStop } from ${JSON.stringify(lib)};
      writeFileSync(${JSON.stringify(file)}, "real logins");
      restoreOnStop(() => writeFileSync(${JSON.stringify(file)}, "stub"));
      console.log("ready");
      setInterval(() => {}, 1000);
    `;
    const child = spawn(process.execPath, ["--input-type=module", "-e", script], { stdio: ["ignore", "pipe", "inherit"] });
    await new Promise((resolve) => child.stdout.once("data", resolve));
    child.kill(signal);
    const code = await new Promise((resolve) => child.on("close", (exitCode) => resolve(exitCode)));
    try {
      assert.equal(readFileSync(file, "utf8"), "stub");
      assert.notEqual(code, 0);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
}

test("a normal exit restores the stub once", async () => {
  const dir = mkdtempSync(join(tmpdir(), "demo-video-"));
  const file = join(dir, "count");
  writeFileSync(file, "");
  const script = `
    import { appendFileSync } from "node:fs";
    import { restoreOnStop } from ${JSON.stringify(lib)};
    restoreOnStop(() => appendFileSync(${JSON.stringify(file)}, "x"));
  `;
  const child = spawn(process.execPath, ["--input-type=module", "-e", script], { stdio: "inherit" });
  const code = await new Promise((resolve) => child.on("close", resolve));
  try {
    assert.equal(code, 0);
    assert.equal(readFileSync(file, "utf8"), "x");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("an early recorder exit is reported even if it has already closed", async () => {
  const { startRecorder } = await import("./demo-video-lib.mjs");
  const recorder = startRecorder(process.execPath, ["-e", "console.error('Resource busy'); process.exit(1)"]);
  await assert.rejects(recorder.waitForStart(), /Resource busy/);
  await assert.rejects(recorder.stop(), /Resource busy/);
});

test("a recorder that starts can be stopped and finalized", async () => {
  const { startRecorder } = await import("./demo-video-lib.mjs");
  const script = "process.on('SIGINT', () => process.exit(0)); console.error('Recording started'); setInterval(() => {}, 1000)";
  const recorder = startRecorder(process.execPath, ["-e", script]);
  try {
    await recorder.waitForStart();
  } finally {
    await recorder.stop();
  }
});

// TKL-1246: the demo build shares the repo's DerivedData (xcode-lock.js picks it when no -derivedDataPath is given),
// and a dry run records on a simulator made for it, never the shared iPhone 17 Pro.
const devices = {
  devices: {
    "com.apple.CoreSimulator.SimRuntime.iOS-26-0": [
      { udid: "SHARED", name: "iPhone 17 Pro", isAvailable: true, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro" },
      { udid: "MINE", name: "Demo Phone", isAvailable: true, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-17" },
    ],
  },
};

test("the review demo builds and tests without its own DerivedData", async () => {
  const { reviewDemoXcodeArgs } = await import("./demo-video-lib.mjs");
  for (const action of ["build-for-testing", "test-without-building"]) {
    const args = reviewDemoXcodeArgs(action, "platform=iOS Simulator,id=X");
    assert.equal(args[0], action);
    assert.ok(!args.includes("-derivedDataPath"), args.join(" "));
    assert.ok(!args.some((arg) => arg.includes("build/dd")), args.join(" "));
    assert.ok(args.includes("ReviewDemo") && args.includes("Release"));
  }
  assert.ok(reviewDemoXcodeArgs("test-without-building", "d").includes("-only-testing:AICoachUITests/ReviewDemoUITests/testReviewPath"));
  const source = readFileSync(fileURLToPath(new URL("./demo-video.mjs", import.meta.url)), "utf8");
  assert.ok(!source.includes("build/dd") && !source.includes("-derivedDataPath"), "demo-video.mjs passes its own DerivedData");
});

test("a disposable run makes its own iPhone 17 Pro instead of taking the shared one", async () => {
  const { demoSimulatorPlan } = await import("./demo-video-lib.mjs");
  const plan = demoSimulatorPlan(devices, { disposable: true, label: "42" });
  assert.equal(plan.kind, "disposable");
  assert.equal(plan.deviceType, "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro");
  assert.equal(plan.runtime, "com.apple.CoreSimulator.SimRuntime.iOS-26-0");
  assert.notEqual(plan.name, "iPhone 17 Pro");
  assert.match(plan.name, /ReviewDemo/);
  assert.equal(plan.udid, undefined);
});

test("DEMO_SIMULATOR wins over a disposable run, and no flag keeps the shared default", async () => {
  const { demoSimulatorPlan } = await import("./demo-video-lib.mjs");
  assert.deepEqual(demoSimulatorPlan(devices, { wanted: "Demo Phone", disposable: true }), { kind: "wanted", udid: "MINE", name: "Demo Phone" });
  assert.deepEqual(demoSimulatorPlan(devices, { wanted: "SHARED" }), { kind: "wanted", udid: "SHARED", name: "iPhone 17 Pro" });
  assert.throws(() => demoSimulatorPlan(devices, { wanted: "Nope" }), /DEMO_SIMULATOR Nope is not an available simulator/);
  assert.deepEqual(demoSimulatorPlan(devices, {}), { kind: "shared", udid: "SHARED", name: "iPhone 17 Pro" });
  assert.throws(() => demoSimulatorPlan({ devices: {} }, { disposable: true }), /No iPhone 17 Pro/);
});

test("release passes --disposable to the demo video only in a dry run without DEMO_SIMULATOR", async () => {
  const { demoVideoArgs } = await import("./demo-video-lib.mjs");
  assert.deepEqual(demoVideoArgs({ dryRun: true, env: {} }), ["scripts/demo-video.mjs", "--disposable"]);
  assert.deepEqual(demoVideoArgs({ dryRun: true, env: { DEMO_SIMULATOR: "Demo Phone" } }), ["scripts/demo-video.mjs"]);
  assert.deepEqual(demoVideoArgs({ dryRun: false, env: {} }), ["scripts/demo-video.mjs"]);
  const release = readFileSync(fileURLToPath(new URL("./release.mjs", import.meta.url)), "utf8");
  assert.match(release, /run\("node", demoVideoArgs\(\{ dryRun, env: process\.env \}\)\)/);
});
