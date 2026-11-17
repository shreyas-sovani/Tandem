/**
 * Pool ledger, share price, and fee-curve points.
 * Shares follow PRD §11.5.5. Each curve point is the caller's `quoteFee` (FeeMath, §11.5.6).
 * This file does not import the SDK barrel. The page passes `quoteFee` in.
 */

export const VIRTUAL_SHARES = 1_000_000n;
export const VIRTUAL_ASSETS = 1n;

const BPS = 10_000n;
const PRICE_SCALE = 1_000_000n;

/** Samples across the default order bounds. Marks are whole tUSDC amounts shown in the table. */
export const CURVE_STEPS = 41;
export const CURVE_MARKS = [1n, 10n, 25n, 50n, 100n, 200n].map((whole) => whole * PRICE_SCALE);

export type FeeInputs = {
  baseFeeBps: bigint;
  imbalanceSlopeBps: bigint;
  rebateBps: bigint;
  minFeeBps: bigint;
  maxFeeBpsCap: bigint;
  flatFee: bigint;
};

export type QuotedFee = {
  feeBps: bigint;
  fee: bigint;
  amountOut: bigint;
};

export type QuoteFeeFn = (
  amount: bigint,
  totalAssets: bigint,
  weightSrcBps: bigint,
  weightDstBps: bigint,
  availableSrc: bigint,
  availableDst: bigint,
  params: FeeInputs,
) => QuotedFee;

export type ChainBook = {
  chainId: number;
  pool: bigint;
  reserved: bigint;
  escrow: bigint;
  weightBps: bigint;
};

export type PoolBooks = {
  chains: readonly ChainBook[];
  totalShares: bigint;
  pendingWithdrawalAssets: bigint;
};

export type BarAmounts = {
  pool: bigint;
  reserved: bigint;
  escrow: bigint;
  target: bigint;
};

export type CurvePoint = QuotedFee & {
  amount: bigint;
};

export type DepositResult = {
  books: PoolBooks;
  lpShares: bigint;
  minted: bigint;
};

/** `totalAssets()` : sum of pool balances, minus assets already reserved for a withdrawal. */
export function totalAssets(books: PoolBooks): bigint {
  let sum = 0n;
  for (const chain of books.chains) sum += chain.pool;
  return sum - books.pendingWithdrawalAssets;
}

/** Target inventory for one chain: weight × total assets, in bps. */
export function targetAssets(assets: bigint, weightBps: bigint): bigint {
  return (assets * weightBps) / BPS;
}

/** `poolBalance - reserved`. Null when the ledger breaks that inequality. */
export function available(chain: ChainBook): bigint | null {
  if (chain.pool < chain.reserved) return null;
  return chain.pool - chain.reserved;
}

export function barAmounts(chain: ChainBook, assets: bigint): BarAmounts {
  return {
    pool: chain.pool,
    reserved: chain.reserved,
    escrow: chain.escrow,
    target: targetAssets(assets, chain.weightBps),
  };
}

/** Raw share price, scaled by 1e6 for display. This is total assets / total shares, not the virtual-offset redeem price. */
export function sharePriceScaled(assets: bigint, supply: bigint): bigint | null {
  if (supply <= 0n) return null;
  return (assets * PRICE_SCALE) / supply;
}

export function toShares(assets: bigint, supply: bigint, poolAssets: bigint): bigint {
  return (assets * (supply + VIRTUAL_SHARES)) / (poolAssets + VIRTUAL_ASSETS);
}

export function toAssets(shares: bigint, supply: bigint, poolAssets: bigint): bigint {
  return (shares * (poolAssets + VIRTUAL_ASSETS)) / (supply + VIRTUAL_SHARES);
}

export function positionValue(shares: bigint, books: PoolBooks): bigint {
  return toAssets(shares, books.totalShares, totalAssets(books));
}

/**
 * Amounts from `min` to `max`, inclusive, plus any extra marks inside that range.
 * `steps` includes both ends. Fewer than 2 steps still returns both ends.
 */
export function curveAmounts(
  min: bigint,
  max: bigint,
  steps: number,
  extra: readonly bigint[],
): bigint[] {
  if (max < min) return [min];
  const count = steps < 2 ? 2 : steps;
  const span = max - min;
  const values: bigint[] = [];
  for (let index = 0; index < count; index += 1) {
    values.push(min + (span * BigInt(index)) / BigInt(count - 1));
  }
  for (const amount of extra) {
    if (amount >= min && amount <= max) values.push(amount);
  }
  return dedupeSorted(values);
}

export function directionCurve(
  books: PoolBooks,
  srcChainId: number,
  dstChainId: number,
  amounts: readonly bigint[],
  params: FeeInputs,
  quote: QuoteFeeFn,
): CurvePoint[] | null {
  const assets = totalAssets(books);
  if (assets < 0n) return null;
  const src = books.chains.find((chain) => chain.chainId === srcChainId);
  const dst = books.chains.find((chain) => chain.chainId === dstChainId);
  if (!src || !dst) return null;
  const availableSrc = available(src);
  const availableDst = available(dst);
  if (availableSrc === null || availableDst === null) return null;
  return amounts.map((amount) => {
    const quoted = quote(
      amount,
      assets,
      src.weightBps,
      dst.weightBps,
      availableSrc,
      availableDst,
      params,
    );
    return {
      amount,
      feeBps: quoted.feeBps,
      fee: quoted.fee,
      amountOut: quoted.amountOut,
    };
  });
}

export function feeAt(points: readonly CurvePoint[], amount: bigint): CurvePoint | undefined {
  return points.find((point) => point.amount === amount);
}

/** Vertical scale for the curve: the fee cap, or the highest plotted bps when that is larger. */
export function feeScale(series: readonly (readonly CurvePoint[])[], cap: bigint): bigint {
  let peak = cap > 0n ? cap : 0n;
  for (const points of series) {
    for (const point of points) {
      if (point.feeBps > peak) peak = point.feeBps;
    }
  }
  return peak > 0n ? peak : 1n;
}

/**
 * Local sample of `_onLiquidityAdded`: mint shares at the current price, then add the assets
 * to that chain's pool. Returns null for a non-positive amount or an unknown chain.
 */
export function applyDeposit(
  books: PoolBooks,
  chainId: number,
  amount: bigint,
  lpShares: bigint,
): DepositResult | null {
  if (amount <= 0n) return null;
  const index = books.chains.findIndex((chain) => chain.chainId === chainId);
  if (index < 0) return null;
  const assets = totalAssets(books);
  const minted = toShares(amount, books.totalShares, assets);
  const chains = books.chains.map((chain, chainIndex) =>
    chainIndex === index ? { ...chain, pool: chain.pool + amount } : chain,
  );
  return {
    books: {
      chains,
      totalShares: books.totalShares + minted,
      pendingWithdrawalAssets: books.pendingWithdrawalAssets,
    },
    lpShares: lpShares + minted,
    minted,
  };
}

function dedupeSorted(values: readonly bigint[]): bigint[] {
  const sorted = [...values].sort((left, right) => (left < right ? -1 : left > right ? 1 : 0));
  const unique: bigint[] = [];
  for (const amount of sorted) {
    const previous = unique[unique.length - 1];
    if (previous === undefined || previous !== amount) unique.push(amount);
  }
  return unique;
}
