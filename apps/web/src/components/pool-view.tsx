"use client";

import { baseSepolia, quoteFee, unichainSepolia } from "@tandem/sdk";
import { useId, useMemo, useState, type FormEvent } from "react";

import { parseTusdcInput } from "../bridge-model";
import type { DeploymentLoad } from "../deployment";
import {
  MOCK_MAX_ORDER,
  MOCK_MIN_ORDER,
  SAMPLE_FEE_PARAMS,
  SAMPLE_PENDING_WITHDRAWAL_ASSETS,
  SAMPLE_TOTAL_SHARES,
  SAMPLE_WEIGHT_BPS,
  mockLedger,
} from "../fixtures";
import { formatBps, formatFaceValue, formatSharePrice, formatTusdc } from "../format";
import { chainLabel } from "../network";
import {
  CURVE_MARKS,
  CURVE_STEPS,
  applyDeposit,
  barAmounts,
  curveAmounts,
  directionCurve,
  feeAt,
  feeScale,
  positionValue,
  sharePriceScaled,
  targetAssets,
  totalAssets,
  type ChainBook,
  type CurvePoint,
  type PoolBooks,
} from "../pool-model";
import { previewPausedChainId } from "../protocol";
import { actionClass, cx, quietClass } from "./classes";
import { useShell, type PreviewFlags } from "./shell-context";

const fieldClass = "mt-1 w-full min-h-11 rounded-sm border border-line bg-paper px-3 text-ink";

const chains = [baseSepolia.id, unichainSepolia.id] as const;

const measures = [
  { key: "pool", label: "Pool", hint: "tUSDC sitting on the chain", hollow: false },
  { key: "reserved", label: "Reserved", hint: "held for orders already accepted", hollow: false },
  { key: "escrow", label: "Escrow", hint: "locked until the other leg settles", hollow: false },
  { key: "target", label: "Target", hint: "weight times total assets", hollow: true },
] as const;

type Receipt = {
  chainId: number;
  amount: bigint;
  minted: bigint;
};

type Series = {
  id: string;
  label: string;
  stroke: string;
  swatch: string;
  points: CurvePoint[];
};

export function PoolView() {
  const shell = useShell();
  if (shell.deployment.status !== "mock") {
    return <UnpublishedPool deployment={shell.deployment} />;
  }
  return <MockPool preview={shell.preview} />;
}

