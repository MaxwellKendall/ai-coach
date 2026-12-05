# Releasing to the App Store

`npm run release` takes `main` to an App Store Connect version that is ready for review, then stops. `npm run release -- submit` creates the review submission. `npm run release -- --dry-run` runs the local steps and the read-only App Store Connect calls, and does not upload a build, change the listing, refresh the prod review account, deploy the video, or submit.

`npm run release -- products` writes only the subscriptions in `appstore/subscriptions.json`, then stops. It does not bump the build, upload, change the version or the listing, mint invites, refresh the review account, record the video, upload paywall screenshots, or submit. It runs when this commit is `origin/main` and the tree is clean. `npm run release -- --dry-run products` prints the plan and writes nothing.

Real releases, submissions, and subscription writes share a per-app lock across worktrees on the release Mac. A concurrent command exits before preflight and prints the holder's run ID (or `manual`) and PID. The kernel releases the lock when the holder exits, including after a crash. Python 3 is required for the `npm run release` and `npm run subscriptions` entry points. Lock files live in `~/dev/factory/state/locks/` and are reused on the next run.

The command is plain `xcodebuild` plus a small App Store Connect client (`scripts/asc.mjs`) that signs its own JWT. That client and the subscriptions code (`scripts/subscriptions.mjs`) re-export the shared `@studio/appstore` package, vendored at `packages/studio-appstore` from studio-platform (TKL-1180). Fastlane is not used.

## One-time steps

1. In App Store Connect, Users and Access › Integrations › App Store Connect API, make a key with the App Manager role. Save the `.p8` at `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8`.
2. Sign in to Xcode on the release Mac (Xcode › Settings › Accounts) with an Apple ID on team `7GZKY29XJH` that can make distribution certificates. Archiving and uploading use that account, not the API key (TKL-760).
3. In the gitignored `.env` at the repo root, set `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_PATH` (the path to that `.p8`), used for the App Store Connect API calls. The release command reads the key at runtime and does not print, copy, or commit it.
4. `DEMO_COACH_EMAIL`, `DEMO_CLIENT_EMAIL`, and `DEMO_PASSWORD` for the two FIT-328 demo accounts come from `~/dev/.secrets.env`, the studio's shared secrets, which every worktree reads (TKL-1003); the same variables in the gitignored `.env` still win. Review notes sent to Apple include this login. It is not written into the repo. Check it with `AWS_PROFILE=aicoach-dev npm --prefix infra run demo-check -- prod`.
5. Set `ASC_CONTACT_PHONE` in `.env` if the version's review contact has no phone yet. The command reuses a phone already on the version and never prints it.
6. Sign the Paid Apps agreement and enter tax and banking under Business in App Store Connect. Apple does not offer that signature through the API. The command stops if a read fails with the missing-agreement error. It cannot see the agreement row itself, so confirm Paid Apps is Active before the first real run.
7. The demo video is recorded to `build/review/demo.mp4`. The stack defines a `/review/*` CloudFront behavior pointing at the cards bucket (`infra/lib/stack.ts`); deploying that behavior is a later, separate step. Nothing in the repo uploads `/review/`, so the release command does not deploy the file. After the behavior is deployed, upload the file by hand, the same way the exercise photos are hosted. Resolve the cards bucket from the stack outputs:

```bash
BUCKET=$(aws cloudformation describe-stacks --profile aicoach-dev --stack-name AICoach-prod \
  --query "Stacks[0].Outputs[?OutputKey=='CardsBucket'].OutputValue" --output text)
aws s3 cp build/review/demo.mp4 "s3://$BUCKET/review/demo.mp4" --profile aicoach-dev \
  --content-type video/mp4 --cache-control "public, max-age=300"
curl -sI https://barbrabell.com/review/demo.mp4 | head -1
```

The upload's `--content-type video/mp4` sets the S3 object metadata used to serve the video. The behavior uses the default GET/HEAD methods and `CACHING_OPTIMIZED`, which support byte-range GETs from the cached S3 object. Before `submit`, deploy the behavior in a separate prod deployment, upload the video, and verify that `https://barbrabell.com/review/demo.mp4` is accessible to reviewers. The stack definition alone does not make the URL live in production.

## What the command does

From a clean `main` (or a worktree at `origin/main`), with the unit tests green (if `infra/node_modules/.bin/tsx` is missing, preflight runs `npm ci` in `infra/` and stops before building or uploading if that fails):

