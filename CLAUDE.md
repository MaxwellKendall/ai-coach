# barbrabell (ai-coach-app): facts

## What it is
Strength coaching. Coaches are the customers: they program clients from the web dashboard (barbrabell.com/app) or from
Claude through the MCP connector (`https://barbrabell.com/mcp`); clients follow and log in a free iOS app.
Coaching is free with any number of clients; Pro is $19.99/mo, sold in the app (StoreKit/App Store) and on the web (Stripe), and adds planning from Claude (FIT-437 reversed the earlier web-only rule).
Linear project: **barbrabell** (team TKL): https://linear.app/software-studio/project/barbrabell-a83b6b0b9285

## Layout
- `App/`: `@main`, root views, `Theme.swift`, `Info.plist`. `Widgets/`: workout Live Activity.
- `Core/`: Model (SwiftData), Generators, Progress (pure Swift, no UI/persistence imports), AI (`AIModel.swift`: every LLM call), Import.
- `Features/`: SwiftUI screens. `Resources/`: assets, `Seed/` JSON (exercises, recipes, photos), `amplify_outputs.{dev,prod}.json`.
- `Tests/`: `CoreTests` (unit), `Evals` (real models, scored; results `*.md` are tracked), `UITests` (`ReviewDemoUITests.swift` + `DemoScreens.swift` for the review demo, `PaywallScreenshotUITests.swift`, `DemoModeUITests.swift`, `AIWeekScreenshotUITests.swift`, `DemoClipScreenshotUITests.swift` (scheme `ReviewDemo`; Back Squat's demo on the how-to sheet and set card → `build/screens/`), `WorkoutMotionUITests.swift` (TKL-933: Start → banked sets → win, interruptions, Reduce Motion; scheme `ReviewDemo`), `HowToDemoUITests.swift` (TKL-793: demo tile one tap from Today, paging, full screen, Program's cards, offline; `TEST_RUNNER_APPEARANCE=dark` names the screenshots after `xcrun simctl ui <device> appearance dark`)), `Fixtures`.
- `infra/`: AWS CDK (TypeScript). `lib/stack.ts` is the whole stack; `lambda/` (MCP, sync, coach, Stripe, AI proxy, share pages…), `resolvers/`, `graphql/`, `scripts/`, `test/` (vitest). Background: `infra/README.md`.
- `web/`: coach dashboard, Vite + React + TS, served at `/app`. `shared/`: TS shared by web and infra.
- `plugin/`: the Claude plugin (skills + connector). `directories/`: ChatGPT, Claude, MCP-registry listing builds.
- `packages/studio-appstore/`: `@studio/appstore` (TKL-1180), the App Store Connect client and subscriptions as code, vendored from `studio-platform/packages/appstore` with a `VENDORED.json` manifest. Don't edit it here (`scripts/studio-appstore.test.mjs` fails): change it upstream, then `npm run vendor -- <this repo>/packages/studio-appstore` there. `scripts/asc.mjs` and `scripts/subscriptions.mjs` re-export it.
- `appstore/`: listing screenshots and headers. `scripts/`: eval runners and the review demo video.
- `project.yml`: XcodeGen spec (the `.xcodeproj` is generated and gitignored). `AICoach.storekit`: local StoreKit config.

## Setup
- Xcode 27 (iOS 26.0 target, Swift 6 strict concurrency), XcodeGen at `/opt/homebrew/bin/xcodegen`, simulator "iPhone 17 Pro".
- One SwiftPM dependency: amplify-swift (Cognito + AppSync). Otherwise Apple frameworks only.
- Package versions are pinned (TKL-768): `project.yml` gives amplify-swift an `exactVersion`, and the tracked root `Package.resolved` pins every transitive package. `xcodegen generate` copies it into the gitignored `AICoach.xcodeproj` (`postGenCommand`), so every checkout and worktree builds the same graph. To bump: change `exactVersion`, resolve in Xcode, copy `AICoach.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` back to the root, commit both. `npm run test:release` checks they agree. amplify-swift 2.63.1 doesn't build here (SmithyCBOR "switch must be exhaustive").
- Node + npm; `npm install` in `infra/` and `web/` (both have lockfiles). ffmpeg for the review video.
- AWS profile `aicoach-dev` (account 397614038040, us-east-1) for deploys and the AWS scripts.
- Bundle id `com.maxwellkendall.aicoach`, team `7GZKY29XJH`, automatic signing.

