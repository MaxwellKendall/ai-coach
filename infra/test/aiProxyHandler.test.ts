import { ConditionalCheckFailedException } from "@aws-sdk/client-dynamodb";
import { afterAll, beforeEach, describe, expect, it, vi } from "vitest";

/**
 * TKL-1264: the free-allowance boundary at the handler itself, not just `hasPro`. Every outside call is stubbed:
 * the table (plan records and allowance counters), Secrets Manager (the Anthropic key) and Anthropic (fetch), so the
 * test needs no AWS account or network.
 */

// The table: plan records by sort key; allowance counters by sort key, with a count and a limit.
const send = vi.fn();
vi.mock("@aws-sdk/lib-dynamodb", async (orig) => {
  const actual: any = await orig();
  return { ...actual, DynamoDBDocumentClient: { from: () => ({ send }) } };
});
const secretSend = vi.fn(async () => ({ SecretString: JSON.stringify({ apiKey: "sk-ant-test" }) }));
vi.mock("@aws-sdk/client-secrets-manager", async (orig) => {
  const actual: any = await orig();
  return { ...actual, SecretsManagerClient: class { send = secretSend; } };
});
const upstream = vi.fn(async () => new Response(JSON.stringify({ id: "msg_1", content: [{ type: "text", text: "Hi" }] }), { status: 200 }));
vi.stubGlobal("fetch", upstream);
afterAll(() => vi.unstubAllGlobals());

const { handler, limits, PRO_REQUIRED } = await import("../lambda/aiProxy.ts");

const uid = "sam";
let plans: string[] = [];
let counts: Record<string, number> = {};
/** The allowance updates the handler made, by sort key ("AIFREE", "AIUSE#<day>"). */
let counted: string[] = [];

send.mockImplementation(async (command: any) => {
  const name = command.constructor.name;
  const { SK } = command.input.Key ?? {};
  if (name === "GetCommand") {
    return { Item: plans.includes(SK) ? { PK: `USER#${uid}`, SK, status: "active" } : undefined };
  }
  if (name === "UpdateCommand" && (SK === "AIFREE" || SK.startsWith("AIUSE#"))) {
    counted.push(SK);
    const limit = command.input.ExpressionAttributeValues[":limit"];
    if ((counts[SK] ?? 0) >= limit) throw new ConditionalCheckFailedException({ message: "The conditional request failed", $metadata: {} });
    counts[SK] = (counts[SK] ?? 0) + 1;
    return {};
  }
  throw new Error(`Unexpected table call: ${name} ${JSON.stringify(command.input)}`);
});

const event = () => ({
  identity: { sub: uid },
  arguments: { request: { model: "claude-haiku-5-5", max_tokens: 1000, messages: [{ role: "user", content: "Plan my week" }] }, entitlement: null },
}) as any;

const today = () => `AIUSE#${new Date().toISOString().slice(0, 10)}`;

describe("aiProxy.handler: the free allowance (TKL-1264)", () => {
  beforeEach(() => {
    upstream.mockClear();
    plans = [];
    counted = [];
    // The free allowance is used up.
    counts = { AIFREE: limits.freeRequests };
  });

  it("lets Coach Pro alone through with the free allowance used up, counting only the day's", async () => {
    plans = ["COACHPLAN"];
    const result = await handler(event());
    expect(result).toEqual({ status: 200, body: { id: "msg_1", content: [{ type: "text", text: "Hi" }] } });
    expect(upstream).toHaveBeenCalledTimes(1);
    const [url, init] = upstream.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe("https://api.anthropic.com/v1/messages");
    expect((init.headers as Record<string, string>)["x-api-key"]).toBe("sk-ant-test");
    expect(counted).toEqual([today()]);
    expect(counts.AIFREE).toBe(limits.freeRequests);
  });

  it("still holds Coach Pro to the daily allowance", async () => {
    plans = ["COACHPLAN"];
    counts[today()] = limits.dailyRequests;
    await expect(handler(event())).rejects.toThrow("today's limit");
    expect(counted).toEqual([today()]);
    expect(upstream).not.toHaveBeenCalled();
  });

  it("refuses an account with neither plan, never calling Claude", async () => {
    await expect(handler(event())).rejects.toThrow(PRO_REQUIRED);
    expect(counted).toEqual(["AIFREE"]);
    expect(upstream).not.toHaveBeenCalled();
  });
});
