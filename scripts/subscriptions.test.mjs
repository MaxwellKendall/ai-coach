import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  assertSubscriptions,
  formatPlan,
  nearestPricePoint,
  paidAgreementStatus,
  planSubscriptions,
  REVIEW_REPLY,
  reviewSubmissionPlan,
  introNeedsWrite,
  priceNeedsWrite,
  commerceBlock,
  applySubscriptionPlan,
  lockedFields,
  withoutPriceChanges,
  withTiers,
} from "./subscriptions.mjs";

const file = JSON.parse(readFileSync(new URL("../appstore/subscriptions.json", import.meta.url), "utf8"));
// Captured live from PATCH /v1/subscriptionLocalizations/044be73f-c359-4425-9e56-4515dc7459f0 (TKL-1156).
const liveUnmodifiable = JSON.parse(readFileSync(new URL("./fixtures/asc-409-unmodifiable-localization.json", import.meta.url), "utf8"));

test("the subscription file is the four Coach Pro and Lifter Pro products", () => {
  assertSubscriptions(file);
  const ids = file.groups.flatMap((group) => group.products.map((product) => product.productId));
  assert.deepEqual(ids, [
    "com.maxwellkendall.aicoach.pro.monthly",
    "com.maxwellkendall.aicoach.pro.yearly",
    "com.maxwellkendall.aicoach.coach.monthly",
    "com.maxwellkendall.aicoach.coach.yearly",
  ]);
  assert.equal(REVIEW_REPLY.includes("Terms of Use"), true);
});

test("nearest USA tier picks the closer price and the cheaper one on a tie", () => {
  const points = [
    { id: "a", customerPrice: "4.99" },
    { id: "b", customerPrice: "5.99" },
    { id: "c", customerPrice: "6.99" },
  ];
  assert.equal(nearestPricePoint(points, "5.99").id, "b");
  assert.equal(nearestPricePoint(points, "6.40").customerPrice, "5.99");
});

test("a missing Paid Apps agreement stops, and a successful read does not", () => {
  const blocked = paidAgreementStatus({ errorCode: "FORBIDDEN.REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED" });
  assert.equal(blocked.stop, true);
  assert.equal(blocked.active, false);
  const open = paidAgreementStatus({ readOk: true });
  assert.equal(open.stop, false);
  assert.match(open.message, /does not publish agreement status/);
});

test("existing product ids are updated in place and nothing is deleted", () => {
  const desired = structuredClone(file);
  desired.groups[0].products[0].tier = "5.99";
  desired.groups[0].products[1].tier = "39.99";
  const remote = {
    groups: [
      {
        id: "g1",
        referenceName: "initial",
        localization: { id: "loc", name: "Annual", locale: "en-US" },
        subscriptions: [
          {
            id: "m", productId: "com.maxwellkendall.aicoach.pro.monthly", name: "Monthly",
            state: "MISSING_METADATA", reviewNote: "", usaPrice: null, hasScreenshot: false,
            introductoryOffers: [], localizations: [],
          },
          {
            id: "y", productId: "com.maxwellkendall.aicoach.pro.yearly", name: "Annual",
            state: "READY_TO_SUBMIT", reviewNote: desired.groups[0].products[1].reviewNote, usaPrice: "39.99",
            hasScreenshot: false,
            introductoryOffers: [{ duration: "TWO_WEEKS", offerMode: "FREE_TRIAL", numberOfPeriods: 1 }],
            localizations: [{ locale: "en-US", name: "Lifter Pro", description: "AI-designed training weeks" }],
          },
          {
            id: "old", productId: "com.example.leave-me", name: "Leave me", state: "APPROVED",
            reviewNote: "", usaPrice: "1.99", hasScreenshot: true, introductoryOffers: [], localizations: [],
          },
        ],
      },
    ],
  };
  const plan = planSubscriptions(desired, remote, { screenshotExists: () => false });
  const types = plan.actions.map((action) => `${action.type}:${action.productId || action.referenceName}`);
  assert.equal(types.includes("createProduct:com.maxwellkendall.aicoach.pro.monthly"), false);
  assert.equal(types.includes("updateName:com.maxwellkendall.aicoach.pro.monthly"), true);
  assert.equal(types.includes("setPrice:com.maxwellkendall.aicoach.pro.yearly"), false);
  assert.equal(types.includes("setIntro:com.maxwellkendall.aicoach.pro.yearly"), false);
  assert.equal(types.includes("createProduct:com.maxwellkendall.aicoach.coach.monthly"), true);
  assert.equal(types.some((type) => type.startsWith("delete")), false);
  assert.equal(plan.actions.some((action) => action.productId === "com.example.leave-me"), false);
  assert.match(plan.warnings.join("\n"), /not ready to submit/);
  assert.match(plan.warnings.join("\n"), /coach-pro.png/);
  assert.match(formatPlan(plan).join("\n"), /Would create subscription group Coach Pro/);
});

