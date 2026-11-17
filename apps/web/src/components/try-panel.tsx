"use client";

import { baseSepolia, faucetCooldownRemaining, readBalance, tandemTestUsdAbi, unichainSepolia } from "@tandem/sdk";
import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import { useEffect, useState } from "react";
import { BaseError, UserRejectedRequestError, encodeErrorResult, type Address, type Hash, type PublicClient } from "viem";
import {
  injected,
  ProviderNotFoundError,
  useBalance,
  useConnect,
  useConnection,
  useConnectors,
  usePublicClient,
  useWaitForTransactionReceipt,
  useWriteContract,
} from "wagmi";

import { tokenAddress, type DeploymentLoad } from "../deployment";
import { formatTusdc, shortAddress } from "../format";
import { chainLabel, isBridgeChain, type WalletChainId } from "../network";
import {
  SAMPLE_FAUCET_AMOUNT,
  SAMPLE_FAUCET_COOLDOWN_SEC,
  applySampleClaim,
  cooldownFromError,
  cooldownSentence,
  emptyEthSentence,
  formatRemaining,
  initialSampleBooks,
  remainingUntil,
  sampleAvailableAt,
  sampleBalance,
  type SampleBooks,
  type SampleChainId,
} from "../try-model";
import { actionClass, cx, quietClass } from "./classes";
import { useShell } from "./shell-context";

const CHAINS = [baseSepolia.id, unichainSepolia.id] as const;

const ETH_FAUCETS = [
  {
    chainId: baseSepolia.id,
    href: "https://portal.cdp.coinbase.com/onchain-tools/faucet",
    label: "Base Sepolia ETH faucet",
    hint: "Coinbase Developer Platform. Choose Base Sepolia.",
  },
  {
    chainId: unichainSepolia.id,
    href: "https://console.optimism.io/faucet/",
    label: "Unichain Sepolia ETH faucet",
    hint: "Superchain faucet. Choose Unichain Sepolia.",
  },
] as const;

type ChainRead = { value: bigint } | { error: true };

type ReadMap = {
  account: Address;
  values: Partial<Record<SampleChainId, ChainRead>>;
};

type Notice = { kind: "credit" | "info"; text: string };

