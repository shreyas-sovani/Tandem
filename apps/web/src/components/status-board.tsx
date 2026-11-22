"use client";

import { explorerAddress, lasna } from "@tandem/sdk";
import { useEffect, useState, type ReactNode } from "react";
import { BaseError, UserRejectedRequestError } from "viem";
import { injected, ProviderNotFoundError, useConnect, useConnection, useConnectors, useDisconnect } from "wagmi";

import { actionClass, cx, quietClass } from "./classes";
import { useShell } from "./shell-context";
import { shortAddress } from "../format";
import { chainLabel, isBridgeChain } from "../network";
import { previewPausedChainId, type HubReading, type PublicStatus, type RouteReading } from "../protocol";

type Tone = "neutral" | "ok" | "signal" | "wait";

type Cell = {
  id: string;
  label: string;
  value: string;
  detail: string;
  token: string;
  tone: Tone;
};

function rejected(error: unknown): boolean {
  if (error instanceof UserRejectedRequestError) return true;
  if (error instanceof BaseError) {
    return error.walk((err) => err instanceof UserRejectedRequestError) !== null;
  }
  return false;
}

function missingProvider(error: unknown): boolean {
  if (error instanceof ProviderNotFoundError) return true;
  if (error instanceof BaseError) {
    return error.walk((err) => err instanceof ProviderNotFoundError) !== null;
  }
  return false;
}

function useCountdown(status: PublicStatus): number | null {
  const retryMs = status.phase === "error" ? status.retryMs : null;
  const attempt = status.phase === "error" ? status.attempt : 0;
  const [left, setLeft] = useState(retryMs);

  useEffect(() => {
    if (retryMs === null) return;
    const started = Date.now();
    setLeft(retryMs);
    const interval = setInterval(() => {
      setLeft(Math.max(0, retryMs - (Date.now() - started)));
    }, 250);
    return () => clearInterval(interval);
  }, [retryMs, attempt]);

  return retryMs === null ? null : left;
}

function hubView(
  status: PublicStatus,
  mock: boolean,
  hubPaused: boolean,
): { value: string; detail: string; token: string; tone: Tone } {
  if (mock && hubPaused) {
    return { value: "Hub paused", detail: "Fixture. New bridges are not accepted.", token: "hub-paused", tone: "signal" };
  }
  if (status.phase === "checking") {
    return { value: "Checking", detail: "Reading the hub on Lasna.", token: "checking", tone: "wait" };
  }
  if (status.phase === "error") {
    return { value: "Waiting on RPC", detail: "The pause flag waits until the RPC answers.", token: "waiting", tone: "wait" };
  }
  return describeHub(status.hub);
}

function describeHub(hub: HubReading): { value: string; detail: string; token: string; tone: Tone } {
  if (hub.phase === "running") {
    return { value: "Hub running", detail: "New bridges can be accepted.", token: "running", tone: "ok" };
  }
  if (hub.phase === "paused") {
    return { value: "Hub paused", detail: "New bridges are not accepted.", token: "hub-paused", tone: "signal" };
  }
  if (hub.phase === "unpublished") {
    return {
      value: "Not published",
      detail: "The hub address arrives with the deployment file.",
      token: "unpublished",
      tone: "neutral",
    };
  }
  if (hub.phase === "invalid") {
    return { value: "Unreadable", detail: hub.message, token: "invalid", tone: "signal" };
  }
  return { value: "Unreadable", detail: hub.message, token: "unavailable", tone: "signal" };
}

function routeView(
  status: PublicStatus,
  mock: boolean,
  routePaused: boolean,
): { value: string; detail: string; token: string; tone: Tone } {
  if (mock && routePaused) {
    const name = chainLabel(previewPausedChainId());
    return {
      value: "Route paused",
      detail: `Fixture. Fills into ${name} are stopped.`,
      token: "route-paused",
      tone: "signal",
    };
  }
  if (status.phase === "checking") {
    return { value: "Checking", detail: "Reading route flags on Lasna.", token: "checking", tone: "wait" };
  }
  if (status.phase === "error") {
    return { value: "Waiting on RPC", detail: "Route flags wait until the RPC answers.", token: "waiting", tone: "wait" };
  }
  return describeRoutes(status.routes);
}

function describeRoutes(routes: RouteReading): { value: string; detail: string; token: string; tone: Tone } {
  if (routes.phase === "known") {
    if (routes.pausedChainIds.length === 0) {
      return { value: "Routes open", detail: "Base Sepolia and Unichain Sepolia can receive fills.", token: "open", tone: "ok" };
    }
    const names = routes.pausedChainIds.map((id) => chainLabel(id)).join(", ");
    return {
      value: "Route paused",
      detail: `Fills into ${names} are stopped.`,
      token: "route-paused",
      tone: "signal",
    };
  }
  if (routes.phase === "unpublished") {
    return {
      value: "Not published",
      detail: "Route flags arrive with the deployment file.",
      token: "unpublished",
      tone: "neutral",
    };
  }
  if (routes.phase === "unimplemented") {
    return {
      value: "Not on hub yet",
      detail: "This hub build does not return route flags.",
      token: "unimplemented",
      tone: "neutral",
    };
  }
  if (routes.phase === "invalid") {
    return { value: "Unreadable", detail: "The deployment file could not be read.", token: "invalid", tone: "signal" };
  }
  return { value: "Unreadable", detail: routes.message, token: "unavailable", tone: "signal" };
}