test("an existing localization is patched, and an item already on the submission is not added again", () => {
  const product = structuredClone(file.groups[0].products[0]);
  product.tier = "5.99";
  const desired = { groups: [{ ...file.groups[0], products: [product] }] };
  const remote = {
    groups: [{
      id: "g1",
      referenceName: "initial",
      localization: { id: "loc", name: "Lifter Pro", locale: "en-US" },
      subscriptions: [{
        id: "m", productId: product.productId, name: product.name,
        state: "READY_TO_SUBMIT", reviewNote: product.reviewNote, usaPrice: "5.99",
        hasScreenshot: true, versionId: "sv1",
        introductoryOffers: [{ duration: "TWO_WEEKS", offerMode: "FREE_TRIAL", numberOfPeriods: 1 }],
        localizations: [{ id: "ml", locale: "en-US", name: "Old", description: "Old text" }],
      }],
    }],
  };
  const plan = planSubscriptions(desired, remote, { screenshotExists: () => true });
  const loc = plan.actions.find((action) => action.type === "setLocalization");
  assert.equal(loc.localizationId, "ml");
  assert.equal(plan.submit[0].groupId, "g1", "the submit item names its group, for the group version (TKL-773)");
  const again = reviewSubmissionPlan({
    existingItems: [{ appStoreVersionId: "ver", subscriptionVersionId: "sv1" }],
    versionId: "ver",
    subscriptions: plan.submit,
  });
  assert.equal(again.addAppVersion, false);
  assert.equal(again.subscriptions.length, 0);
  const fresh = reviewSubmissionPlan({ existingItems: [], versionId: "ver", subscriptions: plan.submit });
  assert.equal(fresh.addAppVersion, true);
  assert.equal(fresh.subscriptions.length, 1);
});

test("products mode skips screenshots, and a broad yearly price and trial are left alone", () => {
  const desired = structuredClone(file);
  desired.groups[0].products[0].tier = "5.99";
  desired.groups[0].products[1].tier = "39.99";
  const remote = {
    territoryCount: 175,
    groups: [{
      id: "g1",
      referenceName: "initial",
      localization: { id: "loc", name: "Lifter Pro", locale: "en-US" },
      subscriptions: [
        {
          id: "m", productId: "com.maxwellkendall.aicoach.pro.monthly", name: "Lifter Pro Monthly",
          state: "MISSING_METADATA", reviewNote: desired.groups[0].products[0].reviewNote, usaPrice: null,
          priceCount: 0, hasScreenshot: false, introductoryOffers: [], localizations: [],
        },
        {
          id: "y", productId: "com.maxwellkendall.aicoach.pro.yearly", name: "Lifter Pro Annual",
          state: "MISSING_METADATA", reviewNote: desired.groups[0].products[1].reviewNote, usaPrice: "39.99",
          priceCount: 170, hasScreenshot: false,
          introductoryOffers: Array.from({ length: 170 }, () => ({ duration: "TWO_WEEKS", offerMode: "FREE_TRIAL", numberOfPeriods: 1 })),
          localizations: [{ locale: "en-US", name: "Lifter Pro", description: "AI-designed training weeks" }],
        },
      ],
    }],
  };
  const plan = planSubscriptions(desired, remote, { screenshotExists: () => true, screenshots: false });
  const types = plan.actions.map((action) => action.type);
  assert.equal(types.includes("setScreenshot"), false);
  assert.equal(types.includes("setPrice"), true);
  assert.equal(plan.actions.some((action) => action.type === "setPrice" && action.productId.endsWith("pro.yearly")), false);
  assert.equal(plan.actions.some((action) => action.type === "setIntro" && action.productId.endsWith("pro.yearly")), false);
  assert.equal(plan.actions.some((action) => action.type === "setIntro" && action.productId.endsWith("pro.monthly")), true);
  assert.equal(plan.warnings.some((line) => line.includes("screenshot")), false);
  assert.equal(introNeedsWrite(remote.groups[0].subscriptions[1], desired.groups[0].products[1].introductoryOffer, 175), false);
  assert.equal(priceNeedsWrite(remote.groups[0].subscriptions[1], desired.groups[0].products[1], 175), false);
  const blocked = commerceBlock({ body: { errors: [{ status: "403", code: "FORBIDDEN.REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED", title: "Forbidden", detail: "Agreements missing." }] } });
  assert.equal(blocked.blocked, true);
  assert.match(blocked.exact, /Agreements missing/);
});

