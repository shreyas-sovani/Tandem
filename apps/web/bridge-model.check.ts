import {
  DEFAULT_DEADLINE_MINUTES,
  MAX_FEE_CAP_BPS,
  MIN_DEADLINE_BUFFER_SEC,
  QUOTE_REFRESH_MS,
  RETRY_AFTER_MS,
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
  scaleQuote,
  stepsFromHubEvents,
  usableRecipient,
  type GateInput,
  type RunMode,
  type ScriptStep,
  type StepKind,
} from "./src/bridge-model.ts";

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function openGate(overrides: Partial<GateInput> = {}): GateInput {
  return {
    flowPublished: true,
    needsWallet: false,
    wrongNetwork: false,
    hubPaused: false,
    routePaused: false,
    rpcUnconfirmed: false,
    amount: 10_000_000n,
    minOrder: 1_000_000n,
    maxOrder: 200_000_000n,
    recipientOk: true,
    maxFeeBps: 32n,
    quoteFeeBps: 12n,
    minutes: 15,
    minDeadlineBufferSec: MIN_DEADLINE_BUFFER_SEC,
    approvedAmount: 10_000_000n,
    ...overrides,
  };
}

const seed = {
  feeBps: 12n,
  fee: 12_000n,
  amountOut: 9_988_000n,
  tier: 0,
  fillableNow: true,
  queueLength: 0n,
  destinationAvailable: 250_000_000n,
};

function walk(mode: RunMode, verified: boolean, follow?: "liquidity" | "refund" | "poke"): string {
  const script = [
    ...openingScript(mode, verified),
    ...(follow ? followUpScript(follow, verified) : []),
  ];
  const steps: { kind: StepKind }[] = [];
  let last = "In flight";
  for (const item of script) {
    const phase = phaseAfter(item.kind, mode);
    const before = outcomeLabel(phase, steps);
    if (!steps.some((entry) => entry.kind === "destination")) {
      expect(before !== "Filled", `${mode} ${item.kind} labeled ${before} before the step landed`);
    }
    steps.push(item);
    last = outcomeLabel(phase, steps);
    const paid = steps.some((entry) => entry.kind === "destination");
    if (!paid) expect(last !== "Filled", `${mode} ${item.kind} labeled ${last}`);
    if (paid) expect(last === "Filled", `${mode} ${item.kind} should be filled`);
  }
  return last;
}

function increasing(script: readonly ScriptStep[], label: string): void {
  for (let index = 1; index < script.length; index += 1) {
    const previous = script[index - 1];
    const current = script[index];
    expect(
      previous !== undefined && current !== undefined && current.delayMs > previous.delayMs,
      label,
    );
  }
}

