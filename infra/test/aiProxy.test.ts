import { beforeEach, describe, expect, it, vi } from "vitest";

// The table is stubbed; gifts are a stub, so only the plan records decide.
const send = vi.fn();
vi.mock("@aws-sdk/lib-dynamodb", async (orig) => {
  const actual: any = await orig();
  return { ...actual, DynamoDBDocumentClient: { from: () => ({ send }) } };
});
const gift = vi.fn();
vi.mock("../lambda/gifts.ts", () => ({ giftedUntil: () => gift(), stripeConfig: async () => ({ secretKey: "sk_test_1" }) }));

const { allowedRequest, day, hasPro, limits } = await import("../lambda/aiProxy.ts");

/** FIT-102: what the AI proxy lets through to Claude. */
describe("aiProxy: the request it sends on", () => {
  const request = { model: "claude-haiku-5-5", max_tokens: 8_000, system: "You coach.", messages: [{ role: "user", content: "Hi" }], tools: [{ name: "answer" }] };

  it("keeps only what the Messages API needs from the app", () => {
    const allowed = allowedRequest(JSON.stringify({ ...request, metadata: { user_id: "x" }, thinking: { type: "enabled", budget_tokens: 9000 } }));
    expect(allowed).toEqual({ body: request });
  });

  it("passes on a tool choice (FIT-141: the web's answer tool)", () => {
    const choice = { type: "tool", name: "answer" };
    expect(allowedRequest({ ...request, tool_choice: choice })).toEqual({ body: { ...request, tool_choice: choice } });
  });

  it("allows Haiku only", () => {
    expect(allowedRequest(JSON.stringify({ ...request, model: "claude-opus-5-5" }))).toEqual({ error: "Only claude-haiku-5-5 is available." });
  });

  it("caps the answer's length", () => {
    const allowed = allowedRequest(JSON.stringify({ ...request, max_tokens: 64_000 }));
    expect("body" in allowed && allowed.body.max_tokens).toBe(limits.maxTokens);
  });

  it("takes the request AppSync has already parsed", () => {
    expect(allowedRequest(request)).toEqual(allowedRequest(JSON.stringify(request)));
    expect("body" in allowedRequest(request)).toBe(true);
  });

  it("refuses a request that's too long, isn't JSON, or has no messages", () => {
    const long = [{ role: "user", content: "x".repeat(limits.maxRequestChars) }];
    expect(allowedRequest(JSON.stringify({ ...request, messages: long }))).toEqual({ error: "The request is too long." });
    expect(allowedRequest("{nope")).toEqual({ error: "The request isn't JSON." });
    expect(allowedRequest(JSON.stringify({ ...request, messages: [] }))).toEqual({ error: "The request has no messages." });
  });

  it("counts each user's requests by UTC day", () => {
    expect(day(new Date("2026-10-10T23:59:00Z"))).toBe("2026-10-10");
    expect(day(new Date("2026-10-11T00:00:00Z"))).toBe("2026-10-11");
  });
});

/**
 * TKL-1263: who pays for Claude. Coach Pro entails Lifter Pro, so the coach plan opens AI planning as Lifter Pro
 * does — a Coach Pro subscriber is never refused the thing the cheaper plan buys.
 */
describe("aiProxy: who pays for Claude", () => {
  const plan = (sk: string) => ({ PK: "USER#sam", SK: sk, status: "active" });
  const kept = (...sks: string[]) => send.mockImplementation(async (command: any) => {
    const sk = command.input.Key.SK;
    return { Item: sks.includes(sk) ? plan(sk) : undefined };
  });

  beforeEach(() => {
    send.mockReset();
    gift.mockReset();
    gift.mockResolvedValue(undefined);
  });

  it("takes Lifter Pro on the account", async () => {
    kept("PROPLAN");
    expect(await hasPro("sam", null)).toBe(true);
  });

  it("takes Coach Pro, which includes it", async () => {
    kept("COACHPLAN");
    expect(await hasPro("sam", null)).toBe(true);
  });

  it("refuses an account with neither plan, and takes a gift", async () => {
    kept();
    expect(await hasPro("sam", null)).toBe(false);
    gift.mockResolvedValue(new Date("2027-06-01T00:00:00Z"));
    expect(await hasPro("sam", null)).toBe(true);
  });
});
