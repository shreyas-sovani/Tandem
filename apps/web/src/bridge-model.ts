import { isAddress, parseUnits } from "viem";

/** Quote card refresh. PRD §12.5. */
export const QUOTE_REFRESH_MS = 3_000;

/** Hub `retryAfter` default. Poke appears after a fill has sat this long. */
export const RETRY_AFTER_MS = 30_000;

/** Spoke `minDeadlineBuffer` default, in seconds. */
export const MIN_DEADLINE_BUFFER_SEC = 120;

/** PRD §12.5 default deadline. */
export const DEFAULT_DEADLINE_MINUTES = 15;

/** Product cap for the default max fee. The spoke itself allows up to 10_000. */
export const MAX_FEE_CAP_BPS = 100n;

export const FEE_BUFFER_BPS = 20n;

const BPS = 10_000n;
const ZERO_ADDRESS = "0x0000000000000000000000000000000000000000";

export type SamplePath = "fill" | "queue" | "refund" | "stuck";

export type RunMode = "fill" | "queue" | "refund" | "stuck";

export type FollowUp = "liquidity" | "refund" | "poke";

export type Phase = "running" | "queued" | "stuck" | "filled" | "refunded";

export type StepKind =
  | "source"
  | "hub"
  | "reconfirm"
  | "fill"
  | "destination"
  | "liquidity"
  | "refund"
  | "return"
  | "poke";

export type ChainRole = "src" | "dst" | "hub";

export type ScriptStep = {
  delayMs: number;
  kind: StepKind;
  label: string;
  chain: ChainRole;
};

export type BlockReason =
  | "wrong-network"
  | "hub-paused"
  | "route-paused"
  | "amount-outside"
  | "missing-recipient"
  | "fee-below-quote"
  | "deadline-too-soon"
  | "deadline-invalid"
  | "max-fee-invalid"
  | "needs-approval"
  | "needs-wallet"
  | "rpc-unconfirmed"
  | "flow-unpublished";

export type GateInput = {
  /** Sample mode, or a deployment that includes the spoke to call. */
  flowPublished: boolean;
  needsWallet: boolean;
  wrongNetwork: boolean;
  hubPaused: boolean;
  routePaused: boolean;
  rpcUnconfirmed: boolean;
  amount: bigint | null;
  minOrder: bigint;
  maxOrder: bigint;
  recipientOk: boolean;
  maxFeeBps: bigint | null;
  quoteFeeBps: bigint | null;
  minutes: number | null;
  minDeadlineBufferSec: number;
  approvedAmount: bigint;
};

type QuoteSeed<TierKind extends number> = {
  feeBps: bigint;
  fee: bigint;
  amountOut: bigint;
  tier: TierKind;
  fillableNow: boolean;
  queueLength: bigint;
  destinationAvailable: bigint;
};

const SAMPLE_DIGIT: Record<StepKind, string> = {
  source: "1",
  hub: "2",
  reconfirm: "3",
  fill: "4",
  destination: "5",
  liquidity: "6",
  refund: "7",
  return: "8",
  poke: "9",
};

export function defaultMaxFeeBps(feeBps: bigint): bigint {
  const buffered = feeBps + FEE_BUFFER_BPS;
  return buffered > MAX_FEE_CAP_BPS ? MAX_FEE_CAP_BPS : buffered;
}

/** Scale a fixture quote onto another amount. The seed amount returns the seed object. */
export function scaleQuote<TierKind extends number>(input: {
  seed: QuoteSeed<TierKind>;
  amount: bigint;
  seedAmount: bigint;
  instantCap: bigint;
  destinationAvailable: bigint;
  instantTier: TierKind;
  verifiedTier: TierKind;
}): QuoteSeed<TierKind> {
  const { seed, amount, seedAmount, instantCap, destinationAvailable, instantTier, verifiedTier } =
    input;
  if (amount === seedAmount && destinationAvailable === seed.destinationAvailable) return seed;
  const fee = (amount * seed.feeBps) / BPS;
  const amountOut = amount > fee ? amount - fee : 0n;
  const fillableNow =
    amountOut > 0n && destinationAvailable >= amountOut && seed.queueLength === 0n;
  return {
    feeBps: seed.feeBps,
    fee,
    amountOut,
    tier: amount > instantCap ? verifiedTier : instantTier,
    fillableNow,
    queueLength: seed.queueLength,
    destinationAvailable,
  };
}

