"use client";

import { baseSepolia, explorerTx, lasna, unichainSepolia, Tier } from "@tandem/sdk";
import { useEffect, useRef, useState } from "react";
import { BaseError, UserRejectedRequestError } from "viem";
import { injected, useConnect, useConnection, useConnectors, useSwitchChain } from "wagmi";

import {
  DEFAULT_DEADLINE_MINUTES,
  MIN_DEADLINE_BUFFER_SEC,
  QUOTE_REFRESH_MS,
  bridgeGate,
  defaultMaxFeeBps,
  followUpScript,
  openingScript,
  outcomeLabel,
  parseBps,
  parseMinutes,
  parseTusdcInput,
  phaseAfter,
  pokeReady,
  queuePosition,
  readSummaryEta,
  refundReady,
  runMode,
  sampleHash,
  usableRecipient,
  type BlockReason,
  type ChainRole,
  type FollowUp,
  type Phase,
  type RunMode,
  type SamplePath,
  type ScriptStep,
} from "../bridge-model";
import {
  MOCK_MAX_ORDER,
  MOCK_MIN_ORDER,
  SAMPLE_RECIPIENT,
  mockEtaMs,
  mockQuote,
  type MockLiquidity,
} from "../fixtures";
import { formatElapsed, formatEta, formatFaceValue, formatTier, formatTusdc } from "../format";
import { chainLabel, type WalletChainId } from "../network";
import { previewPausedChainId } from "../protocol";
import { actionClass, cx, quietClass } from "./classes";
import { useShell } from "./shell-context";

type Direction = {
  src: typeof baseSepolia.id | typeof unichainSepolia.id;
  dst: typeof baseSepolia.id | typeof unichainSepolia.id;
};

type DeskStep = {
  kind: ScriptStep["kind"];
  label: string;
  chain: ChainRole;
  txHash: `0x${string}`;
  observedAtMs: number;
};

type Run = {
  startedAtMs: number;
  mode: RunMode;
  verified: boolean;
  phase: Phase;
  steps: DeskStep[];
  deadlineSec: number;
  fillRequestedAtMs: number | null;
  sampleNowMs: number | null;
  followUp: FollowUp | null;
  finishedAtMs: number | null;
  queuePosition: bigint | null;
};

const baseToUni: Direction = { src: baseSepolia.id, dst: unichainSepolia.id };

const fieldClass = "block w-full min-w-0 min-h-11 border border-line bg-ground px-3 text-ink";

const PATHS: readonly { id: SamplePath; label: string; detail: string }[] = [
  {
    id: "fill",
    label: "Fill",
    detail:
      "The sample runs to the destination payment. Filled appears only after that step is on the timeline.",
  },
  {
    id: "queue",
    label: "Queue",
    detail:
      "Sample destination inventory is thin, so the order waits. Liquidity can arrive on this desk.",
  },
  {
    id: "refund",
    label: "Refund after deadline",
    detail:
      "The sample stays queued. Request refund waits until the deadline. The sample clock can move past it. No transaction is sent.",
  },
  {
    id: "stuck",
    label: "Stuck fill",
    detail: "The sample requests a fill, then waits. Poke appears after 30 seconds.",
  },
];

function applyStep(
  current: Run | null,
  startedAtMs: number,
  mode: RunMode,
  item: ScriptStep,
): Run | null {
  if (!current || current.startedAtMs !== startedAtMs) return current;
  const observedAtMs = Date.now();
  const steps = [
    ...current.steps,
    {
      kind: item.kind,
      label: item.label,
      chain: item.chain,
      txHash: sampleHash(item.kind),
      observedAtMs,
    },
  ];
  const paid = steps.some((entry) => entry.kind === "destination");
  const phase = phaseAfter(item.kind, mode);
  const safePhase = phase === "filled" && !paid ? current.phase : phase;
  return {
    ...current,
    steps,
    phase: safePhase,
    fillRequestedAtMs:
      item.kind === "fill"
        ? (current.fillRequestedAtMs ?? observedAtMs)
        : current.fillRequestedAtMs,
    finishedAtMs:
      safePhase === "filled" || safePhase === "refunded" ? observedAtMs : current.finishedAtMs,
  };
}

