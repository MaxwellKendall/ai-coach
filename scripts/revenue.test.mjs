import assert from "node:assert/strict";
import test from "node:test";
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  BARBRABELL,
  REMIX_BUNDLE,
  applyDiscounts,
  classifyReportError,
  combinedMrr,
  dateDaysAgo,
  daysBetween,
  durationMonths,
  financeAuthStatus,
  formatDashboardComment,
  loadRevenueEnv,
  matchesApp,
  monthlyCents,
  mrrPace,
  num,
  parseTsv,
  reportWindow,
  resolveAscKeyPath,
  sanitizePublicError,
  secretEnvPaths,
  stripeErrorSummary,
  stripeHeaders,
  stripeKeyMode,
  stripeMissingStatus,
  stripeMrr,
  summarizeUnknownDays,
  subscriptionSnapshotFromReport,
  summarizeSalesProceeds,
  summarizeStripeSubscriptions,
  summarizeSubscriptionEvents,
  summarizeSubscriptionSnapshot,
  usd,
} from "./revenue.mjs";

const barbrabell = { ...BARBRABELL };
const remix = { product: "Remix", bundleId: REMIX_BUNDLE, appleId: "6802880519" };
const targets = [barbrabell, remix];

test("reportWindow is the 30 days ending yesterday", () => {
  const window = reportWindow(new Date("2026-11-12T16:00:00Z"));
  assert.equal(dateDaysAgo("2026-11-11", 29), "2026-10-13");
  assert.equal(window.endDate, "2026-11-11");
  assert.equal(window.startDate, "2026-10-13");
});

test("parseTsv reads a Sales and Trends header row", () => {
  const { headers, rows } = parseTsv("App Apple ID\tApp Name\tUnits\n6821439066\tbarbrabell\t2\n");
  assert.deepEqual(headers, ["App Apple ID", "App Name", "Units"]);
  assert.equal(rows[0]["App Apple ID"], "6821439066");
  assert.equal(num(rows[0].Units), 2);
});

test("matchesApp uses Apple ID first and does not mix the two apps", () => {
  assert.equal(matchesApp({ "App Apple ID": "6821439066", "App Name": "barbrabell" }, barbrabell), true);
  assert.equal(matchesApp({ "App Apple ID": "6821439066" }, remix), false);
  assert.equal(matchesApp({ "App Apple ID": "6802880519", "App Name": "Remix Fit" }, remix), true);
});

test("durationMonths understands Apple period labels", () => {
  assert.equal(durationMonths("1 Month"), 1);
  assert.equal(durationMonths("1 Year"), 12);
  assert.equal(durationMonths(""), null);
});

test("subscription snapshot counts paid, trials, and USD MRR by plan", () => {
  const rows = [
    {
      "App Apple ID": "6821439066",
      "Subscription Name": "Lifter Pro Annual",
      "Standard Subscription Duration": "1 Year",
      "Customer Price": "39.99",
      "Customer Currency": "USD",
      "Active Standard Price Subscriptions": "2",
      "Active Free Trial Introductory Offers": "1",
    },
    {
      "App Apple ID": "6802880519",
      "Subscription Name": "Yearly",
      "Standard Subscription Duration": "1 Year",
      "Customer Price": "59.99",
      "Customer Currency": "USD",
      "Active Standard Price Subscriptions": "1",
      "Active Free Trial Introductory Offers": "0",
    },
  ];
  const byProduct = summarizeSubscriptionSnapshot(rows, targets);
  assert.equal(byProduct.Barbrabell.activeStandard, 2);
  assert.equal(byProduct.Barbrabell.activeFreeTrial, 1);
  assert.equal(byProduct.Barbrabell.byPlan["Lifter Pro Annual"].standard, 2);
  assert.equal(byProduct.Barbrabell.mrrCustomerUSD, (39.99 / 12) * 2);
  assert.equal(byProduct.Remix.activeStandard, 1);
  assert.equal(byProduct.Remix.mrrCustomerUSD, 59.99 / 12);
});

