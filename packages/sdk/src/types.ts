import type { Address } from "viem";

/** Hub-side lifecycle. Ordinals match `OrderStatus` in `TandemTypes.sol`. */
export enum OrderStatus {
  None = 0,
  AwaitingConfirm = 1,
  Queued = 2,
  FillPending = 3,
  Filled = 4,
  VoidPending = 5,
  RefundPending = 6,
  Refunded = 7,
  Orphaned = 8,
}

export enum Tier {
  Instant = 0,
  Verified = 1,
}

/** Last non-success reason. Ordinals match `Reason` in `TandemTypes.sol`. */
export enum Reason {
  None = 0,
  InvalidRoute = 1,
  AmountOutOfBounds = 2,
  DeadlineTooSoon = 3,
  FeeTooHigh = 4,
  Expired = 5,
  HubPaused = 6,
  UserRequested = 7,
  TransferFailed = 8,
  ConfirmFailed = 9,
  InsufficientLiquidity = 10,
}

/** Spoke-side status for orders opened on this chain. */
export enum SourceStatus {
  None = 0,
  Open = 1,
  Refunded = 2,
  Settled = 3,
}

/** Spoke-side status for orders delivered to this chain. */
export enum DestStatus {
  None = 0,
  Filled = 1,
  Voided = 2,
}

export enum AckStatus {
  None = 0,
  AlreadyFilled = 1,
  AlreadyVoided = 2,
}

/**
 * Field order matches `struct HubParams` in `contracts/src/types/TandemTypes.sol`.
 * Every Solidity uint is a `bigint` here.
 */
export const HUB_PARAM_FIELDS = [
  "minOrder",
  "maxOrder",
  "instantCap",
  "flatFee",
  "baseFeeBps",
  "imbalanceSlopeBps",
  "rebateBps",
  "minFeeBps",
  "maxFeeBpsCap",
  "minDeadlineBuffer",
  "retryAfter",
  "maxDrainPerReact",
  "cronSweepBatch",
  "gasFill",
  "gasVoid",
  "gasConfirm",
  "gasRefund",
  "gasRelease",
  "gasSettle",
] as const;

export type HubParamField = (typeof HUB_PARAM_FIELDS)[number];

export type HubParams = {
  [K in HubParamField]: bigint;
};

export type ChainLedger = {
  spoke: Address;
  active: boolean;
  paused: boolean;
  weightBps: bigint;
  poolBalance: bigint;
  reserved: bigint;
  escrow: bigint;
  lastObservedBalance: bigint;
  lastObservedBlock: bigint;
  lastObservedLogIndex: bigint;
};

export type Order = {
  srcChainId: bigint;
  dstChainId: bigint;
  status: OrderStatus;
  tier: Tier;
  attempts: bigint;
  reason: Reason;
  reservationActive: boolean;
  unescrowed: boolean;
  maxFeeBps: bigint;
  feeBps: bigint;
  sender: Address;
  recipient: Address;
  amount: bigint;
  amountOut: bigint;
  deadline: bigint;
  openedAtMs: bigint;
  filledAtMs: bigint;
  acceptedAt: bigint;
  lastActionAt: bigint;
  completedAt: bigint;
  /** `uint256` in the Solidity struct (`LogRecord.txHash`), not `bytes32`. */
  openTxHash: bigint;
  fillTxHash: bigint;
  refundTxHash: bigint;
};

export type Quote = {
  feeBps: bigint;
  fee: bigint;
  amountOut: bigint;
  tier: Tier;
  fillableNow: boolean;
  queueLength: bigint;
  destinationAvailable: bigint;
};

/** One JSONL row from `results/runs.jsonl` (PRD §12.4). Amounts are decimal strings. */
export type RunRecord = {
  runId: string;
  mode: "instant" | "verified" | "queue-settle" | "refund" | "cctp-fast";
  direction: "84532->1301" | "1301->84532";
  amount: string;
  orderId?: `0x${string}`;
  submittedAtMs: number;
  src: {
    chainId: number;
    txHash: `0x${string}`;
    blockNumber: number;
    blockTimestampMs: number;
    observedAtMs: number;
  };
  hub: {
    txHash: `0x${string}`;
    blockNumber: number;
    blockTimestampMs: number;
    observedAtMs: number;
    event: string;
  }[];
  trigger?: {
    chainId: number;
    txHash: `0x${string}`;
    blockTimestampMs: number;
  };
  dst?: {
    chainId: number;
    txHash: `0x${string}`;
    blockNumber: number;
    blockTimestampMs: number;
    observedAtMs: number;
  };
  legs: {
    chainClockTotalMs?: number;
    srcToHubMs?: number;
    hubToDstMs?: number;
    observerTotalMs?: number;
    userPerceivedMs?: number;
  };
  outcome: "filled" | "refunded" | "timeout" | "error";
  error?: string;
  benchVersion: string;
};

/** `{p50,p90,p95,max,min,mean}` block on each latency series in `Summary`. */
export type SummaryDistribution = {
  p50: number;
  p90: number;
  p95: number;
  max: number;
  min: number;
  mean: number;
};

export type SummaryGroup = {
  mode: RunRecord["mode"];
  direction: RunRecord["direction"];
  n: number;
  successRate: number;
  chainClockTotalMs: SummaryDistribution;
  srcToHubMs: SummaryDistribution;
  hubToDstMs: SummaryDistribution;
  observerTotalMs: SummaryDistribution;
  userPerceivedMs: SummaryDistribution;
};

/** `results/summary.json` (PRD §12.4). */
export type Summary = {
  generatedAt: string;
  gitCommit: string;
  groups: SummaryGroup[];
  caveats: string[];
};