function MockPool({ preview }: { preview: PreviewFlags }) {
  const [books, setBooks] = useState<PoolBooks>(initialBooks);
  const [lpShares, setLpShares] = useState(0n);
  const [chainId, setChainId] = useState<number>(unichainSepolia.id);
  const [amountText, setAmountText] = useState("100");
  const [receipt, setReceipt] = useState<Receipt | null>(null);
  const assets = totalAssets(books);
  const price = sharePriceScaled(assets, books.totalShares);
  const value = positionValue(lpShares, books);
  const amounts = useMemo(
    () => curveAmounts(MOCK_MIN_ORDER, MOCK_MAX_ORDER, CURVE_STEPS, CURVE_MARKS),
    [],
  );
  const intoUni = useMemo(
    () =>
      directionCurve(
        books,
        baseSepolia.id,
        unichainSepolia.id,
        amounts,
        SAMPLE_FEE_PARAMS,
        quoteFee,
      ),
    [amounts, books],
  );
  const intoBase = useMemo(
    () =>
      directionCurve(
        books,
        unichainSepolia.id,
        baseSepolia.id,
        amounts,
        SAMPLE_FEE_PARAMS,
        quoteFee,
      ),
    [amounts, books],
  );
  const chainKnown = books.chains.some((chain) => chain.chainId === chainId);
  const block = chainKnown
    ? depositBlock(amountText, preview.rpcError)
    : "This chain is not in the sample ledger.";
  const touched = receipt !== null;

  function onAdd(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (block !== null) return;
    const amount = parseTusdcInput(amountText);
    if (amount === null || amount <= 0n) return;
    const next = applyDeposit(books, chainId, amount, lpShares);
    if (!next) return;
    setBooks(next.books);
    setLpShares(next.lpShares);
    setReceipt({ chainId, amount, minted: next.minted });
  }

  function clearSample() {
    setBooks(initialBooks());
    setLpShares(0n);
    setReceipt(null);
  }

  const series: Series[] | null =
    intoUni && intoBase
      ? [
          {
            id: "base-uni",
            label: `${chainLabel(baseSepolia.id)} to ${chainLabel(unichainSepolia.id)}`,
            stroke: "var(--basechain)",
            swatch: "bg-basechain",
            points: intoUni,
          },
          {
            id: "uni-base",
            label: `${chainLabel(unichainSepolia.id)} to ${chainLabel(baseSepolia.id)}`,
            stroke: "var(--unichain)",
            swatch: "bg-unichain",
            points: intoBase,
          },
        ]
      : null;

  return (
    <article className="pt-2" data-pool-page="mock">
      <PoolHeading lede="Sample data. Pool, reserved, escrow, and target for each chain, the price of a share, and the fee in either direction." />
      <section className="mt-8" aria-label="Balances by chain">
        <p className="max-w-2xl text-sm text-muted">
          Bar length is relative to the largest figure on that chain. Filled bars are balances. The
          open bar is the target.
        </p>
        <div className="mt-4 grid gap-4 md:grid-cols-2">
          {books.chains.map((chain) => (
            <ChainCard
              key={chain.chainId}
              chainId={chain.chainId}
              bars={barAmounts(chain, assets)}
              note={touched ? "Sample data, with liquidity added in this browser." : "Sample data."}
            />
          ))}
        </div>
        <ul className="mt-4 space-y-1 text-sm text-muted">
          {books.chains.map((chain) => (
            <li key={chain.chainId}>{posture(chain, assets)}</li>
          ))}
        </ul>
      </section>

      <section
        className="mt-8 rounded-sm border border-line bg-card p-4"
        aria-labelledby="pool-totals"
      >
        <p className="font-mono text-[0.65rem] uppercase tracking-[0.14em] text-muted">
          Sample data
        </p>
        <h2 id="pool-totals" className="mt-2 font-display text-2xl text-ink">
          Totals
        </h2>
        <dl className="mt-4 grid gap-4 sm:grid-cols-3">
          <div>
            <dt className="text-sm text-muted">Total assets</dt>
            <dd
              className="mt-1 font-mono text-lg tabular-nums text-ink"
              data-total-assets={assets.toString()}
            >
              {formatTusdc(assets)}
              <span className="text-sm text-muted"> tUSDC</span>
            </dd>
          </div>
          <div>
            <dt className="text-sm text-muted">Total shares</dt>
            <dd
              className="mt-1 font-mono text-lg tabular-nums text-ink"
              data-total-shares={books.totalShares.toString()}
            >
              {formatTusdc(books.totalShares)}
            </dd>
          </div>
          <div>
            <dt className="text-sm text-muted">Share price</dt>
            <dd
              className="mt-1 font-mono text-lg tabular-nums text-ink"
              data-share-price={price === null ? "" : price.toString()}
            >
              {formatSharePrice(price)}
            </dd>
          </div>
        </dl>
        <p className="mt-4 text-sm text-muted">
          Total assets are the pool balances on both chains. Pending withdrawals in this fixture are{" "}
          {formatTusdc(books.pendingWithdrawalAssets)} tUSDC. Share price is total assets divided by
          total shares.
        </p>
      </section>

      <section
        className="mt-8 rounded-sm border border-line bg-card p-4"
        aria-labelledby="pool-fee"
      >
        <p className="font-mono text-[0.65rem] uppercase tracking-[0.14em] text-muted">
          Sample data
        </p>
        <h2 id="pool-fee" className="mt-2 font-display text-2xl text-ink">
          Fee curve
        </h2>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          The hub fee formula on the balances above, for both directions. Amounts run from{" "}
          {formatTusdc(MOCK_MIN_ORDER)} to {formatTusdc(MOCK_MAX_ORDER)} tUSDC, the sample order
          bounds. The fee parameters are the hub defaults.
        </p>
        {series ? (
          <>
            <ul className="mt-4 space-y-1 text-sm text-ink">
              {series.map((item) => (
                <li key={item.id}>{directionSentence(item.label, item.points)}</li>
              ))}
            </ul>
            <FeeChart
              series={series}
              scale={feeScale(
                series.map((item) => item.points),
                SAMPLE_FEE_PARAMS.maxFeeBpsCap,
              )}
              cap={SAMPLE_FEE_PARAMS.maxFeeBpsCap}
            />
            <FeeTable series={series} />
          </>
        ) : (
          <p className="mt-4 text-sm text-ink">The sample ledger cannot be priced.</p>
        )}
      </section>

      <section className="mt-8 rounded-sm border border-line bg-card p-4" aria-labelledby="pool-lp">
        <p className="font-mono text-[0.65rem] uppercase tracking-[0.14em] text-muted">
          Sample data
        </p>
        <h2 id="pool-lp" className="mt-2 font-display text-2xl text-ink">
          Your liquidity
        </h2>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Shares and value are a sample position in this browser. Add liquidity updates that
          position. It does not send a transaction.
        </p>
        <dl className="mt-4 grid gap-4 sm:grid-cols-2">
          <div>
            <dt className="text-sm text-muted">Shares</dt>
            <dd
              className="mt-1 font-mono text-lg tabular-nums text-ink"
              data-lp-shares={lpShares.toString()}
            >
              {formatTusdc(lpShares)}
            </dd>
          </div>
          <div>
            <dt className="text-sm text-muted">Value</dt>
            <dd
              className="mt-1 font-mono text-lg tabular-nums text-ink"
              data-lp-value={value.toString()}
            >
              {formatTusdc(value)}
              <span className="text-sm text-muted"> tUSDC</span>
            </dd>
          </div>
        </dl>
        <p className="mt-3 text-sm text-muted">
          Value is the sample redeem amount, rounded down with the virtual share offset. Share price
          above is total assets divided by total shares.
        </p>
        {preview.hubPaused ? (
          <p className="mt-3 text-sm text-ink">
            The hub-paused preview is on. This sample stays in the browser.
          </p>
        ) : null}
        {preview.routePaused ? (
          <p className="mt-3 text-sm text-ink">
            Fills into {chainLabel(previewPausedChainId())} are paused in this preview. This sample
            can still add liquidity.
          </p>
        ) : null}
        <form
          className="mt-4 max-w-xl"
          data-lp-form="sample"
          data-lp-chain={chainId}
          data-lp-blocked={block ?? "none"}
          noValidate
          onSubmit={onAdd}
        >
          <fieldset>
            <legend className="text-sm text-muted">Chain</legend>
            <div className="mt-2 flex flex-wrap gap-2">
              {chains.map((id) => (
                <button
                  key={id}
                  type="button"
                  aria-pressed={chainId === id}
                  className={cx(
                    "inline-flex min-h-11 items-center rounded-sm border px-3 text-sm",
                    chainId === id
                      ? "border-ink bg-ink text-paper"
                      : "border-line bg-card text-ink",
                  )}
                  onClick={() => setChainId(id)}
                >
                  {chainLabel(id)}
                </button>
              ))}
            </div>
          </fieldset>
          <p className="mt-3 text-sm text-muted">{postureFor(books, chainId, assets)}</p>
          <label className="mt-4 block text-sm text-muted" htmlFor="lp-amount">
            Amount (tUSDC)
            <input
              id="lp-amount"
              className={fieldClass}
              inputMode="decimal"
              autoComplete="off"
              value={amountText}
              aria-invalid={block !== null && !preview.rpcError ? true : undefined}
              onChange={(event) => setAmountText(event.target.value)}
            />
          </label>
          <div className="mt-4 flex flex-wrap gap-2">
            <button
              type="submit"
              className={actionClass}
              disabled={block !== null}
              aria-describedby={block ? "lp-block" : undefined}
            >
              Add liquidity
            </button>
            {touched ? (
              <button type="button" className={quietClass} onClick={clearSample}>
                Clear sample
              </button>
            ) : null}
          </div>
          {block ? (
            <p id="lp-block" className="mt-3 text-sm text-signal">
              {block}
            </p>
          ) : null}
        </form>
        {receipt ? (
          <p className="mt-4 text-sm text-ink" aria-live="polite" data-sample-deposit="true">
            Sample deposit of {formatTusdc(receipt.amount)} tUSDC on {chainLabel(receipt.chainId)}{" "}
            added {formatTusdc(receipt.minted)} shares. No transaction was sent.
          </p>
        ) : null}
        <p className="mt-4 text-sm text-muted">
          Withdraw appears when hub and spoke withdrawals are deployed.
        </p>
      </section>
    </article>
  );
}