test("subscription events count trial starts and conversions in the window", () => {
  const rows = [
    { "App Apple ID": "6802880519", "Event Date": "2026-11-01", "Event Type": "Start Introductory Price", Quantity: "3" },
    { "App Apple ID": "6802880519", "Event Date": "2026-11-10", "Event Type": "Paid Subscription from Introductory Price", Quantity: "1" },
    { "App Apple ID": "6802880519", "Event Date": "2026-09-01", "Event Type": "Start Introductory Price", Quantity: "9" },
  ];
  const byProduct = summarizeSubscriptionEvents(rows, targets, "2026-10-13", "2026-11-11");
  assert.equal(byProduct.Remix.trialsStarted, 3);
  assert.equal(byProduct.Remix.trialConverted, 1);
  assert.equal(byProduct.Barbrabell.trialsStarted, 0);
});

test("sales proceeds multiply units by developer proceeds in USD", () => {
  const rows = [
    { "App Apple ID": "6821439066", Units: "2", "Developer Proceeds": "5.09", "Currency of Proceeds": "USD" },
  ];
  const byProduct = summarizeSalesProceeds(rows, targets);
  assert.equal(byProduct.Barbrabell.proceedsUSD, 10.18);
  assert.equal(byProduct.Barbrabell.units, 2);
  assert.equal(byProduct.Remix.proceedsUSD, 0);
});

test("classifyReportError treats a 404 as zero only when Apple says no sales for that date", () => {
  const forbidden = classifyReportError(403, "403 FORBIDDEN_ERROR This request is forbidden for security reasons: The API key in use does not allow this request");
  assert.equal(forbidden.kind, "forbidden");
  assert.match(forbidden.message, /403/);
  assert.match(forbidden.message, /does not allow this request/);
  const noSales = classifyReportError(404, "404 NOT_FOUND The request expected results but none were found: There were no sales for the date specified.");
  assert.equal(noSales.kind, "empty");
  assert.match(noSales.message, /no sales for the date specified/);
  const noSubs = classifyReportError(404, "There were no subscriptions for the date specified.");
  assert.equal(noSubs.kind, "empty");
  const other = classifyReportError(404, "404 NOT_FOUND The request expected results but none were found: Resource not found");
  assert.equal(other.kind, "error");
  assert.match(other.message, /404/);
  assert.equal(classifyReportError(404, "").kind, "error");
  assert.equal(classifyReportError(400, "The parameter 'filter[vendorNumber]' is required but was not provided").kind, "missing_vendor_number");
  const invalid = classifyReportError(400, "400 PARAMETER_ERROR.INVALID A parameter has an invalid value: Invalid vendor number specified. Try again.");
  assert.equal(invalid.kind, "invalid_vendor_number");
  assert.match(invalid.message, /Invalid vendor number/);
});

test("summarizeUnknownDays collapses a repeated Apple error into one line", () => {
  const text = summarizeUnknownDays([
    { date: "2026-10-13", status: 400, error: "400 PARAMETER_ERROR.INVALID: Invalid vendor number specified. Try again." },
    { date: "2026-10-14", status: 400, error: "400 PARAMETER_ERROR.INVALID: Invalid vendor number specified. Try again." },
    { date: "2026-11-11", status: 400, error: "400 PARAMETER_ERROR.INVALID: Invalid vendor number specified. Try again." },
  ]);
  assert.match(text, /3 date\(s\)/);
  assert.match(text, /2026-10-13 through 2026-11-11/);
  assert.match(text, /Invalid vendor number/);
  assert.equal(text.includes("2026-10-14"), false);
});