/** Position this order would take. Null when the quote can fill now. */
export function queuePosition(quote: { fillableNow: boolean; queueLength: bigint }): bigint | null {
  if (quote.fillableNow) return null;
  return quote.queueLength + 1n;
}

export function runMode(path: SamplePath, fillable: boolean): RunMode {
  if (path === "refund") return "refund";
  if (path === "queue" || !fillable) return "queue";
  if (path === "stuck") return "stuck";
  return "fill";
}

export function parseTusdcInput(value: string): bigint | null {
  const trimmed = value.trim();
  if (trimmed.length === 0 || trimmed.length > 24) return null;
  if (!/^\d+(\.\d{1,6})?$/.test(trimmed)) return null;
  try {
    return parseUnits(trimmed, 6);
  } catch {
    return null;
  }
}

export function parseMinutes(value: string): number | null {
  const trimmed = value.trim();
  if (!/^\d+$/.test(trimmed) || trimmed.length > 5) return null;
  const minutes = Number(trimmed);
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 7 * 24 * 60) return null;
  return minutes;
}

/** Null when the field is empty or above the spoke's 10_000 bps revert. */
export function parseBps(value: string): bigint | null {
  const trimmed = value.trim();
  if (!/^\d+$/.test(trimmed) || trimmed.length > 5) return null;
  const bps = BigInt(trimmed);
  if (bps > BPS) return null;
  return bps;
}

export function usableRecipient(value: string): `0x${string}` | null {
  const trimmed = value.trim();
  if (!isAddress(trimmed)) return null;
  if (trimmed.toLowerCase() === ZERO_ADDRESS) return null;
  return trimmed;
}

export function bridgeGate(input: GateInput): { approve: BlockReason[]; bridge: BlockReason[] } {
  const shared: BlockReason[] = [];
  if (!input.flowPublished) shared.push("flow-unpublished");
  if (input.needsWallet) shared.push("needs-wallet");
  if (input.rpcUnconfirmed) shared.push("rpc-unconfirmed");
  if (input.wrongNetwork) shared.push("wrong-network");
  if (input.hubPaused) shared.push("hub-paused");
  if (input.routePaused) shared.push("route-paused");
  if (input.amount === null || input.amount < input.minOrder || input.amount > input.maxOrder) {
    shared.push("amount-outside");
  }
  if (!input.recipientOk) shared.push("missing-recipient");
  if (input.maxFeeBps === null) shared.push("max-fee-invalid");
  else if (input.quoteFeeBps !== null && input.maxFeeBps < input.quoteFeeBps) {
    shared.push("fee-below-quote");
  }
  if (input.minutes === null) shared.push("deadline-invalid");
  else if (input.minutes * 60 < input.minDeadlineBufferSec) shared.push("deadline-too-soon");

  const bridge = [...shared];
  if (input.amount !== null && input.approvedAmount < input.amount) bridge.push("needs-approval");
  return { approve: shared, bridge };
}

export function openingScript(mode: RunMode, verified: boolean): ScriptStep[] {
  const steps: ScriptStep[] = [
    step(400, "source", "Source confirmed", "src"),
    step(900, "hub", "Reactive accepted", "hub"),
  ];
  if (mode === "queue" || mode === "refund") return steps;
  let at = 1_400;
  if (verified) {
    steps.push(step(at, "reconfirm", "Source re-confirmed", "src"));
    at += 600;
  }
  steps.push(step(at, "fill", "Fill requested", "hub"));
  at += 700;
  if (mode === "fill") steps.push(step(at, "destination", "Destination paid", "dst"));
  return steps;
}

export function followUpScript(action: FollowUp, verified: boolean): ScriptStep[] {
  if (action === "refund") {
    return [
      step(0, "refund", "Refund requested", "src"),
      step(700, "return", "Deposit returned", "src"),
    ];
  }
  if (action === "poke") {
    return [
      step(0, "poke", "Poke sent", "src"),
      step(700, "destination", "Destination paid", "dst"),
    ];
  }
  const steps: ScriptStep[] = [step(0, "liquidity", "Liquidity arrived", "dst")];
  let at = 500;
  if (verified) {
    steps.push(step(at, "reconfirm", "Source re-confirmed", "src"));
    at += 500;
  }
  steps.push(step(at, "fill", "Fill requested", "hub"));
  at += 600;
  steps.push(step(at, "destination", "Destination paid", "dst"));
  return steps;
}

