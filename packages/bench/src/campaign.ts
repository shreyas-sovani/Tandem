import { randomUUID } from "node:crypto";

import type { RunRecord } from "@tandem/sdk";

import { computeLegs } from "./legs.js";
import {
  DEADLINE_BUFFER_SEC,
  LASNA_CHAIN_ID,
  MAX_FEE_BPS,
  appendRunRecord,
  assertTierAmount,
  endpoints,
  errorText,
  expandDirections,
  oneLine,
  validateRunRecord,
  type DirectionFlag,
  type DirectionName,
  type SpokeChainId,
  type StoredRun,
} from "./record.js";
import type { Address, BenchTransport, FillObservation, Hash, HubObservation } from "./transport.js";

const MAX_UINT256 = (1n << 256n) - 1n;

export type CampaignClock = {
  now: () => number;
  sleep: (ms: number) => Promise<void>;
  write: (line: string) => void;
  redact: (message: string) => string;
};

export type SetupOptions = CampaignClock & {
  wallets: readonly Address[];
  transport: BenchTransport;
};

export type RunOptions = CampaignClock & {
  direction: DirectionFlag;
  count: number;
  amount: bigint;
  tier: "instant" | "verified";
  intervalMs: number;
  timeoutMs: number;
  hubPollMs: number;
  fillPollMs: number;
  wallets: readonly Address[];
  instantCap: bigint;
  minOrder: bigint;
  maxOrder: bigint;
  transport: BenchTransport;
  recordsPath: string;
  benchVersion: string;
};

export type RunSummary = {
  exitCode: number;
  records: StoredRun[];
  validationErrors: string[];
};

export async function runSetup(options: SetupOptions): Promise<number> {
  const lines: string[] = [`bench setup (${options.transport.label})`];
  let failures = 0;
  if (options.wallets.length === 0) {
    options.write("bench setup: no bench wallets");
    return 1;
  }
  for (const wallet of options.wallets) {
    lines.push(`wallet ${wallet}`);
    for (const chainId of [84532, 1301] as const) {
      const name = chainId === 84532 ? "base-sepolia" : "unichain-sepolia";
      let faucet: string;
      try {
        const attempt = await options.transport.claimFaucet(chainId, wallet);
        if (attempt.status === "claimed") faucet = `faucet claimed ${attempt.txHash}`;
        else if (attempt.status === "cooldown") faucet = `faucet cooldown ${attempt.remainingSec}s`;
        else faucet = `faucet skipped: ${attempt.reason}`;
      } catch (error) {
        faucet = `faucet skipped: ${options.redact(oneLine(errorText(error)))}`;
      }

      let approval: string;
      try {
        const attempt = await options.transport.approveMax(chainId, wallet);
        if (attempt.status === "approved") approval = `approved ${attempt.txHash}`;
        else if (attempt.status === "already") approval = "allowance already max";
        else {
          approval = `approve failed: ${attempt.reason}`;
          failures += 1;
        }
      } catch (error) {
        approval = `approve failed: ${options.redact(oneLine(errorText(error)))}`;
        failures += 1;
      }

      try {
        const balances = await options.transport.balances(chainId, wallet);
        const allowance = balances.allowance === MAX_UINT256 ? "max" : balances.allowance.toString();
        lines.push(
          `  ${chainId} ${name}: native ${balances.nativeWei} wei (${formatUnits(balances.nativeWei, 18)} ETH), tUSDC ${balances.token} (${formatUnits(balances.token, 6)}), allowance ${allowance}; ${faucet}; ${approval}`,
        );
      } catch (error) {
        failures += 1;
        lines.push(
          `  ${chainId} ${name}: balance read failed: ${options.redact(oneLine(errorText(error)))}; ${faucet}; ${approval}`,
        );
      }
    }
  }
  options.write(lines.join("\n"));
  return failures === 0 ? 0 : 1;
}

export async function runCampaign(options: RunOptions): Promise<RunSummary> {
  assertTierAmount(options.tier, options.amount, {
    minOrder: options.minOrder,
    maxOrder: options.maxOrder,
    instantCap: options.instantCap,
  });
  if (options.wallets.length === 0) throw new Error("no bench wallets");
  const directions = expandDirections(options.direction, options.count);
  const records: StoredRun[] = [];
  const validationErrors: string[] = [];
  options.write(
    `bench run (${options.transport.label}) ${options.count} ${options.direction} ${options.tier} amount ${options.amount} interval ${options.intervalMs}ms -> ${options.recordsPath}`,
  );

  for (let index = 0; index < directions.length; index += 1) {
    const direction = directions[index] as DirectionName;
    const wallet = options.wallets[index % options.wallets.length] as Address;
    const record = await oneRun(options, direction, wallet, index);
    records.push(record);
    appendRunRecord(options.recordsPath, record);
    for (const error of validateRunRecord(record)) validationErrors.push(`run ${index + 1}: ${error}`);
    options.write(summaryLine(index, directions.length, record));
    if (index < directions.length - 1) {
      const elapsed = options.now() - record.submittedAtMs;
      const wait = options.intervalMs - elapsed;
      if (wait > 0) await options.sleep(wait);
    }
  }

  const counts = countOutcomes(records);
  options.write(
    `filled 84532->1301 ${counts.filled["84532->1301"]}, filled 1301->84532 ${counts.filled["1301->84532"]}, timeout ${counts.timeout}, error ${counts.error}, refunded ${counts.refunded}`,
  );
  if (validationErrors.length > 0) {
    options.write(`record validation failed:\n${validationErrors.join("\n")}`);
  }
  return { exitCode: validationErrors.length === 0 ? 0 : 1, records, validationErrors };
}

