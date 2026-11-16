"use client";

import { baseSepolia, unichainSepolia } from "@tandem/sdk";
import { useState } from "react";

import { MOCK_AMOUNT, mockQuote } from "../fixtures";
import { formatFaceValue, formatTier, formatTusdc } from "../format";
import { chainLabel } from "../network";
import { previewPausedChainId } from "../protocol";
import { quietClass } from "./classes";
import { useShell } from "./shell-context";

type Direction = {
  src: typeof baseSepolia.id | typeof unichainSepolia.id;
  dst: typeof baseSepolia.id | typeof unichainSepolia.id;
};

const baseToUni: Direction = { src: baseSepolia.id, dst: unichainSepolia.id };

export function BridgeView() {
  const shell = useShell();
  const [direction, setDirection] = useState<Direction>(baseToUni);
  const flipped = direction.src === unichainSepolia.id;
  const quote = mockQuote(direction.src);
  const routeBlocked =
    shell.deployment.status === "mock" &&
    shell.preview.routePaused &&
    direction.dst === previewPausedChainId();

  return (
    <article className="pt-2">
      <p className="font-mono text-[0.65rem] uppercase tracking-[0.18em] text-hub">Bridge</p>
      <h1 className="mt-2 font-display text-4xl font-bold tracking-tight text-ink">Send tUSDC</h1>
      <p className="mt-3 max-w-2xl text-base text-muted">
        Move test stablecoin tUSDC from one testnet to the other. The hub on Lasna decides the fill. Sending a
        bridge lands on this desk next.
      </p>

      <div className="mt-8 flex flex-wrap items-center gap-3">
        <p className="font-display text-2xl text-ink">
          {chainLabel(direction.src)}
          <span className="mx-2 text-muted">to</span>
          {chainLabel(direction.dst)}
        </p>
        <button
          type="button"
          className={quietClass}
          onClick={() =>
            setDirection(
              flipped
                ? baseToUni
                : { src: unichainSepolia.id, dst: baseSepolia.id },
            )
          }
        >
          Swap direction
        </button>
      </div>

      <p className="mt-6 font-mono text-sm text-ink">
        Sample size {formatTusdc(MOCK_AMOUNT)} tUSDC
        <span className="text-muted"> · face value {formatFaceValue(MOCK_AMOUNT)}</span>
      </p>

      {shell.deployment.status === "mock" ? (
        <section className="mt-4 max-w-xl rounded-sm border border-line bg-card p-4" aria-label="Sample quote">
          <p className="font-mono text-[0.65rem] uppercase tracking-[0.16em] text-muted">Sample quote · fixture</p>
          <dl className="mt-3 grid grid-cols-2 gap-4">
            <div>
              <dt className="text-sm text-muted">Fee</dt>
              <dd className="font-display text-2xl tabular-nums text-ink">
                {quote.feeBps.toString()} bps
                <span className="mt-1 block text-sm text-muted">
                  {formatTusdc(quote.fee)} tUSDC · face value {formatFaceValue(quote.fee)}
                </span>
              </dd>
            </div>
            <div>
              <dt className="text-sm text-muted">You receive</dt>
              <dd className="font-display text-2xl tabular-nums text-ink">
                {formatTusdc(quote.amountOut)}
                <span className="mt-1 block text-sm text-muted">face value {formatFaceValue(quote.amountOut)}</span>
              </dd>
            </div>
            <div>
              <dt className="text-sm text-muted">Tier</dt>
              <dd className="text-ink">{formatTier(quote.tier)}</dd>
            </div>
            <div>
              <dt className="text-sm text-muted">Fill</dt>
              <dd className="text-ink">{quote.fillableNow ? "Fillable now" : "Will queue"}</dd>
            </div>
          </dl>
          {routeBlocked ? (
            <p className="mt-4 text-sm text-signal">
              The route into {chainLabel(direction.dst)} is paused. This sample quote stays on screen.
            </p>
          ) : null}
        </section>
      ) : (
        <section className="mt-4 max-w-xl rounded-sm border border-line bg-card p-4">
          <h2 className="font-display text-xl text-ink">Quote</h2>
          <p className="mt-2 text-sm text-muted">
            {shell.deployment.status === "ready"
              ? "The hub address is published. A live quote arrives with the bridge flow."
              : shell.deployment.status === "invalid"
                ? shell.deployment.message
                : "A live quote appears after the hub is published."}
          </p>
        </section>
      )}
    </article>
  );
}