export function StatusSummary() {
  const { deployment, preview, status } = useShell();
  const connection = useConnection();
  const mock = deployment.status === "mock";
  const hub = hubView(status, mock, preview.hubPaused);
  const route = routeView(status, mock, preview.routePaused);
  const network = networkCell(connection);
  const notices = [
    status.phase === "error" ? "RPC error" : null,
    hub.token === "hub-paused" ? hub.value : null,
    route.token === "route-paused" ? route.value : null,
    network.token === "wrong-network" ? network.value : null,
    deployment.status === "invalid" ? "Deployment unreadable" : null,
  ].filter(Boolean);

  return (
    <span aria-live="polite" className={cx("text-xs font-medium", notices.length ? "text-signal" : "text-muted")}>
      {notices.length ? notices.join(" · ") : walletCell(connection).value}
    </span>
  );
}

export function StatusBoard() {
  const { deployment, preview, status, retryNow } = useShell();
  const connection = useConnection();
  const countdown = useCountdown(status);
  const mock = deployment.status === "mock";
  const hub = hubView(status, mock, preview.hubPaused);
  const route = routeView(status, mock, preview.routePaused);
  const wallet = walletCell(connection);
  const network = networkCell(connection);

  const rpc: Cell =
    status.phase === "error"
      ? {
          id: "rpc",
          label: "RPC",
          value: "RPC error",
          detail: countdownText(status.message, countdown),
          token: "rpc-error",
          tone: "signal",
        }
      : status.phase === "checking"
        ? {
            id: "rpc",
            label: "RPC",
            value: "Checking",
            detail: "Asking Lasna, Base Sepolia, and Unichain Sepolia.",
            token: "checking",
            tone: "wait",
          }
        : {
            id: "rpc",
            label: "RPC",
            value: "RPC reachable",
            detail: "Public endpoints answered.",
            token: "reachable",
            tone: "ok",
          };

  const cells: Cell[] = [
    wallet,
    network,
    rpc,
    { id: "hub", label: "Hub", ...hub },
    { id: "route", label: "Route", ...route },
  ];

  return (
    <section aria-label="Status details">
      <div className="flex flex-col gap-3">
        {wallet.token === "no-wallet" || wallet.token === "connecting" ? (
          <div className="flex flex-col items-start gap-2">
            <p className="text-sm text-muted">Connect the browser wallet you want to bridge from.</p>
            <WalletButtons />
          </div>
        ) : null}
        {connection.status === "connected" && !isBridgeChain(connection.chainId) ? (
          <Notice title="Wrong network" tone="signal">
            <p>
              {connection.chainId === lasna.id
                ? "This wallet is on Reactive Lasna. Bridging uses Base Sepolia or Unichain Sepolia."
                : `This wallet is on ${chainLabel(connection.chainId)}. Bridging uses Base Sepolia or Unichain Sepolia.`}
            </p>
          </Notice>
        ) : null}
        {status.phase === "error" ? (
          <Notice title="RPC error" tone="signal">
            <p>{countdownText(status.message, countdown)}</p>
            <button type="button" className={`${quietClass} mt-2`} onClick={retryNow}>
              Retry now
            </button>
          </Notice>
        ) : null}
        {hub.token === "hub-paused" ? (
          <Notice title="Hub paused" tone="signal">
            <p>{hub.detail}</p>
          </Notice>
        ) : null}
        {route.token === "route-paused" ? (
          <Notice title="Route paused" tone="signal">
            <p>{route.detail}</p>
          </Notice>
        ) : null}
      </div>
      <dl className="mt-4 grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5">
        {cells.map((cell) => (
          <div
            key={cell.id}
            data-status={cell.id}
            data-value={cell.token}
            className={cx(
              "min-w-0 border p-3",
              cell.tone === "signal" && "border-signal bg-signal-wash",
              cell.tone !== "signal" && "border-line bg-ground/40",
            )}
          >
            <dt className="font-mono text-[0.65rem] uppercase tracking-[0.16em] text-muted">{cell.label}</dt>
            <dd>
              <p className="mt-1 font-display text-lg font-semibold leading-tight text-ink">{cell.value}</p>
              <p className="mt-2 text-sm text-muted [overflow-wrap:anywhere]">{cell.detail}</p>
              {cell.id === "wallet" && connection.status === "connected" ? (
                <>
                  <AddressLine address={connection.address} chainId={connection.chainId} />
                  <DisconnectButton />
                </>
              ) : null}
              {cell.id === "hub" && deployment.status === "ready" ? (
                <AddressLine address={deployment.hubAddress} chainId={lasna.id} />
              ) : null}
            </dd>
          </div>
        ))}
      </dl>
    </section>
  );
}