async function oneRun(
  options: RunOptions,
  direction: DirectionName,
  wallet: Address,
  index: number,
): Promise<StoredRun> {
  const { src, dst } = endpoints(direction);
  let submittedAtMs = options.now();
  let hash: Hash | undefined;
  let srcPoint: RunRecord["src"] | undefined;
  let dstPoint: RunRecord["dst"] | undefined;
  let orderId: Hash | undefined;
  let hub: RunRecord["hub"] = [];
  let outcome: RunRecord["outcome"];
  let error: string | undefined;
  try {
    const [srcHead, dstHead, hubHead] = await Promise.all([
      options.transport.getHead(src),
      options.transport.getHead(dst),
      options.transport.getHead(LASNA_CHAIN_ID),
    ]);
    const deadline = srcHead.timestampSec + DEADLINE_BUFFER_SEC;
    submittedAtMs = options.now();
    hash = await options.transport.bridge({
      srcChainId: src,
      dstChainId: dst,
      account: wallet,
      recipient: wallet,
      amount: options.amount,
      maxFeeBps: MAX_FEE_BPS,
      deadline,
    });
    options.write(`run ${index + 1} submitted ${direction} wallet ${wallet} tx ${hash}`);
    const receiptTimeout = Math.max(0, submittedAtMs + options.timeoutMs - options.now());
    const receipt = await options.transport.waitForReceipt(src, hash, receiptTimeout);
    if (receipt.status === "pending") {
      outcome = "timeout";
      error = `timeout after ${options.timeoutMs}ms before source receipt ${hash}`;
    } else {
      srcPoint = {
        chainId: src,
        txHash: receipt.txHash,
        blockNumber: receipt.blockNumber,
        blockTimestampMs: receipt.blockTimestampMs,
        observedAtMs: receipt.observedAtMs,
      };
      if (receipt.status !== "success") {
        outcome = "error";
        error = receipt.error;
      } else {
        orderId = receipt.orderId;
        const watched = await watchLoop(options, {
          dst,
          orderId,
          submittedAtMs,
          hubFrom: floorBlock(hubHead.blockNumber),
          dstFrom: floorBlock(dstHead.blockNumber),
        });
        hub = publicHub(watched.hub);
        if (watched.fill) {
          dstPoint = {
            chainId: dst,
            txHash: watched.fill.txHash,
            blockNumber: watched.fill.blockNumber,
            blockTimestampMs: watched.fill.blockTimestampMs,
            observedAtMs: watched.fill.observedAtMs,
          };
          outcome = "filled";
          error = undefined;
          options.write(`run ${index + 1} fill via ${watched.fill.via}`);
        } else {
          outcome = "timeout";
          const poke = await options.transport.poke(src, wallet, orderId);
          error = poke.ok
            ? `timeout after ${options.timeoutMs}ms; poke ${poke.txHash}`
            : `timeout after ${options.timeoutMs}ms; poke failed: ${poke.error}`;
          if (watched.note) error = `${error}; ${watched.note}`;
        }
      }
    }
  } catch (caught) {
    outcome = "error";
    error = options.redact(oneLine(errorText(caught)));
    if (hash !== undefined && srcPoint === undefined) error = `${error} (tx ${hash})`;
  }

  if (outcome !== "filled" && (error === undefined || error.trim() === "")) {
    error = "run failed";
  }
  const legs = srcPoint
    ? computeLegs({
        mode: options.tier,
        submittedAtMs,
        src: srcPoint,
        hub,
        ...(dstPoint === undefined ? {} : { dst: dstPoint }),
      })
    : {};
  const record: StoredRun = {
    runId: randomUUID(),
    mode: options.tier,
    direction,
    amount: options.amount.toString(),
    submittedAtMs,
    ...(srcPoint === undefined ? {} : { src: srcPoint }),
    hub,
    ...(dstPoint === undefined ? {} : { dst: dstPoint }),
    ...(orderId === undefined ? {} : { orderId }),
    legs,
    outcome,
    ...(error === undefined ? {} : { error: options.redact(oneLine(error)) }),
    benchVersion: options.benchVersion,
  };
  return record;
}

