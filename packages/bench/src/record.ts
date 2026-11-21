import { appendFileSync, mkdirSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, resolve } from "node:path";

import type { RunRecord } from "@tandem/sdk";

import { repoRoot } from "./env.js";
import { computeLegs, type LegInput } from "./legs.js";

export type DirectionName = RunRecord["direction"];
export type DirectionFlag = "84532-1301" | "1301-84532" | "both";
export type SpokeChainId = 84532 | 1301;

export const RUN_TIMEOUT_MS = 120_000;
export const HUB_POLL_MS = 250;
export const FILL_HTTP_POLL_MS = 1_000;
export const MAX_FEE_BPS = 100;
export const DEADLINE_BUFFER_SEC = 1_200n;
export const LASNA_CHAIN_ID = 5318007;

const DIRECTIONS = new Set<DirectionName>(["84532->1301", "1301->84532"]);
const MODES = new Set<RunRecord["mode"]>(["instant", "verified", "queue-settle", "refund", "cctp-fast"]);
const OUTCOMES = new Set<RunRecord["outcome"]>(["filled", "refunded", "timeout", "error"]);
const HASH_RE = /^0x[0-9a-fA-F]{64}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TOP_KEYS = new Set([
  "runId",
  "mode",
  "direction",
  "amount",
  "orderId",
  "submittedAtMs",
  "src",
  "hub",
  "trigger",
  "dst",
  "legs",
  "outcome",
  "error",
  "benchVersion",
]);
const LEG_KEYS = new Set([
  "chainClockTotalMs",
  "srcToHubMs",
  "hubToDstMs",
  "observerTotalMs",
  "userPerceivedMs",
]);

/** A JSONL row. `src` is absent only when the run never produced a source receipt. */
export type StoredRun = Omit<RunRecord, "src"> & { src?: RunRecord["src"] };

export function expandDirections(flag: DirectionFlag, count: number): DirectionName[] {
  const forward: DirectionName = "84532->1301";
  const back: DirectionName = "1301->84532";
  if (flag === "84532-1301") return Array.from({ length: count }, () => forward);
  if (flag === "1301-84532") return Array.from({ length: count }, () => back);
  return Array.from({ length: count }, (_, index) => (index % 2 === 0 ? forward : back));
}

export function endpoints(direction: DirectionName): { src: SpokeChainId; dst: SpokeChainId } {
  if (direction === "84532->1301") return { src: 84532, dst: 1301 };
  return { src: 1301, dst: 84532 };
}

export function assertTierAmount(
  tier: "instant" | "verified",
  amount: bigint,
  bounds: { minOrder: bigint; maxOrder: bigint; instantCap: bigint },
): void {
  if (amount < bounds.minOrder || amount > bounds.maxOrder) {
    throw new Error(`amount ${amount} is outside ${bounds.minOrder}..${bounds.maxOrder}`);
  }
  if (tier === "instant" && amount > bounds.instantCap) {
    throw new Error(`instant amount ${amount} exceeds instantCap ${bounds.instantCap}`);
  }
  if (tier === "verified" && amount <= bounds.instantCap) {
    throw new Error(`verified amount ${amount} must exceed instantCap ${bounds.instantCap}`);
  }
}

export function readBenchVersion(): string {
  const raw = readFileSync(resolve(repoRoot(), "packages/bench/package.json"), "utf8");
  const parsed: unknown = JSON.parse(raw);
  if (
    typeof parsed === "object" &&
    parsed !== null &&
    "version" in parsed &&
    typeof parsed.version === "string" &&
    parsed.version.trim() !== ""
  ) {
    return parsed.version;
  }
  throw new Error("packages/bench/package.json has no version");
}

export function liveRecordsPath(): string {
  return resolve(repoRoot(), "results", "runs.jsonl");
}

export function dryRunRecordsPath(): string {
  return resolve(tmpdir(), `tandem-bench-dry-run-${process.pid}-${Date.now()}.jsonl`);
}

export function appendRunRecord(file: string, record: StoredRun): void {
  mkdirSync(dirname(file), { recursive: true });
  appendFileSync(file, `${JSON.stringify(record)}\n`, "utf8");
}

