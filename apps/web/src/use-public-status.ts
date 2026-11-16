"use client";

import { useCallback, useEffect, useState } from "react";
import type { Address } from "viem";

import {
  CHECKING_STATUS,
  HEALTHY_REFRESH_MS,
  loadPublicStatus,
  rpcBackoffMs,
  type PublicStatus,
} from "./protocol";

type WatchArgs = {
  enabled: boolean;
  mock: boolean;
  hubAddress: Address | null;
  invalidMessage: string | null;
  previewRpcError: boolean;
};

export function usePublicStatus(args: WatchArgs): {
  status: PublicStatus;
  retryNow: () => void;
} {
  const { enabled, mock, hubAddress, invalidMessage, previewRpcError } = args;
  const [status, setStatus] = useState<PublicStatus>(CHECKING_STATUS);
  const [nonce, setNonce] = useState(0);

  const retryNow = useCallback(() => {
    if (!enabled) return;
    setNonce((current) => current + 1);
  }, [enabled]);

  useEffect(() => {
    if (!enabled) return;
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;

    const later = (ms: number, run: () => void) => {
      timer = setTimeout(() => {
        if (!cancelled) run();
      }, ms);
    };

    const run = (attempt: number) => {
      void (async () => {
        try {
          const next = await loadPublicStatus({
            mock,
            hubAddress,
            invalidMessage,
            previewRpcError,
          });
          if (cancelled) return;
          setStatus(next);
          later(HEALTHY_REFRESH_MS, () => run(0));
        } catch (error) {
          if (cancelled) return;
          const retryMs = rpcBackoffMs(attempt);
          const message = error instanceof Error ? error.message : "The public RPC did not respond.";
          setStatus({ phase: "error", message, retryMs, attempt });
          later(retryMs, () => run(attempt + 1));
        }
      })();
    };

    run(0);

    return () => {
      cancelled = true;
      if (timer !== undefined) clearTimeout(timer);
    };
  }, [enabled, mock, hubAddress, invalidMessage, previewRpcError, nonce]);

  return { status: enabled ? status : CHECKING_STATUS, retryNow };
}
