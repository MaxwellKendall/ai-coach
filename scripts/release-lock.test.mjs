import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout } from "node:timers/promises";
import test from "node:test";

test("npm release excludes a second worktree before upload and recovers after the holder dies", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "release-lock-test-"));
  const uploads = join(dir, "uploads");
  const ready = join(dir, "ready");
  const env = { ...process.env, HOME: dir, TEST_UPLOADS: uploads, TEST_READY: ready };
  const mock = `
    import { appendFileSync, writeFileSync } from "node:fs";
    if (process.argv.includes("--dry-run") || process.argv.includes("--help")) process.exit(0);
    appendFileSync(process.env.TEST_UPLOADS, process.env.FACTORY_RUN_ID + "\\n");
    if (process.env.FACTORY_RUN_ID === "holder") {
      writeFileSync(process.env.TEST_READY, String(process.pid));
      setInterval(() => {}, 1000);
    }
  `;
  const roots = ["first", "second"].map((name) => {
    const root = join(dir, name);
    mkdirSync(join(root, "scripts"), { recursive: true });
    mkdirSync(join(root, "appstore"));
    for (const file of ["package.json", "appstore/review.json", "scripts/release-lock.py"]) {
      const source = new URL(`../${file}`, import.meta.url);
      if (existsSync(source)) cpSync(source, join(root, file));
    }
    writeFileSync(join(root, "scripts", "release.mjs"), mock);
    return root;
  });

  const holder = spawn("npm", ["run", "release"], {
    cwd: roots[0], env: { ...env, FACTORY_RUN_ID: "holder" }, detached: true, stdio: ["ignore", "ignore", "pipe"],
  });
  let holderError = "";
  holder.stderr.setEncoding("utf8").on("data", (chunk) => { holderError += chunk; });
  const holderClosed = once(holder, "close");
  t.after(async () => {
    if (holder.exitCode === null && holder.signalCode === null) process.kill(-holder.pid, "SIGKILL");
    await holderClosed;
    rmSync(dir, { recursive: true, force: true });
  });

  for (let tries = 0; !existsSync(ready) && tries < 1200; tries++) await setTimeout(25);
  assert.ok(existsSync(ready), `first release reached the upload stub: ${holderError}`);
  const run = (id, ...args) => spawnSync("npm", ["run", "release", "--", ...args], {
    cwd: roots[1], env: { ...env, FACTORY_RUN_ID: id }, encoding: "utf8", timeout: 30000,
  });

  const lockFile = join(dir, "dev/factory/state/locks/com.maxwellkendall.aicoach.release.lock");
  const holderPid = Number(readFileSync(ready, "utf8"));
  assert.equal(readFileSync(lockFile, "utf8"), `holder (PID ${holderPid})\n`);

  for (const mode of [[], ["submit"], ["products"]]) {
    const contending = run("contender", ...mode);
    assert.equal(contending.status, 1, contending.stderr);
    assert.match(contending.stderr, /holder.*PID/i);
    assert.match(contending.stderr, new RegExp(`Processes holding the lock:[\\s\\S]*\\b${holderPid}\\b`));
  }
  assert.equal(run("preview", "--dry-run").status, 0);
  assert.equal(run("help", "--help").status, 0);
  assert.equal(readFileSync(uploads, "utf8"), "holder\n");

  process.kill(holderPid, "SIGKILL");
  await holderClosed;
  assert.equal(run("takeover").status, 0);
  assert.equal(run("next").status, 0);
  assert.equal(readFileSync(uploads, "utf8"), "holder\ntakeover\nnext\n");
});