function UnpublishedPool({ deployment }: { deployment: DeploymentLoad }) {
  return (
    <article className="pt-2" data-pool-page="unpublished" data-deployment={deployment.status}>
      <PoolHeading lede={unpublishedLede(deployment)} />
      <div className="mt-8 grid gap-4 md:grid-cols-2">
        {chains.map((chainId) => (
          <ChainCard
            key={chainId}
            chainId={chainId}
            bars={null}
            note="Figures publish with the hub."
          />
        ))}
      </div>
      <section className="mt-8" aria-labelledby="pool-totals">
        <h2 id="pool-totals" className="font-display text-2xl text-ink">
          Totals
        </h2>
        <p className="mt-2 text-sm text-muted">
          Total assets, total shares, and the share price publish with the hub.
        </p>
      </section>
      <section className="mt-6" aria-labelledby="pool-fee">
        <h2 id="pool-fee" className="font-display text-2xl text-ink">
          Fee curve
        </h2>
        <p className="mt-2 text-sm text-muted">
          The fee curve uses the hub fee formula for both directions. It publishes with the ledgers.
        </p>
      </section>
      <section className="mt-6" aria-labelledby="pool-lp">
        <h2 id="pool-lp" className="font-display text-2xl text-ink">
          Your liquidity
        </h2>
        <p className="mt-2 max-w-2xl text-sm text-muted">
          Add liquidity waits until the spokes are published. Withdraw appears when hub and spoke
          withdrawals are deployed.
        </p>
      </section>
    </article>
  );
}

