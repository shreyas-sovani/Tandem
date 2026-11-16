"use client";

import { baseSepolia, lasna, unichainSepolia } from "@tandem/sdk";
import { useState } from "react";
import { BaseError, UserRejectedRequestError } from "viem";
import { useConnection, useSwitchChain } from "wagmi";

import { isBridgeChain, type WalletChainId } from "../network";
import { cx } from "./classes";

const plates: readonly { id: WalletChainId; name: string; hint: string }[] = [
  { id: baseSepolia.id, name: "Base Sepolia", hint: "Chain 84532" },
  { id: unichainSepolia.id, name: "Unichain Sepolia", hint: "Chain 1301" },
];

function rejected(error: unknown): boolean {
  if (error instanceof UserRejectedRequestError) return true;
  if (error instanceof BaseError) {
    return error.walk((err) => err instanceof UserRejectedRequestError) !== null;
  }
  return false;
}

export function ChainYoke() {
  const connection = useConnection();
  const switchChain = useSwitchChain();
  const [localError, setLocalError] = useState<string | null>(null);
  const connected = connection.status === "connected";
  const chainId = connected ? connection.chainId : undefined;
  const wrongNetwork = chainId !== undefined && !isBridgeChain(chainId);
  const pendingId = switchChain.isPending ? switchChain.variables?.chainId : undefined;

  function onSwitch(next: WalletChainId) {
    setLocalError(null);
    switchChain.mutate(
      { chainId: next },
      {
        onError(error) {
          setLocalError(
            rejected(error) ? "The wallet closed the network switch." : "The wallet could not switch networks.",
          );
        },
      },
    );
  }

  return (
    <section className="mx-auto w-full max-w-5xl px-4 pt-6 sm:px-6" aria-label="Chains">
      <div className="flex flex-col items-stretch gap-3 md:flex-row md:items-center">
        {plates.map((plate, index) => {
          const here = chainId === plate.id;
          const pending = pendingId === plate.id;
          const plateBody = (
            <>
              <span
                className={cx("mb-1 h-1 w-8", plate.id === baseSepolia.id ? "bg-basechain" : "bg-unichain")}
                aria-hidden="true"
              />
              <span className="font-mono text-[0.65rem] uppercase tracking-[0.16em] opacity-80">
                {here ? "Wallet here" : "Bridge chain"}
              </span>
              <span className="font-display text-xl leading-none">{plate.name}</span>
              <span className="font-mono text-xs opacity-80">{plate.hint}</span>
            </>
          );
          const className = cx(
            "flex min-h-24 flex-1 flex-col items-start justify-center gap-1 rounded-sm border px-4 py-3 text-left",
            here && "border-tide bg-tide text-tide-ink",
            !here && wrongNetwork && "border-signal bg-signal-wash text-ink",
            !here && !wrongNetwork && "border-line bg-card text-ink",
          );

          return (
            <div key={plate.id} className="contents">
              {index === 1 ? <HubBead /> : null}
              {index === 1 ? <span className="yoke-chain" aria-hidden="true" /> : null}
              {connected && !here ? (
                <button
                  type="button"
                  className={className}
                  disabled={switchChain.isPending}
                  onClick={() => onSwitch(plate.id)}
                >
                  {plateBody}
                  <span className="text-sm">{pending ? "Switching…" : `Switch to ${plate.name}`}</span>
                </button>
              ) : (
                <div className={className} aria-current={here ? "true" : undefined}>
                  {plateBody}
                  {connected && here ? <span className="text-sm">Selected</span> : null}
                </div>
              )}
              {index === 0 ? <span className="yoke-chain" aria-hidden="true" /> : null}
            </div>
          );
        })}
      </div>
      {localError ? <p className="mt-3 text-sm text-signal">{localError}</p> : null}
      {connected ? null : (
        <p className="mt-3 text-sm text-muted">
          Connect a wallet to move between Base Sepolia and Unichain Sepolia. Lasna stays a read.
        </p>
      )}
    </section>
  );
}

function HubBead() {
  return (
    <div className="flex min-h-24 flex-col items-center justify-center rounded-sm border border-hub bg-card px-4 py-3 text-center md:max-w-48">
      <span className="font-mono text-[0.65rem] uppercase tracking-[0.18em] text-hub">Hub read</span>
      <span className="font-display text-xl leading-tight text-ink">Lasna</span>
      <span className="mt-1 font-mono text-xs text-muted">{lasna.id}</span>
    </div>
  );
}