test("Stripe is skipped cleanly when STRIPE_READONLY_KEY is unset", () => {
  const missing = stripeMissingStatus({});
  assert.equal(missing.available, false);
  assert.equal(missing.status, "missing");
  assert.match(missing.reason, /STRIPE_READONLY_KEY is unset/);
  assert.equal(stripeMissingStatus({ STRIPE_READONLY_KEY: "sk_org_example" }), null);
  assert.equal(stripeKeyMode("sk_org_example"), "live");
  assert.equal(stripeKeyMode("rk_live_example"), "live");
  assert.equal(stripeKeyMode("sk_test_example"), "test");
});

test("stripe error summaries use status and type, not a key", () => {
  const text = stripeErrorSummary({ error: { type: "invalid_request_error", code: "account_invalid", message: "nope" } }, 403);
  assert.equal(text, "HTTP 403 (Stripe error type: invalid_request_error, code: account_invalid)");
  assert.equal(text.includes("sk_"), false);
});

test("organization requests send Stripe-Context and a Stripe-Version", () => {
  const headers = stripeHeaders("acct_barbrabell");
  assert.equal(headers["Stripe-Context"], "acct_barbrabell");
  assert.equal(headers["Stripe-Version"], "2025-08-27.basil");
  assert.equal(headers["Stripe-Account"], undefined);
});

test("discounts apply percent-off and amount-off, and yearly is divided by 12", () => {
  assert.equal(applyDiscounts(2000, [{ coupon: { percent_off: 50 } }]).amountCents, 1000);
  assert.equal(applyDiscounts(2000, [{ coupon: { amount_off: 250 } }]).amountCents, 1750);
  const yearly = monthlyCents({ unitAmount: 5999, interval: "year", intervalCount: 1, quantity: 2, discounts: [{ coupon: { percent_off: 50 } }] });
  assert.equal(yearly.unexpanded, false);
  assert.equal(yearly.monthlyCents, (5999 * 2 * 0.5) / 12);
});

test("summarizeStripeSubscriptions counts plans, trials, cancellations, and USD MRR", () => {
  const nowSec = 1_800_000_000;
  const summary = summarizeStripeSubscriptions([
    { status: "active", items: { data: [{ quantity: 1, price: { unit_amount: 1999, currency: "usd", product: { name: "Coach Pro Monthly" }, recurring: { interval: "month", interval_count: 1 } } }] } },
    { status: "active", items: { data: [{ quantity: 1, price: { unit_amount: 3999, currency: "usd", product: { name: "Lifter Pro Annual" }, recurring: { interval: "year", interval_count: 1 } } }] } },
    { status: "trialing", items: { data: [{ quantity: 1, price: { unit_amount: 1999, currency: "usd", product: { name: "Coach Pro Monthly" }, recurring: { interval: "month", interval_count: 1 } } }] } },
    { status: "canceled", canceled_at: nowSec - 2 * 24 * 3600, items: { data: [{ quantity: 1, price: { unit_amount: 1999, currency: "usd", recurring: { interval: "month", interval_count: 1 } } }] } },
  ], { nowSec, windowStart: nowSec - 30 * 24 * 3600 });
  assert.equal(summary.active, 2);
  assert.equal(summary.trialing, 1);
  assert.equal(summary.last30Days.canceled, 1);
  assert.equal(summary.currency, "usd");
  assert.equal(summary.mrr, 19.99 + 39.99 / 12);
  assert.equal(summary.byPlan["Coach Pro Monthly"].active, 1);
  assert.equal(summary.byPlan["Coach Pro Monthly"].trialing, 1);
  assert.equal(summary.byPlan["Lifter Pro Annual"].active, 1);
});

test("an empty Stripe account is $0 MRR, not unknown", () => {
  const summary = summarizeStripeSubscriptions([]);
  assert.equal(summary.active, 0);
  assert.equal(summary.trialing, 0);
  assert.equal(summary.subscriptionCount, 0);
  assert.equal(summary.mrr, 0);
  assert.equal(summary.currency, "usd");
  assert.equal(summary.mrrUnknownReason, null);
  assert.equal(summary.last30Days.canceled, 0);
});

