import type { HubParams } from "./types.js";

const BPS = 10_000n;

/** Subset of `HubParams` that `FeeMath.quoteFee` reads. */
export type FeeParams = Pick<
  HubParams,
  "baseFeeBps" | "imbalanceSlopeBps" | "rebateBps" | "minFeeBps" | "maxFeeBpsCap" | "flatFee"
>;

/** `feeBps` fits in `uint16`. All three values are integers; division truncates toward zero. */
export type FeeQuote = {
  feeBps: bigint;
  fee: bigint;
  amountOut: bigint;
};

/**
 * Line-by-line port of `FeeMath.quoteFee` (`contracts/src/libraries/FeeMath.sol`).
 * Every division is bigint division. Inputs are the Solidity unsigned values.
 */
export function quoteFee(
  amount: bigint,
  totalAssets: bigint,
  weightSrcBps: bigint,
  weightDstBps: bigint,
  availableSrc: bigint,
  availableDst: bigint,
  params: FeeParams,
): FeeQuote {
  if (totalAssets === 0n) return { feeBps: 0n, fee: 0n, amountOut: 0n };

  const targetDst = (totalAssets * weightDstBps) / BPS;
  const targetSrc = (totalAssets * weightSrcBps) / BPS;
  const dstAfter = availableDst > amount ? availableDst - amount : 0n;

  let ratioDst: bigint;
  if (targetDst === 0n) ratioDst = BPS;
  else if (targetDst <= dstAfter) ratioDst = 0n;
  else ratioDst = ((targetDst - dstAfter) * BPS) / targetDst;
  if (ratioDst > BPS) ratioDst = BPS;

  let ratioSrc: bigint;
  if (targetSrc === 0n || targetSrc <= availableSrc) ratioSrc = 0n;
  else ratioSrc = ((targetSrc - availableSrc) * BPS) / targetSrc;
  if (ratioSrc > BPS) ratioSrc = BPS;

  const surcharge = (params.imbalanceSlopeBps * ratioDst) / BPS;
  const rebate = (params.rebateBps * ratioSrc) / BPS;
  let unclamped = params.baseFeeBps + surcharge;
  if (rebate >= unclamped) unclamped = 0n;
  else unclamped = unclamped - rebate;

  let feeBps: bigint;
  if (unclamped < params.minFeeBps) feeBps = params.minFeeBps;
  else if (unclamped > params.maxFeeBpsCap) feeBps = params.maxFeeBpsCap;
  else feeBps = unclamped;

  const fee = (amount * feeBps) / BPS + params.flatFee;
  const amountOut = amount > fee ? amount - fee : 0n;
  return { feeBps, fee, amountOut };
}