function runBridgeModelChecks(): void {
  expect(QUOTE_REFRESH_MS === 3_000, "quote refresh");
  expect(RETRY_AFTER_MS === 30_000, "poke wait");
  expect(MIN_DEADLINE_BUFFER_SEC === 120, "deadline buffer");
  expect(DEFAULT_DEADLINE_MINUTES === 15, "default deadline");
  expect(MAX_FEE_CAP_BPS === 100n, "fee cap");

  expect(defaultMaxFeeBps(12n) === 32n, "fee plus 20");
  expect(defaultMaxFeeBps(85n) === 100n, "fee cap clamps");
  expect(defaultMaxFeeBps(100n) === 100n, "fee already at cap");

  const same = scaleQuote({
    seed,
    amount: 10_000_000n,
    seedAmount: 10_000_000n,
    instantCap: 25_000_000n,
    destinationAvailable: seed.destinationAvailable,
    instantTier: 0,
    verifiedTier: 1,
  });
  expect(same === seed, "seed amount keeps the fixture object");

  const five = scaleQuote({
    seed,
    amount: 5_000_000n,
    seedAmount: 10_000_000n,
    instantCap: 25_000_000n,
    destinationAvailable: seed.destinationAvailable,
    instantTier: 0,
    verifiedTier: 1,
  });
  expect(
    five.fee === 6_000n && five.amountOut === 4_994_000n && five.tier === 0 && five.fillableNow,
    "5 tUSDC",
  );

  const verified = scaleQuote({
    seed,
    amount: 25_000_001n,
    seedAmount: 10_000_000n,
    instantCap: 25_000_000n,
    destinationAvailable: seed.destinationAvailable,
    instantTier: 0,
    verifiedTier: 1,
  });
  expect(verified.tier === 1 && verified.fillableNow, "above the instant cap");

  const atCap = scaleQuote({
    seed,
    amount: 25_000_000n,
    seedAmount: 10_000_000n,
    instantCap: 25_000_000n,
    destinationAvailable: seed.destinationAvailable,
    instantTier: 0,
    verifiedTier: 1,
  });
  expect(atCap.tier === 0, "instant cap is exclusive");

  const thin = scaleQuote({
    seed,
    amount: 10_000_000n,
    seedAmount: 10_000_000n,
    instantCap: 25_000_000n,
    destinationAvailable: 1_000_000n,
    instantTier: 0,
    verifiedTier: 1,
  });
  expect(!thin.fillableNow && queuePosition(thin) === 1n, "thin inventory queues at position 1");
  expect(queuePosition(seed) === null, "fillable quote has no queue position");
  expect(queuePosition({ fillableNow: false, queueLength: 2n }) === 3n, "queue tail");

  expect(parseTusdcInput("10") === 10_000_000n, "10");
  expect(parseTusdcInput("10.5") === 10_500_000n, "10.5");
  expect(parseTusdcInput("0.000001") === 1n, "smallest unit");
  expect(parseTusdcInput("10.1234567") === null, "too many decimals");
  expect(parseTusdcInput("") === null && parseTusdcInput("abc") === null, "bad amount");

  expect(parseMinutes("15") === 15, "minutes");
  expect(parseMinutes("1") === 1, "one minute parses");
  expect(parseMinutes("0") === null && parseMinutes("10081") === null, "minutes out of range");

  expect(parseBps("32") === 32n, "bps");
  expect(parseBps("10001") === null && parseBps("") === null, "bps rejected");

  const sample = usableRecipient("0x1111111111111111111111111111111111111111");
  expect(sample === "0x1111111111111111111111111111111111111111", "sample recipient");
  expect(usableRecipient("0x0000000000000000000000000000000000000000") === null, "zero address");
  expect(usableRecipient("0x1234") === null, "short address");

  const clear = bridgeGate(openGate());
  expect(clear.approve.length === 0 && clear.bridge.length === 0, "open gate");
  expect(
    bridgeGate(openGate({ approvedAmount: 0n })).bridge.includes("needs-approval"),
    "needs approval",
  );
  expect(
    !bridgeGate(openGate({ approvedAmount: 0n })).approve.includes("needs-approval"),
    "approve stays",
  );

  for (const reason of [
    "wrong-network",
    "hub-paused",
    "route-paused",
    "rpc-unconfirmed",
  ] as const) {
    const key =
      reason === "wrong-network"
        ? "wrongNetwork"
        : reason === "hub-paused"
          ? "hubPaused"
          : reason === "route-paused"
            ? "routePaused"
            : "rpcUnconfirmed";
    const gated = bridgeGate(openGate({ [key]: true }));
    expect(gated.bridge.includes(reason) && gated.approve.includes(reason), reason);
  }

  expect(bridgeGate(openGate({ amount: 500_000n })).bridge.includes("amount-outside"), "below min");
  expect(
    bridgeGate(openGate({ amount: 200_000_001n })).bridge.includes("amount-outside"),
    "above max",
  );
  expect(
    bridgeGate(openGate({ amount: 1_000_000n, approvedAmount: 1_000_000n })).bridge.length === 0,
    "min order",
  );
  expect(
    bridgeGate(openGate({ amount: 200_000_000n, approvedAmount: 200_000_000n })).bridge.length ===
      0,
    "max order",
  );
  expect(
    bridgeGate(openGate({ recipientOk: false })).bridge.includes("missing-recipient"),
    "recipient",
  );
  expect(
    bridgeGate(openGate({ maxFeeBps: 11n })).bridge.includes("fee-below-quote"),
    "fee below quote",
  );
  expect(bridgeGate(openGate({ maxFeeBps: 12n })).bridge.length === 0, "fee equal to quote");
  expect(
    bridgeGate(openGate({ maxFeeBps: null })).bridge.includes("max-fee-invalid"),
    "fee missing",
  );
  expect(
    bridgeGate(openGate({ minutes: 1 })).bridge.includes("deadline-too-soon"),
    "deadline buffer",
  );
  expect(bridgeGate(openGate({ minutes: 2 })).bridge.length === 0, "deadline at the buffer");
  expect(
    bridgeGate(openGate({ minutes: null })).bridge.includes("deadline-invalid"),
    "deadline blank",
  );
  expect(
    bridgeGate(openGate({ flowPublished: false })).bridge.includes("flow-unpublished"),
    "unpublished flow",
  );
  expect(
    !bridgeGate(openGate({ flowPublished: true })).bridge.includes("flow-unpublished"),
    "published flow",
  );
  expect(bridgeGate(openGate({ needsWallet: true })).approve.includes("needs-wallet"), "wallet");

  expect(runMode("fill", true) === "fill", "fill");
  expect(runMode("fill", false) === "queue", "fill falls through to queue");
  expect(runMode("queue", true) === "queue", "queue");
  expect(runMode("refund", true) === "refund", "refund");
  expect(runMode("stuck", true) === "stuck", "stuck");
  expect(runMode("stuck", false) === "queue", "stuck falls through to queue");

  expect(walk("fill", false) === "Filled", "instant fill ends filled");
  expect(walk("fill", true) === "Filled", "verified fill ends filled");
  expect(
    openingScript("fill", true).some((item) => item.kind === "reconfirm"),
    "verified reconfirm",
  );
  expect(
    !openingScript("fill", false).some((item) => item.kind === "reconfirm"),
    "instant skips reconfirm",
  );
  expect(walk("queue", false) === "Queued", "queue stops");
  expect(
    !openingScript("queue", false).some((item) => item.kind === "destination"),
    "queue has no destination",
  );
  expect(walk("queue", true, "liquidity") === "Filled", "liquidity then fill");
  expect(walk("refund", false, "refund") === "Refunded", "refund does not fill");
  expect(walk("stuck", false) === "Stuck", "stuck waits");
  expect(walk("stuck", true) === "Stuck", "verified stuck waits");
  expect(
    !openingScript("stuck", true).some((item) => item.kind === "destination"),
    "stuck has no destination",
  );
  expect(walk("stuck", false, "poke") === "Filled", "poke then destination");
  expect(
    outcomeLabel("filled", [{ kind: "source" }, { kind: "hub" }, { kind: "fill" }]) === "In flight",
    "phase alone is not filled",
  );

  increasing(openingScript("fill", true), "verified delays");
  increasing(followUpScript("liquidity", true), "liquidity delays");
  increasing(followUpScript("refund", false), "refund delays");
  increasing(followUpScript("poke", false), "poke delays");
  expect(openingScript("fill", false).at(-1)?.kind === "destination", "destination is last");
  expect(followUpScript("poke", false).at(-1)?.kind === "destination", "poke destination is last");
  expect(
    followUpScript("refund", false).every((item) => item.kind !== "destination"),
    "refund script",
  );

  for (const kind of [
    "source",
    "hub",
    "reconfirm",
    "fill",
    "destination",
    "liquidity",
    "refund",
    "return",
    "poke",
  ] as const) {
    const hash = sampleHash(kind);
    expect(/^0x(\d)\1{63}$/.test(hash), `${kind} hash is a repeated digit`);
  }
  expect(sampleHash("source") !== sampleHash("destination"), "hashes differ");

  expect(!pokeReady(29_999, 0) && pokeReady(30_000, 0), "poke threshold");
  expect(!refundReady(10_000, 10) && refundReady(11_000, 10), "refund threshold");

  const summary = {
    groups: [
      { mode: "instant", direction: "84532->1301", n: 12, chainClockTotalMs: { p50: 1800 } },
      { mode: "instant", direction: "84532->1301", n: Number.NaN, chainClockTotalMs: { p50: 1 } },
    ],
  };
  expect(readSummaryEta(summary, "84532->1301", "instant")?.p50 === 1800, "summary p50");
  expect(readSummaryEta(summary, "84532->1301", "instant")?.n === 12, "summary n");
  expect(readSummaryEta(summary, "1301->84532", "instant") === null, "other direction");
  expect(readSummaryEta(null, "84532->1301", "instant") === null, "empty summary");
  expect(readSummaryEta({ groups: "no" }, "84532->1301", "instant") === null, "bad summary");

  const hubHash = `0x${"a".repeat(64)}` as const;
  const fillHash = `0x${"b".repeat(64)}` as const;
  const observed = stepsFromHubEvents([
    { eventName: "OrderAccepted", transactionHash: hubHash },
    { eventName: "OrderQueued", transactionHash: hubHash },
    { eventName: "FillRequested", transactionHash: fillHash },
    { eventName: "DriftObserved", transactionHash: hubHash },
  ]);
  expect(observed.queued, "queued flag");
  expect(observed.steps.length === 2, "accepted and fill, queued shares the accept tx");
  expect(observed.steps[0]?.kind === "hub" && observed.steps[1]?.kind === "fill", "hub then fill");
}

runBridgeModelChecks();
console.log("bridge-model checks passed");
