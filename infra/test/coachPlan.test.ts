import { beforeEach, describe, expect, it, vi } from "vitest";

// FIT-144: the coach plan, a Stripe subscription. The table and the Stripe secret are stubbed; Stripe is a fetch stub.
const send = vi.fn();
vi.mock("@aws-sdk/lib-dynamodb", async (orig) => {
  const actual: any = await orig();
  return { ...actual, DynamoDBDocumentClient: { from: () => ({ send }) } };
});
const keys = vi.fn();
vi.mock("../lambda/gifts.ts", () => ({ stripeConfig: () => keys() }));

const { checkoutParams, hasEitherPlan, kindOf, onSale, planPrices, portal, portalConfiguration, recordFrom, replaces, saveSubscription, shownPlan, start } = await import("../lambda/coachPlan.ts");
const { effective } = await import("../lambda/plan.ts");
const { ConditionalCheckFailedException } = await import("@aws-sdk/client-dynamodb");
const { form } = await import("../lambda/stripe.ts");

const sub = {
  id: "sub_1", status: "active", customer: "cus_1", cancel_at_period_end: false, metadata: { uid: "sam" },
  items: { data: [{ current_period_end: 1_795_000_000, price: { lookup_key: "coach_monthly", recurring: { interval: "month" } } }] },
};

beforeEach(() => {
  send.mockReset();
  keys.mockReset();
  vi.unstubAllGlobals();
});