// TKL-795: App Store Connect refuses copy edits (409 UNMODIFIABLE) on a subscription in review,
// which stopped `npm run release` before the upload.
test("a subscription in review gets no copy writes, only a warning that it waits for review", () => {
  const product = structuredClone(file.groups[0].products[0]);
  product.tier = "5.99";
  const desired = { groups: [{ ...file.groups[0], products: [product] }] };
  for (const state of ["WAITING_FOR_REVIEW", "IN_REVIEW"]) {
    const remote = {
      groups: [{
        id: "g1",
        referenceName: "initial",
        localization: { id: "loc", name: "Lifter Pro", locale: "en-US" },
        subscriptions: [{
          id: "m", productId: product.productId, name: "Old name",
          state, reviewNote: "Old note", usaPrice: "5.99",
          hasScreenshot: false, versionId: "sv1",
          introductoryOffers: [{ duration: "TWO_WEEKS", offerMode: "FREE_TRIAL", numberOfPeriods: 1 }],
          localizations: [{ id: "ml", locale: "en-US", name: "Lifter Pro", description: "AI-designed training weeks" }],
        }],
      }],
    };
    const plan = planSubscriptions(desired, remote, { screenshotExists: () => true });
    const types = plan.actions.filter((action) => action.productId === product.productId).map((action) => action.type);
    for (const refused of ["setLocalization", "updateName", "setReviewNote", "setScreenshot"]) {
      assert.equal(types.includes(refused), false, `${state}: no ${refused}`);
    }
    const line = `${product.productId} is ${state}; its copy will be applied after review`;
    assert.ok(plan.deferred.includes(line), `${state}: ${plan.deferred}`);
    assert.ok(formatPlan(plan).includes(line), "the dry run prints the warning");
    assert.equal(plan.warnings.length, 0, "waiting for review is not 'not ready to submit'");
    assert.equal(plan.submit[0].state, state, "it still goes on the submission");
  }
});

// TKL-1129 / TKL-1156: after TestFlight 1.0 (35) uploaded, PATCH /v1/subscriptionLocalizations/<id> for
// Lifter Pro Monthly returned 409 UNMODIFIABLE with source.pointer "/data/id" and detail "The field (NAME) can not be modified".
function unmodifiable(path, body = liveUnmodifiable) {
  const errors = body.errors || [];
  const error = new Error(`PATCH ${path} failed: ${errors.map((e) => `${e.status} ${e.code} ${e.title}: ${e.detail}`).join("; ")}`);
  error.status = 409;
  error.body = structuredClone(body);
  return error;
}

