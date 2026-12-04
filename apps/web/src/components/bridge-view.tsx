"use client";

import {
  baseSepolia,
  erc20Abi,
  explorerTx,
  findHubTxs,
  getLogsChunked,
  httpTransport,
  lasna,
  OrderStatus,
  parseOrderOpened,
  readOrder,
  readQuote,
  tandemSpokeAbi,
  unichainSepolia,
  Tier,
  type Quote,
} from "@tandem/sdk";
import { useEffect, useRef, useState } from "react";
import {
  BaseError,
  UserRejectedRequestError,
  createPublicClient,
  encodeEventTopics,
  type Hash,
} from "viem";
import {
  injected,
  useConnect,
  useConnection,
  useConnectors,
  useReadContract,
  useSwitchChain,
  useWaitForTransactionReceipt,
  useWriteContract,
} from "wagmi";

import {
  DEFAULT_DEADLINE_MINUTES,
  MAX_FEE_CAP_BPS,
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
  stepsFromHubEvents,
  usableRecipient,
  type BlockReason,
  type ChainRole,
  type ChainTx,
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
import { formatElapsed, formatEta, formatFaceValue, formatTier, formatTusdc, shortAddress } from "../format";
import { spokeAddress, tokenAddress } from "../deployment";
import { chainLabel, rpcUrls, type WalletChainId } from "../network";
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

type TransferSnapshot = {
  amount: bigint;
  amountOut: bigint | null;
  fee: bigint | null;
  feeBps: bigint | null;
  recipient: `0x${string}`;
  orderId: Hash | null;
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
  live: boolean;
  srcChainId: Direction["src"];
  dstChainId: Direction["dst"];
  transfer: TransferSnapshot | null;
};

type SubmittedTx = {
  hash: Hash;
  chainId: Direction["src"];
  dstChainId: Direction["dst"];
};

type WatchTarget = {
  orderId: Hash;
  startedAtMs: number;
  lasnaFrom: bigint;
  destFrom: bigint;
  dstChainId: Direction["dst"];
};

const ZERO_ADDRESS = "0x0000000000000000000000000000000000000000" as const;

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

function withLiveSteps(current: Run, incoming: readonly ChainTx[], queued: boolean): Run {
  let next = current;
  if (queued && next.mode !== "queue" && next.mode !== "refund") {
    next = { ...next, mode: "queue" };
  }
  let added = next !== current;
  for (const item of incoming) {
    if (next.steps.some((entry) => entry.kind === item.kind && entry.txHash === item.txHash)) continue;
    const observedAtMs = Date.now();
    const steps = [...next.steps, { ...item, observedAtMs }];
    const paid = steps.some((entry) => entry.kind === "destination");
    const phase = phaseAfter(item.kind, next.mode);
    const safePhase = phase === "filled" && !paid ? next.phase : phase;
    next = {
      ...next,
      steps,
      phase: safePhase,
      fillRequestedAtMs:
        item.kind === "fill" ? (next.fillRequestedAtMs ?? observedAtMs) : next.fillRequestedAtMs,
      finishedAtMs:
        safePhase === "filled" || safePhase === "refunded" ? observedAtMs : next.finishedAtMs,
    };
    added = true;
  }
  return added ? next : current;
}

function lookback(head: bigint, blocks: bigint): bigint {
  return head > blocks ? head - blocks : 0n;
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
  const [sampleApproved, setSampleApproved] = useState(0n);
  const [refreshIndex, setRefreshIndex] = useState(0);
  const [quotedAt, setQuotedAt] = useState<number | null>(null);
  const [nowMs, setNowMs] = useState<number | null>(null);
  const [summary, setSummary] = useState<unknown>(null);
  const [run, setRun] = useState<Run | null>(null);
  const [liveQuote, setLiveQuote] = useState<Quote | null>(null);
  const [quoteNote, setQuoteNote] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [approveTx, setApproveTx] = useState<SubmittedTx | null>(null);
  const [bridgeTx, setBridgeTx] = useState<SubmittedTx | null>(null);
  const [watch, setWatch] = useState<WatchTarget | null>(null);

  const alive = useRef(true);
  const searchFloor = useRef<{ lasna: bigint; dest: bigint } | null>(null);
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
  const account = connected ? connection.address : undefined;
  const minOrder = deployment.status === "ready" ? BigInt(deployment.minOrder) : MOCK_MIN_ORDER;
  const maxOrder = deployment.status === "ready" ? BigInt(deployment.maxOrder) : MOCK_MAX_ORDER;
  const token = tokenAddress(deployment, direction.src);
  const spoke = spokeAddress(deployment, direction.src);
  const sampleQuote = mock && amount !== null ? mockQuote(direction.src, amount, liquidity) : null;
  const quote = mock ? sampleQuote : liveQuote;
  const maxFeeText = maxFeeEdited
    ? maxFeeDraft
    : quote
      ? defaultMaxFeeBps(quote.feeBps).toString()
      : mock
        ? ""
        : MAX_FEE_CAP_BPS.toString();
  const maxFeeBps = parseBps(maxFeeText);
  const allowanceQuery = useReadContract({
    address: token ?? ZERO_ADDRESS,
    abi: erc20Abi,
    functionName: "allowance",
    args: [account ?? ZERO_ADDRESS, spoke ?? ZERO_ADDRESS],
    chainId: direction.src,
    query: {
      enabled: !mock && account !== undefined && token !== null && spoke !== null,
    },
  });
  const approveWrite = useWriteContract();
  const bridgeWrite = useWriteContract();
  const approveReceipt = useWaitForTransactionReceipt({
    hash: approveTx?.hash,
    chainId: approveTx?.chainId,
  });
  const bridgeReceipt = useWaitForTransactionReceipt({
    hash: bridgeTx?.hash,
    chainId: bridgeTx?.chainId,
  });
  const chainAllowance = !mock && typeof allowanceQuery.data === "bigint" ? allowanceQuery.data : 0n;
  const approvedAmount = mock ? sampleApproved : chainAllowance;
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
    flowPublished: mock || deployment.status === "ready",
    needsWallet: !mock && !connected,
    wrongNetwork,
    hubPaused,
    routePaused,
    rpcUnconfirmed,
    amount,
    minOrder,
    maxOrder,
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
  const withinBounds = amount !== null && amount >= minOrder && amount <= maxOrder;
  const busy = approveWrite.isPending || bridgeWrite.isPending || (run?.live === true && run.finishedAtMs === null);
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
    const delay = stopwatchRunning ? 100 : 1_000;
    setNowMs(Date.now());
    const id = window.setInterval(() => setNowMs(Date.now()), delay);
    return () => window.clearInterval(id);
  }, [stopwatchRunning]);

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
    if (mock || deployment.status !== "ready") return;
    if (amount === null || amount < minOrder || amount > maxOrder) {
      setLiveQuote(null);
      setQuoteNote(null);
      return;
    }
    setLiveQuote(null);
    let cancelled = false;
    const client = createPublicClient({
      chain: lasna,
      transport: httpTransport(rpcUrls.lasna),
    });
    const load = (replace: boolean) => {
      void readQuote(client, deployment.hubAddress, BigInt(direction.src), BigInt(direction.dst), amount)
        .then((value) => {
          if (cancelled) return;
          setLiveQuote(value);
          setQuoteNote(null);
          setQuotedAt(Date.now());
          setRefreshIndex((valueIndex) => valueIndex + 1);
        })
        .catch(() => {
          if (cancelled) return;
          if (replace) setLiveQuote(null);
          setQuoteNote("The hub did not return a quote. Max fee stays at 100 bps until it does.");
        });
    };
    load(true);
    const id = window.setInterval(() => load(false), QUOTE_REFRESH_MS);
    return () => {
      cancelled = true;
      window.clearInterval(id);
    };
  }, [mock, deployment, amount, minOrder, maxOrder, direction.src, direction.dst]);

  useEffect(() => {
    if (!approveReceipt.isSuccess || approveTx === null) return;
    void allowanceQuery.refetch();
  }, [approveReceipt.isSuccess, approveTx, allowanceQuery.refetch]);

  useEffect(() => {
    if (!bridgeReceipt.isSuccess || !bridgeReceipt.data || bridgeTx === null) return;
    const receipt = bridgeReceipt.data;
    const hash = bridgeTx.hash;
    let orderId: Hash | null = null;
    try {
      orderId = parseOrderOpened(receipt).orderId;
    } catch {
      orderId = null;
    }
    const observedAtMs = Date.now();
    setRun((current) => {
      if (!current?.live) return current;
      let next = current;
      if (orderId !== null && next.transfer && next.transfer.orderId !== orderId) {
        next = { ...next, transfer: { ...next.transfer, orderId } };
      }
      if (next.steps.some((entry) => entry.kind === "source" && entry.txHash === hash)) return next;
      return withLiveSteps(
        next,
        [{ kind: "source", label: "Source confirmed", chain: "src", txHash: hash }],
        false,
      );
    });
    if (orderId === null) {
      setActionError("The bridge confirmed, but the receipt had no order id.");
      return;
    }
    const dstChainId = bridgeTx.dstChainId ?? direction.dst;
    let cancelled = false;
    void (async () => {
      try {
        const lasnaClient = createPublicClient({
          chain: lasna,
          transport: httpTransport(rpcUrls.lasna),
        });
        const dstChain = dstChainId === baseSepolia.id ? baseSepolia : unichainSepolia;
        const dstUrl = dstChainId === baseSepolia.id ? rpcUrls.baseSepolia : rpcUrls.unichainSepolia;
        const dstClient = createPublicClient({ chain: dstChain, transport: httpTransport(dstUrl) });
        const [lasnaHead, destHead] = await Promise.all([
          lasnaClient.getBlockNumber(),
          dstClient.getBlockNumber(),
        ]);
        if (cancelled) return;
        const remembered = searchFloor.current;
        setWatch({
          orderId,
          startedAtMs: observedAtMs,
          lasnaFrom: remembered?.lasna ?? lookback(lasnaHead, 500n),
          destFrom: remembered?.dest ?? lookback(destHead, 2_500n),
          dstChainId,
        });
      } catch {
        if (cancelled) return;
        const remembered = searchFloor.current;
        setWatch({
          orderId,
          startedAtMs: observedAtMs,
          lasnaFrom: remembered?.lasna ?? 0n,
          destFrom: remembered?.dest ?? 0n,
          dstChainId,
        });
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [bridgeReceipt.isSuccess, bridgeReceipt.data, bridgeTx]);

  useEffect(() => {
    if (watch === null || deployment.status !== "ready") return;
    if (run?.live !== true || run.finishedAtMs !== null) return;
    const target = watch;
    const dstSpoke = spokeAddress(deployment, target.dstChainId);
    if (dstSpoke === null) return;
    let cancelled = false;
    const lasnaClient = createPublicClient({
      chain: lasna,
      transport: httpTransport(rpcUrls.lasna),
    });
    const dstChain = target.dstChainId === baseSepolia.id ? baseSepolia : unichainSepolia;
    const dstUrl = target.dstChainId === baseSepolia.id ? rpcUrls.baseSepolia : rpcUrls.unichainSepolia;
    const dstClient = createPublicClient({ chain: dstChain, transport: httpTransport(dstUrl) });
    const topics = encodeEventTopics({
      abi: tandemSpokeAbi,
      eventName: "OrderFilled",
      args: { orderId: target.orderId },
    });

    const tick = async () => {
      const [hubLogs, destHead] = await Promise.all([
        findHubTxs(lasnaClient, deployment.hubAddress, target.orderId, target.lasnaFrom, {
          chainId: lasna.id,
        }),
        dstClient.getBlockNumber(),
      ]);
      let destLogs =
        destHead < target.destFrom
          ? []
          : await getLogsChunked(dstClient, {
              address: dstSpoke,
              topics,
              fromBlock: target.destFrom,
              toBlock: destHead,
              chainId: target.dstChainId,
            });
      if (!destLogs.some((log) => !log.removed) && destHead >= target.destFrom) {
        const order = await readOrder(lasnaClient, deployment.hubAddress, target.orderId).catch(
          () => null,
        );
        if (order?.status === OrderStatus.Filled) {
          destLogs = await getLogsChunked(dstClient, {
            address: dstSpoke,
            topics: [null, target.orderId],
            fromBlock: target.destFrom,
            toBlock: destHead,
            chainId: target.dstChainId,
          });
        }
      }
      if (cancelled) return;
      const hub = stepsFromHubEvents(hubLogs);
      const filled = destLogs.find((log) => !log.removed);
      const incoming = filled
        ? [
            ...hub.steps,
            {
              kind: "destination" as const,
              label: "Destination paid",
              chain: "dst" as const,
              txHash: filled.transactionHash,
            },
          ]
        : hub.steps;
      setRun((current) => {
        if (!current?.live || current.startedAtMs > target.startedAtMs) return current;
        return withLiveSteps(current, incoming, hub.queued);
      });
    };

    void tick().catch(() => undefined);
    const id = window.setInterval(() => {
      void tick().catch(() => undefined);
    }, 2_000);
    return () => {
      cancelled = true;
      window.clearInterval(id);
    };
  }, [watch, deployment, run?.live, run?.finishedAtMs]);

  useEffect(() => {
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
  }, []);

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
    if (gate.approve.length > 0 || amount === null || busy) return;
    if (mock) {
      setSampleApproved(amount);
      return;
    }
    if (token === null || spoke === null) return;
    setActionError(null);
    approveWrite.writeContract(
      {
        abi: erc20Abi,
        address: token,
        functionName: "approve",
        args: [spoke, amount],
        chainId: direction.src,
      },
      {
        onSuccess(hash) {
          setApproveTx({ hash, chainId: direction.src, dstChainId: direction.dst });
        },
        onError(error) {
          setActionError(
            rejected(error) ? "The wallet closed the request." : "The approval did not go through.",
          );
        },
      },
    );
  }

  function onBridge() {
    if (gate.bridge.length > 0 || amount === null || minutes === null || busy) return;
    const nowSec = Math.floor(Date.now() / 1000);
    const deadlineSec = nowSec + minutes * 60;
    if (deadlineSec < nowSec + MIN_DEADLINE_BUFFER_SEC) return;
    if (mock) {
      if (quote === null) return;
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
        live: false,
        srcChainId: direction.src,
        dstChainId: direction.dst,
        transfer: null,
      });
      schedule(openingScript(mode, verified), startedAtMs, mode);
      return;
    }
    if (spoke === null || recipient === null || maxFeeBps === null) return;
    if (maxFeeBps > 65_535n) return;
    setActionError(null);
    const srcChainId = direction.src;
    const dstChainId = direction.dst;
    searchFloor.current = null;
    const lasnaClient = createPublicClient({
      chain: lasna,
      transport: httpTransport(rpcUrls.lasna),
    });
    const dstChain = dstChainId === baseSepolia.id ? baseSepolia : unichainSepolia;
    const dstUrl = dstChainId === baseSepolia.id ? rpcUrls.baseSepolia : rpcUrls.unichainSepolia;
    const dstClient = createPublicClient({ chain: dstChain, transport: httpTransport(dstUrl) });
    void Promise.all([lasnaClient.getBlockNumber(), dstClient.getBlockNumber()])
      .then(([lasnaHead, destHead]) => {
        searchFloor.current = { lasna: lookback(lasnaHead, 20n), dest: lookback(destHead, 40n) };
      })
      .catch(() => {
        searchFloor.current = null;
      });
    bridgeWrite.writeContract(
      {
        abi: tandemSpokeAbi,
        address: spoke,
        functionName: "bridge",
        args: [BigInt(dstChainId), recipient, amount, Number(maxFeeBps), BigInt(deadlineSec)],
        chainId: srcChainId,
      },
      {
        onSuccess(hash) {
          const startedAtMs = Date.now();
          setWatch(null);
          setNowMs(startedAtMs);
          setBridgeTx({ hash, chainId: srcChainId, dstChainId });
          setRun({
            startedAtMs,
            mode: quote && !quote.fillableNow ? "queue" : "fill",
            verified: quote?.tier === Tier.Verified,
            phase: "running",
            steps: [],
            deadlineSec,
            fillRequestedAtMs: null,
            sampleNowMs: null,
            followUp: null,
            finishedAtMs: null,
            queuePosition: quote ? queuePosition(quote) : null,
            live: true,
            srcChainId,
            dstChainId,
            transfer: {
              amount,
              amountOut: quote?.amountOut ?? null,
              fee: quote?.fee ?? null,
              feeBps: quote?.feeBps ?? null,
              recipient,
              orderId: null,
            },
          });
        },
        onError(error) {
          setActionError(
            rejected(error) ? "The wallet closed the request." : "The bridge did not go through.",
          );
        },
      },
    );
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
    setWatch(null);
    setRun(null);
  }

  function closeTransfer() {
    clearSample();
    setActionError(null);
    window.setTimeout(() => {
      document.getElementById("bridge-desk")?.focus();
    }, 0);
  }

  const label = run ? outcomeLabel(run.phase, run.steps) : null;
  const filled = label === "Filled";
  const showReceipt = run?.live === true && filled && run.transfer !== null;
  const showProgress = run?.live === true && !showReceipt;

  useEffect(() => {
    if (!showProgress) return;
    document.getElementById("bridge-progress")?.scrollIntoView({ block: "nearest" });
  }, [showProgress, run?.startedAtMs]);

  useEffect(() => {
    if (!showReceipt) return;
    document.getElementById("bridge-complete")?.scrollIntoView({ block: "nearest" });
    document.getElementById("bridge-complete-ok")?.focus();
  }, [showReceipt]);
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
          {showReceipt && run?.transfer ? (
            <TransferComplete run={run} transfer={run.transfer} onClose={closeTransfer} />
          ) : showProgress && run ? (
            <TransferProgress run={run} pendingHash={bridgeTx?.hash} nowMs={nowMs} />
          ) : (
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

              <section aria-label={mock ? "Sample quote" : "Quote"} data-quote-refresh={refreshIndex} className="space-y-2">
                  <p className="font-mono text-[0.625rem] uppercase tracking-wide text-muted">{mock ? "Sample quote" : "Quote"}</p>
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
                        {" · "}
                        {measured
                          ? `${formatEta(measured.p50)} measured p50`
                          : mock
                            ? `${formatEta(mockEtaMs(quote))} sample ETA`
                            : "hub quote"}
                      </p>
                      <details className="text-xs text-muted">
                        <summary className="min-h-11 cursor-pointer content-center font-semibold text-tide underline underline-offset-4">Quote details</summary>
                        <div className="mt-2 space-y-1">
                          <p>Refreshes every 3 seconds{refreshAgeSec !== null ? ` · Updated ${refreshAgeSec}s ago` : ""}</p>
                          <p>Destination inventory {formatTusdc(quote.destinationAvailable)} tUSDC{mock ? " · sample" : ""}</p>
                          <p>Receive face value {formatFaceValue(quote.amountOut)} · Fee face value {formatFaceValue(quote.fee)}</p>
                          {measured ? <p>ETA from summary.json, n={measured.n.toString()}.</p> : mock ? <p>ETA uses the sample fixture.</p> : null}
                          {withinBounds && quote.tier === Tier.Verified && quote.fillableNow && !hubPaused && !routePaused ? (
                            <p>Verified transfers include a source reconfirmation before the fill.</p>
                          ) : null}
                        </div>
                      </details>
                    </>
                  ) : (
                    <p className="text-sm text-muted">
                      {mock
                        ? `Enter ${formatTusdc(minOrder)} to ${formatTusdc(maxOrder)} tUSDC to price this sample.`
                        : deployment.status === "invalid"
                          ? deployment.message
                          : deployment.status !== "ready"
                            ? "A live quote appears after the hub is published."
                            : withinBounds
                              ? (quoteNote ?? "Reading the quote from the hub.")
                              : `Enter ${formatTusdc(minOrder)} to ${formatTusdc(maxOrder)} tUSDC to price this transfer.`}
                    </p>
                  )}
                  {!mock && quote && quoteNote ? <p className="text-sm text-muted">{quoteNote}</p> : null}
                </section>

              {mock ? <p className="text-xs text-muted">Mock actions send no transactions.</p> : null}
              <div className="grid grid-cols-[auto_minmax(0,1fr)] gap-2">
                <button type="button" className={quietClass} disabled={gate.approve.length > 0 || covered || busy} onClick={onApprove}>
                  {approveWrite.isPending ? "Approving…" : covered ? "Approved" : "Approve"}
                </button>
                <button
                  type="submit"
                  className={actionClass}
                  disabled={gate.bridge.length > 0 || busy}
                  aria-describedby={gate.bridge.length > 0 ? "bridge-reasons" : undefined}
                >
                  {bridgeWrite.isPending ? "Waiting for the wallet…" : "Bridge tUSDC"}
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
                    <li key={reason}>{reasonText(reason, chainLabel(direction.src), minOrder, maxOrder)}</li>
                  ))}
                </ul>
              ) : null}
              {actionError ? <p className="text-sm text-signal">{actionError}</p> : null}
              {mock && sampleApproved > 0n ? (
                <p className="text-xs text-muted">
                  Sample approval covers {formatTusdc(sampleApproved)} tUSDC
                  {amount !== null && sampleApproved < amount ? `, short of ${formatTusdc(amount)}` : ""}.
                  No transaction was sent.
                </p>
              ) : null}
              {!mock && chainAllowance > 0n ? (
                <p className="text-xs text-muted">
                  {chainAllowance >> 200n > 0n
                    ? "This spoke is already approved for this wallet."
                    : `Allowance covers ${formatTusdc(chainAllowance)} tUSDC for this spoke.`}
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
          )}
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

      {run && label && !run.live ? (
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
              {run.live ? "Clear" : "Clear sample"}
            </button>
          </div>
          <p className={cx("mt-2 text-sm", run.live ? "text-muted" : "text-signal")}>
            {run.live
              ? "On-chain timeline. Each link is a transaction from this transfer."
              : "Sample timeline. These hashes were not submitted on-chain."}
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
            {!run.live && run.mode === "queue" && run.phase === "queued" && run.followUp === null ? (
              <button
                type="button"
                className={quietClass}
                onClick={() => onFollowUp("liquidity")}
              >
                Sample: liquidity arrives
              </button>
            ) : null}
            {!run.live &&
            run.mode === "refund" &&
            run.phase === "queued" &&
            run.followUp === null &&
            !refundIsReady ? (
              <button type="button" className={quietClass} onClick={passSampleDeadline}>
                Sample: deadline has passed
              </button>
            ) : null}
            {!run.live &&
            run.mode === "refund" &&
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
            {!run.live && pokeIsReady ? (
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
              const chainId = chainFor(entry.chain, run.srcChainId, run.dstChainId);
              const elapsed = entry.observedAtMs - run.startedAtMs;
              return (
                <li
                  key={`${entry.kind}-${index.toString()}`}
                  data-step={entry.kind}
                  className="border-t border-line pt-3"
                >
                  <p className="text-ink">{entry.label}</p>
                  <p className="mt-1 font-mono text-xs text-muted">
                    {formatElapsed(elapsed)} · {elapsed.toString()} ms
                    {run.live ? "" : ` · sample block ms ${entry.observedAtMs.toString()}`}
                  </p>
                  <p className="mt-1 break-all font-mono text-xs text-ink" data-sample={run.live ? undefined : "true"}>
                    {run.live ? entry.txHash : `Sample hash ${entry.txHash}`}
                  </p>
                  <a
                    className="mt-1 inline-flex min-h-11 items-center underline decoration-line underline-offset-2"
                    href={explorerTx(chainId, entry.txHash)}
                    target="_blank"
                    rel="noreferrer"
                  >
                    {run.live ? `View on ${chainLabel(chainId)}` : `Sample tx on ${chainLabel(chainId)}`}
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

function TransferProgress({
  run,
  pendingHash,
  nowMs,
}: {
  run: Run;
  pendingHash: Hash | undefined;
  nowMs: number | null;
}) {
  const elapsed = nowMs !== null ? Math.max(0, nowMs - run.startedAtMs) : 0;
  const steps =
    run.steps.length > 0
      ? run.steps
      : pendingHash
        ? [
            {
              kind: "source" as const,
              label: "Source submitted",
              chain: "src" as const,
              txHash: pendingHash,
              observedAtMs: run.startedAtMs,
            },
          ]
        : [];

  return (
    <section
      id="bridge-progress"
      className="app-frame min-w-0 scroll-mt-6 border border-line bg-card p-4 shadow-[0_16px_44px_-24px_#1b3e86a8] sm:p-5"
      aria-labelledby="bridge-progress-title"
      data-outcome="In flight"
    >
      <p className="font-mono text-[0.625rem] uppercase tracking-wide text-tide">In progress</p>
      <h2 id="bridge-progress-title" className="mt-2 font-display text-2xl font-bold tracking-tight text-ink" aria-live="polite">
        Transfer submitted
      </h2>
      <p className="mt-2 text-sm text-muted">
        Waiting for the destination payment. This card updates when each transaction confirms.
      </p>
      <p className="mt-3 font-mono text-sm tabular-nums text-ink">
        {formatElapsed(elapsed)}
        <span className="text-muted"> · {elapsed.toString()} ms</span>
      </p>
      {steps.length === 0 ? (
        <p className="mt-4 text-sm text-muted">Waiting for the source transaction.</p>
      ) : (
        <ol className="mt-4 space-y-3">
          {steps.map((entry) => {
            const chainId = chainFor(entry.chain, run.srcChainId, run.dstChainId);
            return (
              <li key={`${entry.kind}-${entry.txHash}`} data-step={entry.kind} className="border-t border-line pt-3">
                <p className="text-sm font-semibold text-ink">{entry.label}</p>
                <p className="mt-1 break-all font-mono text-xs text-muted">{entry.txHash}</p>
                <a
                  className="mt-1 inline-flex min-h-11 items-center text-sm font-semibold text-tide underline decoration-tide/35 underline-offset-4"
                  href={explorerTx(chainId, entry.txHash)}
                  target="_blank"
                  rel="noreferrer"
                >
                  View on {chainLabel(chainId)}
                </a>
              </li>
            );
          })}
        </ol>
      )}
    </section>
  );
}

function TransferComplete({
  run,
  transfer,
  onClose,
}: {
  run: Run;
  transfer: TransferSnapshot;
  onClose: () => void;
}) {
  const elapsed = run.finishedAtMs !== null ? run.finishedAtMs - run.startedAtMs : 0;
  const rows = [
    ["Sent", `${formatTusdc(transfer.amount)} tUSDC`],
    transfer.amountOut !== null ? ["Received", `${formatTusdc(transfer.amountOut)} tUSDC`] : null,
    transfer.fee !== null
      ? ["Fee", `${formatTusdc(transfer.fee)} tUSDC${transfer.feeBps !== null ? ` · ${transfer.feeBps.toString()} bps` : ""}`]
      : null,
    ["From", chainLabel(run.srcChainId)],
    ["To", chainLabel(run.dstChainId)],
    ["Recipient", shortAddress(transfer.recipient)],
    ["Time", formatElapsed(elapsed)],
  ].filter((row): row is [string, string] => row !== null);

  return (
    <section
      id="bridge-complete"
      className="app-frame min-w-0 scroll-mt-6 border border-line bg-card p-4 shadow-[0_16px_44px_-24px_#1b3e86a8] sm:p-5"
      aria-labelledby="bridge-complete-title"
      data-outcome="Filled"
    >
      <p className="font-mono text-[0.625rem] uppercase tracking-wide text-tide">Completed</p>
      <h2 id="bridge-complete-title" className="mt-2 font-display text-2xl font-bold tracking-tight text-ink" aria-live="polite">
        Transfer complete
      </h2>
      <p className="mt-2 text-sm text-muted">
        {formatTusdc(transfer.amountOut ?? transfer.amount)} tUSDC is on {chainLabel(run.dstChainId)}.
      </p>
      <dl className="mt-4">
        {rows.map(([name, value]) => (
          <div key={name} className="grid grid-cols-[6.5rem_minmax(0,1fr)] gap-3 border-t border-line py-2.5">
            <dt className="text-xs text-muted">{name}</dt>
            <dd className="break-words font-mono text-sm text-ink">{value}</dd>
          </div>
        ))}
      </dl>
      <h3 className="mt-4 font-display text-lg font-semibold text-ink">Transactions</h3>
      <ol className="mt-2 space-y-3">
        {run.steps.map((entry, index) => {
          const chainId = chainFor(entry.chain, run.srcChainId, run.dstChainId);
          return (
            <li key={`${entry.kind}-${index.toString()}`} data-step={entry.kind} className="border-t border-line pt-3">
              <p className="text-sm font-semibold text-ink">{entry.label}</p>
              <p className="mt-1 break-all font-mono text-xs text-muted">{entry.txHash}</p>
              <a
                className="mt-1 inline-flex min-h-11 items-center text-sm font-semibold text-tide underline decoration-tide/35 underline-offset-4"
                href={explorerTx(chainId, entry.txHash)}
                target="_blank"
                rel="noreferrer"
              >
                View on {chainLabel(chainId)}
              </a>
            </li>
          );
        })}
      </ol>
      <button id="bridge-complete-ok" type="button" className={cx(actionClass, "mt-5 w-full")} onClick={onClose}>
        OK
      </button>
    </section>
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

function reasonText(reason: BlockReason, sourceName: string, minOrder: bigint, maxOrder: bigint): string {
  switch (reason) {
    case "wrong-network":
      return `This wallet is not on ${sourceName}. Switch networks before approving or bridging.`;
    case "hub-paused":
      return "The hub is paused. A new bridge is not accepted.";
    case "route-paused":
      return "This route is paused. A bridge into it would not be filled.";
    case "amount-outside":
      return `The amount is outside ${formatTusdc(minOrder)} to ${formatTusdc(maxOrder)} tUSDC.`;
    case "needs-wallet":
      return `Connect a wallet on ${sourceName} before approving or bridging.`;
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
      return "Approve and Bridge stay off until the spoke contracts are published.";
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