describe("checkout for the coach plan", () => {
  it("is a subscription for the account's customer, with the uid on the subscription", () => {
    const params = checkoutParams("sam", "cus_1", "price_1", "https://app.example.com");
    const body = decodeURIComponent(form(params));
    expect(body).toContain("mode=subscription");
    expect(body).toContain("customer=cus_1");
    expect(body).toContain("line_items[0][price]=price_1");
    expect(body).toContain("subscription_data[metadata][uid]=sam");
    expect(body).toContain("managed_payments[enabled]=true");
    expect(params.success_url).toBe("https://app.example.com/billing?started=1");
  });

  it("finds the price by lookup key, makes the customer once, and returns Checkout's URL", async () => {
    keys.mockResolvedValue({ secretKey: "sk_test_1" });
    send.mockResolvedValueOnce({}).mockResolvedValueOnce({}).mockResolvedValueOnce({});
    const calls: string[] = [];
    vi.stubGlobal("fetch", async (url: string, init: RequestInit) => {
      calls.push(`${init.method} ${url.replace("https://api.stripe.com/v1/", "")}`);
      const path = url.replace("https://api.stripe.com/v1/", "");
      const body = path.startsWith("prices") ? { data: [{ id: "price_m", lookup_key: "coach_monthly" }, { id: "price_y", lookup_key: "coach_yearly" }] } : path === "customers" ? { id: "cus_new" } : { url: "https://checkout.stripe.com/c/1" };
      return new Response(JSON.stringify(body));
    });
    expect(await start("sam", "year", "sam@example.com", "https://app.example.com")).toBe("https://checkout.stripe.com/c/1");
    expect(calls).toEqual(["GET prices?active=true&lookup_keys[]=coach_monthly&lookup_keys[]=coach_yearly", "POST customers", "POST checkout/sessions"]);
    // The customer is saved only if the account has none yet.
    expect(send.mock.calls[2][0].input).toMatchObject({ UpdateExpression: "SET customer = :c", ConditionExpression: "attribute_not_exists(customer)" });
  });

  it("isn't on sale without the Stripe secret, and won't start a second plan", async () => {
    keys.mockResolvedValue(undefined);
    expect(await start("sam", "month")).toBeUndefined();
    keys.mockResolvedValue({ secretKey: "sk_test_1" });
    send.mockResolvedValue({ Item: { customer: "cus_1", status: "active" } });
    await expect(start("sam", "month")).rejects.toThrow("already have the coach plan");
    await expect(start("sam", "week")).rejects.toThrow("monthly or yearly");
  });

  it("FIT-189: won't start a second plan Stripe already has, though the webhook hasn't said so", async () => {
    keys.mockResolvedValue({ secretKey: "sk_test_1" });
    send.mockResolvedValue({ Item: { customer: "cus_1", status: "canceled", subscription: "sub_0", eventAt: 50 } });
    const calls: string[] = [];
    let listed: object[] = [{ ...sub, id: "sub_2", metadata: {} }];
    vi.stubGlobal("fetch", async (url: string, init: RequestInit) => {
      const path = url.replace("https://api.stripe.com/v1/", "");
      calls.push(`${init.method} ${path}`);
      const body = path.startsWith("subscriptions") ? { data: listed }
        : path.startsWith("prices") ? { data: [{ id: "price_m", lookup_key: "coach_monthly" }, { id: "price_y", lookup_key: "coach_yearly" }] }
        : { url: "https://checkout.stripe.com/c/3" };
      return new Response(JSON.stringify(body));
    });
    await expect(start("sam", "month")).rejects.toThrow("already have the coach plan");
    expect(calls).toEqual(["GET subscriptions?customer=cus_1&limit=100"]);
    // The record catches up with Stripe, for the uid the subscription's metadata lacked.
    const saved = send.mock.calls.at(-1)![0].input;
    expect(saved.Key).toEqual({ PK: "USER#sam", SK: "COACHPLAN" });
    expect(saved.ExpressionAttributeValues).toMatchObject({ ":subscription": "sub_2", ":status": "active" });
    // Pro's subscription, or one that has ended, isn't the coach plan.
    listed = [{ ...sub, id: "sub_3", status: "incomplete_expired" }, { ...sub, id: "sub_4", items: { data: [{ price: { lookup_key: "pro_monthly" } }] } }];
    expect(await start("sam", "month")).toBe("https://checkout.stripe.com/c/3");
    // A key that can't list them goes on to Checkout.
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    listed = undefined as never;
    vi.stubGlobal("fetch", async (url: string) => url.includes("subscriptions")
      ? new Response(JSON.stringify({ error: { message: "The provided key does not have the required permissions" } }), { status: 403 })
      : new Response(JSON.stringify(url.includes("prices") ? { data: [{ id: "price_m", lookup_key: "coach_monthly" }] } : { url: "https://checkout.stripe.com/c/4" })));
    expect(await start("sam", "month")).toBe("https://checkout.stripe.com/c/4");
    expect(error).toHaveBeenCalledWith("Couldn't list subscriptions", expect.any(String));
    error.mockRestore();
  });

  it("opens the plan's own customer portal back to Billing", async () => {
    keys.mockResolvedValue({ secretKey: "sk_test_1" });
    send.mockResolvedValue({ Item: { customer: "cus_1" } });
    let sent = "";
    vi.stubGlobal("fetch", async (url: string, init: RequestInit) => {
      if (url.includes("configurations")) {
        return new Response(JSON.stringify({ data: [{ id: "bpc_pro", metadata: { plan: "pro" } }, { id: "bpc_coach", metadata: { plan: "coach" } }] }));
      }
      sent = String(init.body);
      return new Response(JSON.stringify({ url: "https://billing.stripe.com/p/1" }));
    });
    expect(await portal("sam", "https://app.example.com")).toBe("https://billing.stripe.com/p/1");
    expect(decodeURIComponent(sent)).toBe("customer=cus_1&configuration=bpc_coach&return_url=https://app.example.com/billing");
    send.mockResolvedValue({});
    expect(await portal("ann")).toBeUndefined();
  });
});

describe("FIT-190: Pro's checkout", () => {
  it("comes back to the page that sends them to Claude, or to Billing if they cancel", () => {
    const params = checkoutParams("sam", "cus_1", "price_1", "https://barbrabell.com", "pro");
    expect(params.success_url).toBe("https://barbrabell.com/pro/thanks");
    expect(params.cancel_url).toBe("https://barbrabell.com/app/billing");
  });

  it("looks up Pro's prices and keeps its customer on PROPLAN", async () => {
    keys.mockResolvedValue({ secretKey: "sk_test_1" });
    send.mockResolvedValueOnce({}).mockResolvedValueOnce({}).mockResolvedValueOnce({});
    const calls: string[] = [];
    vi.stubGlobal("fetch", async (url: string, init: RequestInit) => {
      const path = url.replace("https://api.stripe.com/v1/", "");
      calls.push(`${init.method} ${path}`);
      const body = path.startsWith("prices") ? { data: [{ id: "price_pm", lookup_key: "pro_monthly" }, { id: "price_py", lookup_key: "pro_yearly" }] } : path === "customers" ? { id: "cus_new" } : { url: "https://checkout.stripe.com/c/2" };
      return new Response(JSON.stringify(body));
    });
    expect(await start("sam", "month", undefined, "https://barbrabell.com", "pro")).toBe("https://checkout.stripe.com/c/2");
    expect(calls[0]).toBe("GET prices?active=true&lookup_keys[]=pro_monthly&lookup_keys[]=pro_yearly");
    expect(send.mock.calls[0][0].input.Key).toEqual({ PK: "USER#sam", SK: "PROPLAN" });
    expect(send.mock.calls[2][0].input.Key).toEqual({ PK: "USER#sam", SK: "PROPLAN" });
  });
});