export function redactSecrets(message: string, secrets: readonly string[]): string {
  let out = message;
  for (const secret of secrets) {
    const trimmed = secret.trim();
    if (trimmed.length === 0) continue;
    out = out.split(trimmed).join("[redacted]");
    const bare = trimmed.startsWith("0x") || trimmed.startsWith("0X") ? trimmed.slice(2) : trimmed;
    if (bare.length > 0) out = out.split(bare).join("[redacted]");
  }
  return out;
}

export function oneLine(message: string): string {
  const flat = message.replace(/\s+/g, " ").trim();
  if (flat.length <= 500) return flat;
  return `${flat.slice(0, 497)}...`;
}

export function errorText(error: unknown): string {
  if (typeof error === "object" && error !== null && "shortMessage" in error) {
    const shortMessage = error.shortMessage;
    if (typeof shortMessage === "string" && shortMessage.trim() !== "") return shortMessage;
  }
  if (error instanceof Error && error.message.trim() !== "") return error.message;
  return "request failed";
}

export function validateRunJsonl(text: string): string[] {
  const errors: string[] = [];
  const lines = text.split(/\n/);
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index];
    if (line === undefined || line.trim() === "") continue;
    let parsed: unknown;
    try {
      parsed = JSON.parse(line);
    } catch {
      errors.push(`line ${index + 1} is not JSON`);
      continue;
    }
    for (const error of validateRunRecord(parsed)) errors.push(`line ${index + 1}: ${error}`);
  }
  return errors;
}

export function validateRunRecord(value: unknown): string[] {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return ["not an object"];
  const row = value as Record<string, unknown>;
  const errors: string[] = [];
  for (const key of Object.keys(row)) {
    if (!TOP_KEYS.has(key)) errors.push(`unknown field ${key}`);
  }
  if (typeof row.runId !== "string" || !UUID_RE.test(row.runId)) errors.push("runId is not a uuid");
  if (typeof row.mode !== "string" || !MODES.has(row.mode as RunRecord["mode"])) errors.push("mode is invalid");
  if (typeof row.direction !== "string" || !DIRECTIONS.has(row.direction as DirectionName)) {
    errors.push("direction is invalid");
  }
  if (typeof row.amount !== "string" || !/^[1-9]\d*$/.test(row.amount)) errors.push("amount is invalid");
  if (typeof row.submittedAtMs !== "number" || !Number.isSafeInteger(row.submittedAtMs)) {
    errors.push("submittedAtMs is invalid");
  }
  if (typeof row.outcome !== "string" || !OUTCOMES.has(row.outcome as RunRecord["outcome"])) {
    errors.push("outcome is invalid");
  }
  if (typeof row.benchVersion !== "string" || row.benchVersion.trim() === "") {
    errors.push("benchVersion is empty");
  }
  if (row.orderId !== undefined && !isHash(row.orderId)) errors.push("orderId is invalid");
  if (row.error !== undefined && (typeof row.error !== "string" || row.error.trim() === "")) {
    errors.push("error is invalid");
  }

  const outcome = row.outcome;
  const src = parseEndpoint(row.src, "src", errors);
  const dst = row.dst === undefined ? undefined : parseEndpoint(row.dst, "dst", errors);
  const hub = parseHub(row.hub, errors);
  const trigger = row.trigger === undefined ? undefined : parseTrigger(row.trigger, errors);
  const legs = parseLegs(row.legs, errors);

  if (outcome === "filled") {
    if (src === undefined) errors.push("filled run is missing src");
    if (dst === undefined) errors.push("filled run is missing dst");
    if (!isHash(row.orderId)) errors.push("filled run is missing orderId");
  } else if (row.error === undefined) {
    errors.push(`${String(outcome)} run is missing error`);
  }
  if (outcome !== "filled" && outcome !== "timeout" && outcome !== "error" && outcome !== "refunded") {
    return errors;
  }

  if (src === undefined) {
    if (legs !== undefined && Object.keys(legs).length > 0) errors.push("legs are set without src");
  } else if (
    hub !== undefined &&
    legs !== undefined &&
    typeof row.mode === "string" &&
    MODES.has(row.mode as RunRecord["mode"]) &&
    typeof row.submittedAtMs === "number"
  ) {
    const expected = computeLegs({
      mode: row.mode as RunRecord["mode"],
      submittedAtMs: row.submittedAtMs,
      src,
      hub,
      ...(dst === undefined ? {} : { dst }),
      ...(trigger === undefined ? {} : { trigger }),
    });
    if (!sameLegs(legs, expected)) {
      errors.push(`legs ${JSON.stringify(legs)} != ${JSON.stringify(expected)}`);
    }
  }

  if (typeof row.direction === "string" && DIRECTIONS.has(row.direction as DirectionName)) {
    const ends = endpoints(row.direction as DirectionName);
    if (src !== undefined && src.chainId !== ends.src) errors.push("src chain does not match direction");
    if (dst !== undefined && dst.chainId !== ends.dst) errors.push("dst chain does not match direction");
  }
  return errors;
}