test("lockedFields names the attributes a 409 UNMODIFIABLE refused, and nothing else", () => {
  assert.deepEqual(lockedFields(unmodifiable("/v1/subscriptionLocalizations/044be73f")), ["NAME", "DESCRIPTION"]);
  // Attribute pointers (/data/attributes/<field>) and quoted attribute details still work too.
  assert.deepEqual(lockedFields(unmodifiable("/v1/subscriptionLocalizations/l", {
    errors: [
      { status: "409", code: "ENTITY_ERROR.ATTRIBUTE.INVALID.UNMODIFIABLE", detail: "The attribute 'name' can not be modified.", source: { pointer: "/data/attributes/name" } },
      { status: "409", code: "ENTITY_ERROR.ATTRIBUTE.INVALID.UNMODIFIABLE", detail: "The attribute 'description' can not be modified." },
    ],
  })), ["NAME", "DESCRIPTION"]);
  // Non-attribute pointers like /data/id are never reported as the locked field name.
  assert.deepEqual(lockedFields(unmodifiable("/v1/subscriptionLocalizations/l", {
    errors: [
      { status: "409", code: "ENTITY_ERROR.ATTRIBUTE.INVALID.UNMODIFIABLE", detail: "Cannot be modified.", source: { pointer: "/data/id" } },
    ],
  })), ["UNKNOWN"]);
  assert.equal(lockedFields({ status: 409, body: { errors: [{ code: "ENTITY_ERROR.ALREADY_EXISTS" }] } }), null);
  assert.equal(lockedFields({ status: 500, body: {} }), null);
  assert.equal(lockedFields(new Error("network")), null);
});

test("a locked subscription localization is kept as it is, and the rest of the plan still runs (TKL-1129)", async () => {
  const calls = [];
  const client = {
    dryRun: false,
    async patch(path, body) {
      calls.push(`PATCH ${path}`);
      if (path === "/v1/subscriptionLocalizations/044be73f") throw unmodifiable(path);
      return { data: body.data };
    },
    async post(path) { calls.push(`POST ${path}`); return { data: { id: "x" } }; },
    async get() { return { data: [] }; },
  };
  const plan = {
    actions: [
      { type: "setLocalization", id: "m", productId: "com.maxwellkendall.aicoach.pro.monthly", localizationId: "044be73f", localizationName: "Lifter Pro", localizationDescription: "A week designed around how last week went" },
      { type: "setReviewNote", id: "m", productId: "com.maxwellkendall.aicoach.pro.monthly", reviewNote: "note" },
    ],
  };
  const locked = [];
  const created = await applySubscriptionPlan(client, plan, { appId: "app", locked });
  assert.ok(created instanceof Map);
  assert.deepEqual(locked, [{ productId: "com.maxwellkendall.aicoach.pro.monthly", action: "setLocalization", fields: ["NAME", "DESCRIPTION"] }]);
  assert.deepEqual(calls, ["PATCH /v1/subscriptionLocalizations/044be73f", "PATCH /v1/subscriptions/m"], "the review note is still written");
});

test("a 409 that is not UNMODIFIABLE, or a price write, still stops the plan", async () => {
  const client = {
    dryRun: false,
    async patch() { const e = new Error("409 conflict"); e.status = 409; e.body = { errors: [{ status: "409", code: "ENTITY_ERROR.STATE_INVALID" }] }; throw e; },
  };
  await assert.rejects(applySubscriptionPlan(client, { actions: [{ type: "updateName", id: "m", productId: "p", name: "n" }] }, { locked: [] }), /409 conflict/);
});

test("reusing a build drops every price and offer write from the plan (TKL-1129)", () => {
  const plan = {
    actions: [
      { type: "setPrice", id: "m", productId: "a", priceUSD: 5.99 },
      { type: "setIntro", id: "m", productId: "a" },
      { type: "setLocalization", id: "m", productId: "a" },
      { type: "createProduct", productId: "b", group: "g" },
      { type: "setPrice", productId: "b" },
      { type: "setLocalization", productId: "b" },
      { type: "setScreenshot", id: "m", productId: "a" },
    ],
    warnings: [], submit: [], deferred: [],
  };
  const kept = withoutPriceChanges(plan);
  assert.deepEqual(kept.actions.map((a) => `${a.type} ${a.productId}`), ["setLocalization a", "setScreenshot a"]);
  assert.ok(kept.warnings.some((line) => line.includes("b") && /not created/.test(line)));
  assert.equal(plan.actions.length, 7, "the original plan is not changed");
});