describe("FIT-295: the consumer plan is gone", () => {
  it("leaves its subscriptions unknown, so the webhook keeps nothing for them", () => {
    const sub = { id: "sub_t", status: "trialing", customer: "cus_t", metadata: { uid: "sam" } };
    expect(kindOf({ ...sub, items: { data: [{ price: { lookup_key: "trainer_yearly" } }] } })).toBeUndefined();
  });
});

describe("on sale", () => {
  it("needs the Stripe secret and both prices, looked up at most every 5 minutes", async () => {
    keys.mockResolvedValue(undefined);
    expect(await onSale()).toBe(false);
    // Later than the cache the checkout test left.
    const t = Date.now() + 3_600_000;
    let lookups = 0;
    const answer = (data: unknown[]) => vi.stubGlobal("fetch", async () => (lookups++, new Response(JSON.stringify({ data }))));
    answer([{ id: "price_m", lookup_key: "coach_monthly" }]);
    expect(await planPrices("sk", t)).toEqual({ month: "price_m" });
    answer([{ id: "price_m", lookup_key: "coach_monthly" }, { id: "price_y", lookup_key: "coach_yearly" }]);
    expect(await planPrices("sk", t + 60_000)).toEqual({ month: "price_m" });
    expect(await planPrices("sk", t + 6 * 60_000)).toEqual({ month: "price_m", year: "price_y" });
    expect(lookups).toBe(2);
  });
});

describe("subscription events", () => {
  it("say the plan's status, interval and renewal", () => {
    expect(recordFrom(sub, 100)).toEqual({
      uid: "sam",
      kind: "coach",
      record: { customer: "cus_1", subscription: "sub_1", status: "active", interval: "month", renews: "2026-11-18T11:06:40.000Z", cancelsAtEnd: false, eventAt: 100 },
    });
  });

  it("ignore subscriptions that aren't the coach plan's or have no account", () => {
    expect(recordFrom({ ...sub, metadata: {} }, 100)).toBeUndefined();
    const other = { ...sub, items: { data: [{ price: { lookup_key: "something_else" } }] } };
    expect(recordFrom(other, 100)).toBeUndefined();
  });

  it("FIT-190: say which plan by the price's lookup key, Pro's kept apart from the coach plan", async () => {
    const pro = { ...sub, items: { data: [{ price: { lookup_key: "pro_yearly", recurring: { interval: "year" } } }] } };
    expect(recordFrom(pro, 100)).toMatchObject({ uid: "sam", kind: "pro", record: { status: "active", interval: "year" } });
    send.mockResolvedValue({});
    await saveSubscription(pro, 100);
    expect(send.mock.calls.at(-1)![0].input.Key).toEqual({ PK: "USER#sam", SK: "PROPLAN" });
  });

  it("FIT-212: don't start a second plan for a subscription kept as the other one", async () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    const pro = { ...sub, items: { data: [{ price: { lookup_key: "pro_monthly", recurring: { interval: "month" } } }] } };
    send.mockResolvedValueOnce({ Item: { subscription: "sub_1", status: "active" } });
    await saveSubscription(pro, 300);
    expect(send).toHaveBeenCalledTimes(1);
    expect(send.mock.calls[0][0].input.Key).toEqual({ PK: "USER#sam", SK: "COACHPLAN" });
    expect(error).toHaveBeenCalledWith("Subscription switched plans", "sub_1", "coach", "to", "pro");
    error.mockRestore();
  });

  it("are saved unless a newer one already was, if the record is still the one read", async () => {
    send.mockResolvedValue({});
    await saveSubscription({ ...sub, status: "past_due" }, 200);
    let input = send.mock.calls.at(-1)![0].input;
    expect(input.Key).toEqual({ PK: "USER#sam", SK: "COACHPLAN" });
    expect(input.ConditionExpression).toBe("attribute_not_exists(eventAt)");
    expect(input.ExpressionAttributeValues[":status"]).toBe("past_due");
    expect(input.ExpressionAttributeValues[":eventAt"]).toBe(200);
    send.mockReset();
    // The other plan's record first (FIT-212), then this plan's.
    send.mockResolvedValueOnce({}).mockResolvedValueOnce({ Item: { subscription: "sub_1", status: "active", eventAt: 100 } }).mockResolvedValueOnce({});
    await saveSubscription({ ...sub, status: "past_due" }, 200);
    input = send.mock.calls.at(-1)![0].input;
    expect(input.ConditionExpression).toBe("eventAt = :seen");
    expect(input.ExpressionAttributeValues[":seen"]).toBe(100);
  });

  it("FIT-189: read again when another event saved first", async () => {
    send.mockResolvedValueOnce({})
      .mockResolvedValueOnce({ Item: { subscription: "sub_1", status: "active", eventAt: 100 } })
      .mockRejectedValueOnce(new ConditionalCheckFailedException({ message: "changed", $metadata: {} }))
      .mockResolvedValueOnce({ Item: { subscription: "sub_1", status: "active", eventAt: 300 } });
    await saveSubscription({ ...sub, status: "past_due" }, 200);
    // The newer event saved in between wins: no second write.
    expect(send).toHaveBeenCalledTimes(4);
  });

  it("FIT-189: an ended duplicate's event leaves the active plan alone", async () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    send.mockResolvedValueOnce({}).mockResolvedValueOnce({ Item: { subscription: "sub_2", status: "active", eventAt: 100 } });
    await saveSubscription({ ...sub, id: "sub_1", status: "canceled" }, 300);
    expect(send).toHaveBeenCalledTimes(2);
    expect(error).toHaveBeenCalledWith("Kept the plan's subscription", "sub_2", "over", "sub_1", "canceled");
    error.mockRestore();
  });
});