function sameLegs(actual: RunRecord["legs"], expected: RunRecord["legs"]): boolean {
  for (const key of LEG_KEYS) {
    if (actual[key as keyof RunRecord["legs"]] !== expected[key as keyof RunRecord["legs"]]) return false;
  }
  return true;
}

function parseEndpoint(
  value: unknown,
  label: string,
  errors: string[],
): { chainId: number; blockTimestampMs: number; observedAtMs: number } | undefined {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    if (value !== undefined) errors.push(`${label} is invalid`);
    return undefined;
  }
  const row = value as Record<string, unknown>;
  const chainId = row.chainId;
  const txHash = row.txHash;
  const blockNumber = row.blockNumber;
  const blockTimestampMs = row.blockTimestampMs;
  const observedAtMs = row.observedAtMs;
  if (
    typeof chainId !== "number" ||
    !Number.isSafeInteger(chainId) ||
    !isHash(txHash) ||
    typeof blockNumber !== "number" ||
    !Number.isSafeInteger(blockNumber) ||
    blockNumber < 0 ||
    typeof blockTimestampMs !== "number" ||
    !Number.isSafeInteger(blockTimestampMs) ||
    typeof observedAtMs !== "number" ||
    !Number.isSafeInteger(observedAtMs)
  ) {
    errors.push(`${label} fields are invalid`);
    return undefined;
  }
  return { chainId, blockTimestampMs, observedAtMs };
}

function parseHub(value: unknown, errors: string[]): LegInput["hub"] | undefined {
  if (!Array.isArray(value)) {
    errors.push("hub is not a list");
    return undefined;
  }
  const hub: { blockTimestampMs: number; event: string }[] = [];
  for (const entry of value) {
    if (typeof entry !== "object" || entry === null || Array.isArray(entry)) {
      errors.push("hub entry is invalid");
      return undefined;
    }
    const row = entry as Record<string, unknown>;
    if (
      !isHash(row.txHash) ||
      typeof row.blockNumber !== "number" ||
      !Number.isSafeInteger(row.blockNumber) ||
      typeof row.blockTimestampMs !== "number" ||
      !Number.isSafeInteger(row.blockTimestampMs) ||
      typeof row.observedAtMs !== "number" ||
      !Number.isSafeInteger(row.observedAtMs) ||
      typeof row.event !== "string" ||
      row.event.trim() === ""
    ) {
      errors.push("hub entry fields are invalid");
      return undefined;
    }
    hub.push({ blockTimestampMs: row.blockTimestampMs, event: row.event });
  }
  return hub;
}

function parseTrigger(value: unknown, errors: string[]): { blockTimestampMs: number } | undefined {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    errors.push("trigger is invalid");
    return undefined;
  }
  const row = value as Record<string, unknown>;
  if (
    typeof row.chainId !== "number" ||
    !isHash(row.txHash) ||
    typeof row.blockTimestampMs !== "number" ||
    !Number.isSafeInteger(row.blockTimestampMs)
  ) {
    errors.push("trigger fields are invalid");
    return undefined;
  }
  return { blockTimestampMs: row.blockTimestampMs };
}

function parseLegs(value: unknown, errors: string[]): RunRecord["legs"] | undefined {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    errors.push("legs is invalid");
    return undefined;
  }
  const row = value as Record<string, unknown>;
  for (const key of Object.keys(row)) {
    if (!LEG_KEYS.has(key)) errors.push(`unknown leg ${key}`);
  }
  const legs: RunRecord["legs"] = {};
  for (const key of LEG_KEYS) {
    const item = row[key];
    if (item === undefined) continue;
    if (typeof item !== "number" || !Number.isSafeInteger(item)) {
      errors.push(`${key} is invalid`);
      return undefined;
    }
    legs[key as keyof RunRecord["legs"]] = item;
  }
  return legs;
}

function isHash(value: unknown): value is `0x${string}` {
  return typeof value === "string" && HASH_RE.test(value);
}
