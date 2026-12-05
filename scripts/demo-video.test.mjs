// TKL-908: demo-video.mjs compiles the demo logins into Tests/UITests/Secrets.swift for one recording. A run the
// factory stops (SIGTERM at its timeout) or someone interrupts (SIGINT) must still write the stub back.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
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

// TKL-1246 verify round 1: the build and the test that consumes its products run under one Xcode lock, so another
// checkout's ReviewDemo build can't replace the shared DerivedData products between them.
test("demo-video re-runs itself under one Xcode lock unless it already holds it", async () => {
  const { demoVideoLockCommand } = await import("./demo-video-lib.mjs");
  const env = { FACTORY_XCODE_LOCK_BIN: "/fake/xcode-lock.js" };
  const exists = (p) => p === "/fake/xcode-lock.js";
  const plan = demoVideoLockCommand({ script: "/repo/scripts/demo-video.mjs", argv: ["--disposable"], env, exists });
  assert.equal(plan.command, process.execPath);
  assert.deepEqual(plan.args, [
    "/fake/xcode-lock.js", "--holder", "demo-video", "--exec",
    process.execPath, "/repo/scripts/demo-video.mjs", "--disposable",
  ]);
  assert.equal(demoVideoLockCommand({ script: "x", argv: [], env: { ...env, FACTORY_XCODE_LOCK_TOKEN: "t" }, exists }), null);
  assert.equal(demoVideoLockCommand({ script: "x", argv: [], env: { ...env, XCODE_LOCK_BYPASS: "1" }, exists }), null);
  assert.equal(demoVideoLockCommand({ script: "x", argv: [], env, exists: () => false }), null);
});

const realLockBin = join(process.env.HOME ?? "", "dev/factory/bin/xcode-lock.js");

// TKL-1256: wait for `file` to appear, but fail at once if `child` exits first, and fail by `timeoutMs` at the latest,
// so a helper that never launches the demo fails the suite with a reason instead of hanging it.
async function waitForMarker(file, child, { timeoutMs = 20_000, what = "marker" } = {}) {
  const deadline = Date.now() + timeoutMs;
  let exited = null;
  const onExit = (code, signal) => { exited = { code, signal }; };
  if (child.exitCode !== null || child.signalCode !== null) onExit(child.exitCode, child.signalCode);
  child.once("exit", onExit);
  try {
    while (!existsSync(file)) {
      if (exited) throw new Error(`the process exited (code ${exited.code}, signal ${exited.signal}) before writing the ${what} ${file}`);
      if (Date.now() > deadline) throw new Error(`no ${what} ${file} after ${timeoutMs} ms`);
      await new Promise((r) => setTimeout(r, 50));
    }
  } finally {
    child.off("exit", onExit);
  }
}

const closed = (child) => new Promise((r) => {
  if (child.exitCode !== null || child.signalCode !== null) r(child.exitCode);
  else child.once("close", r);
});