test("stripeMrr converts monthly and yearly items and ignores other statuses", () => {
  const summary = stripeMrr([
    { status: "active", items: { data: [{ quantity: 1, price: { unit_amount: 1999, currency: "usd", nickname: "coach_monthly", recurring: { interval: "month", interval_count: 1 } } }] } },
    { status: "active", items: { data: [{ quantity: 1, price: { unit_amount: 3999, currency: "usd", nickname: "lifter_yearly", recurring: { interval: "year", interval_count: 1 } } }] } },
    { status: "canceled", items: { data: [{ quantity: 1, price: { unit_amount: 1999, currency: "usd", recurring: { interval: "month", interval_count: 1 } } }] } },
  ]);
  assert.equal(summary.active, 2);
  assert.equal(summary.mrrUsd, 19.99 + 3999 / 100 / 12);
  assert.equal(summary.byPlan.coach_monthly, 1);
});

test("combinedMrr stays unknown when a source is missing and never invents a total", () => {
  const unknown = combinedMrr({
    appStore: { available: false, reason: "HTTP 403: The API key in use does not allow this request" },
    stripe: { available: false, status: "missing", reason: "STRIPE_READONLY_KEY is unset", accounts: {} },
  });
  assert.equal(unknown.total, null);
  assert.match(unknown.reason, /403/);
  assert.match(unknown.reason, /STRIPE_READONLY_KEY/);
  const ok = combinedMrr({
    appStore: { available: true, snapshotDate: "2026-11-11", byProduct: { Barbrabell: { mrrCustomerUSD: 10, mrrUnknownDurationRows: 0 }, Remix: { mrrCustomerUSD: 5, mrrUnknownDurationRows: 0 } } },
    stripe: {
      available: true,
      mode: "live",
      accounts: {
        Barbrabell: { available: true, mrr: 4, currency: "usd" },
        Remix: { available: true, mrr: 3, currency: "usd" },
      },
    },
  });
  assert.equal(ok.total, 22);
});

test("loadRevenueEnv reads the agents file first and does not override existing env", () => {
  const root = mkdtempSync(join(tmpdir(), "revenue-env-"));
  const agentsDir = join(root, ".config/agents");
  const configDir = join(root, ".config");
  const cwd = join(root, "repo");
  mkdirSync(agentsDir, { recursive: true });
  mkdirSync(cwd, { recursive: true });
  writeFileSync(join(agentsDir, "secrets.env"), "STRIPE_READONLY_KEY=from-agents\nSTRIPE_ACCOUNT_BARBRABELL=acct_agents\n");
  writeFileSync(join(configDir, "secrets.env"), "STRIPE_READONLY_KEY=from-config\nSTRIPE_ACCOUNT_REMIX=acct_config\n");
  writeFileSync(join(cwd, ".env"), "STRIPE_READONLY_KEY=from-worktree\nASC_VENDOR_NUMBER=from-worktree\n");
  const env = { ALREADY_SET: "keep-me", STRIPE_READONLY_KEY: "from-process" };
  const found = loadRevenueEnv({ home: root, cwd, env });
  assert.equal(env.STRIPE_READONLY_KEY, "from-process");
  assert.equal(env.STRIPE_ACCOUNT_BARBRABELL, "acct_agents");
  assert.equal(env.STRIPE_ACCOUNT_REMIX, "acct_config");
  assert.equal(env.ASC_VENDOR_NUMBER, "from-worktree");
  assert.equal(env.ALREADY_SET, "keep-me");
  assert.equal(found.length, 3);
});