function PoolHeading({ lede }: { lede: string }) {
  return (
    <>
      <p className="font-mono text-[0.65rem] uppercase tracking-[0.18em] text-hub">Pool</p>
      <h1 className="mt-2 font-display text-4xl font-bold tracking-tight text-ink">Liquidity</h1>
      <p className="mt-3 max-w-2xl text-muted">{lede}</p>
    </>
  );
}

function ChainCard({
  chainId,
  bars,
  note,
}: {
  chainId: number;
  bars: ReturnType<typeof barAmounts> | null;
  note: string;
}) {
  const max = bars ? maxOf(bars) : 0n;
  return (
    <section
      className="rounded-sm border border-line bg-card p-4"
      data-chain={chainId}
      data-pool={bars ? bars.pool.toString() : undefined}
      data-reserved={bars ? bars.reserved.toString() : undefined}
      data-escrow={bars ? bars.escrow.toString() : undefined}
      data-target={bars ? bars.target.toString() : undefined}
    >
      <span className={cx("mb-2 block h-1 w-8", chainSwatch(chainId))} aria-hidden="true" />
      <h2 className="font-display text-2xl text-ink">{chainLabel(chainId)}</h2>
      <p className="mt-1 font-mono text-xs text-muted">{chainId}</p>
      {bars ? (
        <ul className="mt-4 space-y-3">
          {measures.map((measure) => {
            const amount = bars[measure.key];
            return (
              <li key={measure.key}>
                <div className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-1 text-sm">
                  <span className="text-ink">{measure.label}</span>
                  <span className="font-mono tabular-nums text-ink">
                    {formatTusdc(amount)}
                    <span className="text-muted"> · {formatFaceValue(amount)}</span>
                  </span>
                </div>
                <div className="mt-1 h-2 rounded-sm bg-paper" aria-hidden="true">
                  <div
                    className={cx(
                      "h-2 rounded-sm",
                      measure.hollow ? "border border-tide bg-transparent" : "bg-tide",
                    )}
                    style={{ width: barWidth(amount, max) }}
                  />
                </div>
                <p className="mt-1 text-xs text-muted">{measure.hint}</p>
              </li>
            );
          })}
        </ul>
      ) : (
        <ul className="mt-4 space-y-3">
          {measures.map((measure) => (
            <li key={measure.key}>
              <p className="text-sm text-ink">{measure.label}</p>
              <p className="text-xs text-muted">{measure.hint}</p>
            </li>
          ))}
        </ul>
      )}
      <p className="mt-4 text-sm text-muted">{note}</p>
    </section>
  );
}