// Runs demo-video's lock plan with a fake xcodebuild, then a second checkout's build while the demo sits between its
// build and its test. Returns the order the fake xcodebuild ran in. The fixture and any child left running are always
// cleaned up; `onDir` sees the fixture directory so a test can check that.
async function overlappingBuilds({ lockBin, timeoutMs = 20_000, onDir = () => {} }) {
  const { demoVideoLockCommand } = await import("./demo-video-lib.mjs");
  const dir = mkdtempSync(join(tmpdir(), "demo-lock-"));
  onDir(dir);
  const children = [];
  try {
    const log = join(dir, "log");
    const fakeXcode = join(dir, "xcodebuild");
    writeFileSync(fakeXcode, `#!/bin/sh\necho "$TAG $1" >> ${JSON.stringify(log)}\n`);
    chmodSync(fakeXcode, 0o755);
    const gate = join(dir, "built");
    // Stands in for demo-video.mjs: build, a gap (simulator reset, recorder start), then the consuming test.
    const session = join(dir, "session.mjs");
    writeFileSync(session, `
      import { spawnSync } from "node:child_process";
      import { writeFileSync } from "node:fs";
      import { xcodeCommand } from ${JSON.stringify(fileURLToPath(new URL("./xcode-run.mjs", import.meta.url)))};
      const xc = (action) => { const r = xcodeCommand([action]); spawnSync(r.command, r.args, { stdio: "inherit", env: { ...process.env, TAG: "demo" } }); };
      xc("build-for-testing");
      writeFileSync(${JSON.stringify(gate)}, "");
      await new Promise((r) => setTimeout(r, 1500));
      xc("test-without-building");
    `);
    const env = { ...process.env, FACTORY_XCODE_LOCK: join(dir, "xcode.lock"), FACTORY_XCODEBUILD_BIN: fakeXcode, FACTORY_XCODE_LOCK_BIN: lockBin };
    delete env.FACTORY_XCODE_LOCK_TOKEN;
    delete env.XCODE_LOCK_BYPASS;
    const plan = demoVideoLockCommand({ script: session, argv: [], env, exists: existsSync });
    assert.ok(plan, "demo-video must take the lock itself");
    const demo = spawn(plan.command, plan.args, { env, stdio: "inherit" });
    children.push(demo);
    await waitForMarker(gate, demo, { timeoutMs, what: "demo build marker" });
    const other = spawn(process.execPath, [lockBin, "build"], { env: { ...env, TAG: "other" }, stdio: "inherit" });
    children.push(other);
    let timer;
    const deadline = new Promise((_, reject) => { timer = setTimeout(() => reject(new Error(`the builds did not finish within ${timeoutMs} ms`)), timeoutMs); });
    try {
      const [demoCode, otherCode] = await Promise.race([Promise.all([closed(demo), closed(other)]), deadline]);
      assert.equal(demoCode, 0);
      assert.equal(otherCode, 0);
    } finally {
      clearTimeout(timer);
    }
    return readFileSync(log, "utf8").trim().split("\n");
  } finally {
    for (const child of children) if (child.exitCode === null && child.signalCode === null) child.kill("SIGKILL");
    await Promise.all(children.map(closed));
    rmSync(dir, { recursive: true, force: true });
  }
}

test("another checkout's build waits until the demo's build and test have both run", { skip: !existsSync(realLockBin) && "factory xcode-lock.js not installed" }, async () => {
  assert.deepEqual(await overlappingBuilds({ lockBin: realLockBin }), ["demo build-for-testing", "demo test-without-building", "other build"]);
});

test("a lock helper that exits before the demo builds fails promptly and removes the fixture", async () => {
  const helperDir = mkdtempSync(join(tmpdir(), "demo-lock-helper-"));
  try {
    const helper = join(helperDir, "xcode-lock.js");
    writeFileSync(helper, "console.error('helper: refusing'); process.exit(3);\n");
    let fixture;
    const started = Date.now();
    await assert.rejects(
      overlappingBuilds({ lockBin: helper, timeoutMs: 15_000, onDir: (dir) => { fixture = dir; } }),
      /exited \(code 3, signal null\) before writing the demo build marker/,
    );
    assert.ok(Date.now() - started < 5_000, `took ${Date.now() - started} ms`);
    assert.ok(fixture && !existsSync(fixture), `fixture left behind: ${fixture}`);
  } finally {
    rmSync(helperDir, { recursive: true, force: true });
  }
});

test("the startup wait gives up at its deadline when the demo never builds", async () => {
  const dir = mkdtempSync(join(tmpdir(), "demo-lock-wait-"));
  const child = spawn(process.execPath, ["-e", "setInterval(() => {}, 1000)"], { stdio: "ignore" });
  try {
    await assert.rejects(waitForMarker(join(dir, "never"), child, { timeoutMs: 300 }), /no marker .* after 300 ms/);
  } finally {
    child.kill("SIGKILL");
    await closed(child);
    rmSync(dir, { recursive: true, force: true });
  }
});