export function BridgeView() {
  const shell = useShell();
  const connection = useConnection();
  const deployment = shell.deployment;
  const mock = deployment.status === "mock";
  const [direction, setDirection] = useState<Direction>(baseToUni);
  const [path, setPath] = useState<SamplePath>("fill");
  const [amountText, setAmountText] = useState("10");
  const [minutesText, setMinutesText] = useState(String(DEFAULT_DEADLINE_MINUTES));
  const [recipientDraft, setRecipientDraft] = useState<string | null>(null);
  const [maxFeeDraft, setMaxFeeDraft] = useState("");
  const [maxFeeEdited, setMaxFeeEdited] = useState(false);
  const [approvedAmount, setApprovedAmount] = useState(0n);
  const [refreshIndex, setRefreshIndex] = useState(0);
  const [quotedAt, setQuotedAt] = useState<number | null>(null);
  const [nowMs, setNowMs] = useState<number | null>(null);
  const [summary, setSummary] = useState<unknown>(null);
  const [run, setRun] = useState<Run | null>(null);

  const alive = useRef(true);
  const timers = useRef<number[]>([]);
  const followLock = useRef(false);

  const flipped = direction.src === unichainSepolia.id;
  const connected = connection.status === "connected";
  const walletChainId = connected ? connection.chainId : undefined;
  const recipientText =
    recipientDraft ??
    (connected && connection.address ? connection.address : mock ? SAMPLE_RECIPIENT : "");
  const liquidity: MockLiquidity = path === "queue" || path === "refund" ? "thin" : "posted";
  const amount = parseTusdcInput(amountText);
  const minutes = parseMinutes(minutesText);
  const recipient = usableRecipient(recipientText);
  const quote = mock && amount !== null ? mockQuote(direction.src, amount, liquidity) : null;
  const maxFeeText = maxFeeEdited
    ? maxFeeDraft
    : quote
      ? defaultMaxFeeBps(quote.feeBps).toString()
      : "";
  const maxFeeBps = parseBps(maxFeeText);
  const wrongNetwork = connected && walletChainId !== direction.src;
  const hubPaused =
    (mock && shell.preview.hubPaused) ||
    (shell.status.phase === "ready" && shell.status.hub.phase === "paused");
  const routePaused =
    (mock && shell.preview.routePaused && direction.dst === previewPausedChainId()) ||
    (shell.status.phase === "ready" &&
      shell.status.routes.phase === "known" &&
      shell.status.routes.pausedChainIds.includes(direction.dst));
  const rpcUnconfirmed = (mock && shell.preview.rpcError) || shell.status.phase === "error";
  const gate = bridgeGate({
    mock,
    wrongNetwork,
    hubPaused,
    routePaused,
    rpcUnconfirmed,
    amount,
    minOrder: MOCK_MIN_ORDER,
    maxOrder: MOCK_MAX_ORDER,
    recipientOk: recipient !== null,
    maxFeeBps,
    quoteFeeBps: quote?.feeBps ?? null,
    minutes,
    minDeadlineBufferSec: MIN_DEADLINE_BUFFER_SEC,
    approvedAmount,
  });
  const stopwatchRunning = run !== null && run.finishedAtMs === null;
  const directionKey = direction.src === baseSepolia.id ? "84532->1301" : "1301->84532";
  const etaMode = !quote
    ? null
    : !quote.fillableNow
      ? "queue-settle"
      : quote.tier === Tier.Verified
        ? "verified"
        : "instant";
  const measured =
    summary !== null && etaMode !== null ? readSummaryEta(summary, directionKey, etaMode) : null;
  const refreshAgeSec =
    nowMs !== null && quotedAt !== null ? Math.max(0, Math.floor((nowMs - quotedAt) / 1000)) : null;
  const withinBounds = amount !== null && amount >= MOCK_MIN_ORDER && amount <= MOCK_MAX_ORDER;
  const covered = amount !== null && approvedAmount >= amount;
  const resolved = quote ? runMode(path, quote.fillableNow) : "fill";

  useEffect(() => {
    alive.current = true;
    return () => {
      alive.current = false;
      for (const id of timers.current) window.clearTimeout(id);
      timers.current = [];
    };
  }, []);

  useEffect(() => {
    if (!mock) return;
    const delay = stopwatchRunning ? 100 : 1_000;
    setNowMs(Date.now());
    const id = window.setInterval(() => setNowMs(Date.now()), delay);
    return () => window.clearInterval(id);
  }, [mock, stopwatchRunning]);

  useEffect(() => {
    if (!mock) return;
    setQuotedAt(Date.now());
    setRefreshIndex(0);
    const id = window.setInterval(() => {
      setQuotedAt(Date.now());
      setRefreshIndex((value) => value + 1);
    }, QUOTE_REFRESH_MS);
    return () => window.clearInterval(id);
  }, [mock, direction.src, direction.dst, amountText, path]);

  useEffect(() => {
    if (!mock) return;
    let cancelled = false;
    void fetch("/results/summary.json")
      .then(async (response) => {
        if (!response.ok) return null;
        return (await response.json()) as unknown;
      })
      .then((body) => {
        if (!cancelled && body !== null) setSummary(body);
      })
      .catch(() => undefined);
    return () => {
      cancelled = true;
    };
  }, [mock]);

  function clearTimers() {
    for (const id of timers.current) window.clearTimeout(id);
    timers.current = [];
  }

  function schedule(script: readonly ScriptStep[], startedAtMs: number, mode: RunMode) {
    for (const item of script) {
      const id = window.setTimeout(() => {
        if (!alive.current) return;
        setRun((current) => applyStep(current, startedAtMs, mode, item));
      }, item.delayMs);
      timers.current.push(id);
    }
  }

  function onApprove() {
    if (!mock || gate.approve.length > 0 || amount === null) return;
    setApprovedAmount(amount);
  }

  function onBridge() {
    if (!mock || gate.bridge.length > 0 || amount === null || minutes === null || quote === null)
      return;
    const nowSec = Math.floor(Date.now() / 1000);
    const deadlineSec = nowSec + minutes * 60;
    if (deadlineSec < nowSec + MIN_DEADLINE_BUFFER_SEC) return;
    clearTimers();
    followLock.current = false;
    const startedAtMs = Date.now();
    const mode = runMode(path, quote.fillableNow);
    const verified = quote.tier === Tier.Verified;
    setNowMs(startedAtMs);
    setRun({
      startedAtMs,
      mode,
      verified,
      phase: "running",
      steps: [],
      deadlineSec,
      fillRequestedAtMs: null,
      sampleNowMs: null,
      followUp: null,
      finishedAtMs: null,
      queuePosition: queuePosition(quote),
    });
    schedule(openingScript(mode, verified), startedAtMs, mode);
  }

  function onFollowUp(action: FollowUp) {
    if (!mock || run === null || followLock.current || wrongNetwork) return;
    const clock = run.sampleNowMs ?? nowMs;
    if (action === "poke") {
      if (
        run.mode !== "stuck" ||
        run.phase !== "stuck" ||
        run.fillRequestedAtMs === null ||
        nowMs === null
      )
        return;
      if (!pokeReady(nowMs, run.fillRequestedAtMs)) return;
      if (run.steps.some((entry) => entry.kind === "destination")) return;
    }
    if (action === "refund") {
      if (
        run.mode !== "refund" ||
        run.phase !== "queued" ||
        clock === null ||
        !refundReady(clock, run.deadlineSec)
      ) {
        return;
      }
    }
    if (action === "liquidity" && (run.mode !== "queue" || run.phase !== "queued")) return;
    followLock.current = true;
    const startedAtMs = run.startedAtMs;
    const mode = run.mode;
    const verified = run.verified;
    setRun((current) =>
      current && current.startedAtMs === startedAtMs ? { ...current, followUp: action } : current,
    );
    schedule(followUpScript(action, verified), startedAtMs, mode);
  }

  function passSampleDeadline() {
    setRun((current) => {
      if (!current || current.mode !== "refund" || current.phase !== "queued") return current;
      return { ...current, sampleNowMs: (current.deadlineSec + 1) * 1000 };
    });
  }

  function clearSample() {
    clearTimers();
    followLock.current = false;
    setRun(null);
  }

  const label = run ? outcomeLabel(run.phase, run.steps) : null;
  const filled = label === "Filled";
  const clockMs = run ? (run.sampleNowMs ?? nowMs) : null;
  const refundIsReady = run !== null && clockMs !== null && refundReady(clockMs, run.deadlineSec);
  const pokeIsReady =
    run !== null &&
    run.mode === "stuck" &&
    run.phase === "stuck" &&
    run.followUp === null &&
    run.fillRequestedAtMs !== null &&
    nowMs !== null &&
    pokeReady(nowMs, run.fillRequestedAtMs) &&
    !run.steps.some((entry) => entry.kind === "destination");
  const shownPosition =
    quote && !quote.fillableNow ? queuePosition(quote) : (run?.queuePosition ?? null);
  const sampleRecipient = mock && recipientText.toLowerCase() === SAMPLE_RECIPIENT.toLowerCase();

  return (
    <>
      <section
        className="hero hero--collage wrap grid min-w-0 gap-6 pb-10 pt-5 md:min-h-[calc(100svh-61px)] md:grid-cols-2 md:items-center md:pb-12 md:pt-8"
        data-enter
        aria-labelledby="bridge-heading"
      >
        <div className="hero__text min-w-0" data-moment="liquid-type">
          <h1
            id="bridge-heading"
            className="mo-lt__type font-display text-ink"
            data-enter-whole
          >
            Bridge test tUSDC
          </h1>
          <p className="mt-3 text-base leading-relaxed text-muted sm:mt-6 sm:max-w-[31ch] lg:text-xl">
            Move tUSDC between Base Sepolia and Unichain Sepolia. A Reactive contract on Lasna settles the transfer.
          </p>
          <a
            href="#testnet-setup"
            className="mt-1 inline-flex min-h-11 items-center gap-2 text-sm font-semibold text-tide underline decoration-tide/35 underline-offset-4 sm:mt-4"
          >
            Set up your wallet and test funds
            <span aria-hidden="true">↓</span>
          </a>
          <div
            className="bridge-route-diagram relative mt-8 hidden grid-cols-[repeat(3,minmax(0,1fr))] sm:grid md:mt-12"
            role="img"
            aria-label={`Bridge route from ${chainLabel(direction.src)} through Lasna to ${chainLabel(direction.dst)}`}
          >
            <div className="pointer-events-none absolute left-[16.667%] right-[16.667%] top-[14px] border-t border-dashed border-tide/45" aria-hidden="true" />
            {[
              { name: chainLabel(direction.src), role: "Source", hub: false },
              { name: chainLabel(lasna.id), role: "Settlement", hub: true },
              { name: chainLabel(direction.dst), role: "Destination", hub: false },
            ].map((node) => (
              <div key={node.role} className="relative grid justify-items-center gap-1 px-1 text-center" aria-hidden="true">
                <span className={cx("mb-1 grid size-7 place-items-center rounded-full border", node.hub ? "border-tide bg-tide text-tide-ink" : "border-tide/50 bg-ground text-tide")}>
                  <span className={cx("size-2 rounded-full", node.hub ? "border border-current" : "bg-current")} />
                </span>
                <span className="text-xs font-semibold text-ink sm:text-sm">{node.name}</span>
                <span className="font-mono text-[0.625rem] uppercase tracking-wide text-muted">{node.role}</span>
              </div>
            ))}
          </div>
        </div>

        <div className="hero__art bridge-sky bg-topglow min-w-0 border border-line p-2 sm:p-5 lg:p-7">
          <form
            id="bridge-desk"
            className="app-frame min-w-0 scroll-mt-6 border border-line bg-card shadow-[0_16px_44px_-24px_#1b3e86a8]"
            data-bridge-desk="true"
            data-bridge-blocks={gate.bridge.join(" ") || "none"}
            aria-labelledby="bridge-form-heading"
            tabIndex={-1}
            noValidate
            onSubmit={(event) => {
              event.preventDefault();
              onBridge();
            }}
          >
            <div className="sr-only flex-wrap items-center justify-between gap-x-4 gap-y-1 border-b border-line px-3 py-3 sm:not-sr-only sm:flex sm:px-5">
              <p id="bridge-form-heading" className="font-display text-lg font-bold tracking-tight text-ink">
                Transfer
              </p>
              <span className="font-mono text-[0.625rem] uppercase tracking-wide text-muted">
                {mock ? "Sample transfer" : "Testnet transfer"}
              </span>
            </div>
            <div className="space-y-2 p-3 sm:space-y-3 sm:p-5">
              <div className="grid grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] items-stretch gap-1 sm:gap-2">
                <RouteEndpoint chainId={direction.src} label="From" />
                <button
                  type="button"
                  className="grid size-11 place-items-center self-center rounded-full border border-line bg-card text-lg font-semibold text-tide hover:border-tide"
                  aria-label="Swap direction"
                  title="Swap direction"
                  onClick={() =>
                    setDirection(flipped ? baseToUni : { src: unichainSepolia.id, dst: baseSepolia.id })
                  }
                >
                  <span aria-hidden="true">⇄</span>
                </button>
                <RouteEndpoint chainId={direction.dst} label="To" />
              </div>

              <label className="block min-w-0 text-sm font-semibold text-ink" htmlFor="bridge-amount">
                Amount
                <span className="relative mt-1 block">
                  <input
                    id="bridge-amount"
                    className={`${fieldClass} pr-20 font-mono text-lg tabular-nums`}
                    inputMode="decimal"
                    autoComplete="off"
                    value={amountText}
                    aria-invalid={gate.bridge.includes("amount-outside") ? true : undefined}
                    onChange={(event) => setAmountText(event.target.value)}
                    aria-label="Amount (tUSDC)"
                  />
                  <span className="pointer-events-none absolute inset-y-0 right-3 flex items-center font-mono text-xs text-muted" aria-hidden="true">tUSDC</span>
                </span>
              </label>
              <label className="block min-w-0 text-sm font-semibold text-ink" htmlFor="bridge-recipient">
                Recipient
                {sampleRecipient ? <span className="ml-2 text-xs font-medium text-muted">Sample address</span> : null}
                <input
                  id="bridge-recipient"
                  className={`${fieldClass} mt-1 font-mono text-xs sm:text-sm`}
                  autoComplete="off"
                  autoCapitalize="off"
                  autoCorrect="off"
                  spellCheck={false}
                  value={recipientText}
                  aria-invalid={gate.bridge.includes("missing-recipient") ? true : undefined}
                  onChange={(event) => setRecipientDraft(event.target.value)}
                />
              </label>
              {connected && recipientDraft !== null ? (
                <button type="button" className={quietClass} onClick={() => setRecipientDraft(null)}>
                  Use connected address
                </button>
              ) : null}
              <details className="border-y border-line">
                <summary className="min-h-11 cursor-pointer content-center py-2 text-sm font-semibold text-ink">
                  Transfer settings
                </summary>
                <div className="space-y-3 pb-3">
                  <div className="grid gap-3 sm:grid-cols-2">
                    <label className="block min-w-0 text-sm text-muted" htmlFor="bridge-deadline">
                      Deadline (minutes from now)
                      <input
                        id="bridge-deadline"
                        className={`${fieldClass} mt-1`}
                        inputMode="numeric"
                        autoComplete="off"
                        value={minutesText}
                        aria-invalid={
                          gate.bridge.includes("deadline-too-soon") ||
                          gate.bridge.includes("deadline-invalid")
                            ? true
                            : undefined
                        }
                        onChange={(event) => setMinutesText(event.target.value)}
                      />
                    </label>
                    <label className="block min-w-0 text-sm text-muted" htmlFor="bridge-max-fee">
                      Max fee (bps)
                      <input
                        id="bridge-max-fee"
                        className={`${fieldClass} mt-1`}
                        inputMode="numeric"
                        autoComplete="off"
                        value={maxFeeText}
                        aria-invalid={
                          gate.bridge.includes("fee-below-quote") || gate.bridge.includes("max-fee-invalid")
                            ? true
                            : undefined
                        }
                        onChange={(event) => {
                          setMaxFeeEdited(true);
                          setMaxFeeDraft(event.target.value);
                        }}
                      />
                    </label>
                  </div>
                  <p className="text-xs leading-relaxed text-muted">
                    Default deadline is {DEFAULT_DEADLINE_MINUTES} minutes. The spoke requires at least{" "}
                    {MIN_DEADLINE_BUFFER_SEC / 60} minutes. Max fee starts at the quote plus 20 bps, capped at 100.
                  </p>
                  {nowMs !== null && minutes !== null ? (
                    <p className="break-words text-xs text-muted">
                      Deadline if submitted now{" "}
                      {new Date(Math.floor(nowMs / 1000) * 1000 + minutes * 60_000)
                        .toISOString()
                        .replace(".000Z", "Z")}
                    </p>
                  ) : null}
                  {maxFeeEdited ? (
                    <button
                      type="button"
                      className={quietClass}
                      onClick={() => {
                        setMaxFeeEdited(false);
                        setMaxFeeDraft("");
                      }}
                    >
                      Reset max fee
                    </button>
                  ) : null}
                </div>
              </details>

              {mock ? (
                <section aria-label="Sample quote" data-quote-refresh={refreshIndex} className="space-y-2">
                  <p className="font-mono text-[0.625rem] uppercase tracking-wide text-muted">Sample quote</p>
                  {quote ? (
                    <>
                      <dl className="grid grid-cols-2 gap-x-3 gap-y-2 leading-snug">
                        <div className="min-w-0">
                          <dt className="text-xs text-muted">You receive</dt>
                          <dd className="break-words font-mono text-base font-semibold text-ink">{formatTusdc(quote.amountOut)} tUSDC</dd>
                        </div>
                        <div className="min-w-0">
                          <dt className="text-xs text-muted">Fee</dt>
                          <dd className="break-words font-mono text-sm text-ink">{formatTusdc(quote.fee)} tUSDC · {quote.feeBps.toString()} bps</dd>
                        </div>
                      </dl>
                      <p className="text-xs font-medium text-muted">
                        {formatTier(quote.tier)} ·{" "}
                        <span data-fillable={withinBounds && quote.fillableNow && !hubPaused && !routePaused ? "true" : "false"}>
                          {!withinBounds
                            ? "Outside the quote bounds"
                            : hubPaused || routePaused
                              ? "Fill paused"
                              : quote.fillableNow
                                ? "Fillable now"
                                : `Queue position ${(queuePosition(quote) ?? 1n).toString()}`}
                        </span>
                        {" · "}{formatEta(measured ? measured.p50 : mockEtaMs(quote))} {measured ? "measured p50" : "sample ETA"}
                      </p>
                      <details className="text-xs text-muted">
                        <summary className="min-h-11 cursor-pointer content-center font-semibold text-tide underline underline-offset-4">Quote details</summary>
                        <div className="mt-2 space-y-1">
                          <p>Refreshes every 3 seconds{refreshAgeSec !== null ? ` · Updated ${refreshAgeSec}s ago` : ""}</p>
                          <p>Destination inventory {formatTusdc(quote.destinationAvailable)} tUSDC · sample</p>
                          <p>Receive face value {formatFaceValue(quote.amountOut)} · Fee face value {formatFaceValue(quote.fee)}</p>
                          {measured ? <p>ETA from summary.json, n={measured.n.toString()}.</p> : <p>ETA uses the sample fixture.</p>}
                          {withinBounds && quote.tier === Tier.Verified && quote.fillableNow && !hubPaused && !routePaused ? (
                            <p>Verified transfers include a source reconfirmation before the fill.</p>
                          ) : null}
                        </div>
                      </details>
                    </>
                  ) : (
                    <p className="text-sm text-muted">
                      Enter {formatTusdc(MOCK_MIN_ORDER)} to {formatTusdc(MOCK_MAX_ORDER)} tUSDC to price this sample.
                    </p>
                  )}
                </section>
              ) : (
                <section aria-label="Quote" className="space-y-1">
                  <p className="font-mono text-[0.625rem] uppercase tracking-wide text-muted">Quote</p>
                  <p className="text-sm text-muted">
                    {deployment.status === "ready"
                      ? "The hub address is published. A live quote arrives with the bridge flow."
                      : deployment.status === "invalid"
                        ? deployment.message
                        : "A live quote appears after the hub is published."}
                  </p>
                </section>
              )}

              {mock ? <p className="text-xs text-muted">Mock actions send no transactions.</p> : null}
              <div className="grid grid-cols-[auto_minmax(0,1fr)] gap-2">
                <button type="button" className={quietClass} disabled={gate.approve.length > 0 || covered} onClick={onApprove}>
                  {covered ? "Approved" : "Approve"}
                </button>
                <button
                  type="submit"
                  className={actionClass}
                  disabled={gate.bridge.length > 0}
                  aria-describedby={gate.bridge.length > 0 ? "bridge-reasons" : undefined}
                >
                  Bridge tUSDC
                </button>
              </div>
              {run ? (
                <a href="#bridge-timeline" className="m-link inline-flex min-h-11 items-center text-sm font-semibold text-tide">
                  View transfer timeline
                </a>
              ) : null}
              {gate.bridge.length > 0 ? (
                <ul
                  id="bridge-reasons"
                  className={cx(
                    "list-disc space-y-1 pl-4 text-xs leading-snug",
                    gate.bridge.every((reason) => reason === "needs-approval") ? "text-muted" : "text-signal",
                  )}
                >
                  {gate.bridge.map((reason) => (
                    <li key={reason}>{reasonText(reason, chainLabel(direction.src))}</li>
                  ))}
                </ul>
              ) : null}
              {approvedAmount > 0n ? (
                <p className="text-xs text-muted">
                  Sample approval covers {formatTusdc(approvedAmount)} tUSDC
                  {amount !== null && approvedAmount < amount ? `, short of ${formatTusdc(amount)}` : ""}.
                  No transaction was sent.
                </p>
              ) : null}
              {(!mock && !connected) || wrongNetwork ? (
                <div className="flex flex-wrap gap-2">
                  {!mock ? <DeskConnect connected={connected} /> : null}
                  <DeskSwitch show={wrongNetwork} chainId={direction.src} label={chainLabel(direction.src)} />
                </div>
              ) : null}
            </div>
          </form>
        </div>
      </section>

      {mock ? (
        <section className="grid gap-5 border-y border-line py-6 md:grid-cols-[0.85fr_1.15fr] md:gap-8 lg:gap-14" aria-labelledby="bridge-sample-heading">
          <div className="min-w-0">
            <h2 id="bridge-sample-heading" className="font-display text-3xl font-bold tracking-tight text-ink sm:text-4xl">Sample transfers</h2>
            <p className="mt-2 max-w-[46ch] text-sm text-muted">
              Choose an outcome to simulate, then approve and bridge to see the timeline.
            </p>
          </div>
          <fieldset className="min-w-0" data-sample-path={path}>
            <legend className="text-sm font-semibold text-ink">Sample path</legend>
            <div className="mt-2 flex flex-wrap gap-2">
              {PATHS.map((item) => (
                <button
                  key={item.id}
                  type="button"
                  aria-pressed={path === item.id}
                  className={cx(
                    "inline-flex min-h-11 items-center rounded-full border px-3 text-sm",
                    path === item.id ? "border-tide bg-tide text-tide-ink" : "border-line bg-card text-ink hover:border-tide",
                  )}
                  onClick={() => {
                    setPath(item.id);
                    if (item.id === "refund") setMinutesText("2");
                  }}
                >
                  {item.label}
                </button>
              ))}
            </div>
            <p className="mt-3 text-sm text-muted">{PATHS.find((item) => item.id === path)?.detail}</p>
            {quote && path !== "queue" && path !== "refund" && resolved === "queue" ? (
              <p className="mt-2 text-sm text-ink">The timeline queues for this amount.</p>
            ) : null}
          </fieldset>
        </section>
      ) : null}

      {run && label ? (
        <section
          id="bridge-timeline"
          className="mt-6 scroll-mt-6 border border-line bg-card p-4 sm:p-6"
          aria-label="Timeline"
          data-filled={filled ? "true" : "false"}
          data-outcome={label}
        >
          <div className="flex flex-wrap items-baseline justify-between gap-3">
            <h2 className="font-display text-2xl text-ink" aria-live="polite">{label}</h2>
            <button type="button" className={quietClass} onClick={clearSample}>
              Clear sample
            </button>
          </div>
          <p className="mt-2 text-sm text-signal">
            Sample timeline. These hashes were not submitted on-chain.
          </p>
          <p className="mt-3 font-mono text-sm tabular-nums text-ink" data-stopwatch="true">
            Stopwatch{" "}
            {formatElapsed(
              run.finishedAtMs !== null
                ? run.finishedAtMs - run.startedAtMs
                : nowMs !== null
                  ? nowMs - run.startedAtMs
                  : 0,
            )}
            <span className="text-muted">
              {" "}
              ·{" "}
              {run.finishedAtMs !== null
                ? run.finishedAtMs - run.startedAtMs
                : nowMs !== null
                  ? Math.max(0, nowMs - run.startedAtMs)
                  : 0}{" "}
              ms from submit
            </span>
          </p>
          {run.phase === "queued" && shownPosition !== null ? (
            <p className="mt-3 text-sm text-ink">
              Queued — position {shownPosition.toString()}. Settles automatically when liquidity
              arrives.
              <span className="text-muted"> Checked on refresh {refreshIndex}.</span>
            </p>
          ) : null}
          {run.mode === "refund" && run.phase === "queued" && nowMs !== null ? (
            <p className="mt-3 text-sm text-ink">
              {refundReady(nowMs, run.deadlineSec)
                ? "The deadline has passed."
                : `Deadline in ${Math.max(0, run.deadlineSec - Math.floor(nowMs / 1000)).toString()}s.`}
              {run.sampleNowMs !== null ? " The sample clock is past the deadline." : ""}
            </p>
          ) : null}
          {run.mode === "stuck" &&
          run.phase === "stuck" &&
          run.fillRequestedAtMs !== null &&
          nowMs !== null ? (
            <p className="mt-3 text-sm text-ink">
              Stuck for{" "}
              {Math.max(0, Math.floor((nowMs - run.fillRequestedAtMs) / 1000)).toString()}s.
              {pokeIsReady ? " Poke is available." : " Poke appears at 30s."}
            </p>
          ) : null}
          <SettledLine steps={run.steps} />
          {label === "Refunded" ? (
            <p className="mt-3 text-sm text-ink">
              The source deposit is back. This order was not filled.
            </p>
          ) : null}
          <div className="mt-4 flex flex-wrap gap-2">
            {run.mode === "queue" && run.phase === "queued" && run.followUp === null ? (
              <button
                type="button"
                className={quietClass}
                onClick={() => onFollowUp("liquidity")}
              >
                Sample: liquidity arrives
              </button>
            ) : null}
            {run.mode === "refund" &&
            run.phase === "queued" &&
            run.followUp === null &&
            !refundIsReady ? (
              <button type="button" className={quietClass} onClick={passSampleDeadline}>
                Sample: deadline has passed
              </button>
            ) : null}
            {run.mode === "refund" &&
            run.phase === "queued" &&
            run.followUp === null &&
            refundIsReady ? (
              <button
                type="button"
                className={quietClass}
                disabled={wrongNetwork}
                onClick={() => onFollowUp("refund")}
              >
                Request refund
              </button>
            ) : null}
            {pokeIsReady ? (
              <button
                type="button"
                className={quietClass}
                disabled={wrongNetwork}
                onClick={() => onFollowUp("poke")}
              >
                Poke
              </button>
            ) : null}
          </div>
          <ol className="mt-4 space-y-4">
            {run.steps.map((entry, index) => {
              const chainId = chainFor(entry.chain, direction.src, direction.dst);
              const elapsed = entry.observedAtMs - run.startedAtMs;
              return (
                <li
                  key={`${entry.kind}-${index.toString()}`}
                  data-step={entry.kind}
                  className="border-t border-line pt-3"
                >
                  <p className="text-ink">{entry.label}</p>
                  <p className="mt-1 font-mono text-xs text-muted">
                    {formatElapsed(elapsed)} · {elapsed.toString()} ms · sample block ms{" "}
                    {entry.observedAtMs.toString()}
                  </p>
                  <p className="mt-1 break-all font-mono text-xs text-ink" data-sample="true">
                    Sample hash {entry.txHash}
                  </p>
                  <a
                    className="mt-1 inline-flex min-h-11 items-center underline decoration-line underline-offset-2"
                    href={explorerTx(chainId, entry.txHash)}
                    target="_blank"
                    rel="noreferrer"
                  >
                    Sample tx on {chainLabel(chainId)}
                  </a>
                </li>
              );
            })}
          </ol>
          {run.steps.length === 0 ? (
            <p className="mt-3 text-sm text-muted">Waiting for the source step.</p>
          ) : null}
        </section>
      ) : null}
    </>
  );
}