function FeeChart({ series, scale, cap }: { series: Series[]; scale: bigint; cap: bigint }) {
  const titleId = useId();
  const width = 640;
  const height = 280;
  const left = 52;
  const right = 16;
  const top = 16;
  const bottom = 36;
  const innerW = width - left - right;
  const innerH = height - top - bottom;
  const amounts = series.flatMap((item) => item.points.map((point) => point.amount));
  const min = amounts.reduce((low, amount) => (amount < low ? amount : low), amounts[0] ?? 0n);
  const max = amounts.reduce((high, amount) => (amount > high ? amount : high), amounts[0] ?? 0n);
  const span = max > min ? max - min : 0n;
  const ticks = yTicks(scale);
  const xTicks = [MOCK_MIN_ORDER, 100_000_000n, MOCK_MAX_ORDER];

  return (
    <div className="mt-4">
      <svg
        viewBox={`0 0 ${width} ${height}`}
        className="w-full text-muted"
        role="img"
        aria-labelledby={titleId}
      >
        <title id={titleId}>Sample fee curve for both directions</title>
        <rect x={left} y={top} width={innerW} height={innerH} fill="var(--paper)" />
        {ticks.map((tick) => {
          const y = yOf(tick, scale, top, innerH);
          return (
            <g key={tick.toString()}>
              <line
                x1={left}
                x2={left + innerW}
                y1={y}
                y2={y}
                stroke="var(--line)"
                strokeWidth="1"
              />
              <text x={left - 8} y={y + 4} textAnchor="end" fill="currentColor" fontSize="11">
                {tick.toString()}
              </text>
            </g>
          );
        })}
        {xTicks.map((amount, index) => {
          const x = xOf(amount, min, span, left, innerW);
          const anchor = index === 0 ? "start" : index === xTicks.length - 1 ? "end" : "middle";
          return (
            <text
              key={amount.toString()}
              x={x}
              y={height - 10}
              textAnchor={anchor}
              fill="currentColor"
              fontSize="11"
            >
              {formatTusdc(amount)}
            </text>
          );
        })}
        {series.map((item) => (
          <polyline
            key={item.id}
            fill="none"
            stroke={item.stroke}
            strokeWidth="2"
            strokeLinejoin="round"
            strokeLinecap="round"
            points={item.points
              .map((point) => {
                const x = xOf(point.amount, min, span, left, innerW);
                const y = yOf(point.feeBps, scale, top, innerH);
                return `${x.toFixed(2)},${y.toFixed(2)}`;
              })
              .join(" ")}
          />
        ))}
      </svg>
      <ul className="mt-2 flex flex-wrap gap-4 text-sm text-ink">
        {series.map((item) => (
          <li key={item.id} className="inline-flex items-center gap-2">
            <span className={cx("h-1 w-6", item.swatch)} aria-hidden="true" />
            {item.label}
          </li>
        ))}
      </ul>
      <p className="mt-2 text-xs text-muted">
        Fee (bps) against amount (tUSDC). Vertical scale is {scale.toString()} bps
        {scale === cap ? ", the sample fee cap." : "."}
      </p>
    </div>
  );
}