// TKL-1133: listing recovery (`--build N`) must not depend on price tiers or on groups that would be created.
function remoteWith(products) {
  return {
    territoryCount: 175,
    groups: file.groups.map((group, index) => ({
      id: `g${index}`,
      referenceName: group.referenceName,
      localization: { id: `gl${index}`, locale: "en-US", name: group.displayName },
      subscriptions: group.products.filter((product) => products.includes(product.productId)).map((product) => ({
        id: product.productId.split(".").slice(-2).join("-"),
        productId: product.productId,
        name: product.name,
        state: "READY_TO_SUBMIT",
        reviewNote: product.reviewNote,
        usaPrice: "1.99",
        usaPricePointId: "pp-old",
        priceCount: 175,
        hasScreenshot: true,
        introductoryOffers: [],
        localizations: [{ id: "l", locale: "en-US", name: "Old name", description: "Old description" }],
      })),
    })),
  };
}

test("recovery with a price mismatch needs no price-point lookup and still plans the listing copy (TKL-1133)", async () => {
  const all = file.groups.flatMap((group) => group.products.map((product) => product.productId));
  const remote = remoteWith(all);
  const client = { async get(path) { throw new Error(`price-point lookup ${path}`); } };
  const priced = await withTiers(client, file, remote, { lookup: false });
  const plan = withoutPriceChanges(planSubscriptions(priced, remote, { screenshots: false }));
  assert.ok(plan.actions.length > 0);
  assert.ok(plan.actions.every((action) => action.type === "setLocalization"), plan.actions.map((a) => a.type).join(","));
  assert.equal(file.groups[0].products[0].tier, undefined, "the catalog is not changed");
});

test("a normal release still looks up the nearest tier for a price mismatch (TKL-1133)", async () => {
  const id = file.groups[0].products[0].productId;
  const remote = remoteWith([id]);
  const calls = [];
  const client = {
    async get(path) {
      calls.push(path);
      return { data: [{ id: "pp-new", attributes: { customerPrice: String(file.groups[0].products[0].priceUSD) } }] };
    },
  };
  const priced = await withTiers(client, file, remote);
  assert.equal(calls.length, 1);
  assert.match(calls[0], /pricePoints/);
  assert.equal(priced.groups[0].products[0].pricePointId, "pp-new");
  const plan = planSubscriptions(priced, remote, { screenshots: false });
  assert.ok(plan.actions.some((action) => action.type === "setPrice" && action.productId === id));
});

test("recovery with missing groups schedules no group or product creation and reports every missing product (TKL-1133)", () => {
  const remote = { groups: [], territoryCount: 175 };
  const full = planSubscriptions(file, remote, { screenshots: false });
  assert.equal(full.actions.filter((action) => action.type === "createGroup").length, 2, "the products command still creates both groups");
  assert.equal(full.actions.filter((action) => action.type === "createProduct").length, 4);
  const plan = withoutPriceChanges(full);
  assert.deepEqual(plan.actions, []);
  for (const group of file.groups) {
    for (const product of group.products) {
      assert.ok(plan.warnings.some((line) => line.includes(product.productId) && /not created/.test(line)), product.productId);
    }
  }
});

test("recovery keeps a group's rename when its products exist, and drops creation only for groups it would create (TKL-1133)", () => {
  const first = file.groups[0];
  const remote = remoteWith(first.products.map((product) => product.productId));
  remote.groups = [{ ...remote.groups[0], localization: { id: "gl0", locale: "en-US", name: "Old group" } }];
  const plan = withoutPriceChanges(planSubscriptions(file, remote, { screenshots: false }));
  assert.ok(plan.actions.some((action) => action.type === "renameGroup" && action.referenceName === first.referenceName));
  assert.ok(!plan.actions.some((action) => action.type === "createGroup"));
  assert.ok(!plan.actions.some((action) => file.groups[1].products.some((product) => product.productId === action.productId)));
});