test("resolveAscKeyPath looks up a bare .p8 under ~/.appstoreconnect/private_keys", () => {
  const home = mkdtempSync(join(tmpdir(), "asc-home-"));
  const dir = join(home, ".appstoreconnect", "private_keys");
  mkdirSync(dir, { recursive: true });
  const file = join(dir, "AuthKey_TESTKEYID.p8");
  writeFileSync(file, "not-a-real-key\n");
  assert.equal(resolveAscKeyPath("AuthKey_TESTKEYID.p8", home), file);
  assert.equal(resolveAscKeyPath(file, home), file);
  assert.equal(resolveAscKeyPath("~/.appstoreconnect/private_keys/AuthKey_TESTKEYID.p8", home), file);
});

test("financeAuthStatus fails closed when finance key vars are unset", () => {
  const status = financeAuthStatus({}, { home: tmpdir() });
  assert.equal(status.available, false);
  assert.match(status.reason, /ASC_FINANCE_KEY_ID/);
});

test("financeAuthStatus is available when a bare .p8 exists in the standard directory", () => {
  const home = mkdtempSync(join(tmpdir(), "asc-fin-"));
  const dir = join(home, ".appstoreconnect", "private_keys");
  mkdirSync(dir, { recursive: true });
  const file = join(dir, "AuthKey_TESTKEYID.p8");
  writeFileSync(file, "not-a-real-key\n");
  const status = financeAuthStatus({
    ASC_FINANCE_KEY_ID: "TESTKEYID",
    ASC_FINANCE_KEY_PATH: "AuthKey_TESTKEYID.p8",
    ASC_ISSUER_ID: "issuer",
    ASC_VENDOR_NUMBER: "12345678",
  }, { home });
  assert.equal(status.available, true);
  assert.equal(status.auth.keyPath, file);
  assert.equal(status.vendorNumber, "12345678");
});

test("sanitizePublicError redacts .p8 paths", () => {
  const text = sanitizePublicError("ENOENT: no such file or directory, open '/Users/example/.appstoreconnect/private_keys/AuthKey_TESTKEYID.p8'");
  assert.equal(text.includes("AuthKey_TESTKEYID"), false);
  assert.equal(text.includes("/Users/example/.appstoreconnect"), false);
  assert.match(text, /redacted/);
});

test("subscription snapshot prefers developer proceeds for MRR and divides yearly by 12", () => {
  const rows = [
    {
      "App Apple ID": "6821439066",
      "Subscription Name": "Lifter Pro Annual",
      "Standard Subscription Duration": "1 Year",
      "Customer Price": "39.99",
      "Customer Currency": "USD",
      "Developer Proceeds": "27.99",
      "Proceeds Currency": "USD",
      "Active Standard Price Subscriptions": "2",
      "Active Free Trial Introductory Offers": "1",
    },
  ];
  const byProduct = summarizeSubscriptionSnapshot(rows, targets);
  assert.equal(byProduct.Barbrabell.activeStandard, 2);
  assert.equal(byProduct.Barbrabell.activeFreeTrial, 1);
  assert.equal(byProduct.Barbrabell.mrrCustomerUSD, (39.99 / 12) * 2);
  assert.equal(byProduct.Barbrabell.mrrProceedsUSD, (27.99 / 12) * 2);
  assert.equal(byProduct.Barbrabell.mrrUSD, (27.99 / 12) * 2);
  assert.equal(byProduct.Barbrabell.mrrBasis, "developer_proceeds");
});

test("subscriptionSnapshotFromReport treats a full window of Apple no-data 404s as zero, not unknown", () => {
  const sub = {
    dayStatus: {
      "2026-11-10": { status: 404, kind: "empty", empty: true },
      "2026-11-11": { status: 404, kind: "empty", empty: true },
    },
    rows: [],
  };
  const snap = subscriptionSnapshotFromReport(sub, targets, "2026-11-11");
  assert.equal(snap.available, true);
  assert.equal(snap.assumedZero, true);
  assert.equal(snap.byProduct.Barbrabell.activeStandard, 0);
  assert.equal(snap.byProduct.Barbrabell.mrrUSD, 0);
});