function walletCell(connection: ReturnType<typeof useConnection>): Cell {
  if (connection.status === "connected") {
    return {
      id: "wallet",
      label: "Wallet",
      value: "Connected",
      detail: "Browser wallet",
      token: "connected",
      tone: "ok",
    };
  }
  if (connection.status === "reconnecting") {
    return {
      id: "wallet",
      label: "Wallet",
      value: "Reconnecting",
      detail: "Restoring the browser wallet.",
      token: "reconnecting",
      tone: "wait",
    };
  }
  if (connection.status === "connecting") {
    return {
      id: "wallet",
      label: "Wallet",
      value: "Connecting",
      detail: "Waiting for the browser wallet.",
      token: "connecting",
      tone: "wait",
    };
  }
  return {
    id: "wallet",
    label: "Wallet",
    value: "No wallet",
    detail: "Connect an injected wallet to bridge.",
    token: "no-wallet",
    tone: "signal",
  };
}

function networkCell(connection: ReturnType<typeof useConnection>): Cell {
  if (connection.status !== "connected") {
    return {
      id: "network",
      label: "Network",
      value: "No network yet",
      detail: "The network appears after you connect.",
      token: "idle",
      tone: "neutral",
    };
  }
  if (!isBridgeChain(connection.chainId)) {
    return {
      id: "network",
      label: "Network",
      value: "Wrong network",
      detail: `${chainLabel(connection.chainId)}. Bridging uses Base Sepolia or Unichain Sepolia.`,
      token: "wrong-network",
      tone: "signal",
    };
  }
  return {
    id: "network",
    label: "Network",
    value: chainLabel(connection.chainId),
    detail: "This chain can open a bridge.",
    token: String(connection.chainId),
    tone: "ok",
  };
}

function countdownText(message: string, left: number | null): string {
  if (left === null) return message;
  const seconds = Math.ceil(left / 1000);
  if (seconds <= 0) return `${message} Retrying.`;
  return `${message} Retrying in ${seconds}s.`;
}

function Notice({ title, tone, children }: { title: string; tone: Tone; children: ReactNode }) {
  return (
    <div
      className={cx(
        "border px-4 py-3 [overflow-wrap:anywhere]",
        tone === "signal" ? "border-signal bg-signal-wash" : "border-line bg-card",
      )}
    >
      <div>
        <p className="font-display text-lg leading-tight text-ink">{title}</p>
        <div className="mt-1 text-sm text-ink">{children}</div>
      </div>
    </div>
  );
}

function DisconnectButton() {
  const disconnect = useDisconnect();
  return (
    <button
      type="button"
      className={`${quietClass} mt-3`}
      disabled={disconnect.isPending}
      onClick={() => disconnect.mutate({})}
    >
      {disconnect.isPending ? "Disconnecting…" : "Disconnect"}
    </button>
  );
}

function WalletButtons() {
  const connectors = useConnectors().filter((connector) => connector.type === "injected");
  const connect = useConnect();
  const [message, setMessage] = useState<string | null>(null);
  const pendingId =
    connect.isPending && connect.variables?.connector && "id" in connect.variables.connector
      ? connect.variables.connector.id
      : undefined;

  const list = connectors.length > 0 ? connectors : [injected()];

  return (
    <div className="flex flex-wrap gap-2">
      {list.map((connector) => {
        const id = typeof connector === "function" ? "injected" : connector.id;
        const name = typeof connector === "function" ? "browser wallet" : connector.name;
        const pending = connect.isPending && (pendingId === undefined || pendingId === id);
        return (
          <button
            key={id}
            type="button"
            className={actionClass}
            disabled={connect.isPending}
            onClick={() => {
              setMessage(null);
              connect.mutate(
                { connector },
                {
                  onError(error) {
                    if (rejected(error)) setMessage("The wallet closed the request.");
                    else if (missingProvider(error)) setMessage("This browser has no injected wallet.");
                    else setMessage("The wallet could not connect.");
                  },
                },
              );
            }}
          >
            {pending ? "Connecting…" : `Connect ${name}`}
          </button>
        );
      })}
      {message ? <p role="status" className="w-full text-sm text-signal">{message}</p> : null}
    </div>
  );
}

function AddressLine({ address, chainId }: { address: `0x${string}`; chainId: number }) {
  const [copied, setCopied] = useState(false);
  const href = isBridgeChain(chainId) || chainId === lasna.id ? explorerAddress(chainId, address) : null;

  return (
    <p className="mt-3 flex flex-wrap items-center gap-2 font-mono text-xs text-ink">
      <span title={address}>{shortAddress(address)}</span>
      <button
        type="button"
        className="inline-flex min-h-11 min-w-11 items-center justify-center underline decoration-line underline-offset-2 hover:text-tide"
        onClick={() => {
          void navigator.clipboard.writeText(address).then(
            () => {
              setCopied(true);
              window.setTimeout(() => setCopied(false), 1500);
            },
            () => setCopied(false),
          );
        }}
      >
        {copied ? "Copied" : "Copy"}
      </button>
      {href ? (
        <a className="inline-flex min-h-11 min-w-11 items-center justify-center underline decoration-line underline-offset-2 hover:text-tide" href={href} target="_blank" rel="noreferrer">
          Explorer
        </a>
      ) : null}
    </p>
  );
}