function FeeTable({ series }: { series: Series[] }) {
  return (
    <div className="mt-4 overflow-x-auto">
      <table className="w-full min-w-[36rem] border-collapse text-left text-sm">
        <caption className="sr-only">Fee basis points by amount, sample data</caption>
        <thead className="font-mono text-[0.65rem] uppercase tracking-[0.14em] text-muted">
          <tr>
            <th className="py-2 pr-4 font-medium" scope="col">
              Amount
            </th>
            {series.map((item) => (
              <th key={item.id} className="px-4 py-2 font-medium" scope="col">
                {item.label}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {CURVE_MARKS.map((amount) => (
            <tr
              key={amount.toString()}
              className="border-t border-line"
              data-amount={amount.toString()}
              data-bps-base-uni={bpsOf(series, "base-uni", amount)}
              data-bps-uni-base={bpsOf(series, "uni-base", amount)}
            >
              <th className="py-2 pr-4 font-mono font-normal tabular-nums text-ink" scope="row">
                {formatTusdc(amount)}
              </th>
              {series.map((item) => {
                const point = feeAt(item.points, amount);
                return (
                  <td
                    key={item.id}
                    className="px-4 py-2 font-mono tabular-nums text-ink"
                    data-bps={point ? point.feeBps.toString() : undefined}
                    data-direction={item.id}
                  >
                    {point ? formatBps(point.feeBps) : "Missing"}
                  </td>
                );
              })}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function initialBooks(): PoolBooks {
  const rows: ChainBook[] = [];
  for (const chainId of chains) {
    const ledger = mockLedger(chainId);
    if (!ledger) continue;
    rows.push({
      chainId,
      pool: ledger.pool,
      reserved: ledger.reserved,
      escrow: ledger.escrow,
      weightBps: SAMPLE_WEIGHT_BPS,
    });
  }
  return {
    chains: rows,
    totalShares: SAMPLE_TOTAL_SHARES,
    pendingWithdrawalAssets: SAMPLE_PENDING_WITHDRAWAL_ASSETS,
  };
}

function depositBlock(amountText: string, rpcBlocked: boolean): string | null {
  if (rpcBlocked) return "The RPC preview is up, so Add liquidity waits.";
  if (amountText.trim().length === 0) return "Enter a tUSDC amount.";
  const amount = parseTusdcInput(amountText);
  if (amount === null) return "Use up to 6 decimal places.";
  if (amount <= 0n) return "Enter an amount above zero.";
  return null;
}

function posture(chain: ChainBook, assets: bigint): string {
  const target = targetAssets(assets, chain.weightBps);
  const name = chainLabel(chain.chainId);
  if (chain.pool < target) return `${name} is below its target.`;
  if (chain.pool > target) return `${name} is above its target.`;
  return `${name} is on its target.`;
}

function postureFor(books: PoolBooks, chainId: number, assets: bigint): string {
  const chain = books.chains.find((item) => item.chainId === chainId);
  if (!chain) return "This chain is not in the sample ledger.";
  return posture(chain, assets);
}

function directionSentence(label: string, points: readonly CurvePoint[]): string {
  const first = points[0];
  const last = points[points.length - 1];
  if (!first || !last) return `${label} has no priced amounts.`;
  if (first.feeBps === last.feeBps) {
    return `${label} stays at ${formatBps(first.feeBps)} across this amount range.`;
  }
  return `${label} moves from ${formatBps(first.feeBps)} to ${formatBps(last.feeBps)} across this amount range.`;
}

function bpsOf(series: readonly Series[], id: string, amount: bigint): string | undefined {
  const item = series.find((entry) => entry.id === id);
  if (!item) return undefined;
  return feeAt(item.points, amount)?.feeBps.toString();
}

function unpublishedLede(deployment: DeploymentLoad): string {
  if (deployment.status === "ready") {
    return "The hub address is published. Live balances and a deposit arrive with the pool flow.";
  }
  if (deployment.status === "invalid") return deployment.message;
  return "Pool balances appear after the hub is published.";
}

function chainSwatch(chainId: number): string {
  if (chainId === baseSepolia.id) return "bg-basechain";
  if (chainId === unichainSepolia.id) return "bg-unichain";
  return "bg-hub";
}

function maxOf(bars: ReturnType<typeof barAmounts>): bigint {
  return [bars.pool, bars.reserved, bars.escrow, bars.target].reduce(
    (max, value) => (value > max ? value : max),
    0n,
  );
}

function barWidth(value: bigint, max: bigint): string {
  if (max <= 0n || value <= 0n) return "0%";
  const pct = Number((value * 1000n) / max) / 10;
  return `${pct}%`;
}

function yTicks(scale: bigint): bigint[] {
  const raw = [0n, scale / 4n, scale / 2n, (scale * 3n) / 4n, scale];
  const ticks: bigint[] = [];
  for (const tick of raw) {
    const previous = ticks[ticks.length - 1];
    if (previous === undefined || previous !== tick) ticks.push(tick);
  }
  return ticks;
}

function xOf(amount: bigint, min: bigint, span: bigint, left: number, inner: number): number {
  if (span <= 0n) return left;
  return left + (Number(amount - min) / Number(span)) * inner;
}

function yOf(bps: bigint, scale: bigint, top: number, inner: number): number {
  if (scale <= 0n) return top + inner;
  return top + (1 - Number(bps) / Number(scale)) * inner;
}