export function phaseAfter(kind: StepKind, mode: RunMode): Phase {
  if (kind === "destination") return "filled";
  if (kind === "return") return "refunded";
  if (kind === "hub" && (mode === "queue" || mode === "refund")) return "queued";
  if (kind === "fill" && mode === "stuck") return "stuck";
  if (kind === "liquidity") return "queued";
  return "running";
}

/**
 * "Filled" is withheld until a destination step is actually in the timeline.
 * A phase flag on its own is not enough.
 */
export function outcomeLabel(phase: Phase, steps: readonly { kind: StepKind }[]): string {
  const paid = steps.some((item) => item.kind === "destination");
  if (phase === "filled" && paid) return "Filled";
  if (phase === "refunded") return "Refunded";
  if (phase === "queued") return "Queued";
  if (phase === "stuck") return "Stuck";
  return "In flight";
}

export function refundReady(nowMs: number, deadlineSec: number): boolean {
  return Math.floor(nowMs / 1000) > deadlineSec;
}

export function pokeReady(nowMs: number, sinceMs: number, retryAfterMs = RETRY_AFTER_MS): boolean {
  return nowMs - sinceMs >= retryAfterMs;
}

/** Repeating digit so a sample hash cannot be mistaken for a mined transaction. */
export function sampleHash(kind: StepKind): `0x${string}` {
  return `0x${SAMPLE_DIGIT[kind].repeat(64)}` as `0x${string}`;
}

export function readSummaryEta(
  body: unknown,
  direction: string,
  mode: string,
): { p50: number; n: number } | null {
  if (typeof body !== "object" || body === null || !("groups" in body)) return null;
  const groups = body.groups;
  if (!Array.isArray(groups)) return null;
  for (const group of groups) {
    if (typeof group !== "object" || group === null) continue;
    if (
      !("mode" in group) ||
      !("direction" in group) ||
      !("n" in group) ||
      !("chainClockTotalMs" in group)
    ) {
      continue;
    }
    if (group.mode !== mode || group.direction !== direction) continue;
    const clock = group.chainClockTotalMs;
    if (typeof clock !== "object" || clock === null || !("p50" in clock)) continue;
    const p50 = clock.p50;
    const n = group.n;
    if (typeof p50 !== "number" || !Number.isFinite(p50)) continue;
    if (typeof n !== "number" || !Number.isFinite(n)) continue;
    return { p50, n };
  }
  return null;
}

function step(delayMs: number, kind: StepKind, label: string, chain: ChainRole): ScriptStep {
  return { delayMs, kind, label, chain };
}

export type ChainTx = {
  kind: StepKind;
  label: string;
  chain: ChainRole;
  txHash: `0x${string}`;
};

const HUB_EVENTS: Record<string, { kind: StepKind; label: string; chain: ChainRole }> = {
  OrderAccepted: { kind: "hub", label: "Reactive accepted", chain: "hub" },
  OrderQueued: { kind: "hub", label: "Reactive accepted", chain: "hub" },
  ConfirmRequested: { kind: "reconfirm", label: "Confirmation requested", chain: "hub" },
  FillRequested: { kind: "fill", label: "Fill requested", chain: "hub" },
  RefundIssued: { kind: "return", label: "Deposit returned", chain: "hub" },
};

/** Map hub logs for one order into timeline steps. `queued` is true when the hub queued it. */
export function stepsFromHubEvents(
  logs: readonly { eventName: string; transactionHash: `0x${string}` }[],
): { steps: ChainTx[]; queued: boolean } {
  const steps: ChainTx[] = [];
  const seen = new Set<string>();
  let queued = false;
  for (const log of logs) {
    if (log.eventName === "OrderQueued") queued = true;
    const mapped = HUB_EVENTS[log.eventName];
    if (!mapped) continue;
    const key = `${mapped.kind}:${log.transactionHash}`;
    if (seen.has(key)) continue;
    seen.add(key);
    steps.push({ ...mapped, txHash: log.transactionHash });
  }
  return { steps, queued };
}