function RouteEndpoint({ chainId, label }: { chainId: WalletChainId; label: string }) {
  const base = chainId === baseSepolia.id;
  return (
    <div className="min-w-0 border border-line bg-ground px-2 py-2 sm:px-3">
      <span className="block font-mono text-[0.625rem] uppercase tracking-wide text-muted">{label}</span>
      <span className="mt-1 flex items-start gap-1.5 text-xs font-bold leading-tight text-ink sm:text-sm">
        <span className={cx("mt-[0.2em] size-2.5 shrink-0 rounded-full", base ? "bg-basechain" : "bg-unichain")} aria-hidden="true" />
        {chainLabel(chainId)}
      </span>
    </div>
  );
}

function SettledLine({ steps }: { steps: readonly DeskStep[] }) {
  const liquidity = steps.find((entry) => entry.kind === "liquidity");
  const destination = steps.find((entry) => entry.kind === "destination");
  if (!liquidity || !destination) return null;
  const delta = destination.observedAtMs - liquidity.observedAtMs;
  return (
    <p className="mt-3 text-sm text-ink">
      Settled {formatElapsed(delta)} after liquidity arrived ({delta.toString()} ms).
    </p>
  );
}

function chainFor(role: ChainRole, src: number, dst: number): number {
  if (role === "src") return src;
  if (role === "dst") return dst;
  return lasna.id;
}

