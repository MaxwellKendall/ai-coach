import { describe, expect, it } from "vitest";
import * as progress from "../lambda/progress.ts";
import { winPayload } from "../lambda/sharing.ts";
import { addDays, encode, epoch } from "../lambda/training.ts";

// TKL-1204: first launch v3 saves an Overhead Press goal (TKL-1183), so the server's GOAL_OPTIONS tracks it as the app's
// GoalOption.all does: the week review, wins and share cards list it beside the other lifts.

const tz = "America/New_York";
const m = (metric: string, value: number, unit = "") => ({ metric, value, unit });

describe("Overhead Press goal (TKL-1204)", () => {
  it("is one of GOAL_OPTIONS, named as the app names it", () => {
    const press = { id: "press", metric: "standing-military-press.1rm_lb", name: "Overhead press max", short: "Press", measure: "load" };
    expect(progress.GOAL_OPTIONS).toContainEqual(press);
    expect(progress.optionFor("standing-military-press.1rm_lb")).toEqual(press);
    expect(progress.formatValue("standing-military-press.1rm_lb", 117.4)).toBe("117");
  });

  it("appears in the week review beside the squat goal", () => {
    const start = "2026-09-13";
    const units: Record<string, unknown> = {
      profile: {
        daysPerWeek: 3, equipment: ["barbell", "rack"], programStart: epoch(start, 0, tz), trainingDays: [1, 3, 5], weightLb: 180,
        targetDate: epoch(addDays(start, 12 * 7 - 1), 0, tz),
      },
      "goal#00000000-0000-4000-8000-000000000001": { baseline: 205, kind: "training", metric: "back-squat.1rm_lb", status: "active", target: 250, unit: "lb" },
      "goal#00000000-0000-4000-8000-000000000002": { baseline: 100, kind: "training", metric: "standing-military-press.1rm_lb", status: "active", target: 135, unit: "lb" },
    };
    for (const [i, day] of [addDays(start, 1), addDays(start, 8)].entries()) {
      const at = epoch(day, 7 * 60, tz);
      units[`log#${day}`] = [
        { at, id: `00000000-0000-4000-8000-00000000010${i}`, kind: "workout", template: "back-squat", note: "", measurements: [m("reps", 5, "reps"), m("load_lb", 185 + 10 * i, "lb")] },
        { at: at + 1, id: `00000000-0000-4000-8000-00000000020${i}`, kind: "workout", template: "standing-military-press", note: "", measurements: [m("reps", 5, "reps"), m("load_lb", 85 + 5 * i, "lb")] },
      ];
    }
    const encoded = new Map(Object.entries(units).map(([k, v]) => [k, encode(v)]));
    const review = progress.weekReport(encoded, addDays(start, 13), epoch(addDays(start, 13), 12 * 60, tz), tz);
    expect(review.goals.map((g) => [g.goal.metric, g.option.short])).toEqual([["back-squat.1rm_lb", "Squat"], ["standing-military-press.1rm_lb", "Press"]]);
    const press = review.goals.find((g) => g.option.id === "press")!;
    expect(press.to).toBeGreaterThan(press.from);
  });

  it("shares a press milestone as the app's WinWords.shortName, \"press\"", () => {
    const win: progress.Win = { kind: "milestone", day: "2026-10-01", key: "m", metric: "standing-military-press.1rm_lb", unit: "lb", value: 120, target: 135, percent: 50 };
    expect(winPayload(win, true).metric).toBe("press");
    const pr: progress.Win = { kind: "pr", day: "2026-10-01", key: "p", metric: "standing-military-press.1rm_lb", unit: "lb", value: 120, previous: 115 };
    expect(winPayload(pr, true).metric).toBe("Overhead press");
  });
});
