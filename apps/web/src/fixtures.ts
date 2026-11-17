import { baseSepolia, unichainSepolia, Tier, type Quote } from "@tandem/sdk";

import { scaleQuote } from "./bridge-model";
import { sampleBaseLedger, sampleUniLedger } from "./pool-sample";

export {
  SAMPLE_FEE_PARAMS,
  SAMPLE_PENDING_WITHDRAWAL_ASSETS,
  SAMPLE_TOTAL_SHARES,
  SAMPLE_WEIGHT_BPS,
} from "./pool-sample";

/** 10 tUSDC, the sample size shown on the bridge desk. */
export const MOCK_AMOUNT = 10_000_000n;

/** Spoke and hub order bounds from TandemDefaults. */
export const MOCK_MIN_ORDER = 1_000_000n;
export const MOCK_MAX_ORDER = 200_000_000n;

/** Amounts above this are the Verified tier. The hub uses a strict greater-than. */
export const MOCK_INSTANT_CAP = 25_000_000n;

/**
 * Destination inventory below the 10 tUSDC sample, so the queue and refund
 * paths queue without leaving the order bounds.
 */
export const MOCK_THIN_AVAILABLE = 1_000_000n;

/** Repeating address. A sample recipient, not a connected wallet. */
export const SAMPLE_RECIPIENT = "0x1111111111111111111111111111111111111111" as const;

/**
 * Stand-in p50 figures until `summary.json` exists.
 * The desk labels these as fixtures. They are not measurements.
 */
const SAMPLE_ETA_INSTANT_MS = 2_100;
const SAMPLE_ETA_VERIFIED_MS = 4_400;
const SAMPLE_ETA_QUEUE_MS = 2_800;

const baseToUni = {
  feeBps: 12n,
  fee: 12_000n,
  amountOut: 9_988_000n,
  tier: Tier.Instant,
  fillableNow: true,
  queueLength: 0n,
  destinationAvailable: 250_000_000n,
} satisfies Quote;

const uniToBase = {
  feeBps: 35n,
  fee: 35_000n,
  amountOut: 9_965_000n,
  tier: Tier.Instant,
  fillableNow: true,
  queueLength: 0n,
  destinationAvailable: 80_000_000n,
} satisfies Quote;

export type MockLiquidity = "posted" | "thin";

export function mockQuote(
  srcChainId: number,
  amount: bigint = MOCK_AMOUNT,
  liquidity: MockLiquidity = "posted",
): Quote {
  const posted = srcChainId === unichainSepolia.id ? uniToBase : baseToUni;
  const destinationAvailable =
    liquidity === "thin" ? MOCK_THIN_AVAILABLE : posted.destinationAvailable;
  return scaleQuote({
    seed: posted,
    amount,
    seedAmount: MOCK_AMOUNT,
    instantCap: MOCK_INSTANT_CAP,
    destinationAvailable,
    instantTier: Tier.Instant,
    verifiedTier: Tier.Verified,
  });
}

export function mockEtaMs(quote: Quote): number {
  if (!quote.fillableNow) return SAMPLE_ETA_QUEUE_MS;
  if (quote.tier === Tier.Verified) return SAMPLE_ETA_VERIFIED_MS;
  return SAMPLE_ETA_INSTANT_MS;
}

export type MockLedger = {
  pool: bigint;
  reserved: bigint;
  escrow: bigint;
  target: bigint;
};

/** A copy, so a caller cannot mutate the shared sample. */
export function mockLedger(chainId: number): MockLedger | null {
  if (chainId === baseSepolia.id) return { ...sampleBaseLedger };
  if (chainId === unichainSepolia.id) return { ...sampleUniLedger };
  return null;
}