function reasonText(reason: BlockReason, sourceName: string): string {
  switch (reason) {
    case "wrong-network":
      return `This wallet is not on ${sourceName}. Switch networks before approving or bridging.`;
    case "hub-paused":
      return "The hub is paused. A new bridge is not accepted.";
    case "route-paused":
      return "This route is paused. A bridge into it would not be filled.";
    case "amount-outside":
      return `The amount is outside ${formatTusdc(MOCK_MIN_ORDER)} to ${formatTusdc(MOCK_MAX_ORDER)} tUSDC.`;
    case "missing-recipient":
      return "Enter a recipient address.";
    case "fee-below-quote":
      return "Max fee is below the quoted fee, so this order would not fill.";
    case "deadline-too-soon":
      return `The deadline is inside the ${(MIN_DEADLINE_BUFFER_SEC / 60).toString()} minute buffer, so the spoke would revert.`;
    case "deadline-invalid":
      return "Enter the deadline as whole minutes, from 1 minute up to 7 days.";
    case "max-fee-invalid":
      return "Enter a max fee from 0 to 10000 bps.";
    case "needs-approval":
      return "Approve this amount before bridging.";
    case "rpc-unconfirmed":
      return "The RPC has not confirmed the hub, so this desk will not offer a bridge.";
    case "flow-unpublished":
      return "Approve and Bridge wait until the spoke flow is published. This build does not send that transaction.";
    default: {
      const never: never = reason;
      return never;
    }
  }
}

