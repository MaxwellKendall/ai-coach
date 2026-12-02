import { createSign } from "node:crypto";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";

const TOKEN_LIFETIME_SECONDS = 15 * 60;
const TOKEN_REFRESH_BUFFER_SECONDS = 2 * 60;
const BASE = "https://api.appstoreconnect.apple.com";

export function loadAscEnv(env = process.env) {
  const keyId = env.ASC_KEY_ID;
  const issuerId = env.ASC_ISSUER_ID;
  // A leading ~ is the home directory, as ~/dev/.secrets.env writes it.
  const keyPath = env.ASC_KEY_PATH?.replace(/^~(?=\/)/, homedir());
  if (!keyId || !issuerId || !keyPath) {
    throw new Error("ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH must be set (the repo's .env or ~/dev/.secrets.env).");
  }
  return { keyId, issuerId, keyPath };
}

function b64url(input) {
  return Buffer.from(input).toString("base64url");
}

/** ES256 JWT for the App Store Connect API. The .p8 is read here and never returned. */
export function signJwt({ keyId, issuerId, keyPath, now = Math.floor(Date.now() / 1000) }) {
  const header = b64url(JSON.stringify({ alg: "ES256", kid: keyId, typ: "JWT" }));
  const payload = b64url(JSON.stringify({
    iss: issuerId,
    iat: now,
    exp: now + TOKEN_LIFETIME_SECONDS,
    aud: "appstoreconnect-v1",
  }));
  const data = `${header}.${payload}`;
  const key = readFileSync(keyPath);
  const sig = createSign("SHA256").update(data).sign({ key, dsaEncoding: "ieee-p1363" });
  return `${data}.${b64url(sig)}`;
}

export class Asc {
  constructor(auth, { dryRun = false } = {}) {
    this.auth = auth;
    this.dryRun = dryRun;
    this.refreshToken(Math.floor(Date.now() / 1000));
    this.planned = [];
  }

  refreshToken(now) {
    this.token = signJwt({ ...this.auth, now });
    this.tokenExpiresAt = now + TOKEN_LIFETIME_SECONDS;
  }

  async request(method, path, body, attempt = 0) {
    if (method !== "GET" && method !== "HEAD" && this.dryRun) {
      this.planned.push({ method, path });
      return { dryRun: true };
    }
    const now = Math.floor(Date.now() / 1000);
    if (now >= this.tokenExpiresAt - TOKEN_REFRESH_BUFFER_SECONDS) {
      this.refreshToken(now);
    }
    const res = await fetch(BASE + path, {
      method,
      headers: { Authorization: `Bearer ${this.token}`, "Content-Type": "application/json" },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await res.text();
    let json = {};
    if (text) {
      try { json = JSON.parse(text); } catch { json = { raw: text.slice(0, 200) }; }
    }
    if (!res.ok) {
      // Reads are safe to repeat, and App Store Connect returns intermittent 500s on them (TKL-431).
      // Writes repeat only on 429 (rate limited, so not applied); a 5xx write may have been applied.
      const transientRead = method === "GET" && res.status >= 500 && attempt < 4;
      if ((res.status === 429 && attempt < 5) || transientRead) {
        const wait = Number(res.headers.get("retry-after")) || 2 ** attempt;
        await new Promise((resolve) => setTimeout(resolve, wait * (this.retryUnitMs ?? 1000)));
        return this.request(method, path, body, attempt + 1);
      }
      const detail = json.errors?.map((e) => `${e.status} ${e.code || ""} ${e.title}: ${e.detail}`).join("; ")
        || text.slice(0, 400);
      const error = new Error(`${method} ${path} failed: ${detail}`);
      error.status = res.status;
      error.body = json;
      throw error;
    }
    return json;
  }

  get(path) { return this.request("GET", path); }
  post(path, body) { return this.request("POST", path, body); }
  patch(path, body) { return this.request("PATCH", path, body); }
}