1. Bumps `CURRENT_PROJECT_VERSION` in `project.yml` and commits it.
2. Archives with `xcodebuild` and uploads with `-exportArchive` (`destination` `upload`), both with `-allowProvisioningUpdates` only: Xcode signs with the Apple ID signed in on this Mac (Xcode › Settings › Accounts, team `7GZKY29XJH`). The API key has no cloud-signing access, so it is used only for the App Store Connect API calls (processing poll, listing, subscriptions). As soon as the upload succeeds it lands the bump on `origin/main` (TKL-774), before polling, so a processing error or timeout cannot leave `main` behind the used build number: pushes `release/build-N`, opens a PR and squash-merges it, and moves a clean HEAD to the merged `main`. Then it polls until that build is processed. If landing fails the upload stands, the run keeps going, and it ends with exit 1 and the exact commands to land the bump by hand; land it before the next release, or that one fails at upload with "bundle version must be higher".
3. Refreshes the prod review account: `npm run review-account -- prod <coach uid> --coach --athlete` in `infra/`. The coach uid is `appstore/review.json`. Weeks are rewritten; a password is printed by that script only when the account is new, and this command keeps it out of its own log. It is included in the notes sent to Apple.
4. Ensures the review coach has invite codes with more than two days left (`npm run review-invites`), since a code lasts 14 days.
5. Records the review demo (`npm run demo-video`): an XCUITest signs in as the demo client, shows the coached week, logs today's session when it is still open, shows Delete Account without using it, then signs in as the demo coach and shows the roster. `simctl io recordVideo` records it and ffmpeg writes `build/review/demo.mp4`. Then it checks which screens of `appstore/review/screens.json` the video showed (FIT-458) and lists the ones it never did. The gaps are reported only; `npm run demo-video -- --require-coverage` fails on them.
6. Creates or updates the subscriptions in `appstore/subscriptions.json`: Lifter Pro reuses `com.maxwellkendall.aicoach.pro.monthly` and `pro.yearly` (the existing Pro Monthly and Pro Annual), and Coach Pro is two new products. Prices use the nearest USA tier and are equalized for other territories. Lifter Pro gets a 14-day free trial. Names, descriptions, subscription review notes, and the paywall screenshots are set when they differ. An en-US localization that already exists is updated. When App Store Connect refuses a name, description or review note as unmodifiable (409 `ENTITY_ERROR.ATTRIBUTE.INVALID.UNMODIFIABLE`), the copy stays as App Store Connect has it, the run names the product and the locked fields, and it goes on to the listing with the uploaded build: locked copy is not a failure (TKL-1129). Nothing is deleted. A product that already exists stays in its group.
7. Creates the version record if it is missing, attaches the build, and sets the description, What's New, promotional text, keywords, URLs, and review details from `appstore/metadata/` and `appstore/review.json`. Listing screenshots are left as they are. The description ends with the Terms of Use link. What's New is omitted if App Store Connect refuses it on the first version. The review notes explain how to reach the Lifter Pro and Coach Pro paywalls.
8. Prints what is ready, including any subscription that is not ready to submit. `npm run release -- submit` then puts the version and the subscription versions in one review submission, reusing an open submission and skipping an item that is already on it. The note to App Review says the Terms of Use link was added and the subscriptions are offered in the app. Submit waits until every subscription is ready and both paywall screenshots exist.

## Recovering the listing for a build already uploaded (TKL-1129)

When a run uploaded a build that reached VALID but stopped before the listing (the build-35 run on 2026-11-28 stopped on a locked subscription localization), do not run `npm run release` again: that bumps and uploads a new build. Reuse the processed one:

```bash
npm run release -- --dry-run --build 35   # read-only: checks build 35 is VALID and prints the plan
npm run release -- --build 35             # sets the listing and attaches build 35
```

