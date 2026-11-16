import { describe, expect, it } from "vitest";

import { percentile, summarize } from "./stats.js";
import type { RunRecord } from "./types.js";

const TX = `0x${"ab".repeat(32)}` as const;

function record(
  overrides: Partial<RunRecord> & Pick<RunRecord, "mode" | "direction" | "outcome">,
): RunRecord {
  return {
    runId: "run",
    amount: "1000000",
    submittedAtMs: 0,
    src: {
      chainId: 84532,
      txHash: TX,
      blockNumber: 1,
      blockTimestampMs: 1_000,
      observedAtMs: 1_100,
    },
    hub: [],
    legs: {},
    benchVersion: "0.0.0",
    ...overrides,
  };
}

describe("percentile", () => {
  it("interpolates by the type-7 rank", () => {
    expect(percentile([10], 0)).toBe(10);
    expect(percentile([10], 100)).toBe(10);
    expect(percentile([10, 20], 50)).toBe(15);
    expect(percentile([40, 10, 30, 20], 50)).toBe(25);
    expect(percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 0)).toBe(1);
    expect(percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 90)).toBe(9.1);
    expect(percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 95)).toBeCloseTo(9.55);
    expect(percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 100)).toBe(10);
  });

  it("does not mutate the input", () => {
    const values = [3, 1, 2];
    expect(percentile(values, 50)).toBe(2);
    expect(values).toEqual([3, 1, 2]);
  });

  it("rejects an empty list and a percent outside 0–100", () => {
    expect(() => percentile([], 50)).toThrow(/at least one/);
    expect(() => percentile([1], -1)).toThrow(/0, 100/);
    expect(() => percentile([1], 101)).toThrow(/0, 100/);
    expect(() => percentile([Number.NaN], 50)).toThrow(/finite/);
  });
});

describe("summarize", () => {
  it("groups by mode and direction and treats timeout as failure", () => {
    const summary = summarize(
      [
        record({
          mode: "verified",
          direction: "1301->84532",
          outcome: "filled",
          legs: { chainClockTotalMs: 4_000 },
        }),
        record({
          mode: "instant",
          direction: "84532->1301",
          outcome: "filled",
          runId: "a",
          legs: {
            chainClockTotalMs: 2_000,
            srcToHubMs: 800,
            hubToDstMs: 1_200,
            observerTotalMs: 2_100,
            userPerceivedMs: 2_500,
          },
        }),
        record({
          mode: "instant",
          direction: "84532->1301",
          outcome: "timeout",
          runId: "b",
        }),
        record({
          mode: "instant",
          direction: "84532->1301",
          outcome: "filled",
          runId: "c",
          legs: {
            chainClockTotalMs: 4_000,
            srcToHubMs: 1_000,
            hubToDstMs: 3_000,
            observerTotalMs: 4_100,
            userPerceivedMs: 4_500,
          },
        }),
        record({
          mode: "refund",
          direction: "1301->84532",
          outcome: "refunded",
          legs: { chainClockTotalMs: 9_000 },
        }),
      ],
      { generatedAt: "2026-11-17T00:00:00.000Z", gitCommit: "abc", caveats: ["seeded"] },
    );

    expect(summary.generatedAt).toBe("2026-11-17T00:00:00.000Z");
    expect(summary.gitCommit).toBe("abc");
    expect(summary.caveats[0]).toBe("seeded");
    expect(summary.groups.map((group) => `${group.mode} ${group.direction}`)).toEqual([
      "instant 84532->1301",
      "verified 1301->84532",
      "refund 1301->84532",
    ]);

    const instant = summary.groups[0];
    expect(instant).toBeDefined();
    if (instant === undefined) return;
    expect(instant.n).toBe(3);
    expect(instant.successRate).toBeCloseTo(2 / 3);
    expect(instant.chainClockTotalMs).toEqual({
      p50: 3_000,
      p90: 3_800,
      p95: 3_900,
      max: 4_000,
      min: 2_000,
      mean: 3_000,
    });
    expect(instant.srcToHubMs.p50).toBe(900);
    expect(summary.caveats.some((caveat) => caveat.includes("instant 84532->1301"))).toBe(false);

    const verified = summary.groups[1];
    expect(verified?.n).toBe(1);
    expect(verified?.successRate).toBe(1);
    expect(verified?.srcToHubMs.p50).toBeNaN();
    expect(summary.caveats).toContain("verified 1301->84532 srcToHubMs: no samples");

    const refund = summary.groups[2];
    expect(refund?.successRate).toBe(1);
    expect(refund?.chainClockTotalMs).toMatchObject({ p50: 9_000, min: 9_000, max: 9_000, mean: 9_000 });
  });

  it("returns an empty summary with a timestamp and unknown commit", () => {
    const summary = summarize([]);
    expect(summary.groups).toEqual([]);
    expect(summary.caveats).toEqual([]);
    expect(summary.gitCommit).toBe("unknown");
    expect(summary.generatedAt).toMatch(/^\d{4}-\d{2}-\d{2}T/);
  });
});