## Test
Every `xcodebuild` on this machine goes through the machine-wide Xcode build lock (`xcode-run`, on `PATH` via `~/dev/factory/bin/xcode-lock.js`; repo alias `npm run xcode -- …`). Never invoke bare `xcodebuild` by hand: parallel builds starve all 4 performance cores. `xcode-run --status` shows who holds the lock and for how long; waiting runs report `"waiting for <holder>"` and pause the factory run timeout while waiting. UI-test suites (`RoleUITests`, `AIWeekScreenshotUITests`, `ReviewDemo`) are capped to `-parallel-testing-worker-count 1` automatically (measured on this Mac: 2 workers cloned simulators and spiked load to 66.3 on 10 cores). `-jobs <N>` is never applied blanket; pass `-jobs <N>` (with `--no-lock` if genuinely overlapping two builds) only as an explicit secondary lever.

| Suite | Command (from repo root) | Runtime |
|---|---|---|
| iOS unit | `xcodegen generate && xcode-run -scheme AICoach -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test` | 5–6 min warm (710 tests in 69 s, ~2 min to launch them); a new worktree's first build alone can take 9+ min, see below |
| infra + MCP + Lambdas | `cd infra && npx tsc --noEmit -p . && npx vitest run` | ~45 s |
| dashboard | `npm --prefix web test` (vitest); type check + build: `npm --prefix web run build` | ~1 s each |
| demo-clip scripts | `python3 -m unittest discover -s scripts/tests` | <1 s |
| Lifter Pro scenarios | `npm run scenarios [-- testName]` (TKL-751: `LifterScenarioTests` only, stub designer, no API spend) → `build/scenarios/*.txt`, what the week's designer was told in each | ~1 min warm |
| program eval | `scripts/program-eval.sh [model=on-device] [weeks=12] [filter]` → `Tests/Evals/program-results-<model>.md` | ~4.5 min with weeks=0; longer with probes |
| week eval | `scripts/week-eval.sh [designer=claude-haiku-5-5] [judge=gpt-6-astra]` → `Tests/Evals/week-results-<designer>.md` | ~3 min, ~$0.16 of API credit |

The iOS unit suite doesn't hang (TKL-1155). In a new worktree, or with other builds running, the first `test` spends 9+ min compiling, so a 10-minute command timeout kills it a minute into the tests, and the log ends on whichever test happened to be running. Inside a 600 s limit, split it: `xcode-run … build-for-testing`, then `xcode-run … test-without-building` (~4 min). There's no `timeout` on this Mac; wrap with `perl -e 'alarm 590; exec @ARGV' …` if you need one.

Evals run the `AICoachEvals` scheme (all eval scripts, `device-install`, `demo-video`, `paywall-shots`, and `release` take the machine-wide lock automatically). On-device runs need Apple Intelligence on the host Mac; cloud models read keys from `.env`.
`EVAL_RUN=<label>` keeps a repeat run beside the others; `EVAL_SIMULATOR=<name>` runs on another simulator. Only these two evals remain (TKL-1171): the spoken-edit, spoken-log and voice-onboarding prompts are guarded instead by `CoreTests` (`WorkoutAgentPromptTests`, `VoicePromptTests`), which check each fits the on-device 4,096-token context with the full catalog.

## Run
- App: `xcodegen generate && open AICoach.xcodeproj`, run `AICoach` on iPhone 17 Pro (Debug uses `amplify_outputs.dev.json` and `AICoach.storekit`).
  CLI: `xcode-run -scheme AICoach -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build` (or `npm run xcode -- …`), then `xcrun simctl install/launch`. Debug builds accept `-units PATH` (a sync-units JSON) to load data without sign-in, and `-haptics YES` opens a debug list that plays each Core Haptics pattern (`Resources/Haptics/*.ahap`, TKL-393).