test("a held lock names the processes that hold it, even when the recorded PID is gone", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "release-lock-orphan-"));
  const ready = join(dir, "ready");
  const env = { ...process.env, HOME: dir, TEST_READY: ready };
  // The release exits at once but leaves a detached child behind that still holds the lock descriptor.
  const mock = `
    import { spawn } from "node:child_process";
    import { fstatSync, statSync, writeFileSync } from "node:fs";
    import { homedir } from "node:os";
    if (process.argv.includes("--dry-run") || process.argv.includes("--help")) process.exit(0);
    if (process.env.FACTORY_RUN_ID === "crashed") {
      // libuv closes extra descriptors on spawn, so hand the lock to the child on purpose
      // to stand in for any tool that leaks or daemonizes with it.
      const { ino } = statSync(homedir() + "/dev/factory/state/locks/com.maxwellkendall.aicoach.release.lock");
      const fd = [...Array(64).keys()].slice(3).find((n) => { try { return fstatSync(n).ino === ino; } catch { return false; } });
      const child = spawn("sleep", ["300"], { detached: true, stdio: ["ignore", "ignore", "ignore", fd] });
      child.unref();
      writeFileSync(process.env.TEST_READY, JSON.stringify({ parent: process.pid, child: child.pid }));
    }
  `;
  const root = join(dir, "repo");
  mkdirSync(join(root, "scripts"), { recursive: true });
  mkdirSync(join(root, "appstore"));
  for (const file of ["package.json", "appstore/review.json", "scripts/release-lock.py"]) {
    cpSync(new URL(`../${file}`, import.meta.url), join(root, file));
  }
  writeFileSync(join(root, "scripts", "release.mjs"), mock);
  const run = (id) => spawnSync("npm", ["run", "release"], {
    cwd: root, env: { ...env, FACTORY_RUN_ID: id }, encoding: "utf8", timeout: 30000,
  });

  assert.equal(run("crashed").status, 0);
  const { parent, child } = JSON.parse(readFileSync(ready, "utf8"));
  t.after(() => {
    try { process.kill(child, "SIGKILL"); } catch {}
    rmSync(dir, { recursive: true, force: true });
  });
  assert.throws(() => process.kill(parent, 0), /ESRCH/, "recorded PID has exited");

  const blocked = run("contender");
  assert.equal(blocked.status, 1, blocked.stderr);
  assert.match(blocked.stderr, new RegExp(`crashed \\(PID ${parent}\\)`));
  assert.match(blocked.stderr, new RegExp(`PID ${parent} is no longer running`));
  assert.match(blocked.stderr, new RegExp(`\\b${child}\\b.*sleep`));
  assert.match(blocked.stderr, /Stop the processes above/);

  // If lsof fails (non-zero exit), report the fallback instead of pointing at an empty list.
  const fakeBin = join(dir, "fake-bin");
  mkdirSync(fakeBin);
  writeFileSync(join(fakeBin, "lsof"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
  const lsofFailed = spawnSync("npm", ["run", "release"], {
    cwd: root,
    env: { ...env, PATH: `${fakeBin}:${process.env.PATH}`, FACTORY_RUN_ID: "contender-no-lsof" },
    encoding: "utf8",
    timeout: 30000,
  });
  assert.equal(lsofFailed.status, 1, lsofFailed.stderr);
  assert.match(lsofFailed.stderr, /Could not list the lock's holders \(lsof failed\)/);
  assert.match(lsofFailed.stderr, new RegExp(`PID ${parent} is no longer running`));
  assert.doesNotMatch(lsofFailed.stderr, /Stop the processes above/);

  process.kill(child, "SIGKILL");
  for (let tries = 0; tries < 200; tries++) {
    try { process.kill(child, 0); await setTimeout(25); } catch { break; }
  }
  assert.equal(run("takeover").status, 0);
});

test("npm subscriptions shares the bundle lock with npm release across worktrees", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "subscriptions-lock-test-"));
  const writes = join(dir, "writes");
  const ready = join(dir, "ready");
  const env = { ...process.env, HOME: dir, TEST_WRITES: writes, TEST_READY: ready };
  const mockFor = (kind) => `
    import { appendFileSync, writeFileSync } from "node:fs";
    if (process.argv.includes("--dry-run") || process.argv.includes("--help") || process.argv.includes("-h")) process.exit(0);
    appendFileSync(process.env.TEST_WRITES, process.env.FACTORY_RUN_ID + ":${kind}\\n");
    if (process.env.FACTORY_RUN_ID === "release-holder" || process.env.FACTORY_RUN_ID === "sub-holder") {
      writeFileSync(process.env.TEST_READY, String(process.pid));
      setInterval(() => {}, 1000);
    }
  `;
  const roots = ["first", "second"].map((name) => {
    const root = join(dir, name);
    mkdirSync(join(root, "scripts"), { recursive: true });
    mkdirSync(join(root, "appstore"));
    for (const file of ["package.json", "appstore/review.json", "scripts/release-lock.py"]) {
      cpSync(new URL(`../${file}`, import.meta.url), join(root, file));
    }
    writeFileSync(join(root, "scripts", "release.mjs"), mockFor("release"));
    writeFileSync(join(root, "scripts", "subscriptions-cli.mjs"), mockFor("subscriptions"));
    return root;
  });

  const liveHolders = [];
  t.after(async () => {
    for (const { child, closed } of liveHolders) {
      if (child.exitCode === null && child.signalCode === null) process.kill(-child.pid, "SIGKILL");
      await closed;
    }
    rmSync(dir, { recursive: true, force: true });
  });

  const startHolder = async (script, id) => {
    rmSync(ready, { force: true });
    const child = spawn("npm", ["run", script], {
      cwd: roots[0], env: { ...env, FACTORY_RUN_ID: id }, detached: true, stdio: ["ignore", "ignore", "pipe"],
    });
    let stderr = "";
    child.stderr.setEncoding("utf8").on("data", (chunk) => { stderr += chunk; });
    const closed = once(child, "close");
    liveHolders.push({ child, closed });
    for (let tries = 0; !existsSync(ready) && tries < 1200; tries++) await setTimeout(25);
    assert.ok(existsSync(ready), `${script} holder reached stub: ${stderr}`);
    return { child, closed, pid: Number(readFileSync(ready, "utf8")) };
  };
  const run = (script, id, ...args) => spawnSync("npm", ["run", script, "--", ...args], {
    cwd: roots[1], env: { ...env, FACTORY_RUN_ID: id }, encoding: "utf8", timeout: 30000,
  });

  const lockFile = join(dir, "dev/factory/state/locks/com.maxwellkendall.aicoach.release.lock");

  // 1. npm run release holds the lock; npm run subscriptions writes are blocked, dry-run/help pass.
  const rel = await startHolder("release", "release-holder");
  for (const args of [[], ["--screenshots"]]) {
    const blocked = run("subscriptions", "sub-contender", ...args);
    assert.equal(blocked.status, 1, blocked.stderr);
    assert.match(blocked.stderr, /release-holder.*PID/i);
    assert.match(blocked.stderr, new RegExp(`Processes holding the lock:[\\s\\S]*\\b${rel.pid}\\b`));
  }
  assert.equal(run("subscriptions", "sub-dry", "--dry-run").status, 0);
  assert.equal(run("subscriptions", "sub-help", "--help").status, 0);

  // Direct node scripts/subscriptions-cli.mjs is also serialized on the same bundle lock.
  const repoRoot = new URL("..", import.meta.url);
  const directBlocked = spawnSync("node", ["scripts/subscriptions-cli.mjs"], {
    cwd: repoRoot, env: { ...env, FACTORY_RUN_ID: "direct-contender" }, encoding: "utf8", timeout: 30000,
  });
  assert.equal(directBlocked.status, 1, directBlocked.stderr);
  assert.match(directBlocked.stderr, /release-holder.*PID/i);
  assert.match(directBlocked.stderr, new RegExp(`Processes holding the lock:[\\s\\S]*\\b${rel.pid}\\b`));
  const directHelp = spawnSync("node", ["scripts/subscriptions-cli.mjs", "--help"], {
    cwd: repoRoot, env: { ...env, FACTORY_RUN_ID: "direct-help" }, encoding: "utf8", timeout: 30000,
  });
  assert.equal(directHelp.status, 0, directHelp.stderr);

  process.kill(rel.pid, "SIGKILL");
  await rel.closed;

  // 2. npm run subscriptions holds the lock; npm run release and another subscriptions write are blocked.
  const sub = await startHolder("subscriptions", "sub-holder");
  assert.equal(readFileSync(lockFile, "utf8"), `sub-holder (PID ${sub.pid})\n`);
  for (const [script, args] of [
    ["release", []],
    ["release", ["products"]],
    ["subscriptions", []],
  ]) {
    const blocked = run(script, "contender", ...args);
    assert.equal(blocked.status, 1, blocked.stderr);
    assert.match(blocked.stderr, /sub-holder.*PID/i);
    assert.match(blocked.stderr, new RegExp(`Processes holding the lock:[\\s\\S]*\\b${sub.pid}\\b`));
  }
  assert.equal(run("release", "rel-dry", "--dry-run").status, 0);
  assert.equal(run("release", "rel-dry-products", "--dry-run", "products").status, 0);
  assert.equal(run("subscriptions", "sub-dry", "--dry-run").status, 0);
  assert.equal(run("subscriptions", "sub-help", "--help").status, 0);

  process.kill(sub.pid, "SIGKILL");
  await sub.closed;

  // 3. After the subscriptions holder dies, both release and subscriptions recover cleanly.
  assert.equal(run("release", "after-release", "products").status, 0);
  assert.equal(run("subscriptions", "after-sub").status, 0);
  assert.equal(
    readFileSync(writes, "utf8"),
    "release-holder:release\nsub-holder:subscriptions\nafter-release:release\nafter-sub:subscriptions\n",
  );
});
