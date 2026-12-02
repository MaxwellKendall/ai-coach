# @studio/appstore

App Store Connect client and subscriptions as code, shared by the studio's iOS apps (TKL-1180).
Extracted from barbrabell (`ai-coach-app/scripts/asc.mjs`, `subscriptions.mjs`) on its second use,
Confessional Christianity Plus.

- `src/asc.mjs`: `Asc` (ES256 JWT, token refresh, retries on 429 and on 5xx reads; a dry-run client records
  writes instead of sending them), `loadAscEnv` (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH`), `signJwt`.
- `src/subscriptions.mjs`: `assertSubscriptions`, `loadRemote`, `withTiers` (nearest USA price tier),
  `planSubscriptions` (pure diff, never deletes), `formatPlan`, `applySubscriptionPlan` (groups, products,
  prices equalised across territories, free-trial intro offers, en-US localization, review note,
  review screenshot), `commerceBlock`, `paidAgreementStatus`, `reviewSubmissionPlan`, `withoutPriceChanges`.
- `src/run.mjs`: `runSubscriptions({ bundleId, file })`, the whole `npm run subscriptions [-- --dry-run]`
  command; a real run needs a clean tree at `origin/main`. `loadEnvFile(path)` fills missing env keys.
- `src/vendored.mjs`: `checkVendored(dir)` for the apps' copies.

## The catalog

Each app keeps `appstore/subscriptions.json`:

```json
{ "groups": [{ "referenceName": "Plus", "displayName": "App Plus", "products": [{
  "productId": "com.example.plus.yearly", "name": "Plus Annual", "period": "ONE_YEAR", "priceUSD": "29.99",
  "introductoryOffer": { "mode": "FREE_TRIAL", "duration": "ONE_WEEK", "periods": 1 },
  "localization": { "locale": "en-US", "name": "Plus", "description": "Up to 45 characters" },
  "reviewNote": "Where the reviewer finds the offer.", "screenshot": "appstore/screenshots/plus.png" }] }] }
```

## How apps use it

studio-platform is private and each app builds standalone, so apps carry a vendored copy at
`packages/studio-appstore` with a `VENDORED.json` manifest (source commit and sha256 per file). Each app has a
test that runs `checkVendored` on its copy, so a hand edit fails that app's checks. Change the code here, then:

```sh
cd packages/appstore && npm test
npm run vendor -- ~/dev/<app>/packages/studio-appstore   # after committing here
```

Then commit the refreshed copy in the app. Apps import it by relative path
(`../packages/studio-appstore/src/index.mjs`); no install step. Their wrapper is a few lines:

```js
import { loadEnvFile, runSubscriptions } from "../packages/studio-appstore/src/index.mjs";
loadEnvFile(`${process.env.HOME}/dev/.secrets.env`);
process.exitCode = (await runSubscriptions({ bundleId: "com.example.app" })).code;
```

Consumers: barbrabell (`ai-coach-app`), Confessional Christianity (`confessional-christianity-v2`).