test("subscriptionSnapshotFromReport stays unknown when a 404 lacks Apple's no-data message", () => {
  const sub = {
    dayStatus: {
      "2026-11-11": { status: 404, kind: "error", error: "HTTP 404: Resource not found" },
    },
    rows: [],
  };
  const snap = subscriptionSnapshotFromReport(sub, targets, "2026-11-11");
  assert.equal(snap.available, false);
  assert.match(snap.reason, /404/);
});

test("mrrPace is on the line on the first measurement and off pace if later MRR misses the straight line", () => {
  const first = mrrPace({ current: 0, today: "2026-11-12" });
  assert.equal(first.available, true);
  assert.equal(first.isFirstMeasurement, true);
  assert.equal(first.requiredToday, 0);
  assert.equal(first.onPace, true);
  const later = mrrPace({ current: 0, today: "2026-12-12", firstMeasured: 0, firstDate: "2026-11-12" });
  const span = daysBetween("2026-11-12", "2027-03-01");
  assert.equal(later.requiredToday, 1000 * (30 / span));
  assert.equal(later.onPace, false);
  const unknown = mrrPace({ current: null, today: "2026-11-12" });
  assert.equal(unknown.available, false);
});

test("combinedMrr uses proceeds-based App Store MRR and reports each app", () => {
  const ok = combinedMrr({
    appStore: {
      available: true,
      snapshotDate: "2026-11-11",
      byProduct: {
        Barbrabell: { mrrUSD: 10, mrrProceedsUSD: 10, mrrCustomerUSD: 14, mrrBasis: "developer_proceeds", mrrUnknownDurationRows: 0 },
        Remix: { mrrUSD: 5, mrrProceedsUSD: 5, mrrCustomerUSD: 7, mrrBasis: "developer_proceeds", mrrUnknownDurationRows: 0 },
      },
    },
    stripe: {
      available: true,
      mode: "live",
      accounts: {
        Barbrabell: { available: true, mrr: 4, currency: "usd" },
        Remix: { available: true, mrr: 3, currency: "usd" },
      },
    },
  });
  assert.equal(ok.total, 22);
  assert.equal(ok.byApp.Barbrabell.total, 14);
  assert.equal(ok.byApp.Remix.total, 8);
});

test("the dashboard comment lists pace when combined MRR is known", () => {
  const comment = formatDashboardComment({
    generatedAt: "Nov 12, 2026, 12:30 PM America/New_York",
    window: { startDate: "2026-10-13", endDate: "2026-11-11" },
    metrics: {
      combinedMrr: combinedMrr({
        appStore: {
          available: true,
          snapshotDate: "2026-11-11",
          byProduct: {
            Barbrabell: { mrrUSD: 0, mrrBasis: "no_paid_subscriptions", mrrUnknownDurationRows: 0, activeStandard: 0, activeFreeTrial: 0, byPlan: {} },
            Remix: { mrrUSD: 0, mrrBasis: "no_paid_subscriptions", mrrUnknownDurationRows: 0, activeStandard: 0, activeFreeTrial: 0, byPlan: {} },
          },
        },
        stripe: {
          available: true,
          mode: "live",
          accounts: {
            Barbrabell: { available: true, mrr: 0, currency: "usd" },
            Remix: { available: true, mrr: 0, currency: "usd" },
          },
        },
      }),
      pace: mrrPace({ current: 0, today: "2026-11-12" }),
      ascSubscriptionSnapshot: {
        available: true,
        date: "2026-11-11",
        assumedZero: true,
        reason: "All daily SUBSCRIPTION reports in the window returned HTTP 404 with Apple's no-data message (no sales/subscriptions for that date); treated as zero active subscribers as of 2026-11-11.",
        byProduct: {
          Barbrabell: { activeStandard: 0, activeFreeTrial: 0, activePayUpFrontIntro: 0, activePayAsYouGoIntro: 0, mrrUSD: 0, mrrBasis: "no_paid_subscriptions", byPlan: {} },
          Remix: { activeStandard: 0, activeFreeTrial: 0, activePayUpFrontIntro: 0, activePayAsYouGoIntro: 0, mrrUSD: 0, mrrBasis: "no_paid_subscriptions", byPlan: {} },
        },
      },
    },
    asc: { sales: { status: "ok", reports: { SUBSCRIPTION: { okDays: 0, emptyDays: 30, versionUsed: null, rowCount: 0 } } }, catalogs: [], finance: { available: true, usedFor: "salesReports" } },
    stripe: { available: true, mode: "live", headerUsed: "Stripe-Context", accounts: { Barbrabell: { available: true, mrr: 0, currency: "usd", active: 0, trialing: 0, byPlan: {} }, Remix: { available: true, mrr: 0, currency: "usd", active: 0, trialing: 0, byPlan: {} } } },
  });
  assert.match(comment, /Combined current MRR: \*\*\$0\.00\*\*/);
  assert.match(comment, /on pace/);
  assert.match(comment, /first measured combined MRR/i);
  assert.match(comment, /Finance-role key/);
});