- Maxwell's iPhone: **only when he asks** (never after every landing; routine builds reach him on TestFlight), and then only `npm run device-install` (`scripts/device-install.mjs`, TKL-796), only after the change is on `origin/main`. It builds Release (prod backend, what he runs) and installs on the paired iPhone (`--device UDID` if several). It refuses a commit not on `origin/main` or a dirty tree unless `--branch-ok`, records sha + configuration per device in `$(git rev-parse --git-common-dir)/device-install.json`, and warns when an install replaces unmerged work or switches Debug/Release. `--dry-run` shows the plan. Never `devicectl install` by hand.
- Dashboard: `cd infra && AWS_PROFILE=aicoach-dev npm run dashboard-config` (writes `web/public/config.json` from AICoach-dev), then from the repo root `npm --prefix web run dev` → http://localhost:5173 (unverified).
- Share pages from sample data: `npm --prefix infra run web` → http://localhost:8787 (unverified).
- The MCP server and backend run only as Lambdas, on `AICoach-dev` (`dev.barbrabell.com/mcp`) and `AICoach-prod`; there is no local server. Test sessions: `AWS_PROFILE=aicoach-dev npm --prefix infra run buddy -- coach`.
- Demo accounts (see Test credentials below): `npm --prefix infra run coach-demo -- STAGE` makes coach@ (Coach Pro, 10 clients) and client@ (Sam); `npm --prefix infra run lifter-demo -- STAGE` makes lifter@ (Jordan, solo, Lifter Pro, 3 weeks logged). Both reset the accounts' training to today. App Review's review@ is coached by coach@ (`appstore/review.json`).

## Hot reload (checking a UI change without rebuilding)
A UI edit is checked in about a second, on the screen the app is already on, instead of a 4-7 minute rebuild. Use it
for every UI iteration; rebuild only for the edits listed below and for the final check before landing.

