/**
 * The pool curve is `quoteFee`, and a sample deposit follows ShareMath.
 * Run: node --experimental-strip-types apps/web/pool-model.check.ts
 */
import { readFileSync } from "node:fs";

import { baseSepolia, unichainSepolia } from "../../packages/sdk/src/chains.ts";
import { quoteFee } from "../../packages/sdk/src/fee.ts";
import {
  CURVE_MARKS,
  CURVE_STEPS,
  VIRTUAL_ASSETS,
  VIRTUAL_SHARES,
  applyDeposit,
  available,
  barAmounts,
  curveAmounts,
  directionCurve,
  feeAt,
  sharePriceScaled,
  targetAssets,
  toAssets,
  toShares,
  totalAssets,
  type ChainBook,
  type CurvePoint,
  type PoolBooks,
} from "./src/pool-model.ts";
import {
  SAMPLE_FEE_PARAMS,
  SAMPLE_PENDING_WITHDRAWAL_ASSETS,
  SAMPLE_TOTAL_SHARES,
  SAMPLE_WEIGHT_BPS,
  sampleBaseLedger,
  sampleUniLedger,
} from "./src/pool-sample.ts";

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function fixtureBooks(): PoolBooks {
  return {
    totalShares: SAMPLE_TOTAL_SHARES,
    pendingWithdrawalAssets: SAMPLE_PENDING_WITHDRAWAL_ASSETS,
    chains: [book(baseSepolia.id, sampleBaseLedger), book(unichainSepolia.id, sampleUniLedger)],
  };
}

function book(
  chainId: number,
  ledger: { pool: bigint; reserved: bigint; escrow: bigint },
): ChainBook {
  return {
    chainId,
    pool: ledger.pool,
    reserved: ledger.reserved,
    escrow: ledger.escrow,
    weightBps: SAMPLE_WEIGHT_BPS,
  };
}

function nondecreasing(points: readonly CurvePoint[], label: string) {
  let previous = 0n;
  for (const point of points) {
    expect(point.feeBps >= previous, `${label} fee dipped to ${point.feeBps.toString()}`);
    previous = point.feeBps;
  }
}

