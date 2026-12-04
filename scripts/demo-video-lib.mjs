import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { xcodeCommand } from "./xcode-run.mjs";

// TKL-908: run `restore` however the process ends. "exit" alone misses a signal: the factory stops a run at its
// timeout with SIGTERM, and before this the demo logins stayed compiled into Tests/UITests/Secrets.swift.
const exitCodes = { SIGINT: 130, SIGTERM: 143, SIGHUP: 129 };

export function restoreOnStop(restore) {
  let done = false;
  const once = () => {
    if (done) return;
    done = true;
    restore();
  };
  process.on("exit", once);
  for (const [signal, code] of Object.entries(exitCodes)) {
    process.on(signal, () => {
      once();
      process.exit(code);
    });
  }
  return once;
}

export function startRecorder(command, args) {
  const child = spawn(command, args, { stdio: ["ignore", "ignore", "pipe"] });
  let stderr = "";
  let started;
  const ready = new Promise((resolve) => { started = resolve; });
  child.stderr.setEncoding("utf8");
  child.stderr.on("data", (chunk) => {
    stderr += chunk;
    if (stderr.includes("Recording started")) started();
  });
  const closed = new Promise((resolve) => {
    child.once("error", (error) => resolve({ error }));
    child.once("close", (code, signal) => resolve({ code, signal }));
  });
  const failure = ({ error, code, signal }) =>
    new Error(`Simulator recorder exited (${error?.message ?? signal ?? code}). ${stderr.trim()}`);

  return {
    async waitForStart() {
      let timeout;
      try {
        await Promise.race([
          ready,
          closed.then((result) => { throw failure(result); }),
          new Promise((_, reject) => {
            timeout = setTimeout(() => reject(new Error("Simulator recorder did not start within 15 seconds.")), 15_000);
          }),
        ]);
      } finally {
        clearTimeout(timeout);
      }
    },
    interrupt() {
      child.kill("SIGINT");
    },
    async stop() {
      const interrupted = child.kill("SIGINT");
      const result = await closed;
      if (!interrupted || result.code !== 0) throw failure(result);
    },
  };
}

// TKL-1246: no -derivedDataPath, so xcode-lock.js builds in the repo's shared DerivedData (TKL-1140) and a fresh
// checkout's demo build is incremental instead of a cold Release compile in build/dd.
export function reviewDemoXcodeArgs(action, destination) {
  const args = [action, "-scheme", "ReviewDemo", "-configuration", "Release", "-destination", destination];
  if (action === "build-for-testing") return [...args, "-quiet"];
  return [...args, "-parallel-testing-worker-count", "1", "-only-testing:AICoachUITests/ReviewDemoUITests/testReviewPath"];
}

const preferredModels = ["iPhone 17 Pro", "iPhone 17 Pro Max"];

// Which simulator records the demo: DEMO_SIMULATOR (name or UDID) if set; else, with `disposable`, a new simulator
// of the iPhone 17 Pro's type and runtime that the run creates and deletes; else the shared iPhone 17 Pro.
export function demoSimulatorPlan(deviceList, { wanted, disposable = false, label = String(process.pid) } = {}) {
  const all = Object.entries(deviceList.devices ?? {}).flatMap(([runtime, items]) =>
    items.filter((item) => item.isAvailable).map((item) => ({ ...item, runtime })));
  if (wanted) {
    const found = all.find((item) => item.udid === wanted || item.name === wanted);
    if (!found) throw new Error(`DEMO_SIMULATOR ${wanted} is not an available simulator.`);
    return { kind: "wanted", udid: found.udid, name: found.name };
  }
  const model = preferredModels.map((name) => all.find((item) => item.name === name)).find(Boolean);
  if (!model) throw new Error("No iPhone 17 Pro simulator is available.");
  if (!disposable) return { kind: "shared", udid: model.udid, name: model.name };
  return { kind: "disposable", name: `ReviewDemo ${label}`, deviceType: model.deviceTypeIdentifier, runtime: model.runtime };
}

// The demo-video command release.mjs runs: a dry run records on a disposable simulator unless DEMO_SIMULATOR is set.
export function demoVideoArgs({ dryRun, env = process.env }) {
  return ["scripts/demo-video.mjs", ...(dryRun && !env.DEMO_SIMULATOR ? ["--disposable"] : [])];
}

// TKL-1246: xcode-lock.js locks each xcodebuild on its own, and every checkout's ReviewDemo build writes the same
// products in the shared DerivedData. Between our build-for-testing and test-without-building, another checkout's
// build could replace the app and test runner we are about to record. So demo-video.mjs re-runs itself under one
// lock (`xcode-lock.js --exec`); its xcodebuilds inherit the lock token and re-enter it. Null when it already holds
// the lock, the lock is bypassed, or the helper isn't installed.
export function demoVideoLockCommand({ script, argv = [], env = process.env, exists = existsSync }) {
  if (env.FACTORY_XCODE_LOCK_TOKEN) return null;
  const { command, args, locked } = xcodeCommand([], { env, exists });
  if (!locked) return null;
  return { command, args: [...args, "--holder", "demo-video", "--exec", process.execPath, script, ...argv] };
}
