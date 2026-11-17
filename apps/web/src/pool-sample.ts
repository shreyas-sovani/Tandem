/**
 * Fixture numbers for the pool page.
 * Ledgers match the figures already used on `/pool`. Fee fields match `TandemDefaults`.
 * They are sample data, not a hub read.
 */

export type SampleLedger = {
  pool: bigint;
  reserved: bigint;
  escrow: bigint;
  target: bigint;
};

export const sampleBaseLedger: SampleLedger = {
  pool: 4_200_000_000n,
  reserved: 80_000_000n,
  escrow: 20_000_000n,
  target: 2_500_000_000n,
};

export const sampleUniLedger: SampleLedger = {
  pool: 800_000_000n,
  reserved: 0n,
  escrow: 0n,
  target: 2_500_000_000n,
};

/** Both chains at 5_000 bps, so each target is half of total pool assets. */
export const SAMPLE_WEIGHT_BPS = 5_000n;

/**
 * Sample supply, in the same 6-decimal unit as tUSDC.
 * It equals the sum of the pool balances, so the raw share price starts at 1.
 */
export const SAMPLE_TOTAL_SHARES = 5_000_000_000n;

/** This fixture has no pending withdrawals, so total assets are the sum of the pools. */
export const SAMPLE_PENDING_WITHDRAWAL_ASSETS = 0n;

/** Fee fields from `TandemDefaults.hubParams`. Sample parameters, not a live `params()` read. */
export const SAMPLE_FEE_PARAMS = {
  baseFeeBps: 5n,
  imbalanceSlopeBps: 95n,
  rebateBps: 5n,
  minFeeBps: 0n,
  maxFeeBpsCap: 100n,
  flatFee: 0n,
};
