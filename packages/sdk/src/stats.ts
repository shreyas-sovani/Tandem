import type { RunRecord, Summary, SummaryDistribution } from "./types.js";

const MODE_ORDER = ["instant", "verified", "queue-settle", "refund", "cctp-fast"] as const;
const DIRECTION_ORDER = ["84532->1301", "1301->84532"] as const;

type Leg =
  | "chainClockTotalMs"
  | "srcToHubMs"
  | "hubToDstMs"
  | "observerTotalMs"
  | "userPerceivedMs";

export type SummarizeOptions = {
  /** ISO-8601 timestamp. Defaults to the time of the call. */
  generatedAt?: string;
  /** Defaults to `"unknown"` when the caller has not resolved a commit. */
  gitCommit?: string;
  caveats?: readonly string[];
};

/**
 * Hyndman–Fan type 7 percentile (linear interpolation; the numpy / R default).
 * `p` is a percent in `[0, 100]`. `p = 0` is the minimum and `p = 100` is the maximum.
 * An empty list throws.
 */
export function percentile(values: readonly number[], p: number): number {
  if (!Number.isFinite(p) || p < 0 || p > 100) {
    throw new Error(`percentile expects p in [0, 100], got ${String(p)}`);
  }
  if (values.length === 0) {
    throw new Error("percentile requires at least one value");
  }
  for (const value of values) {
    if (!Number.isFinite(value)) {
      throw new Error("percentile values must be finite numbers");
    }
  }
  const sorted = values.slice().sort((left, right) => left - right);
  const first = sorted[0];
  if (first === undefined) throw new Error("percentile requires at least one value");
  if (sorted.length === 1) return first;

  const rank = (p / 100) * (sorted.length - 1);
  const lowerIndex = Math.floor(rank);
  const upperIndex = Math.ceil(rank);
  const lower = sorted[lowerIndex];
  const upper = sorted[upperIndex];
  if (lower === undefined || upper === undefined) {
    throw new Error("percentile index out of range");
  }
  if (lowerIndex === upperIndex) return lower;
  return lower + (upper - lower) * (rank - lowerIndex);
}

/**
 * Group `records` by mode and direction into a PRD §12.4 `Summary`.
 *
 * `successRate` is a fraction in `[0, 1]`. A run succeeds when `outcome` is
 * `"filled"` or `"refunded"` (PRD §6.5). `"timeout"` and `"error"` count as failures (M7).
 * Each latency series uses the finite samples present on the records. A series with no
 * samples is `NaN` on every stat and adds a caveat.
 */
export function summarize(records: readonly RunRecord[], options?: SummarizeOptions): Summary {
  const buckets = new Map<string, RunRecord[]>();
  for (const record of records) {
    const key = `${record.mode}|${record.direction}`;
    const bucket = buckets.get(key);
    if (bucket === undefined) buckets.set(key, [record]);
    else bucket.push(record);
  }

  const caveats = [...(options?.caveats ?? [])];
  const groups = [];
  for (const mode of MODE_ORDER) {
    for (const direction of DIRECTION_ORDER) {
      const rows = buckets.get(`${mode}|${direction}`);
      if (rows === undefined || rows.length === 0) continue;
      groups.push(summarizeGroup(mode, direction, rows, caveats));
    }
  }

  return {
    generatedAt: options?.generatedAt ?? new Date().toISOString(),
    gitCommit: options?.gitCommit ?? "unknown",
    groups,
    caveats,
  };
}

function summarizeGroup(
  mode: RunRecord["mode"],
  direction: RunRecord["direction"],
  rows: readonly RunRecord[],
  caveats: string[],
): Summary["groups"][number] {
  let successes = 0;
  for (const row of rows) {
    if (row.outcome === "filled" || row.outcome === "refunded") successes += 1;
  }
  return {
    mode,
    direction,
    n: rows.length,
    successRate: successes / rows.length,
    chainClockTotalMs: series(rows, mode, direction, "chainClockTotalMs", caveats),
    srcToHubMs: series(rows, mode, direction, "srcToHubMs", caveats),
    hubToDstMs: series(rows, mode, direction, "hubToDstMs", caveats),
    observerTotalMs: series(rows, mode, direction, "observerTotalMs", caveats),
    userPerceivedMs: series(rows, mode, direction, "userPerceivedMs", caveats),
  };
}

function series(
  rows: readonly RunRecord[],
  mode: RunRecord["mode"],
  direction: RunRecord["direction"],
  leg: Leg,
  caveats: string[],
): SummaryDistribution {
  const values: number[] = [];
  for (const row of rows) {
    const value = row.legs[leg];
    if (value === undefined) continue;
    if (!Number.isFinite(value)) {
      throw new Error(`${mode} ${direction} ${leg} must be a finite number`);
    }
    values.push(value);
  }
  if (values.length === 0) {
    caveats.push(`${mode} ${direction} ${leg}: no samples`);
    return {
      p50: Number.NaN,
      p90: Number.NaN,
      p95: Number.NaN,
      max: Number.NaN,
      min: Number.NaN,
      mean: Number.NaN,
    };
  }
  let min = values[0] ?? 0;
  let max = min;
  let sum = 0;
  for (const value of values) {
    if (value < min) min = value;
    if (value > max) max = value;
    sum += value;
  }
  return {
    p50: percentile(values, 50),
    p90: percentile(values, 90),
    p95: percentile(values, 95),
    max,
    min,
    mean: sum / values.length,
  };
}