export function TryPanel() {
  const shell = useShell();
  const params = useSearchParams();
  const pathname = usePathname();
  const connection = useConnection();
  const deployment = shell.deployment;
  const mock = deployment.status === "mock";
  const connected = connection.status === "connected";
  const address = connected ? connection.address : undefined;
  const walletChainId = connected ? connection.chainId : undefined;
  const onBridgeChain = walletChainId !== undefined && isBridgeChain(walletChainId);

  const [picked, setPicked] = useState<WalletChainId>(baseSepolia.id);
  const [books, setBooks] = useState<SampleBooks>(initialSampleBooks);
  const [nowSec, setNowSec] = useState<bigint | null>(null);
  const [liveUntil, setLiveUntil] = useState<bigint | undefined>(undefined);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [hash, setHash] = useState<Hash | undefined>(undefined);
  const [reads, setReads] = useState<ReadMap | null>(null);
  const [refresh, setRefresh] = useState(0);
  const [mounted, setMounted] = useState(false);

  const selected: WalletChainId = onBridgeChain ? walletChainId : picked;
  const baseClient = usePublicClient({ chainId: baseSepolia.id });
  const uniClient = usePublicClient({ chainId: unichainSepolia.id });
  const selectedClient = selected === baseSepolia.id ? baseClient : uniClient;
  const hasClient = mounted && selectedClient !== undefined;
  const claim = useWriteContract();
  const receipt = useWaitForTransactionReceipt({ hash });

  const eth = useBalance({
    address,
    chainId: selected,
    query: { enabled: connected },
  });
  const ethLoading = connected && eth.isLoading;
  const ethFailed = connected && eth.isError;
  const ethZero = connected && eth.isSuccess && eth.data.value === 0n;
  const previewEmpty = mock && !connected && params.get("eth") === "empty";
  const showEmpty = previewEmpty || ethZero;

  const until = mock ? sampleAvailableAt(books, selected) : liveUntil;
  const remaining = nowSec !== null ? remainingUntil(until, nowSec, faucetCooldownRemaining, faucetRevert) : undefined;
  const confirming = hash !== undefined && receipt.isLoading;
  const mode = mock ? "mock" : deployment.status === "ready" && hasClient ? "live" : "unpublished";

  useEffect(() => {
    setMounted(true);
  }, []);

  useEffect(() => {
    if (until === undefined) return;
    let id = 0;
    const tick = () => {
      const now = BigInt(Math.floor(Date.now() / 1000));
      setNowSec(now);
      if (now >= until) window.clearInterval(id);
    };
    tick();
    id = window.setInterval(tick, 1000);
    return () => window.clearInterval(id);
  }, [until]);

  useEffect(() => {
    if (!receipt.isSuccess || hash === undefined) return;
    setRefresh((current) => current + 1);
    setNotice({ kind: "info", text: "Claim confirmed. The tUSDC balance is refreshing." });
  }, [receipt.isSuccess, hash]);

  useEffect(() => {
    if (!receipt.isError || hash === undefined) return;
    setNotice({ kind: "info", text: "The claim transaction did not confirm." });
  }, [receipt.isError, hash]);

  useEffect(() => {
    if (!mounted || mock || deployment.status !== "ready" || address === undefined) return;
    const tokens = deployment.tokens;
    let cancelled = false;
    const pairs = [
      [baseSepolia.id, baseClient, tokens.baseSepolia],
      [unichainSepolia.id, uniClient, tokens.unichainSepolia],
    ] as const;
    for (const [chainId, client, token] of pairs) {
      if (!isReadClient(client)) continue;
      void readBalance(client, token, address).then(
        (value) => {
          if (cancelled) return;
          setReads((current) => ({
            account: address,
            values: { ...(current?.account === address ? current.values : {}), [chainId]: { value } },
          }));
        },
        () => {
          if (cancelled) return;
          setReads((current) => ({
            account: address,
            values: { ...(current?.account === address ? current.values : {}), [chainId]: { error: true } },
          }));
        },
      );
    }
    return () => {
      cancelled = true;
    };
  }, [mounted, mock, deployment, address, baseClient, uniClient, refresh]);

  function onClaim() {
    if (showEmpty) return;
    if (mock) {
      const now = BigInt(Math.floor(Date.now() / 1000));
      setNowSec(now);
      const result = applySampleClaim(books, selected, now, faucetCooldownRemaining, faucetRevert);
      if (result.kind === "credited") {
        setBooks(result.books);
        setNotice({
          kind: "credit",
          text: `Sample claim of ${formatTusdc(result.amount)} tUSDC on ${chainLabel(selected)}. No transaction was sent.`,
        });
      }
      return;
    }
    if (deployment.status !== "ready" || !hasClient) return;
    const token = tokenAddress(deployment, selected);
    if (token === null) return;
    setNotice(null);
    setHash(undefined);
    claim.writeContract(
      {
        abi: tandemTestUsdAbi,
        address: token,
        functionName: "faucet",
        chainId: selected,
      },
      {
        onSuccess(nextHash) {
          setHash(nextHash);
          setNotice({ kind: "info", text: "Claim sent. The balance updates when the transaction confirms." });
        },
        onError(error) {
          const now = BigInt(Math.floor(Date.now() / 1000));
          const wait = cooldownFromError(error, now, faucetCooldownRemaining);
          if (wait !== undefined) {
            setNowSec(now);
            setLiveUntil(now + wait);
            setNotice(null);
            return;
          }
          setNotice({
            kind: "info",
            text: rejected(error) ? "The wallet closed the request." : "The faucet claim did not go through.",
          });
        },
      },
    );
  }

  const hold = claimHold({
    mock,
    deployment,
    mounted,
    hasClient,
    connected,
    onBridgeChain,
    ethLoading,
    ethFailed,
    showEmpty,
  });
  const pending = !mock && (claim.isPending || confirming);
  const faucet = ETH_FAUCETS.find((item) => item.chainId === selected) ?? ETH_FAUCETS[0];

  return (
    <section
      className="border-b border-line pb-8 pt-2"
      aria-labelledby="try-steps"
      data-try-panel={mode}
      data-deployment={deployment.status}
    >
      <p className="font-mono text-[0.65rem] uppercase tracking-[0.18em] text-hub">Start</p>
      <h2 id="try-steps" className="mt-2 font-display text-4xl font-bold tracking-tight text-ink">
        Try it in 3 steps
      </h2>
      <p className="mt-3 max-w-2xl text-base text-muted">
        Connect a wallet that holds a little testnet ETH, claim test tUSDC, then bridge it on the desk below.
      </p>

      <ol className="mt-8 space-y-4">
        <li className="rounded-sm border border-line bg-card p-4">
          <h3 className="font-display text-2xl text-ink">1. Connect a wallet</h3>
          <p className="mt-2 max-w-2xl text-sm text-muted">
            Use the browser wallet already wired into this app. A little testnet ETH on each chain pays for the
            claim and the bridge.
          </p>
          {connected && address !== undefined ? (
            <p className="mt-3 text-sm text-ink">
              Connected as <span className="font-mono">{shortAddress(address)}</span>
              {walletChainId !== undefined ? ` on ${chainLabel(walletChainId)}` : ""}.
            </p>
          ) : (
            <div className="mt-3">
              <ConnectButtons />
            </div>
          )}
          <ul className="mt-4 space-y-3">
            {ETH_FAUCETS.map((item) => (
              <li key={item.chainId}>
                <a href={item.href} className="text-sm text-ink underline decoration-line underline-offset-4" target="_blank" rel="noreferrer">
                  {item.label}
                </a>
                <p className="mt-1 text-sm text-muted">{item.hint}</p>
              </li>
            ))}
          </ul>
        </li>

        <li className="rounded-sm border border-line bg-card p-4">
          <h3 className="font-display text-2xl text-ink">2. Get test tUSDC</h3>
          <p className="mt-2 max-w-2xl text-sm text-muted">
            {mock
              ? `The sample mint is ${formatTusdc(SAMPLE_FAUCET_AMOUNT)} tUSDC, then waits ${formatRemaining(SAMPLE_FAUCET_COOLDOWN_SEC)}. It stays in this browser.`
              : deployment.status === "ready"
                ? `The published faucet mints ${formatTusdc(BigInt(deployment.faucetAmount))} tUSDC, then waits ${formatRemaining(BigInt(deployment.faucetCooldownSec))}.`
                : "Get test tUSDC calls faucet() on the selected chain once the token is published."}
          </p>

          <div className="mt-4 grid gap-3 sm:grid-cols-2" aria-label="tUSDC balances">
            {CHAINS.map((chainId) => (
              <BalanceCard
                key={chainId}
                chainId={chainId}
                deployment={deployment}
                mock={mock}
                mounted={mounted}
                connected={connected}
                books={books}
                reads={reads}
                address={address}
                clientReady={chainId === baseSepolia.id ? baseClient !== undefined : uniClient !== undefined}
              />
            ))}
          </div>

          {mock && !onBridgeChain ? (
            <div className="mt-4" aria-label="Sample chain">
              <p className="text-sm text-muted">Sample chain. No wallet is required.</p>
              <div className="mt-2 flex flex-wrap gap-2">
                {CHAINS.map((chainId) => (
                  <button
                    key={chainId}
                    type="button"
                    aria-pressed={selected === chainId}
                    className={cx(
                      "inline-flex min-h-11 items-center rounded-sm border px-3 text-sm",
                      selected === chainId ? "border-ink bg-ink text-paper" : "border-line bg-paper text-ink",
                    )}
                    onClick={() => setPicked(chainId)}
                  >
                    {chainLabel(chainId)}
                  </button>
                ))}
              </div>
            </div>
          ) : (
            <p className="mt-4 text-sm text-muted">
              {onBridgeChain
                ? `The claim uses ${chainLabel(selected)}, the chain this wallet is on.`
                : "Pick a chain after the wallet is on Base Sepolia or Unichain Sepolia."}
            </p>
          )}

          <div className="mt-4 flex flex-wrap gap-2">
            <button type="button" className={actionClass} disabled={hold !== null || showEmpty || pending} onClick={onClaim}>
              {pending ? "Claiming…" : "Get test tUSDC"}
            </button>
            {mock && !connected ? (
              <Link href={hrefWithEth(pathname, params, !previewEmpty)} className={quietClass}>
                {previewEmpty ? "Clear the empty-ETH preview" : "Preview an empty ETH balance"}
              </Link>
            ) : null}
          </div>

          {showEmpty && faucet ? (
            <p className="mt-3 text-sm text-signal" role="alert" data-eth="empty" data-eth-source={previewEmpty ? "sample" : "wallet"}>
              {emptyEthSentence(chainLabel(selected))}{" "}
              <a href={faucet.href} className="underline decoration-line underline-offset-4" target="_blank" rel="noreferrer">
                {faucet.label}
              </a>
              {previewEmpty ? " Sample data. No wallet is connected." : null}
            </p>
          ) : null}
          {hold !== null ? <p className="mt-3 text-sm text-signal">{hold}</p> : null}
          {notice !== null ? (
            <p className="mt-3 text-sm text-ink" aria-live="polite" data-claim={mock ? "sample" : "live"} data-sample={mock ? "true" : "false"}>
              {notice.text}
            </p>
          ) : null}
          {remaining !== undefined ? (
            <p className="mt-3 text-sm text-ink" data-cooldown="true">
              {cooldownSentence(remaining)}
            </p>
          ) : null}
        </li>

        <li className="rounded-sm border border-line bg-card p-4">
          <h3 className="font-display text-2xl text-ink">3. Bridge</h3>
          <p className="mt-2 max-w-2xl text-sm text-muted">
            The bridge desk on this page already takes the direction, the amount, and the timeline.
          </p>
          <a href="#bridge-desk" className={`${quietClass} mt-4`}>
            Go to the bridge desk
          </a>
        </li>
      </ol>

      <p className="mt-4 text-sm text-ink">
        <Link href="/proof" className="underline decoration-line underline-offset-4">
          No wallet? See Proof
        </Link>
      </p>
    </section>
  );
}

