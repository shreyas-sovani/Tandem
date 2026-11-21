import type { DirectionFlag } from "./record.js";

export type RunArgs = {
  direction: DirectionFlag;
  count: number;
  amount: bigint;
  tier: "instant" | "verified";
  intervalMs: number;
  dryRun: boolean;
};

export type SetupArgs = {
  dryRun: boolean;
};

const DIRECTIONS = new Set<DirectionFlag>(["84532-1301", "1301-84532", "both"]);
const TIERS = new Set(["instant", "verified"]);

export function parseSetupArgs(args: readonly string[]): SetupArgs | { error: string } {
  const parsed = take(args, { value: [], boolean: ["--dry-run"] });
  if ("error" in parsed) return { error: `bench setup: ${parsed.error}` };
  return { dryRun: parsed.flags["--dry-run"] === true };
}

export function parseRunArgs(args: readonly string[]): RunArgs | { error: string } {
  const parsed = take(args, {
    value: ["--direction", "--count", "--amount", "--tier", "--interval-ms"],
    boolean: ["--dry-run"],
  });
  if ("error" in parsed) return { error: `bench run: ${parsed.error}` };
  const direction = parsed.flags["--direction"];
  const countText = parsed.flags["--count"];
  const amountText = parsed.flags["--amount"];
  const tier = parsed.flags["--tier"];
  if (direction === undefined) return { error: "bench run: missing --direction" };
  if (countText === undefined) return { error: "bench run: missing --count" };
  if (amountText === undefined) return { error: "bench run: missing --amount" };
  if (tier === undefined) return { error: "bench run: missing --tier" };
  if (typeof direction !== "string" || !DIRECTIONS.has(direction as DirectionFlag)) {
    return { error: "bench run: --direction must be 84532-1301, 1301-84532, or both" };
  }
  if (typeof countText !== "string" || !/^[1-9]\d*$/.test(countText)) {
    return { error: "bench run: --count must be a positive integer" };
  }
  const count = Number(countText);
  if (!Number.isSafeInteger(count)) return { error: "bench run: --count is too large" };
  if (typeof amountText !== "string" || !/^[1-9]\d*$/.test(amountText)) {
    return { error: "bench run: --amount must be a positive integer" };
  }
  if (typeof tier !== "string" || !TIERS.has(tier)) {
    return { error: "bench run: --tier must be instant or verified" };
  }
  const intervalText = parsed.flags["--interval-ms"];
  const intervalMs = intervalText === undefined ? 3000 : Number(intervalText);
  if (
    intervalText !== undefined &&
    (typeof intervalText !== "string" || !/^(0|[1-9]\d*)$/.test(intervalText) || !Number.isSafeInteger(intervalMs))
  ) {
    return { error: "bench run: --interval-ms must be a non-negative integer" };
  }
  return {
    direction: direction as DirectionFlag,
    count,
    amount: BigInt(amountText),
    tier: tier as "instant" | "verified",
    intervalMs,
    dryRun: parsed.flags["--dry-run"] === true,
  };
}

function take(
  args: readonly string[],
  spec: { value: readonly string[]; boolean: readonly string[] },
): { flags: Record<string, string | true> } | { error: string } {
  const flags: Record<string, string | true> = {};
  const valueFlags = new Set(spec.value);
  const booleanFlags = new Set(spec.boolean);
  for (let index = 0; index < args.length; index += 1) {
    const token = args[index];
    if (token === undefined || !token.startsWith("--")) return { error: `unknown argument ${String(token)}` };
    if (booleanFlags.has(token)) {
      if (flags[token] !== undefined) return { error: `duplicate ${token}` };
      flags[token] = true;
      continue;
    }
    if (!valueFlags.has(token)) return { error: `unknown argument ${token}` };
    if (flags[token] !== undefined) return { error: `duplicate ${token}` };
    const value = args[index + 1];
    if (value === undefined || value.startsWith("--")) return { error: `${token} needs a value` };
    flags[token] = value;
    index += 1;
  }
  return { flags };
}