async function watchLoop(
  options: RunOptions,
  input: {
    dst: SpokeChainId;
    orderId: Hash;
    submittedAtMs: number;
    hubFrom: bigint;
    dstFrom: bigint;
  },
): Promise<{ hub: HubObservation[]; fill?: FillObservation; note?: string }> {
  const seen = new Map<string, HubObservation>();
  let fill: FillObservation | undefined;
  let note: string | undefined;
  const accept = (next: FillObservation) => {
    if (fill === undefined) fill = next;
  };
  let stop = () => {};
  try {
    stop = options.transport.watchFill(input.dst, input.orderId, input.dstFrom, accept, (error) => {
      note = `ws: ${options.redact(oneLine(errorText(error)))}`;
    });
  } catch (error) {
    note = `ws: ${options.redact(oneLine(errorText(error)))}`;
  }

  const deadline = input.submittedAtMs + options.timeoutMs;
  let nextHttpAt = input.submittedAtMs;
  try {
    while (options.now() < deadline && fill === undefined) {
      const started = options.now();
      try {
        mergeHub(seen, await options.transport.collectHub(input.orderId, input.hubFrom));
      } catch (error) {
        note = note ?? `hub: ${options.redact(oneLine(errorText(error)))}`;
      }
      if (fill === undefined && options.now() >= nextHttpAt) {
        try {
          const polled = await options.transport.findFill(input.dst, input.orderId, input.dstFrom);
          if (polled) accept(polled);
        } catch (error) {
          note = note ?? `http: ${options.redact(oneLine(errorText(error)))}`;
        }
        nextHttpAt = options.now() + options.fillPollMs;
      }
      if (fill !== undefined) break;
      const left = deadline - options.now();
      if (left <= 0) break;
      const spent = options.now() - started;
      await options.sleep(Math.min(left, Math.max(0, options.hubPollMs - spent)));
    }
    try {
      mergeHub(seen, await options.transport.collectHub(input.orderId, input.hubFrom));
    } catch (error) {
      note = note ?? `hub: ${options.redact(oneLine(errorText(error)))}`;
    }
  } finally {
    stop();
  }
  return { hub: [...seen.values()], fill, ...(note === undefined || fill !== undefined ? {} : { note }) };
}

function mergeHub(into: Map<string, HubObservation>, batch: readonly HubObservation[]): void {
  for (const entry of batch) {
    const key = `${entry.txHash}:${entry.logIndex}`;
    if (!into.has(key)) into.set(key, entry);
  }
}

function publicHub(entries: readonly HubObservation[]): RunRecord["hub"] {
  return [...entries]
    .sort((left, right) => left.blockNumber - right.blockNumber || left.logIndex - right.logIndex)
    .map((entry) => ({
      txHash: entry.txHash,
      blockNumber: entry.blockNumber,
      blockTimestampMs: entry.blockTimestampMs,
      observedAtMs: entry.observedAtMs,
      event: entry.event,
    }));
}

function floorBlock(head: bigint): bigint {
  return head > 5n ? head - 5n : 0n;
}

function summaryLine(index: number, count: number, record: StoredRun): string {
  const legs = record.legs;
  const perceived = legs.userPerceivedMs === undefined ? "" : ` userPerceivedMs ${legs.userPerceivedMs}`;
  const order = record.orderId === undefined ? "" : ` order ${record.orderId}`;
  const src = record.src === undefined ? "" : ` src ${record.src.txHash}`;
  const dst = record.dst === undefined ? "" : ` dst ${record.dst.txHash}`;
  const problem = record.error === undefined ? "" : ` ${record.error}`;
  return `${index + 1}/${count} ${record.direction} ${record.outcome}${order}${src}${dst}${perceived}${problem}`;
}

function countOutcomes(records: readonly StoredRun[]): {
  filled: Record<DirectionName, number>;
  timeout: number;
  error: number;
  refunded: number;
} {
  const counts = {
    filled: { "84532->1301": 0, "1301->84532": 0 },
    timeout: 0,
    error: 0,
    refunded: 0,
  };
  for (const record of records) {
    if (record.outcome === "filled") counts.filled[record.direction] += 1;
    else counts[record.outcome] += 1;
  }
  return counts;
}

function formatUnits(value: bigint, decimals: number): string {
  const negative = value < 0n;
  const abs = negative ? -value : value;
  const base = 10n ** BigInt(decimals);
  const whole = abs / base;
  const fraction = (abs % base).toString().padStart(decimals, "0").replace(/0+$/, "");
  const body = fraction.length === 0 ? whole.toString() : `${whole.toString()}.${fraction}`;
  return negative ? `-${body}` : body;
}

export function realNow(): number {
  return Date.now();
}

export function realSleep(ms: number): Promise<void> {
  return new Promise((resolve) => {
    setTimeout(resolve, ms);
  });
}