function BalanceCard({
  chainId,
  deployment,
  mock,
  mounted,
  connected,
  books,
  reads,
  address,
  clientReady,
}: {
  chainId: SampleChainId;
  deployment: DeploymentLoad;
  mock: boolean;
  mounted: boolean;
  connected: boolean;
  books: SampleBooks;
  reads: ReadMap | null;
  address: Address | undefined;
  clientReady: boolean;
}) {
  const live = reads !== null && reads.account === address ? reads.values[chainId] : undefined;
  let text = "Publishes with the token.";
  let raw: string | null = null;
  const sample = mock;
  if (mock) {
    const amount = sampleBalance(books, chainId);
    raw = amount.toString();
    text = `${formatTusdc(amount)} tUSDC`;
  } else if (deployment.status === "ready" && mounted && clientReady && connected && address !== undefined) {
    if (live && "value" in live) {
      raw = live.value.toString();
      text = `${formatTusdc(live.value)} tUSDC`;
    } else if (live && "error" in live) {
      text = "The balance could not be read.";
    } else {
      text = "Reading the balance.";
    }
  } else if (deployment.status === "ready" && mounted && !clientReady) {
    text = "No public client is wired for this chain.";
  } else if (deployment.status === "ready" && mounted && !connected) {
    text = "Connect a wallet to read this balance.";
  } else if (deployment.status === "ready") {
    text = "Checking the public client.";
  } else if (deployment.status === "invalid") {
    text = deployment.message;
  }

  return (
    <div className="rounded-sm border border-line bg-paper px-3 py-3" data-chain={chainId}>
      <span
        className={cx("mb-2 block h-1 w-8", chainId === baseSepolia.id ? "bg-basechain" : "bg-unichain")}
        aria-hidden="true"
      />
      <p className="text-sm text-muted">{chainLabel(chainId)}</p>
      <p className="mt-1 font-mono text-lg tabular-nums text-ink" data-balance={raw ?? ""} data-sample={sample ? "true" : "false"}>
        {text}
        {sample ? <span className="mt-1 block font-body text-sm text-muted">Sample data.</span> : null}
      </p>
    </div>
  );
}