function runPoolModelChecks() {
  expect(VIRTUAL_SHARES === 1_000_000n && VIRTUAL_ASSETS === 1n, "virtual offset");

  const books = fixtureBooks();
  const assets = totalAssets(books);
  expect(assets === 5_000_000_000n, "sample total assets");
  expect(sharePriceScaled(assets, books.totalShares) === 1_000_000n, "sample price starts at 1");
  expect(
    totalAssets({ ...books, pendingWithdrawalAssets: 1n }) === assets - 1n,
    "pending withdrawals leave total assets",
  );

  const base = books.chains.find((chain) => chain.chainId === baseSepolia.id);
  const uni = books.chains.find((chain) => chain.chainId === unichainSepolia.id);
  expect(base !== undefined && uni !== undefined, "both chains");
  if (!base || !uni) return;
  expect(available(base) === 4_120_000_000n, "base available subtracts reserved");
  expect(available(uni) === 800_000_000n, "uni available");
  expect(barAmounts(base, assets).target === sampleBaseLedger.target, "base target");
  expect(barAmounts(uni, assets).target === sampleUniLedger.target, "uni target");
  expect(targetAssets(assets, SAMPLE_WEIGHT_BPS) === 2_500_000_000n, "half of total assets");

  const amounts = curveAmounts(1_000_000n, 200_000_000n, CURVE_STEPS, CURVE_MARKS);
  const intoUni = directionCurve(
    books,
    baseSepolia.id,
    unichainSepolia.id,
    amounts,
    SAMPLE_FEE_PARAMS,
    quoteFee,
  );
  const intoBase = directionCurve(
    books,
    unichainSepolia.id,
    baseSepolia.id,
    amounts,
    SAMPLE_FEE_PARAMS,
    quoteFee,
  );
  expect(intoUni !== null && intoBase !== null, "fixture curves price");
  if (!intoUni || !intoBase) return;

  for (const point of intoUni) {
    const direct = quoteFee(
      point.amount,
      assets,
      base.weightBps,
      uni.weightBps,
      4_120_000_000n,
      800_000_000n,
      SAMPLE_FEE_PARAMS,
    );
    expect(point.feeBps === direct.feeBps, "into Uni matches quoteFee");
    expect(point.fee === direct.fee && point.amountOut === direct.amountOut, "into Uni fee");
  }
  for (const point of intoBase) {
    const direct = quoteFee(
      point.amount,
      assets,
      uni.weightBps,
      base.weightBps,
      800_000_000n,
      4_120_000_000n,
      SAMPLE_FEE_PARAMS,
    );
    expect(point.feeBps === direct.feeBps, "into Base matches quoteFee");
  }
  nondecreasing(intoUni, "into Uni");
  nondecreasing(intoBase, "into Base");

  const ten = 10_000_000n;
  expect(feeAt(intoUni, ten)?.feeBps === 69n, "10 tUSDC into Uni is 69 bps");
  expect(feeAt(intoBase, ten)?.feeBps === 2n, "10 tUSDC into Base is 2 bps");
  for (const mark of CURVE_MARKS) {
    expect(feeAt(intoUni, mark) !== undefined, `mark ${mark.toString()} is on the curve`);
  }

  // PRD §11.5.6 worked example, units of 1e6. Pools 500 / 500, bridge 100.
  const worked = directionCurve(
    {
      chains: [
        book(1, { pool: 500_000_000n, reserved: 0n, escrow: 0n }),
        book(2, { pool: 500_000_000n, reserved: 0n, escrow: 0n }),
      ],
      totalShares: 0n,
      pendingWithdrawalAssets: 0n,
    },
    1,
    2,
    [100_000_000n],
    SAMPLE_FEE_PARAMS,
    quoteFee,
  );
  expect(worked?.[0]?.feeBps === 24n, "worked example is 24 bps");
  expect(worked?.[0]?.fee === 240_000n, "worked example fee is 0.24");
  expect(worked?.[0]?.amountOut === 99_760_000n, "worked example amountOut is 99.76");

  // After that fill: Base 600, Uni 400.24. The return trip is 5 bps.
  const back = directionCurve(
    {
      chains: [
        book(1, { pool: 600_000_000n, reserved: 0n, escrow: 0n }),
        book(2, { pool: 400_240_000n, reserved: 0n, escrow: 0n }),
      ],
      totalShares: 0n,
      pendingWithdrawalAssets: 0n,
    },
    2,
    1,
    [100_000_000n],
    SAMPLE_FEE_PARAMS,
    quoteFee,
  );
  expect(back?.[0]?.feeBps === 5n, "worked example return is 5 bps");

  const minted = toShares(100_000_000n, books.totalShares, assets);
  expect(minted === 100_019_999n, "100 tUSDC mints 100.019999 shares");
  const deposited = applyDeposit(books, unichainSepolia.id, 100_000_000n, 0n);
  expect(deposited !== null, "deposit applies");
  if (!deposited) return;
  expect(deposited.minted === minted && deposited.lpShares === minted, "deposit mints once");
  expect(deposited.books.totalShares === books.totalShares + minted, "supply grows by the mint");
  const nextUni = deposited.books.chains.find((chain) => chain.chainId === unichainSepolia.id);
  const nextBase = deposited.books.chains.find((chain) => chain.chainId === baseSepolia.id);
  expect(nextUni?.pool === sampleUniLedger.pool + 100_000_000n, "deposit lands on Uni");
  expect(nextUni?.reserved === 0n && nextUni?.escrow === 0n, "deposit leaves reserved and escrow");
  expect(nextBase?.pool === sampleBaseLedger.pool, "the other pool stays put");
  const nextAssets = totalAssets(deposited.books);
  expect(nextAssets === assets + 100_000_000n, "assets grow by the deposit");
  expect(
    barAmounts(nextUni ?? uni, nextAssets).target === 2_550_000_000n,
    "targets follow the new total",
  );
  expect(toAssets(minted, deposited.books.totalShares, nextAssets) === 99_999_999n, "redeem value");
  expect(
    sharePriceScaled(nextAssets, deposited.books.totalShares) === 999_996n,
    "price after deposit",
  );

  const repriced = directionCurve(
    deposited.books,
    baseSepolia.id,
    unichainSepolia.id,
    [ten],
    SAMPLE_FEE_PARAMS,
    quoteFee,
  );
  const repricedBps = repriced?.[0]?.feeBps;
  expect(
    repricedBps !== undefined && repricedBps < 69n,
    "liquidity on the thin chain lowers that fee",
  );

  expect(applyDeposit(books, unichainSepolia.id, 0n, 0n) === null, "zero deposit is ignored");
  expect(applyDeposit(books, 1, 1n, 0n) === null, "unknown chain is ignored");
  expect(toShares(0n, 0n, 0n) === 0n, "zero assets mint nothing");

  const view = readFileSync(new URL("./src/components/pool-view.tsx", import.meta.url), "utf8");
  const model = readFileSync(new URL("./src/pool-model.ts", import.meta.url), "utf8");
  expect(
    /import\s*\{[^}]*\bquoteFee\b[^}]*\}\s*from\s*"@tandem\/sdk"/.test(view),
    "page imports quoteFee",
  );
  expect(!view.includes("createPublicClient"), "page opens no RPC client");
  expect(
    !view.includes("writeContract") && !view.includes("sendTransaction"),
    "page sends no transaction",
  );
  expect(!/>\s*Withdraw\s*</.test(view), "withdraw is not a control");
  expect(!/\b(?:Math|Number|parseFloat)\b/.test(model), "pool math stays in bigint");
}

runPoolModelChecks();
console.log("pool-model checks passed");
