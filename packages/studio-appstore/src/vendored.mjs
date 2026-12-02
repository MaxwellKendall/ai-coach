/**
 * Apps use this package as a vendored copy (as with @studio/auth): studio-platform is private, and each app
 * builds standalone. `vendorPackage` writes the copy plus VENDORED.json (source commit, sha256 per file);
 * `checkVendored` fails when the copy was edited by hand, so every change starts upstream.
 */
import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { join, relative } from "node:path";

const SOURCE = "MaxwellKendall/studio-platform packages/appstore";
const SHIPPED = ["package.json", "README.md", "src"];
const MANIFEST = "VENDORED.json";

function walk(root, entry) {
  const path = join(root, entry);
  if (!existsSync(path)) return [];
  if (!statSync(path).isDirectory()) return [entry];
  return readdirSync(path).sort().flatMap((name) => walk(root, join(entry, name)));
}

function sha256(path) {
  return createHash("sha256").update(readFileSync(path)).digest("hex");
}

export function vendorPackage({ from, to, commit }) {
  if (!commit) throw new Error("vendorPackage needs the upstream commit");
  rmSync(to, { recursive: true, force: true });
  mkdirSync(to, { recursive: true });
  for (const entry of SHIPPED) cpSync(join(from, entry), join(to, entry), { recursive: true });
  const files = {};
  for (const file of SHIPPED.flatMap((entry) => walk(to, entry))) files[file] = sha256(join(to, file));
  const manifest = {
    note: "Vendored copy. Do not edit: change it in studio-platform and run its `npm run vendor -- <this dir>`.",
    source: SOURCE,
    commit,
    files,
  };
  writeFileSync(join(to, MANIFEST), `${JSON.stringify(manifest, null, 2)}\n`);
  return manifest;
}

export function checkVendored(dir) {
  const manifestPath = join(dir, MANIFEST);
  if (!existsSync(manifestPath)) throw new Error(`${relative(process.cwd(), manifestPath) || MANIFEST}: no VENDORED.json, so this is not a vendored copy`);
  const { files } = JSON.parse(readFileSync(manifestPath, "utf8"));
  const changed = [];
  const missing = [];
  for (const [file, hash] of Object.entries(files)) {
    if (!existsSync(join(dir, file))) missing.push(file);
    else if (sha256(join(dir, file)) !== hash) changed.push(file);
  }
  const extra = SHIPPED.flatMap((entry) => walk(dir, entry)).filter((file) => !(file in files));
  return { ok: !changed.length && !missing.length && !extra.length, changed, missing, extra };
}