test("the dashboard comment lists unknown MRR and the exact missing sources", () => {
  const comment = formatDashboardComment({
    generatedAt: "Nov 12, 2026, 11:31 AM America/New_York",
    window: { startDate: "2026-10-13", endDate: "2026-11-11" },
    metrics: {
      combinedMrr: combinedMrr({
        appStore: { available: false, reason: "HTTP 403: The API key in use does not allow this request" },
        stripe: { available: false, status: "missing", reason: "STRIPE_READONLY_KEY is unset. Skipping Stripe." },
      }),
    },
    asc: {
      sales: {
        status: "forbidden",
        message: "HTTP 403: 403 FORBIDDEN_ERROR This request is forbidden for security reasons: The API key in use does not allow this request",
      },
      catalogs: [],
    },
    stripe: { available: false, status: "missing", reason: "STRIPE_READONLY_KEY is unset. Skipping Stripe." },
  });
  assert.match(comment, /Combined current MRR: \*\*unknown\*\*/);
  assert.match(comment, /\$1,000 cannot be computed/);
  assert.match(comment, /does not allow this request/);
  assert.match(comment, /STRIPE_READONLY_KEY is unset/);
  assert.equal(comment.includes("$0.00"), false);
});

const vendorRejected = (dates) => ({
  dayStatus: Object.fromEntries(dates.map((d) => [d, {
    status: 400,
    kind: "invalid_vendor_number",
    error: "400 PARAMETER_ERROR.INVALID A parameter has an invalid value: Invalid vendor number specified. Try again.",
  }])),
  rows: [],
});
const salesBlock = (rows, dates = ["2026-11-10", "2026-11-11"]) => ({
  dayStatus: Object.fromEntries(dates.map((d, i) => [d, i ? { status: 404, kind: "empty", empty: true } : { status: 200, kind: "ok", rows: rows.length }])),
  rows,
});

test("TKL-1112: subscription reports rejected while SALES works and shows no in-app sales → $0 from SALES, said in plain words", () => {
  const otherApp = { "Apple Identifier": "6797692942", Title: "Confessional Christianity", "Product Type Identifier": "1F", Units: "3" };
  const snap = subscriptionSnapshotFromReport(vendorRejected(["2026-11-10"]), targets, "2026-11-11", { sales: salesBlock([otherApp]) });
  assert.equal(snap.available, true);
  assert.equal(snap.assumedZero, true);
  assert.equal(snap.source, "SALES");
  assert.equal(snap.byProduct.Barbrabell.mrrUSD, 0);
  assert.equal(snap.byProduct.Remix.mrrUSD, 0);
  assert.match(snap.reason, /only once .*subscription/i);
  assert.match(snap.reason, /SALES/);
  assert.match(snap.reason, /App Store Server API|RevenueCat/);
  assert.doesNotMatch(snap.reason, /PARAMETER_ERROR/);
});

