"use client";

import { baseSepolia, lasna, unichainSepolia } from "@tandem/sdk";
import { useState } from "react";
import { BaseError, UserRejectedRequestError } from "viem";
import { useConnection, useSwitchChain } from "wagmi";

import { isBridgeChain, type WalletChainId } from "../network";
import { cx, quietClass } from "./classes";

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
    <section aria-labelledby="wallet-chains">
      <h2 id="wallet-chains" className="font-display text-lg font-semibold text-ink">Wallet chains</h2>
      <div className="mt-3 grid gap-3 sm:grid-cols-3">
        {plates.map((plate) => {
          const here = chainId === plate.id;
          const pending = pendingId === plate.id;

          return (
            <div
              key={plate.id}
              className={cx("min-w-0 border p-3", here ? "border-tide" : "border-line")}
              aria-current={here ? "true" : undefined}
            >
              <p className="font-semibold text-ink">{plate.name}</p>
              <p className="mt-1 font-mono text-xs text-muted">{plate.hint}</p>
              {connected && !here ? (
                <button
                  type="button"
                  className={cx(quietClass, "mt-2", wrongNetwork && "border-signal")}
                  disabled={switchChain.isPending}
                  onClick={() => onSwitch(plate.id)}
                >
                  {pending ? "Switching…" : `Switch to ${plate.name}`}
                </button>
              ) : null}
              {here ? <p className="mt-2 text-sm font-semibold text-tide">Wallet network</p> : null}
            </div>
          );
        })}
        <div className="border border-line p-3">
          <p className="font-semibold text-ink">Lasna</p>
          <p className="mt-1 font-mono text-xs text-muted">Chain {lasna.id}</p>
          <p className="mt-2 text-sm text-muted">Settlement hub</p>
        </div>
      </div>
      {localError ? <p role="status" className="mt-3 text-sm text-signal">{localError}</p> : null}
    </section>
  );
}
