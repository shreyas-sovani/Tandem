"use client";

import { baseSepolia, quoteFee, unichainSepolia } from "@tandem/sdk";
import { useId, useMemo, useState, type FormEvent, type ReactNode } from "react";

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
import { formatBps, formatSharePrice, formatTusdc } from "../format";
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

const fieldClass = "mt-2 min-h-11 w-full border border-line bg-card px-3 text-ink";
const sectionClass = "border border-line bg-card p-5 sm:p-8";

const chains = [baseSepolia.id, unichainSepolia.id] as const;

const measures = [
  { key: "reserved", label: "Reserved", hollow: false },
  { key: "escrow", label: "Escrow", hollow: false },
  { key: "target", label: "Target", hollow: true },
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
  dash?: string;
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
            points: intoUni,
          },
          {
            id: "uni-base",
            label: `${chainLabel(unichainSepolia.id)} to ${chainLabel(baseSepolia.id)}`,
            stroke: "var(--unichain)",
            dash: "5 4",
            points: intoBase,
          },
        ]
      : null;

  return (
    <article data-pool-page="mock">
      <PoolHero
        state={touched ? "Modified sample data" : "Sample data"}
        lede="Compare tUSDC balances on Base Sepolia and Unichain Sepolia."
      >
        {books.chains.map((chain) => (
          <ChainCard
            key={chain.chainId}
            chainId={chain.chainId}
            bars={barAmounts(chain, assets)}
            note={posture(chain, assets)}
          />
        ))}
      </PoolHero>

      <div className="space-y-6">
        <section className={sectionClass} aria-labelledby="pool-totals">
          <h2
            id="pool-totals"
            className="font-display text-2xl font-semibold tracking-tight text-ink"
          >
            Pool totals
          </h2>
          <dl className="mt-5 grid divide-y divide-line border-y border-line sm:grid-cols-3 sm:divide-x sm:divide-y-0">
            <div className="py-4 sm:px-4 sm:first:pl-0">
              <dt className="text-sm text-muted">Total assets</dt>
              <dd
                className="mt-1 wrap-anywhere font-mono text-lg tabular-nums text-ink"
                data-total-assets={assets.toString()}
              >
                {formatTusdc(assets)}
                <span className="text-sm text-muted"> tUSDC</span>
              </dd>
            </div>
            <div className="py-4 sm:px-4 sm:first:pl-0">
              <dt className="text-sm text-muted">Total shares</dt>
              <dd
                className="mt-1 wrap-anywhere font-mono text-lg tabular-nums text-ink"
                data-total-shares={books.totalShares.toString()}
              >
                {formatTusdc(books.totalShares)}
              </dd>
            </div>
            <div className="py-4 sm:px-4">
              <dt className="text-sm text-muted">Share price</dt>
              <dd
                className="mt-1 wrap-anywhere font-mono text-lg tabular-nums text-ink"
                data-share-price={price === null ? "" : price.toString()}
              >
                {formatSharePrice(price)}
              </dd>
            </div>
          </dl>
          <p className="mt-4 text-sm text-muted">
            Total assets are the pool balances on both chains. Pending withdrawals in this fixture
            are {formatTusdc(books.pendingWithdrawalAssets)} tUSDC. Share price is total assets
            divided by total shares.
          </p>
        </section>

        <section className={sectionClass} aria-labelledby="pool-fee">
          <h2 id="pool-fee" className="font-display text-2xl font-semibold tracking-tight text-ink">
            Fee curve
          </h2>
          <p className="mt-2 max-w-2xl text-sm text-muted">
            Estimated fees use the hub’s default formula and the sample balances. Transfer amounts
            range from {formatTusdc(MOCK_MIN_ORDER)} to {formatTusdc(MOCK_MAX_ORDER)} tUSDC.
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

        <section className={sectionClass} aria-labelledby="pool-lp">
          <h2 id="pool-lp" className="font-display text-2xl font-semibold tracking-tight text-ink">
            Sample liquidity position
          </h2>
          <p className="mt-2 max-w-2xl text-sm text-muted">
            Add a sample deposit to update your shares and position value in this browser.
          </p>
          <dl className="mt-4 grid gap-4 sm:grid-cols-2">
            <div>
              <dt className="text-sm text-muted">Shares</dt>
              <dd
                className="mt-1 wrap-anywhere font-mono text-lg tabular-nums text-ink"
                data-lp-shares={lpShares.toString()}
              >
                {formatTusdc(lpShares)}
              </dd>
            </div>
            <div>
              <dt className="text-sm text-muted">Value</dt>
              <dd
                className="mt-1 wrap-anywhere font-mono text-lg tabular-nums text-ink"
                data-lp-value={value.toString()}
              >
                {formatTusdc(value)}
                <span className="text-sm text-muted"> tUSDC</span>
              </dd>
            </div>
          </dl>
          <p className="mt-3 text-sm text-muted">
            The redemption estimate rounds down using the virtual share offset.
          </p>
          {preview.hubPaused ? (
            <p className="mt-3 text-sm text-ink">
              The hub-paused preview is on. This sample stays in the browser.
            </p>
          ) : null}
          {preview.routePaused ? (
            <p className="mt-3 text-sm text-ink">
              Fills into {chainLabel(previewPausedChainId())} are paused in this preview. This
              sample can still add liquidity.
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
                      "inline-flex min-h-11 items-center rounded-full border px-4 text-sm",
                      chainId === id
                        ? "border-tide bg-tide text-tide-ink"
                        : "border-line bg-card text-ink hover:border-tide",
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
                aria-describedby={block && !preview.rpcError ? "lp-block" : undefined}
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
            <div aria-live="polite">
              {block ? (
                <p id="lp-block" className="mt-3 text-sm text-signal">
                  {block}
                </p>
              ) : null}
            </div>
          </form>
          <div aria-live="polite">
            {receipt ? (
              <p className="mt-4 text-sm text-ink" data-sample-deposit="true">
                Sample deposit of {formatTusdc(receipt.amount)} tUSDC on{" "}
                {chainLabel(receipt.chainId)} added {formatTusdc(receipt.minted)} shares. No
                transaction was sent.
              </p>
            ) : null}
          </div>
          <p className="mt-4 text-sm text-muted">
            Withdraw appears when hub and spoke withdrawals are deployed.
          </p>
        </section>
      </div>
    </article>
  );
}

function UnpublishedPool({ deployment }: { deployment: DeploymentLoad }) {
  return (
    <article data-pool-page="unpublished" data-deployment={deployment.status}>
      <PoolHero state="Live balances unavailable" lede={unpublishedLede(deployment)}>
        {chains.map((chainId) => (
          <ChainCard key={chainId} chainId={chainId} bars={null} />
        ))}
      </PoolHero>
      <div className="grid gap-4 lg:grid-cols-3">
        <section className={sectionClass} aria-labelledby="pool-totals">
          <h2
            id="pool-totals"
            className="font-display text-2xl font-semibold tracking-tight text-ink"
          >
            Pool totals
          </h2>
          <p className="mt-2 text-sm text-muted">
            Total assets, total shares, and the share price publish with the hub ledger.
          </p>
        </section>
        <section className={sectionClass} aria-labelledby="pool-fee">
          <h2 id="pool-fee" className="font-display text-2xl font-semibold tracking-tight text-ink">
            Fee curve
          </h2>
          <p className="mt-2 text-sm text-muted">
            Fee estimates for both directions will use the balances in the hub ledger.
          </p>
        </section>
        <section className={sectionClass} aria-labelledby="pool-lp">
          <h2 id="pool-lp" className="font-display text-2xl font-semibold tracking-tight text-ink">
            Your liquidity
          </h2>
          <p className="mt-2 text-sm text-muted">
            Deposits open once the spokes are published. Withdrawals require support on both the hub
            and spokes.
          </p>
        </section>
      </div>
    </article>
  );
}

function PoolHero({ state, lede, children }: { state: string; lede: string; children: ReactNode }) {
  return (
    <section
      className="hero grid items-center py-7 sm:py-16 lg:min-h-[calc(100svh-5rem)]"
      data-enter
      aria-labelledby="pool-title"
    >
      <div className="w-full">
        <div data-moment="liquid-type">
          <p className="font-mono text-xs font-medium text-tide">{state}</p>
          <h1
            id="pool-title"
            className="mo-lt__type mt-3 font-display text-4xl font-bold tracking-tight text-ink sm:text-6xl"
          >
            Testnet liquidity
          </h1>
          <p className="mt-4 max-w-xl text-base text-muted sm:text-lg">{lede}</p>
        </div>
        <div className="mt-6 grid gap-4 sm:mt-8 md:grid-cols-2 lg:gap-6">{children}</div>
      </div>
    </section>
  );
}

function ChainCard({
  chainId,
  bars,
  note,
}: {
  chainId: number;
  bars: ReturnType<typeof barAmounts> | null;
  note?: string;
}) {
  const max = bars ? maxOf(bars) : 0n;
  return (
    <section
      className="min-w-0 border border-line bg-card px-4 py-3 sm:p-7"
      data-chain={chainId}
      data-pool={bars ? bars.pool.toString() : undefined}
      data-reserved={bars ? bars.reserved.toString() : undefined}
      data-escrow={bars ? bars.escrow.toString() : undefined}
      data-target={bars ? bars.target.toString() : undefined}
    >
      <div className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-1">
        <h2 className="font-display text-xl font-semibold tracking-tight text-ink sm:text-2xl">
          {chainLabel(chainId)}
        </h2>
        <p className="font-mono text-xs text-muted">Chain {chainId}</p>
      </div>
      <dl className="mt-3 sm:mt-5">
        <div>
          <dt className="text-sm font-medium text-muted">Pool balance</dt>
          <dd className="mt-1 wrap-anywhere font-mono text-3xl tracking-tight tabular-nums text-ink sm:text-4xl">
            {bars ? (
              <>
                {formatTusdc(bars.pool)}{" "}
                <span className="text-sm tracking-normal text-muted">tUSDC</span>
              </>
            ) : (
              <span className="text-xl text-muted">Unavailable</span>
            )}
          </dd>
        </div>
      </dl>
      <dl className="mt-3 grid gap-2 border-t border-line pt-3 sm:mt-5 sm:gap-3 sm:pt-4">
        {measures.map((measure) => {
          const amount = bars?.[measure.key];
          return (
            <div
              key={measure.key}
              className={cx(
                "relative grid grid-cols-[auto_1fr] items-baseline gap-x-3",
                bars && "pb-3",
              )}
            >
              <dt className="text-sm font-medium text-ink">{measure.label}</dt>
              <dd className="min-w-0 wrap-anywhere text-right font-mono text-sm tabular-nums text-muted">
                {amount === undefined ? "Unavailable" : `${formatTusdc(amount)} tUSDC`}
                {amount !== undefined ? (
                  <div className="absolute inset-x-0 bottom-0 h-1.5 bg-ground" aria-hidden="true">
                    <div
                      className={cx(
                        "h-full",
                        measure.hollow ? "border border-tide" : chainSwatch(chainId),
                      )}
                      style={{ width: barWidth(amount, max) }}
                    />
                  </div>
                ) : null}
              </dd>
            </div>
          );
        })}
      </dl>
      {note ? (
        <p className="mt-3 border-t border-line pt-2 text-sm text-muted sm:mt-4 sm:pt-3">{note}</p>
      ) : null}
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
        <title id={titleId}>Sample fee curve in basis points by transfer amount in tUSDC</title>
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
              <text
                x={left - 8}
                y={y + 4}
                textAnchor="end"
                fill="currentColor"
                className="text-[25px] sm:text-[14px] lg:text-[11px]"
              >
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
              className="text-[25px] sm:text-[14px] lg:text-[11px]"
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
            strokeDasharray={item.dash}
            vectorEffect="non-scaling-stroke"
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
            <svg className="h-2 w-6 shrink-0" viewBox="0 0 24 8" aria-hidden="true">
              <line
                x1="0"
                y1="4"
                x2="24"
                y2="4"
                stroke={item.stroke}
                strokeWidth="2"
                strokeDasharray={item.dash}
              />
            </svg>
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
    <div className="mt-5">
      <table className="w-full table-fixed border-collapse text-left text-sm">
        <caption className="sr-only">Fee basis points by amount, sample data</caption>
        <thead className="font-mono text-[0.65rem] uppercase tracking-[0.14em] text-muted">
          <tr>
            <th className="py-2 pr-4 font-medium" scope="col">
              Amount
            </th>
            {series.map((item) => (
              <th
                key={item.id}
                className="px-1 py-2 font-medium normal-case tracking-normal sm:px-4"
                scope="col"
              >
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
                    className="px-1 py-2 font-mono tabular-nums text-ink sm:px-4"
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
    return "The hub address is published. Pool balances and deposits are pending.";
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