test("TKL-1112: SALES shows a Remix subscription but subscription reports are rejected → unknown, with the reason and the alternative source", () => {
  const remixSub = { "Apple Identifier": "6802880519", Title: "Remix Plus Monthly", "Product Type Identifier": "IAY", Units: "1", "Parent Identifier": "remix" };
  const snap = subscriptionSnapshotFromReport(vendorRejected(["2026-11-10"]), targets, "2026-11-11", { sales: salesBlock([remixSub]) });
  assert.equal(snap.available, false);
  assert.match(snap.reason, /1 in-app purchase unit/);
  assert.match(snap.reason, /Remix/);
  assert.match(snap.reason, /App Store Server API|RevenueCat/);
});

test("TKL-1112: subscription reports rejected and SALES incomplete → stays unknown", () => {
  const sales = { dayStatus: { "2026-11-10": { status: 500, kind: "error", error: "HTTP 500" } }, rows: [] };
  const snap = subscriptionSnapshotFromReport(vendorRejected(["2026-11-10"]), targets, "2026-11-11", { sales });
  assert.equal(snap.available, false);
  assert.match(snap.reason, /vendor/i);
});

test("TKL-1112: the SALES fallback does not apply to other subscription errors", () => {
  const sub = { dayStatus: { "2026-11-10": { status: 404, kind: "error", error: "HTTP 404: Resource not found" } }, rows: [] };
  const snap = subscriptionSnapshotFromReport(sub, targets, "2026-11-11", { sales: salesBlock([]) });
  assert.equal(snap.available, false);
});

test("TKL-1112: secretEnvPaths includes the studio's shared ~/dev/.secrets.env before the worktree .env", () => {
  const paths = secretEnvPaths("/h", "/repo");
  assert.ok(paths.includes("/h/dev/.secrets.env"));
  assert.equal(paths.at(-1), "/repo/.env");
});

test("TKL-1112: SALES whose latest day is 'not available yet' still backs the $0, dated to the last covered day", () => {
  const sales = salesBlock([], ["2026-11-09", "2026-11-10"]);
  sales.dayStatus["2026-11-11"] = { status: 404, kind: "error", error: "404 NOT_FOUND The request expected results but none were found: Report is not available yet. Daily reports for the Americas are available by 5 am Pacific Time" };
  const snap = subscriptionSnapshotFromReport(vendorRejected(["2026-11-09"]), targets, "2026-11-11", { sales });
  assert.equal(snap.available, true);
  assert.equal(snap.date, "2026-11-10");
  assert.match(snap.reason, /as of 2026-11-10/);
});

test("TKL-1112: the dashboard comment gives the plain-words App Store reason, not the raw sales error", () => {
  const reason = "Apple rejects this vendor number for SUBSCRIPTION reports. Alternative source: App Store Server API (per-transaction status) or RevenueCat.";
  const comment = formatDashboardComment({
    generatedAt: "Nov 29, 2026",
    window: { startDate: "2026-10-30", endDate: "2026-11-28" },
    metrics: {
      appStore: { available: false, reason },
      ascEvents: { available: false, reason: "SUBSCRIPTION_EVENT 2026-10-30 HTTP 400 Invalid vendor number" },
      combinedMrr: combinedMrr({ appStore: { available: false, reason }, stripe: { available: false, status: "missing", reason: "unset" } }),
    },
    asc: { finance: { available: true }, sales: { status: "partial", message: "HTTP 400: Invalid vendor number specified.", reports: {} }, catalogs: [] },
    stripe: { available: false, status: "missing", reason: "unset" },
  });
  assert.match(comment, /MRR are UNKNOWN \(Apple rejects this vendor number for SUBSCRIPTION reports/);
  assert.match(comment, /Subscription events in the window: UNKNOWN \(Apple serves no SUBSCRIPTION_EVENT report/);
});