describe("FIT-189: which event replaces the plan kept", () => {
  const kept = { subscription: "sub_a", status: "active", eventAt: 100 };
  it("is the newest, for the same subscription", () => {
    expect(replaces(undefined, { subscription: "sub_a", status: "active", eventAt: 1 })).toBe(true);
    expect(replaces({ customer: "cus_1" }, { subscription: "sub_a", status: "active", eventAt: 1 })).toBe(true);
    expect(replaces(kept, { subscription: "sub_a", status: "canceled", eventAt: 200 })).toBe(true);
    expect(replaces(kept, { subscription: "sub_a", status: "canceled", eventAt: 50 })).toBe(false);
  });

  it("never takes away a plan another subscription still has", () => {
    expect(replaces(kept, { subscription: "sub_b", status: "canceled", eventAt: 200 })).toBe(false);
    expect(replaces({ ...kept, status: "past_due" }, { subscription: "sub_b", status: "unpaid", eventAt: 200 })).toBe(false);
  });

  it("gives the plan to a subscription that has it, newer or after the kept one ended", () => {
    expect(replaces(kept, { subscription: "sub_b", status: "active", eventAt: 200 })).toBe(true);
    expect(replaces(kept, { subscription: "sub_b", status: "trialing", eventAt: 50 })).toBe(false);
    const ended = { ...kept, status: "canceled" };
    expect(replaces(ended, { subscription: "sub_b", status: "active", eventAt: 0 })).toBe(true);
    expect(replaces(ended, { subscription: "sub_b", status: "incomplete_expired", eventAt: 200 })).toBe(true);
    expect(replaces(ended, { subscription: "sub_b", status: "incomplete_expired", eventAt: 50 })).toBe(false);
  });
});

describe("the plan shown", () => {
  it("is none without a subscription", () => {
    expect(shownPlan(false)).toEqual({ onSale: false, status: "none", interval: undefined, renews: undefined, cancelsAtEnd: false, source: undefined, paidTwice: false });
    expect(shownPlan(true, { status: "active", interval: "year", renews: "2027-10-17T00:00:00.000Z", cancelsAtEnd: true }))
      .toMatchObject({ onSale: true, status: "active", interval: "year", cancelsAtEnd: true });
  });
});

