import { baseSepolia, unichainSepolia, Tier, type Quote } from "@tandem/sdk";

/** 10 tUSDC, the sample size shown on the bridge desk. */
export const MOCK_AMOUNT = 10_000_000n;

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

export function mockQuote(srcChainId: number): Quote {
  return srcChainId === unichainSepolia.id ? uniToBase : baseToUni;
}

export type MockLedger = {
  pool: bigint;
  reserved: bigint;
  escrow: bigint;
  target: bigint;
};

const baseLedger: MockLedger = {
  pool: 4_200_000_000n,
  reserved: 80_000_000n,
  escrow: 20_000_000n,
  target: 2_500_000_000n,
};

const uniLedger: MockLedger = {
  pool: 800_000_000n,
  reserved: 0n,
  escrow: 0n,
  target: 2_500_000_000n,
};

export function mockLedger(chainId: number): MockLedger | null {
  if (chainId === baseSepolia.id) return baseLedger;
  if (chainId === unichainSepolia.id) return uniLedger;
  return null;
}
