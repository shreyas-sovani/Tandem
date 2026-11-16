"use client";

import { baseSepolia, unichainSepolia } from "@tandem/sdk";

import { mockLedger, type MockLedger } from "../fixtures";
import { formatFaceValue, formatTusdc } from "../format";
import { chainLabel } from "../network";
import { useShell } from "./shell-context";

const chains = [baseSepolia.id, unichainSepolia.id] as const;

const measures = [
  { key: "pool", label: "Pool", hint: "tUSDC sitting on the chain" },
  { key: "reserved", label: "Reserved", hint: "held for orders already accepted" },
  { key: "escrow", label: "Escrow", hint: "locked until the other leg settles" },
  { key: "target", label: "Target", hint: "where the fee wants the pool" },
] as const;

export function PoolView() {
  const { deployment } = useShell();
  const mock = deployment.status === "mock";

  return (
    <article className="pt-2">
      <p className="font-mono text-[0.65rem] uppercase tracking-[0.18em] text-hub">Pool</p>
      <h1 className="mt-2 font-display text-4xl font-bold tracking-tight text-ink">Liquidity</h1>
      <p className="mt-3 max-w-2xl text-muted">
        Pool, reserved, escrow, and target are read from the hub on Lasna. Adding liquidity lands on this page
        next.
      </p>
      <div className="mt-8 grid gap-4 md:grid-cols-2">
        {chains.map((chainId) => (
          <ChainCard key={chainId} chainId={chainId} ledger={mock ? mockLedger(chainId) : null} mock={mock} />
        ))}
      </div>
    </article>
  );
}

function ChainCard({
  chainId,
  ledger,
  mock,
}: {
  chainId: number;
  ledger: MockLedger | null;
  mock: boolean;
}) {
  const max = ledger ? maxOf(ledger) : 0n;
  return (
    <section className="rounded-sm border border-line bg-card p-4">
      <h2 className="font-display text-2xl text-ink">{chainLabel(chainId)}</h2>
      <p className="mt-1 font-mono text-xs text-muted">{chainId}</p>
      {ledger ? (
        <ul className="mt-4 space-y-3">
          {measures.map((measure) => {
            const amount = ledger[measure.key];
            return (
              <li key={measure.key}>
                <div className="flex items-baseline justify-between gap-3 text-sm">
                  <span className="text-ink">{measure.label}</span>
                  <span className="font-mono tabular-nums text-ink">
                    {formatTusdc(amount)}
                    <span className="text-muted"> · {formatFaceValue(amount)}</span>
                  </span>
                </div>
                <div className="mt-1 h-2 rounded-sm bg-paper">
                  <div
                    className="h-2 rounded-sm bg-tide"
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
      <p className="mt-4 text-sm text-muted">{mock && ledger ? "Fixture ledger." : "Figures publish with the hub."}</p>
    </section>
  );
}

function maxOf(ledger: MockLedger): bigint {
  return [ledger.pool, ledger.reserved, ledger.escrow, ledger.target].reduce(
    (max, value) => (value > max ? value : max),
    0n,
  );
}

function barWidth(value: bigint, max: bigint): string {
  if (max <= 0n || value <= 0n) return "0%";
  const pct = Number((value * 1000n) / max) / 10;
  return `${pct}%`;
}
