/**
 * `npm run subscriptions [--dry-run]` for any studio app: reads the app's subscriptions.json, compares it with
 * App Store Connect, and (outside a dry run, from a clean origin/main) creates or updates what differs.
 * Never deletes a product. Review screenshots are uploaded only with --screenshots.
 */
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { Asc, loadAscEnv } from "./asc.mjs";
import {
  applySubscriptionPlan,
  assertSubscriptions,
  commerceBlock,
  formatPlan,
  formatRemote,
  loadRemote,
  paidAgreementStatus,
  planSubscriptions,
  withTiers,
} from "./subscriptions.mjs";

export const USAGE = `npm run subscriptions [-- --dry-run] [-- --screenshots]

Compares appstore/subscriptions.json with App Store Connect and creates or updates what differs.
--dry-run      reads only and prints the plan; "No changes." when the store already matches.
--screenshots  also uploads each product's review screenshot where App Store Connect has none.
A real run needs a clean tree at origin/main. No product is ever deleted.`;

function defaultGit(args) {
  const run = spawnSync("git", args, { encoding: "utf8" });
  return { code: run.status ?? 1, stdout: (run.stdout || "").trim() };
}

/**
 * Returns `{ code, changes, plan }`. `client(dryRun)` builds the App Store Connect client (default: `Asc` from
 * ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_PATH in `env`); `git(args)` returns `{ code, stdout }`.
 */
export async function runSubscriptions({
  bundleId,
  file = "appstore/subscriptions.json",
  argv = process.argv.slice(2),
  env = process.env,
  client = (dryRun) => new Asc(loadAscEnv(env), { dryRun }),
  git = defaultGit,
  log = console.log,
  error = console.error,
} = {}) {
  if (argv.includes("--help") || argv.includes("-h")) {
    log(USAGE);
    return { code: 0, changes: 0, plan: null };
  }
  const unknown = argv.filter((arg) => !["--dry-run", "--screenshots"].includes(arg));
  if (unknown.length) {
    error(`Unknown argument ${unknown.join(" ")}.\n\n${USAGE}`);
    return { code: 1, changes: 0, plan: null };
  }
  const dryRun = argv.includes("--dry-run");
  const screenshots = argv.includes("--screenshots");
  log(dryRun ? "Subscriptions dry run. Nothing in App Store Connect changes." : "Writing subscriptions to App Store Connect.");

  if (!dryRun) {
    const refusal = preflight(git);
    if (refusal) {
      error(refusal);
      return { code: 1, changes: 0, plan: null };
    }
    log("Preflight: this commit is origin/main, and the tree is clean.");
  }

  try {
    const asc = client(dryRun);
    const apps = await asc.get(`/v1/apps?filter[bundleId]=${encodeURIComponent(bundleId)}&limit=1`);
    const app = apps.data?.[0];
    if (!app) throw new Error(`No App Store Connect app for ${bundleId}.`);
    log(`App: ${app.attributes?.name || "(no name)"} ${bundleId} (${app.id})`);

    const catalog = JSON.parse(readFileSync(file, "utf8"));
    assertSubscriptions(catalog);
    const remote = await loadRemote(asc, app.id);
    log("\nRead from App Store Connect:");
    log(formatRemote(remote).join("\n"));
    const priced = await withTiers(asc, catalog, remote);
    const plan = planSubscriptions(priced, remote, { screenshots, screenshotExists: (path) => existsSync(path) });
    if (plan.actions.some((action) => /delete/i.test(action.type))) throw new Error("The plan included a delete.");
    const changes = plan.actions.length;

    log(`\n${paidAgreementStatus({ readOk: true }).message}`);
    log(formatPlan(plan).join("\n"));
    for (const warning of plan.warnings) log(`Warning: ${warning}`);
    if (dryRun) {
      log(changes ? `${changes} change${changes === 1 ? "" : "s"} would be made.` : "No changes.");
      return { code: 0, changes, plan };
    }
    if (!changes) {
      log("No changes.");
      return { code: 0, changes, plan };
    }
    const groupIds = new Map(remote.groups.map((group) => [group.referenceName, group.id]));
    await applySubscriptionPlan(asc, plan, { appId: app.id, groupIds, screenshots });
    log("Subscriptions were created or updated. No product was deleted.");
    const after = await loadRemote(asc, app.id);
    log("\nRead back:");
    log(formatRemote(after).join("\n"));
    return { code: 0, changes, plan };
  } catch (caught) {
    const block = commerceBlock(caught);
    if (block.blocked) error("Stopped. App Store Connect returned an agreement, tax or banking error.");
    error(block.exact);
    return { code: 1, changes: 0, plan: null };
  }
}

function preflight(git) {
  if (git(["status", "--porcelain"]).stdout) return "The working tree is not clean. Commit first, or pass --dry-run.";
  if (git(["fetch", "origin", "main"]).code !== 0) return "Could not fetch origin/main.";
  const head = git(["rev-parse", "HEAD"]).stdout;
  const main = git(["rev-parse", "origin/main"]).stdout;
  if (!head || head !== main) return "HEAD is not origin/main. Land the change before writing subscriptions.";
  return null;
}

/** Fills keys missing from `env` from a dotenv file (KEY=value lines). Values are never printed. */
export function loadEnvFile(path, env = process.env) {
  if (!existsSync(path)) return env;
  for (const line of readFileSync(path, "utf8").split("\n")) {
    const match = line.match(/^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$/);
    if (!match || env[match[1]] !== undefined) continue;
    env[match[1]] = match[2].replace(/^(['"])(.*)\1$/, "$2");
  }
  return env;
}