`--build N` skips the bump, archive and upload, looks build N up on App Store Connect and stops with `Build: …` unless it is VALID and not expired, then runs the remaining steps with that build attached. Its subscription plan leaves out every price, introductory-offer and product-creation write (a product that doesn't exist yet is reported, and `npm run release -- products` creates it), so only names, descriptions, review notes and screenshots can be written. The version must be editable (`PREPARE_FOR_SUBMISSION`, `REJECTED`, `METADATA_REJECTED`, `DEVELOPER_REJECTED` or `INVALID_BINARY`). `npm run release -- --build 35 submit` sends it once it is ready. The run's closing hint keeps `--build N` (`When the listing looks right: npm run release -- --build 35 submit`), so following it never bumps or uploads again. The subscription and listing writes live in `scripts/store-writes.mjs` and take one `{ number, id }` build, so a refused subscription write can't drop the build the listing attaches. Verified read-only on 2026-11-29: build 35 is VALID (`5aa66366-5211-4466-afa0-49c27e9204e7`), version 1.0 is REJECTED and editable, and the `--build` plan holds no price or offer writes.

Paywall screenshots belong in `appstore/screenshots/lifter-pro.png` and `coach-pro.png`. `PaywallScreenshotUITests` captures them once FIT-437 shows the paywalls. Regenerate both with `npm run paywall-shots` (`PAYWALL_SIMULATOR=<name or UDID>` for a simulator of its own): it reinstalls the app, pins the status bar to 9:41 with full bars, runs the test and clears the override; the test fails if the status bar shows a "◀ App" back link (TKL-772). Until those files exist, the command warns and will not upload a screenshot.

`npm run screens` regenerates `appstore/review/screens.json`, every screen the app can show by role, from App/ and Features/. Commit it with any change that adds or removes a screen: `npm run test:release` fails while it is out of date. Screens the demo can't show go in `appstore/review/coverage-exclude.txt`, each with a reason.

`npm run demo-video` runs step 5 on its own. It resets the iPhone 17 Pro simulator's keychain and uninstalls the app, so the recording starts signed out at the first launch. Set `DEMO_SIMULATOR` (a simulator name or UDID) to record on a simulator no other run is using; `--disposable` creates a new iPhone 17 Pro simulator for the run and deletes it afterwards, which `npm run release -- --dry-run` always does unless `DEMO_SIMULATOR` is set (TKL-1246). The demo builds in the repo's shared DerivedData through the Xcode lock, not a per-checkout `build/dd`, and holds that one lock from the build through the recording, so another checkout's ReviewDemo build can't replace the products it is about to test. A signed-in session lives in the keychain and would skip Welcome.

Listing copy lives in `appstore/metadata/`. The App Store name in those files is `barbrabell`.

## Revenue pull (FIT-444)

`npm run revenue` is a read-only pull of App Store Connect catalog data and, when access allows, Sales and Trends plus Stripe. It never writes to Apple or Stripe, and it never prints, copies, or commits the `.p8` or API keys.

From a checkout of this repo (the agent worktree is fine; do not use Maxwell's `~/dev/ai-coach-app` tree):

```bash
npm run revenue
```

That is `node scripts/revenue.mjs`. Catalog calls use the release key (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH`) from the worktree `.env`. Sales and Trends reports use a separate Finance-role key.

Secrets are loaded in this order (already-set environment variables win; values are never printed):

1. `~/.config/agents/secrets.env` (preferred shared file)
2. `~/.config/secrets.env` (fallback shared file)
3. the gitignored `.env` at the repo root (same file the release command uses for `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_PATH`)

Optional variables:

* `ASC_FINANCE_KEY_ID` and `ASC_FINANCE_KEY_PATH` — a Finance-role key, used only for Sales and Trends (`salesReports`) and finance reports. The issuer is `ASC_ISSUER_ID` (same as the release key). The path may be an absolute path or a bare `AuthKey_….p8` filename under `~/.appstoreconnect/private_keys/`. The `.p8` is never printed or committed.
* `ASC_VENDOR_NUMBER` — the vendor number from App Store Connect → Payments and Financial Reports. Required to download Sales, Subscription, and Subscription Event reports. A 403 is reported exactly and is not treated as zero revenue. A 404 is treated as zero only when Apple's error says there were no sales (or subscriptions) for that date; any other 404 is UNKNOWN.
* `STRIPE_READONLY_KEY` — a restricted organization or live read-only key. Organization keys (`sk_org_…`) are sent with a `Stripe-Context` header per account (`Stripe-Account` is tried only if that fails). When this is unset, Stripe is skipped and the output records status `missing`. Do not put the full `aicoach/prod/stripe` secret here, and do not fetch it from AWS.
* `STRIPE_ACCOUNT_BARBRABELL` and `STRIPE_ACCOUNT_REMIX` — the Stripe account ids to query, one request set per app.

Output (gitignored):

* `revenue-out/YYYY-MM-DD.json`
* `revenue-out/YYYY-MM-DD.md`

Dates are America/New_York. The markdown is the body to post on [FIT-444](https://linear.app/custom-voice-app/issue/FIT-444/revenue-dashboard). Tests: `npm run test:release` (includes `scripts/revenue.test.mjs`).