function rejected(error: unknown): boolean {
  if (error instanceof UserRejectedRequestError) return true;
  if (error instanceof BaseError) {
    return error.walk((err) => err instanceof UserRejectedRequestError) !== null;
  }
  return false;
}

function DeskConnect({ connected }: { connected: boolean }) {
  const connectors = useConnectors().filter((connector) => connector.type === "injected");
  const connect = useConnect();
  const [message, setMessage] = useState<string | null>(null);
  if (connected) return null;
  const list = connectors.length > 0 ? connectors : [injected()];
  return (
    <>
      {list.map((connector) => {
        const id = typeof connector === "function" ? "injected" : connector.id;
        const name = typeof connector === "function" ? "browser wallet" : connector.name;
        return (
          <button
            key={id}
            type="button"
            className={quietClass}
            disabled={connect.isPending}
            onClick={() => {
              setMessage(null);
              connect.mutate(
                { connector },
                {
                  onError(error) {
                    setMessage(
                      rejected(error)
                        ? "The wallet closed the request."
                        : "The wallet could not connect.",
                    );
                  },
                },
              );
            }}
          >
            {connect.isPending ? "Connecting…" : `Connect ${name}`}
          </button>
        );
      })}
      {message ? <p className="w-full text-sm text-signal">{message}</p> : null}
    </>
  );
}

function DeskSwitch({
  show,
  chainId,
  label,
}: {
  show: boolean;
  chainId: WalletChainId;
  label: string;
}) {
  const switchChain = useSwitchChain();
  const [message, setMessage] = useState<string | null>(null);
  if (!show) return null;
  return (
    <>
      <button
        type="button"
        className={quietClass}
        disabled={switchChain.isPending}
        onClick={() => {
          setMessage(null);
          switchChain.mutate(
            { chainId },
            {
              onError(error) {
                setMessage(
                  rejected(error)
                    ? "The wallet closed the network switch."
                    : "The wallet could not switch networks.",
                );
              },
            },
          );
        }}
      >
        {switchChain.isPending ? "Switching…" : `Switch to ${label}`}
      </button>
      {message ? <p className="w-full text-sm text-signal">{message}</p> : null}
    </>
  );
}
