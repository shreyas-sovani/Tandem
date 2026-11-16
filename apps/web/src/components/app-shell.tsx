"use client";

import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import { Suspense, type ReactNode } from "react";

import type { DeploymentLoad } from "../deployment";
import { usePublicStatus } from "../use-public-status";
import { cx } from "./classes";
import { ChainYoke } from "./chain-yoke";
import { NO_PREVIEW, ShellProvider, type PreviewFlags } from "./shell-context";
import { StatusBoard } from "./status-board";

const nav = [
  { href: "/", label: "Bridge" },
  { href: "/pool", label: "Pool" },
  { href: "/proof", label: "Proof" },
] as const;

const previewKeys = [
  { key: "hubPaused", state: "hub-paused", label: "Hub paused" },
  { key: "routePaused", state: "route-paused", label: "Route paused" },
  { key: "rpcError", state: "rpc-error", label: "RPC error" },
] as const;

export function AppShell({ deployment, children }: { deployment: DeploymentLoad; children: ReactNode }) {
  return (
    <Suspense
      fallback={
        <Frame deployment={deployment} preview={NO_PREVIEW} probe={false}>
          {children}
        </Frame>
      }
    >
      <SearchFrame deployment={deployment}>{children}</SearchFrame>
    </Suspense>
  );
}

function SearchFrame({ deployment, children }: { deployment: DeploymentLoad; children: ReactNode }) {
  const params = useSearchParams();
  const mock = deployment.status === "mock";
  const states = mock ? params.getAll("state") : [];
  const preview: PreviewFlags = {
    hubPaused: states.includes("hub-paused"),
    routePaused: states.includes("route-paused"),
    rpcError: states.includes("rpc-error"),
  };
  return (
    <Frame deployment={deployment} preview={preview} probe>
      {children}
    </Frame>
  );
}

function Frame({
  deployment,
  preview,
  probe,
  children,
}: {
  deployment: DeploymentLoad;
  preview: PreviewFlags;
  probe: boolean;
  children: ReactNode;
}) {
  const watch = usePublicStatus({
    enabled: probe,
    mock: deployment.status === "mock",
    hubAddress: deployment.status === "ready" ? deployment.hubAddress : null,
    invalidMessage: deployment.status === "invalid" ? deployment.message : null,
    previewRpcError: preview.rpcError,
  });

  return (
    <ShellProvider value={{ deployment, preview, status: watch.status, retryNow: watch.retryNow }}>
      <div className="min-h-full" data-mock={deployment.status === "mock" ? "true" : "false"}>
        <a className="skip-link" href="#content">
          Skip to content
        </a>
        <Header />
        {deployment.status === "mock" ? <MockBanner preview={preview} /> : null}
        <ChainYoke />
        <StatusBoard />
        <main id="content" tabIndex={-1} className="mx-auto w-full max-w-5xl px-4 pb-16 outline-none sm:px-6">
          {children}
        </main>
        <Footer />
      </div>
    </ShellProvider>
  );
}

function Header() {
  const pathname = usePathname();
  return (
    <header className="border-b border-line">
      <div className="mx-auto flex w-full max-w-5xl flex-wrap items-end justify-between gap-6 px-4 py-6 sm:px-6">
        <div>
          <p className="font-mono text-[0.65rem] uppercase tracking-[0.2em] text-hub">Testnet desk</p>
          <Link href="/" className="font-display text-4xl font-extrabold leading-none tracking-tight text-ink">
            Tandem
          </Link>
          <p className="mt-2 max-w-md text-sm text-muted">
            Cross-chain intents for test stablecoin tUSDC, settled by a Reactive contract. No relayer to run.
          </p>
        </div>
        <nav aria-label="Sections" className="flex flex-wrap gap-2">
          {nav.map((item) => {
            const active = item.href === "/" ? pathname === "/" : pathname.startsWith(item.href);
            return (
              <Link
                key={item.href}
                href={item.href}
                aria-current={active ? "page" : undefined}
                className={cx(
                  "inline-flex min-h-11 items-center rounded-sm border px-4 text-sm",
                  active ? "border-ink bg-ink text-paper" : "border-line bg-card text-ink",
                )}
              >
                {item.label}
              </Link>
            );
          })}
        </nav>
      </div>
    </header>
  );
}

function MockBanner({ preview }: { preview: PreviewFlags }) {
  const pathname = usePathname();
  return (
    <div className="border-b border-line bg-card">
      <div className="mx-auto flex w-full max-w-5xl flex-col gap-3 px-4 py-4 sm:px-6">
        <p className="text-sm text-ink">
          Mock mode. Quotes and pause flags are fixtures. A connected wallet still reports its real network.
        </p>
        <div className="flex flex-wrap gap-2" aria-label="Preview a fault">
          <Link href={pathname} className="inline-flex min-h-11 items-center rounded-sm border border-line px-3 text-sm">
            Clear preview
          </Link>
          {previewKeys.map((item) => {
            const active = preview[item.key];
            return (
              <Link
                key={item.state}
                href={previewHref(pathname, preview, item.key)}
                aria-pressed={active}
                className={cx(
                  "inline-flex min-h-11 items-center rounded-sm border px-3 text-sm",
                  active ? "border-signal bg-signal-wash text-ink" : "border-line bg-paper text-ink",
                )}
              >
                {item.label}
              </Link>
            );
          })}
        </div>
      </div>
    </div>
  );
}

function previewHref(pathname: string, preview: PreviewFlags, key: keyof PreviewFlags): string {
  const next: PreviewFlags = { ...preview, [key]: !preview[key] };
  const params = new URLSearchParams();
  if (next.hubPaused) params.append("state", "hub-paused");
  if (next.routePaused) params.append("state", "route-paused");
  if (next.rpcError) params.append("state", "rpc-error");
  const query = params.toString();
  return query.length > 0 ? `${pathname}?${query}` : pathname;
}

function Footer() {
  return (
    <footer className="border-t border-line">
      <p className="mx-auto w-full max-w-5xl px-4 py-6 text-sm text-muted sm:px-6">
        Tandem settles test stablecoin tUSDC with a Reactive contract on Lasna. No relayer to run. Prior art
        includes GoBridge, Reactive react-bridge, Across, and Stargate.
      </p>
    </footer>
  );
}
