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
  MOCK_INSTANT_CAP,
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

const fieldClass = "mt-1 w-full min-h-11 rounded-sm border border-line bg-paper px-3 text-ink";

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

  return (
    <article id="bridge-desk" className="pt-2">
      <p className="font-mono text-[0.65rem] uppercase tracking-[0.18em] text-hub">Bridge</p>
      <h1 className="mt-2 font-display text-4xl font-bold tracking-tight text-ink">Send tUSDC</h1>
      <p className="mt-3 max-w-2xl text-base text-muted">
        Move test stablecoin tUSDC from one testnet to the other. The hub on Lasna decides the fill.{" "}
        {mock
          ? "This desk is in mock mode. Approve and Bridge stay here and do not send a transaction."
          : "Approve and Bridge wait until the spoke flow is published."}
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
            setDirection(flipped ? baseToUni : { src: unichainSepolia.id, dst: baseSepolia.id })
          }
        >
          Swap direction
        </button>
      </div>

      {mock ? (
        <fieldset className="mt-6 max-w-xl" data-sample-path={path}>
          <legend className="text-sm text-muted">Sample path</legend>
          <div className="mt-2 flex flex-wrap gap-2">
            {PATHS.map((item) => (
              <button
                key={item.id}
                type="button"
                aria-pressed={path === item.id}
                className={cx(
                  "inline-flex min-h-11 items-center rounded-sm border px-3 text-sm",
                  path === item.id
                    ? "border-ink bg-ink text-paper"
                    : "border-line bg-card text-ink",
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
          <p className="mt-3 text-sm text-muted">
            {PATHS.find((item) => item.id === path)?.detail}
          </p>
          {quote && path !== "queue" && path !== "refund" && resolved === "queue" ? (
            <p className="mt-2 text-sm text-ink">
              This amount is not fillable on the sample route, so the timeline queues.
            </p>
          ) : null}
        </fieldset>
      ) : null}

      <form
        className="mt-6 max-w-xl"
        data-bridge-desk="true"
        data-bridge-blocks={gate.bridge.join(" ") || "none"}
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          onBridge();
        }}
      >
        <div className="grid gap-4 sm:grid-cols-2">
          <label className="block text-sm text-muted" htmlFor="bridge-amount">
            Amount (tUSDC)
            <input
              id="bridge-amount"
              className={fieldClass}
              inputMode="decimal"
              autoComplete="off"
              value={amountText}
              aria-invalid={gate.bridge.includes("amount-outside") ? true : undefined}
              onChange={(event) => setAmountText(event.target.value)}
            />
          </label>
          <label className="block text-sm text-muted" htmlFor="bridge-deadline">
            Deadline (minutes from now)
            <input
              id="bridge-deadline"
              className={fieldClass}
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
          <label className="block text-sm text-muted" htmlFor="bridge-max-fee">
            Max fee (bps)
            <input
              id="bridge-max-fee"
              className={fieldClass}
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
          <label className="block text-sm text-muted sm:col-span-2" htmlFor="bridge-recipient">
            Recipient
            <input
              id="bridge-recipient"
              className={`${fieldClass} font-mono text-sm`}
              autoComplete="off"
              autoCapitalize="off"
              autoCorrect="off"
              spellCheck={false}
              value={recipientText}
              aria-invalid={gate.bridge.includes("missing-recipient") ? true : undefined}
              onChange={(event) => setRecipientDraft(event.target.value)}
            />
          </label>
        </div>
        <p className="mt-3 text-sm text-muted">
          {formatTusdc(MOCK_MIN_ORDER)} to {formatTusdc(MOCK_MAX_ORDER)} tUSDC.
          {mock ? ` Above ${formatTusdc(MOCK_INSTANT_CAP)} the sample tier is Verified.` : ""}{" "}
          Deadline default is {DEFAULT_DEADLINE_MINUTES} minutes. The spoke rejects a deadline
          inside {MIN_DEADLINE_BUFFER_SEC / 60} minutes. Max fee starts at the quote plus 20 bps,
          capped at 100.
        </p>
        {nowMs !== null && minutes !== null ? (
          <p className="mt-1 text-sm text-muted">
            Bridging now uses{" "}
            {new Date(Math.floor(nowMs / 1000) * 1000 + minutes * 60_000)
              .toISOString()
              .replace(".000Z", "Z")}
            .
          </p>
        ) : null}
        {connected && recipientDraft !== null ? (
          <button
            type="button"
            className={`${quietClass} mt-3`}
            onClick={() => setRecipientDraft(null)}
          >
            Use connected address
          </button>
        ) : null}
        {mock && recipientText.toLowerCase() === SAMPLE_RECIPIENT.toLowerCase() ? (
          <p className="mt-2 text-sm text-muted">Sample recipient. Not a connected wallet.</p>
        ) : null}
        {maxFeeEdited ? (
          <button
            type="button"
            className={`${quietClass} mt-3`}
            onClick={() => {
              setMaxFeeEdited(false);
              setMaxFeeDraft("");
            }}
          >
            Reset max fee
          </button>
        ) : null}

        {mock ? (
          <section
            className="mt-4 rounded-sm border border-line bg-card p-4"
            aria-label="Sample quote"
            data-quote-refresh={refreshIndex}
          >
            <p className="font-mono text-[0.65rem] uppercase tracking-[0.16em] text-muted">
              Sample quote · fixture · refresh {refreshIndex}
            </p>
            <p className="mt-2 text-sm text-muted">
              Refreshes every 3 seconds.
              {refreshAgeSec !== null ? ` Refreshed ${refreshAgeSec}s ago.` : ""}
            </p>
            {quote ? (
              <>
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
                      <span className="mt-1 block text-sm text-muted">
                        face value {formatFaceValue(quote.amountOut)}
                      </span>
                    </dd>
                  </div>
                  <div>
                    <dt className="text-sm text-muted">Tier</dt>
                    <dd className="mt-1">
                      <span className="inline-flex items-center rounded-sm border border-line bg-paper px-2 py-1 font-mono text-[0.65rem] uppercase tracking-[0.14em] text-ink">
                        {formatTier(quote.tier)}
                      </span>
                    </dd>
                  </div>
                  <div>
                    <dt className="text-sm text-muted">Fill</dt>
                    <dd
                      className="text-ink"
                      data-fillable={
                        withinBounds && quote.fillableNow && !hubPaused && !routePaused
                          ? "true"
                          : "false"
                      }
                    >
                      {!withinBounds
                        ? "Outside the quote bounds"
                        : hubPaused || routePaused
                          ? "Not fillable while this desk is paused"
                          : quote.fillableNow
                            ? "Fillable now"
                            : `Will queue (position ${(queuePosition(quote) ?? 1n).toString()})`}
                    </dd>
                  </div>
                  <div className="col-span-2">
                    <dt className="text-sm text-muted">ETA</dt>
                    <dd className="text-ink">
                      {measured
                        ? `${formatEta(measured.p50)} · summary.json p50 · n=${measured.n.toString()}`
                        : `${formatEta(mockEtaMs(quote))} · sample fixture, not a measurement`}
                    </dd>
                  </div>
                </dl>
                <p className="mt-4 text-sm text-muted">
                  Destination inventory {formatTusdc(quote.destinationAvailable)} tUSDC · sample
                </p>
                {withinBounds &&
                quote.tier === Tier.Verified &&
                quote.fillableNow &&
                !hubPaused &&
                !routePaused ? (
                  <p className="mt-2 text-sm text-muted">
                    Verified tier. The sample timeline includes a source re-confirm before the fill.
                  </p>
                ) : null}
              </>
            ) : (
              <p className="mt-3 text-sm text-ink">
                Enter an amount from {formatTusdc(MOCK_MIN_ORDER)} to {formatTusdc(MOCK_MAX_ORDER)}{" "}
                tUSDC to price the sample.
              </p>
            )}
            {routePaused ? (
              <p className="mt-4 text-sm text-signal">
                The route into {chainLabel(direction.dst)} is paused. This sample quote stays on
                screen.
              </p>
            ) : null}
            {hubPaused ? (
              <p className="mt-4 text-sm text-signal">
                The hub is paused. A new bridge is not accepted.
              </p>
            ) : null}
          </section>
        ) : (
          // No public client is wired for hub.quote. readQuote is not called from this desk.
          <section className="mt-4 rounded-sm border border-line bg-card p-4">
            <h2 className="font-display text-xl text-ink">Quote</h2>
            <p className="mt-2 text-sm text-muted">
              {deployment.status === "ready"
                ? "The hub address is published. A live quote arrives with the bridge flow."
                : deployment.status === "invalid"
                  ? deployment.message
                  : "A live quote appears after the hub is published."}
            </p>
          </section>
        )}

        <div className="mt-4 flex flex-wrap gap-2">
          <DeskConnect connected={connected} />
          <DeskSwitch
            show={wrongNetwork}
            chainId={direction.src}
            label={chainLabel(direction.src)}
          />
          <button
            type="button"
            className={actionClass}
            disabled={gate.approve.length > 0 || covered}
            onClick={onApprove}
          >
            {covered ? "Approved" : "Approve"}
          </button>
          <button type="submit" className={actionClass} disabled={gate.bridge.length > 0}>
            Bridge
          </button>
        </div>
        {gate.bridge.length > 0 ? (
          <ul
            id="bridge-reasons"
            className={cx(
              "mt-3 list-disc space-y-1 pl-5 text-sm",
              gate.bridge.every((reason) => reason === "needs-approval")
                ? "text-muted"
                : "text-signal",
            )}
          >
            {gate.bridge.map((reason) => (
              <li key={reason}>{reasonText(reason, chainLabel(direction.src))}</li>
            ))}
          </ul>
        ) : null}
        {approvedAmount > 0n ? (
          <p className="mt-3 text-sm text-muted">
            Sample approval covers {formatTusdc(approvedAmount)} tUSDC
            {amount !== null && approvedAmount < amount ? `, short of ${formatTusdc(amount)}` : ""}.
            No transaction was sent.
          </p>
        ) : null}

        {run && label ? (
          <section
            className="mt-6"
            aria-label="Timeline"
            data-filled={filled ? "true" : "false"}
            data-outcome={label}
          >
            <div className="flex flex-wrap items-baseline justify-between gap-3">
              <h2 className="font-display text-2xl text-ink">{label}</h2>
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
      </form>
    </article>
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