```
cd <this worktree>
node ~/dev/factory/bin/hotreload.js start            # one full build, installs and launches on "HotReload iPhone 17 Pro"
# edit a view, then:
node ~/dev/factory/bin/hotreload.js wait App/RootView.swift   # exit 0 reloaded, 1 did not compile, 2 nothing happened
node ~/dev/factory/bin/hotreload.js shot build/screens/x.png  # screenshot the running app
node ~/dev/factory/bin/hotreload.js status           # what is running, and the last events
```
The first build is a full one and about 10% slower than usual (hot reload cannot use Xcode's compilation cache); it
pays for itself on the second edit. `wait` prints the reload time, or `file:line:column: message` for an edit that did
not compile — the app keeps running the previous code, so a failed save costs nothing. Only the worktree that launched
the app is watched, so parallel runs never reload into each other's simulators.

**A view redraws only if its body reads the reload count.** Swapping a function's implementation does not invalidate
anything in SwiftUI, so a screen ends its body with one line (`App/HotReload.swift`, nothing in release):
```swift
var body: some View {
    content
        .hotReload()
}
```
`RootView`, `WelcomeView`, `TodayScreen`, `ProgramScreen`, `CoachScreen`, `GroupsScreen` and `ClientsScreen` have it. Add it to a
screen you are iterating on if it is missing — a screen without it reloads the code but keeps drawing the old view.

**What reloads, and what does not.** The rule: if you changed what code *does* and it runs again, it reloads; if you
changed what something *is*, rebuild. Decide before you save — "reloaded" is not a promise that the edit was safe.
- *Instantly*: layout, spacing, colours, fonts, copy, show/hide logic, anything in a `body`.
- *Next time it runs*: method bodies, computed properties, formatting, sorting, tap handlers.
- *On revisit*: `init`, `onAppear` and setup code, closures stored during setup, `lazy` values. Leave the screen and come back.
- *Rebuild*: a stored property, an enum case, a function signature, generics (the compiler specializes them per call
  site, so there is no one function to swap), launch-time code, assets and string catalogs, `project.yml`, `Package.swift`,
  macros — and the verification that goes in the handoff. A size change is reported as a warning by `wait`; the reload
  landed but the app now holds stale state, so rebuild.

The engine (InjectionLite, pinned) is never linked into the app: `start` inserts it at launch with
`DYLD_INSERT_LIBRARIES`, simulator only, so no TestFlight or App Store build can carry it. Factory side: TKL-1249.

## Test credentials
Three disposable accounts are the studio's standing test logins, on prod and on dev. **Any ticket may use them, without asking anyone**: sign in on the simulator or a phone, program clients, edit or log sessions, send invites, reset them. None of them is an account Maxwell uses himself, and the app is not released, so none of this needs approval — never raise `agent:needs-human` for test-account access, and never park a ticket for want of a login (Maxwell, 2026-11-24, TKL-1003).

| Role | Account | What it is |
|---|---|---|
| coach | coach@barbrabell.com | Dana Reyes, active Coach Pro, ten clients, one of them the client below |
| client | client@barbrabell.com | Sam, coached by Dana, signs in on the phone |
| lifter | lifter@barbrabell.com | Jordan, solo, Lifter Pro, three weeks logged |

One password for all three, with the logins, in `~/dev/.secrets.env`: `DEMO_PASSWORD`, `DEMO_COACH_EMAIL`, `DEMO_CLIENT_EMAIL`, `DEMO_LIFTER_EMAIL`, `DEMO_STAGE` (`prod`). Every worktree and either agent account reads that one file, so there is nothing to copy into a worktree. Never print the password or put it in a ticket, a commit, a log or a screenshot.
- In a shell: `set -a; source ~/dev/.secrets.env; set +a`.
- Node scripts: `loadSecrets()` from `scripts/load-env.mjs` (the repo's own `.env` still wins, key by key).
- infra scripts: `loadDemoCredentials()` from `infra/scripts/demoCredentials.ts`, which reads the file itself.
- `AWS_PROFILE=aicoach-dev npm --prefix infra run demo-check -- STAGE [--fix]` says whether each account exists and signs in; `--fix` re-applies the shared password and touches no training data. Both stages were green on 2026-11-24.
- `coach-demo` and `lifter-demo` keep the shared password. `--new-password` replaces it and breaks every other ticket's sign-in: don't pass it.
- Not these: any account Maxwell signs in with himself, and review@barbrabell.com, which `npm run release` owns.

## Deploy (prod)
Stack `AICoach-prod` (CDK, profile `aicoach-dev`, us-east-1): Cognito, one DynamoDB table, AppSync, Lambdas (MCP, sync, push…), CloudFront serving barbrabell.com (+ share., join.) with the dashboard at `/app`. Dev is `AICoach-dev` on dev.barbrabell.com. From `infra/`, on a clean `main` (verified 2026-11-23 from a `git archive` export of `origin/main`, TKL-980). Set `AWS_PAGER=""` for the AWS CLI calls here; unattended runs otherwise hang in the pager:
```bash
npx tsc --noEmit -p . && npx vitest run
npm --prefix ../web run build                      # always: the stack uploads web/dist
npx cdk diff --profile aicoach-dev -c stage=prod    # see stop rules below; "no differences" = nothing to deploy
npx cdk deploy --profile aicoach-dev -c stage=prod --require-approval never   # 2–3 min, ends "✅  AICoach-prod"
AWS_PROFILE=aicoach-dev npm run outputs prod        # commit Resources/amplify_outputs.prod.json if it changed
```
Stop (don't deploy) if the diff replaces or removes the DynamoDB table or the Cognito user pool (any "requires replacement" on either), or removes a user pool client, an identity provider, the CloudFront distribution or the certificate. Deploy only a clean, green `main`.
Post-deploy: `/ /docs /claude /privacy /support /.well-known/oauth-authorization-server /app/` on https://barbrabell.com return 200, `POST /mcp` returns 401, and the stack's `LastUpdatedTime` is after the deploy started. Also hit whatever page or endpoint the deployed commits changed. Rollback: check out the last good commit and repeat build/diff/deploy. Never restore data over the live table (PITR 35 days; restore to a new table, see `infra/README.md`).

## Release (iOS)
Signing uses the Xcode account (the Apple ID signed in under Xcode › Settings › Accounts on this Mac); the API key in `.env` is only for App Store Connect API calls (TKL-760).
Version is `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` (now 1.0 / 24). Release builds use `amplify_outputs.prod.json`.
The release tooling is on `main`: `npm run release` (`scripts/release-lock.py` → `scripts/release.mjs`), documented step by step in `RELEASE.md`; `npm run test:release` tests it:
- `npm run release -- --dry-run`: local steps + read-only App Store Connect calls.
- `npm run release`: bumps `CURRENT_PROJECT_VERSION` and commits, archives and uploads with `xcodebuild -exportArchive` (signed by the Xcode account on this Mac via `-allowProvisioningUpdates`, not the API key; lands the bump through a `release/build-N` PR right after the upload, then polls processing), refreshes the prod review account, records the demo video, sets subscriptions and listing from `appstore/`, then stops.
- For Factory shipping, supply `RELEASE_UPLOAD_CHECKPOINT=/absolute/path/to/executable` when starting `npm run release`. Right after upload, it calls the executable with the uploaded build number and full archive commit SHA. It still attempts to land the bump if the hook fails, then stops the processing poll. Have the executable post the ship skill's Linear checkpoint on each covered issue. If it fails, recover the checkpoint and poll that build without rerunning release.
- Recover a confirmed TestFlight upload if its bump never landed: `node scripts/recover-uploaded-bump.mjs <build-number> <archive-sha>` from a checkout that can resolve that commit. It reuses or creates the build-number PR, verifies `origin/main`, and leaves the current checkout alone. Then poll only the recorded build.
- `npm run release -- --build N`: reuses processed TestFlight build N (no bump, archive or upload; no price or offer writes) to set the listing after a run that uploaded but stopped before it (TKL-1129, `RELEASE.md`). Subscription copy App Store Connect refuses as unmodifiable (409) is kept and reported, not a failure.
- `npm run release -- submit`: creates the review submission. Submission is Maxwell's.
- `npm run release -- products`: products-only write (subscriptions), only when Maxwell has said to apply the subscription plan.
- `npm run subscriptions -- --dry-run`: the shared `@studio/appstore` command; reads only and prints the subscriptions plan ("No changes." when App Store Connect matches `appstore/subscriptions.json`). Without `--dry-run` it writes through the same `scripts/release-lock.py` bundle lock as `npm run release`, under the same rule as `products`.
- Stop if release reports the Paid Apps agreement inactive (the Account Holder signs it under Business; no API). Before submit: every subscription ready, paywall screenshots present, and the review video URL below returns 200.
Paywall screenshots: `npm run paywall-shots` regenerates `appstore/screenshots/{lifter,coach}-pro.png` with a clean status bar (`PAYWALL_SIMULATOR=<name or UDID>` to use another simulator).
Review demo video: `npm run demo-video` (`scripts/demo-video.mjs`): an XCUITest (`ReviewDemoUITests`) signs in as the demo client and then the demo coach; `simctl io recordVideo` + ffmpeg write `build/review/demo.mp4`, then it reports which screens of `appstore/review/screens.json` the video never showed (`-- --require-coverage` fails on gaps). `npm run screens` regenerates that inventory.
`https://barbrabell.com/review/demo.mp4` serves only after the `/review/*` behavior is deployed and the file is uploaded to the cards bucket by hand.

## Land
Through a pull request to `origin/main`, squash-merged (the history is `TKL-N: … (#PR)`; older commits use `FIT-N`). Branch from `origin/main` in a worktree, never the main checkout; push the branch, `gh pr create`, merge with `gh pr merge --squash`. Keep local `main` equal to `origin/main` (`git pull --ff-only`); never commit on local `main` directly.

## Verify checks
A change lands only with all of these green: the iOS unit tests (`AICoach` scheme), `infra` tsc + vitest, `web` vitest + `npm --prefix web run build`, and `npm run test:release` (~8 s, from the repo root).
`npm run test:release` includes `screens.test.mjs`, which fails when a UI change renamed or added a screen: run `node scripts/screen-inventory.mjs` (`npm run screens`) and commit the regenerated `appstore/review/screens.json` with the change (TKL-1002; stale inventories otherwise block `npm run release`).
A UI change also gets a simulator screenshot. A change to the program designer (`ProgramDesigner` or its prompts) gets a program eval run, and a change to the week design prompts a week eval run, each with its results file; the voice prompts (spoken edit, spoken log, voice onboarding) have no eval, only the `CoreTests` context checks.

## Secrets used (names only)
- Repo `.env` (gitignored): `ANTHROPIC_API_KEY`, `OPEN_AI_API_KEY` (or `OPENAI_API_KEY`), `GEMINI_API_KEY` for evals; `STRIPE_SECRET_KEY`, `STRIPE_WH_SEC`, `STRIPE_GIFTS_SECRET_KEY`, `STRIPE_WH_SEC_GIFTS`.
  Release branch adds `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH`, `DEMO_COACH_EMAIL`, `DEMO_CLIENT_EMAIL`, `DEMO_PASSWORD`, `ASC_CONTACT_PHONE`.
- AWS Secrets Manager, per stage: `aicoach/{stage}/apple-signin`, `/google-oauth`, `/apns`, `/stripe`, `/anthropic` (read by the stack and Lambdas).
- App Store Connect `.p8` keys: `~/.appstoreconnect/private_keys/`; an `AuthKey_*.p8` also sits in the repo root (gitignored by `*.p8`).
- Shared keys: `~/dev/.secrets.env`. Demo account passwords: `.demo-accounts.*` (gitignored).

## Gotchas
- Never hand-edit `AICoach.xcodeproj`; change `project.yml` and run `xcodegen generate`.
- Evals are not in the `AICoach` scheme and overwrite tracked `Tests/Evals/*.md`; cloud-model evals spend API credit.
- Foundation Models in the simulator works only if the host Mac has Apple Intelligence; otherwise the app hides voice entry and on-device program evals fail.
- Use the AWS CLI with `--profile aicoach-dev` (or `AWS_PROFILE=aicoach-dev`) for all AWS work here, not the aws-mcp server: aws-mcp is signed in to a different account (304945936761) and reports `AICoach-prod` as missing.
- Dev and prod share one AWS account; prod's table and user pool are `RETAIN` with deletion protection. Budget alerts cover the whole account.
- `cdk deploy` without a fresh `web` build ships a stale dashboard.
- `npm run demo-video` resets the iPhone 17 Pro simulator's keychain and uninstalls the app so it records from a signed-out first launch; don't run it while using that simulator. `DEMO_SIMULATOR=<name or UDID>` records on another one (the shared iPhone 17 Pro is often busy with other runs' tests, which steals the demo's taps); `-- --disposable` records on a simulator it creates and deletes, and `release --dry-run` does that unless `DEMO_SIMULATOR` is set (TKL-1246).
- Importer data quirks (from `~/dev/fitness-planner`, read-only): `load` may be a string (`"BW"`, `"95 lb"`, `"24 kg/hand"`), `reps` a duration (`"50s"`), some logs `"reconstructed": true`.
- Exercises with a demo clip ship their start/end photos in `Resources/DemoPhotos` (the how-to's offline fallback, TKL-793). After changing `Resources/Seed/exercise-demos.json`, run `scripts/demo-photos.sh`; `ExercisePhotosTests.demoExercisesShipTheirPhotos` fails until you do.
- Units follow the user's setting; the author uses lb.
