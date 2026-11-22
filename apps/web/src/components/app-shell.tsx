"use client";

import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import { Suspense, type ReactNode } from "react";

import type { DeploymentLoad } from "../deployment";
import { usePublicStatus } from "../use-public-status";
import { cx, quietClass } from "./classes";
import { ChainYoke } from "./chain-yoke";
import { NO_PREVIEW, ShellProvider, type PreviewFlags } from "./shell-context";
import { StatusBoard, StatusSummary } from "./status-board";

const wrap = "wrap mx-auto w-[calc(100%-2rem)] max-w-[1280px] sm:w-[calc(100%-3rem)]";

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
    <Frame deployment={deployment} preview={preview} query={params.toString()} probe>
      {children}
    </Frame>
  );
}

function Frame({
  deployment,
  preview,
  query = "",
  probe,
  children,
}: {
  deployment: DeploymentLoad;
  preview: PreviewFlags;
  query?: string;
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
      <div className="flex min-h-dvh flex-col" data-mock={deployment.status === "mock" ? "true" : "false"}>
        <a className="skip-link" href="#content">
          Skip to content
        </a>
        <Header mock={deployment.status === "mock"} />
        <main id="content" tabIndex={-1} className={cx(wrap, "flex-1 pb-12 sm:pb-16")}>
          {children}
        </main>
        <Utilities mock={deployment.status === "mock"} preview={preview} query={query} />
        <Footer />
      </div>
    </ShellProvider>
  );
}

function Header({ mock }: { mock: boolean }) {
  const pathname = usePathname();
  return (
    <header className="border-b border-line bg-card">
      <div className={cx(wrap, "flex flex-wrap items-center justify-between gap-x-3 gap-y-1 py-2")}>
        <Link
          href="/"
          className="inline-flex min-h-11 items-center gap-2 font-display text-xl font-extrabold tracking-tight text-ink hover:text-tide"
        >
          <Ring />
          Tandem
        </Link>
        <nav
          aria-label="Sections"
          className="order-last flex w-full gap-2 sm:order-none sm:ml-auto sm:w-auto"
        >
          {nav.map((item) => {
            const active = item.href === "/" ? pathname === "/" : pathname.startsWith(item.href);
            return (
              <Link
                key={item.href}
                href={item.href}
                aria-current={active ? "page" : undefined}
                className={cx(
                  "inline-flex min-h-11 flex-1 items-center justify-center rounded-full border px-4 text-sm font-semibold hover:border-tide hover:text-tide sm:flex-none",
                  active ? "border-tide bg-ground text-tide" : "border-line text-muted",
                )}
              >
                {item.label}
              </Link>
            );
          })}
        </nav>
        {mock ? (
          <span className="inline-flex items-center gap-2 whitespace-nowrap font-mono text-xs text-muted sm:ml-4">
            <span aria-hidden="true" className="h-2 w-2 rounded-full bg-tide" />
            Mock mode
          </span>
        ) : null}
      </div>
    </header>
  );
}

function Ring() {
  return (
    <span
      aria-hidden="true"
      className="relative inline-block size-5 shrink-0 rounded-full border-2 border-current before:absolute before:inset-1 before:rounded-full before:border before:border-current"
    />
  );
}

function Utilities({ mock, preview, query }: { mock: boolean; preview: PreviewFlags; query: string }) {
  return (
    <div className={cx(wrap, "mb-10 sm:mb-14")}>
      <details className="group border border-line bg-card">
        <summary className="flex min-h-11 cursor-pointer list-none flex-wrap items-center gap-x-4 gap-y-1 px-4 py-3 text-sm font-semibold hover:text-tide [&::-webkit-details-marker]:hidden">
          <span>Wallet and network status</span>
          <StatusSummary />
          <span
            aria-hidden="true"
            className="ml-auto size-2 shrink-0 rotate-45 border-r-2 border-b-2 border-current group-open:-rotate-135"
          />
        </summary>
        <div className="space-y-6 border-t border-line p-4 sm:p-6">
          <StatusBoard />
          <ChainYoke />
          {mock ? <MockControls preview={preview} query={query} /> : null}
        </div>
      </details>
    </div>
  );
}

function MockControls({ preview, query }: { preview: PreviewFlags; query: string }) {
  const pathname = usePathname();
  return (
    <section aria-labelledby="mock-controls">
      <h2 id="mock-controls" className="font-display text-lg font-semibold text-ink">Mock fault controls</h2>
      <p className="mt-1 text-sm text-muted">
        Quotes and pause flags use test fixtures. When connected, your wallet reports its current network.
      </p>
      <div className="mt-3 flex flex-wrap gap-2">
        {previewKeys.map((item) => {
          const active = preview[item.key];
          return (
            <Link
              key={item.state}
              href={previewHref(pathname, query, { ...preview, [item.key]: !active })}
              scroll={false}
              aria-label={active ? `${item.label} · On. Disable preview` : `${item.label}. Enable preview`}
              className={cx(quietClass, active && "border-signal bg-signal-wash")}
            >
              {item.label}{active ? " · On" : ""}
            </Link>
          );
        })}
        <Link href={previewHref(pathname, query, NO_PREVIEW)} scroll={false} className={quietClass}>
          Clear preview
        </Link>
      </div>
    </section>
  );
}

function previewHref(pathname: string, query: string, preview: PreviewFlags): string {
  const params = new URLSearchParams(query);
  for (const item of previewKeys) {
    params.delete("state", item.state);
    if (preview[item.key]) params.append("state", item.state);
  }
  const nextQuery = params.toString();
  return nextQuery ? `${pathname}?${nextQuery}` : pathname;
}

function Footer() {
  return (
    <footer className="bg-ink text-paper">
      <div className={cx(wrap, "grid gap-5 py-8 sm:py-10 md:grid-cols-2 md:items-start")}>
        <p className="inline-flex items-center gap-2 font-display text-xl font-extrabold tracking-tight">
          <Ring />
          Tandem
        </p>
        <div className="max-w-md space-y-2 text-sm leading-relaxed">
          <p>Tandem settles tUSDC transfers between Base Sepolia and Unichain Sepolia with a Reactive contract on Lasna.</p>
          <p className="text-paper/75">Prior art includes GoBridge, Reactive react-bridge, Across, and Stargate.</p>
        </div>
      </div>
    </footer>
  );
}