function claimHold(input: {
  mock: boolean;
  deployment: DeploymentLoad;
  mounted: boolean;
  hasClient: boolean;
  connected: boolean;
  onBridgeChain: boolean;
  ethLoading: boolean;
  ethFailed: boolean;
  showEmpty: boolean;
}): string | null {
  if (input.mock || input.showEmpty) return null;
  if (input.deployment.status === "invalid") return input.deployment.message;
  if (input.deployment.status !== "ready") {
    return "A live claim appears after the token is published. This page does not open another RPC client for it.";
  }
  if (!input.mounted) return "Checking the public client for this chain.";
  if (!input.hasClient) {
    return "The token address is published. The claim waits until the public client for this chain is available.";
  }
  if (!input.connected) return "Connect a wallet to claim tUSDC.";
  if (!input.onBridgeChain) return "Switch to Base Sepolia or Unichain Sepolia with the chain plates above.";
  if (input.ethLoading) return "Reading the ETH balance.";
  if (input.ethFailed) return "The ETH balance could not be read.";
  return null;
}

function ConnectButtons() {
  const connectors = useConnectors().filter((connector) => connector.type === "injected");
  const connect = useConnect();
  const [message, setMessage] = useState<string | null>(null);
  const list = connectors.length > 0 ? connectors : [injected()];

  return (
    <div className="flex flex-wrap gap-2">
      {list.map((connector) => {
        const id = typeof connector === "function" ? "injected" : connector.id;
        const name = typeof connector === "function" ? "browser wallet" : connector.name;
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
            {connect.isPending ? "Connecting…" : `Connect ${name}`}
          </button>
        );
      })}
      {message !== null ? <p className="w-full text-sm text-signal">{message}</p> : null}
    </div>
  );
}

function hrefWithEth(pathname: string, params: { toString(): string }, empty: boolean): string {
  const next = new URLSearchParams(params.toString());
  if (empty) next.set("eth", "empty");
  else next.delete("eth");
  const query = next.toString();
  return query.length > 0 ? `${pathname}?${query}` : pathname;
}

function faucetRevert(availableAt: bigint) {
  return encodeErrorResult({
    abi: tandemTestUsdAbi,
    errorName: "FaucetCooldown",
    args: [availableAt],
  });
}

function isReadClient(client: PublicClient | undefined): client is PublicClient {
  return client !== undefined;
}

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