describe("FIT-212: each plan's portal", () => {
  // Last, and later than the other tests' times, since the price and portal lookups are cached per Lambda.
  it("is made once, switching only between the plan's own prices, then found by its metadata", async () => {
    const t = Date.now() + 7_200_000;
    const calls: string[] = [];
    let made = "";
    vi.stubGlobal("fetch", async (url: string, init: RequestInit) => {
      const path = url.replace("https://api.stripe.com/v1/", "");
      calls.push(`${init.method} ${path}`);
      if (path.startsWith("billing_portal/configurations?")) return new Response(JSON.stringify({ data: [{ id: "bpc_default", metadata: {} }] }));
      if (path.startsWith("prices?")) return new Response(JSON.stringify({ data: [{ id: "price_pm", lookup_key: "pro_monthly" }, { id: "price_py", lookup_key: "pro_yearly" }] }));
      if (path.startsWith("prices/")) return new Response(JSON.stringify({ product: "prod_pro" }));
      made = decodeURIComponent(String(init.body));
      return new Response(JSON.stringify({ id: "bpc_new" }));
    });
    expect(await portalConfiguration("sk", t, "pro")).toBe("bpc_new");
    expect(calls.at(-1)).toBe("POST billing_portal/configurations");
    expect(made).toContain("metadata[plan]=pro");
    expect(made).toContain("features[subscription_update][products][0][product]=prod_pro");
    expect(made).toContain("features[subscription_update][products][0][prices][0]=price_pm&features[subscription_update][products][0][prices][1]=price_py");
    expect(made).not.toContain("products][1]");
    expect(made).toContain("features[subscription_cancel][mode]=at_period_end");
    const before = calls.length;
    expect(await portalConfiguration("sk", t + 60_000, "pro")).toBe("bpc_new");
    expect(calls.length).toBe(before);
  });

  it("is Stripe's default until the plan has both prices", async () => {
    vi.stubGlobal("fetch", async (url: string) => new Response(JSON.stringify({ data: url.includes("prices?") ? [{ id: "price_m", lookup_key: "coach_monthly" }] : [] })));
    expect(await portalConfiguration("sk", Date.now() + 10_800_000, "coach")).toBeUndefined();
  });
});

/**
 * TKL-1263: Coach Pro entails Lifter Pro, so either plan's record pays for Claude (aiProxy) and opens the full
 * connector (mcp). FIT-426/FIT-437's per-record check, which decided it before, is `effective`.
 */
describe("either plan on the account", () => {
  const record = (sk: string) => ({ PK: "USER#sam", SK: sk, status: "active" });
  const bySK = (...kept: string[]) => send.mockImplementation(async (command: any) => {
    const sk = command.input.Key.SK;
    return { Item: kept.includes(sk) ? record(sk) : undefined };
  });

  it("counts the coach plan as Lifter Pro, and Lifter Pro on its own", async () => {
    bySK("COACHPLAN");
    expect(await hasEitherPlan("sam")).toBe(true);
    bySK("PROPLAN");
    expect(await hasEitherPlan("sam")).toBe(true);
    bySK("COACHPLAN", "PROPLAN");
    expect(await hasEitherPlan("sam")).toBe(true);
  });

  it("is free with neither plan, and with a plan Stripe no longer has", async () => {
    bySK();
    expect(await hasEitherPlan("sam")).toBe(false);
    send.mockImplementation(async (command: any) => ({ Item: { ...record(command.input.Key.SK), status: "canceled" } }));
    expect(await hasEitherPlan("sam")).toBe(false);
  });

  it("FIT-426: a record counts while Stripe still has the plan", () => {
    for (const status of ["active", "trialing", "past_due"]) expect(effective({ status } as any).has).toBe(true);
    for (const status of ["canceled", "unpaid", "incomplete", "incomplete_expired"]) expect(effective({ status } as any).has).toBe(false);
    expect(effective(undefined).has).toBe(false);
  });

  it("FIT-437: and when the App Store sold it, until its period ends", () => {
    const now = new Date("2027-01-04T12:00:00Z");
    const appStore = { originalTransactionId: "1", productId: "com.maxwellkendall.aicoach.pro.monthly", autoRenew: true, environment: "Production", eventAt: 1 };
    expect(effective({ appStores: { "1": { ...appStore, status: "active", expiresAt: "2027-02-01T00:00:00Z" } } } as any, now).has).toBe(true);
    expect(effective({ status: "canceled", appStores: { "1": { ...appStore, status: "trialing", expiresAt: "2027-01-10T00:00:00Z" } } } as any, now).has).toBe(true);
    expect(effective({ appStores: { "1": { ...appStore, status: "active", expiresAt: "2027-01-01T00:00:00Z" } } } as any, now).has).toBe(false);
    expect(effective({ appStores: { "1": { ...appStore, status: "billing_retry" } } } as any, now).has).toBe(false);
  });
});
