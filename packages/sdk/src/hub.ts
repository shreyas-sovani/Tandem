import {
  decodeEventLog,
  isHash,
  type Address,
  type Chain,
  type Hash,
  type Hex,
  type PublicClient,
  type Transport,
} from "viem";

import { tandemHubAbi } from "./abi/tandemHub.js";
import type { Deployments } from "./deployments.js";
import { getLogsChunked, type ChunkedLog } from "./logs.js";
import { OrderStatus, Reason, Tier, type ChainLedger, type Order, type Quote } from "./types.js";

/** Hub address. Pass `deployments.hub.address` once `deployments/testnet.json` exists. */
export type HubAddress = Deployments["hub"]["address"];

/** Default gap between `watchOrder` polls. */
export const DEFAULT_WATCH_INTERVAL_MS = 500;

export type WatchOrderOptions = {
  /** Milliseconds between polls. Defaults to {@link DEFAULT_WATCH_INTERVAL_MS}. */
  intervalMs?: number;
  /** Read failures and listener throws are reported here. Polling continues. */
  onError?: (error: unknown) => void;
};

export type FindHubTxsOptions = {
  /** Last block to scan, inclusive. Defaults to the client's latest block. */
  toBlock?: bigint;
  /** Overrides `client.chain.id` when choosing the `eth_getLogs` chunk size. */
  chainId?: number;
};

export type LedgerSnapshot = {
  chains: readonly { chainId: bigint; ledger: ChainLedger }[];
  totalAssets: bigint;
  totalShares: bigint;
};

export type LpPosition = {
  shares: bigint;
  /** `previewRedeem(shares)`, the asset value of the position. */
  assets: bigint;
};

/** One hub log whose topic1 is `orderId`. */
export type HubTx = {
  eventName: string;
  args: unknown;
  address: Address;
  transactionHash: Hash;
  blockNumber: bigint;
  logIndex: number;
  data: Hex;
  topics: readonly Hex[];
};

/**
 * `getOrder`. Create `client` with `httpTransport` from `./chains.ts`.
 * `hub` is passed in so this works before `deployments/testnet.json` exists.
 */
export async function readOrder<transport extends Transport, chain extends Chain | undefined>(
  client: PublicClient<transport, chain>,
  hub: HubAddress,
  orderId: Hash,
): Promise<Order> {
  assertOrderId(orderId);
  const raw = await client.readContract({
    address: hub,
    abi: tandemHubAbi,
    functionName: "getOrder",
    args: [orderId],
  });
  return {
    srcChainId: BigInt(raw.srcChainId),
    dstChainId: BigInt(raw.dstChainId),
    status: raw.status as OrderStatus,
    tier: raw.tier as Tier,
    attempts: BigInt(raw.attempts),
    reason: raw.reason as Reason,
    reservationActive: raw.reservationActive,
    unescrowed: raw.unescrowed,
    maxFeeBps: BigInt(raw.maxFeeBps),
    feeBps: BigInt(raw.feeBps),
    sender: raw.sender,
    recipient: raw.recipient,
    amount: BigInt(raw.amount),
    amountOut: BigInt(raw.amountOut),
    deadline: BigInt(raw.deadline),
    openedAtMs: BigInt(raw.openedAtMs),
    filledAtMs: BigInt(raw.filledAtMs),
    acceptedAt: BigInt(raw.acceptedAt),
    lastActionAt: BigInt(raw.lastActionAt),
    completedAt: BigInt(raw.completedAt),
    openTxHash: BigInt(raw.openTxHash),
    fillTxHash: BigInt(raw.fillTxHash),
    refundTxHash: BigInt(raw.refundTxHash),
  };
}

/** `quote(src, dst, amount)`. Chain ids and `amount` are `uint256`. */
export async function readQuote<transport extends Transport, chain extends Chain | undefined>(
  client: PublicClient<transport, chain>,
  hub: HubAddress,
  src: bigint,
  dst: bigint,
  amount: bigint,
): Promise<Quote> {
  const raw = await client.readContract({
    address: hub,
    abi: tandemHubAbi,
    functionName: "quote",
    args: [src, dst, amount],
  });
  return {
    feeBps: BigInt(raw.feeBps),
    fee: BigInt(raw.fee),
    amountOut: BigInt(raw.amountOut),
    tier: raw.tier as Tier,
    fillableNow: raw.fillableNow,
    queueLength: BigInt(raw.queueLength),
    destinationAvailable: BigInt(raw.destinationAvailable),
  };
}

/** Every `chainLedger` plus `totalAssets` and `totalShares`. */
export async function readLedger<transport extends Transport, chain extends Chain | undefined>(
  client: PublicClient<transport, chain>,
  hub: HubAddress,
): Promise<LedgerSnapshot> {
  const [chainIds, totalAssets, totalShares] = await Promise.all([
    client.readContract({ address: hub, abi: tandemHubAbi, functionName: "chainIds" }),
    client.readContract({ address: hub, abi: tandemHubAbi, functionName: "totalAssets" }),
    client.readContract({ address: hub, abi: tandemHubAbi, functionName: "totalShares" }),
  ]);
  const chains = await Promise.all(
    chainIds.map(async (chainId) => {
      const raw = await client.readContract({
        address: hub,
        abi: tandemHubAbi,
        functionName: "chainLedger",
        args: [chainId],
      });
      const ledger: ChainLedger = {
        spoke: raw.spoke,
        active: raw.active,
        paused: raw.paused,
        weightBps: BigInt(raw.weightBps),
        poolBalance: BigInt(raw.poolBalance),
        reserved: BigInt(raw.reserved),
        escrow: BigInt(raw.escrow),
        lastObservedBalance: BigInt(raw.lastObservedBalance),
        lastObservedBlock: BigInt(raw.lastObservedBlock),
        lastObservedLogIndex: BigInt(raw.lastObservedLogIndex),
      };
      return { chainId, ledger };
    }),
  );
  return { chains, totalAssets, totalShares };
}

/** LP shares and their asset value via `previewRedeem`. */
export async function readLp<transport extends Transport, chain extends Chain | undefined>(
  client: PublicClient<transport, chain>,
  hub: HubAddress,
  account: Address,
): Promise<LpPosition> {
  const shares = await client.readContract({
    address: hub,
    abi: tandemHubAbi,
    functionName: "sharesOf",
    args: [account],
  });
  const assets = await client.readContract({
    address: hub,
    abi: tandemHubAbi,
    functionName: "previewRedeem",
    args: [shares],
  });
  return { shares, assets };
}

/**
 * Poll `getOrder` and call `onChange` with the current order, then again only when it changes.
 * The first poll runs immediately. Returns a function that stops the loop.
 * `options.intervalMs` defaults to 500.
 */
export function watchOrder<transport extends Transport, chain extends Chain | undefined>(
  client: PublicClient<transport, chain>,
  hub: HubAddress,
  orderId: Hash,
  onChange: (order: Order) => void,
  options?: WatchOrderOptions,
): () => void {
  const intervalMs = options?.intervalMs ?? DEFAULT_WATCH_INTERVAL_MS;
  if (!Number.isFinite(intervalMs) || intervalMs < 0) {
    throw new Error(`intervalMs must be a finite number >= 0, got ${String(intervalMs)}`);
  }
  assertOrderId(orderId);

  let stopped = false;
  let timer: ReturnType<typeof setTimeout> | undefined;
  let previous: string | undefined;

  const poll = async (): Promise<void> => {
    const started = Date.now();
    try {
      const order = await readOrder(client, hub, orderId);
      if (stopped) return;
      const fingerprint = fingerprintOrder(order);
      if (fingerprint !== previous) {
        previous = fingerprint;
        try {
          onChange(order);
        } catch (error) {
          options?.onError?.(error);
        }
      }
    } catch (error) {
      if (!stopped) options?.onError?.(error);
    } finally {
      if (!stopped) {
        const elapsed = Date.now() - started;
        const wait = Math.max(0, intervalMs - elapsed);
        timer = setTimeout(() => {
          void poll();
        }, wait);
      }
    }
  };

  void poll();

  return () => {
    stopped = true;
    if (timer !== undefined) clearTimeout(timer);
  };
}

/**
 * Hub logs for `orderId`, from `fromBlock` through the latest block (or `options.toBlock`).
 * Topic0 is a wildcard and topic1 is `orderId`. Requests are chunked per chain
 * (see `logs.ts`). Create `client` with `httpTransport` from `./chains.ts`.
 */
export async function findHubTxs<transport extends Transport, chain extends Chain | undefined>(
  client: PublicClient<transport, chain>,
  hub: HubAddress,
  orderId: Hash,
  fromBlock: bigint,
  options?: FindHubTxsOptions,
): Promise<HubTx[]> {
  assertOrderId(orderId);
  if (fromBlock < 0n) throw new Error(`fromBlock must be non-negative, got ${fromBlock}`);
  const chainId = options?.chainId ?? client.chain?.id;
  if (chainId === undefined) {
    throw new Error("findHubTxs needs a chain id. Set client.chain or pass options.chainId.");
  }
  const toBlock = options?.toBlock ?? (await client.getBlockNumber());
  if (toBlock < fromBlock) return [];

  const logs = await getLogsChunked(client, {
    address: hub,
    topics: [null, orderId],
    fromBlock,
    toBlock,
    chainId,
  });
  const matched = logs.filter((log) => !log.removed && topicIsOrder(log, orderId));
  return matched.map(decodeHubLog);
}

function decodeHubLog(log: ChunkedLog): HubTx {
  let eventName = "Unknown";
  let args: unknown;
  const topics = log.topics;
  const signature = topics[0];
  if (signature !== undefined) {
    try {
      const decoded = decodeEventLog({
        abi: tandemHubAbi,
        data: log.data,
        topics: [signature, ...topics.slice(1)],
      });
      eventName = decoded.eventName;
      args = decoded.args;
    } catch {
      eventName = "Unknown";
      args = undefined;
    }
  }
  return {
    eventName,
    args,
    address: log.address,
    transactionHash: log.transactionHash,
    blockNumber: log.blockNumber,
    logIndex: log.logIndex,
    data: log.data,
    topics,
  };
}

function topicIsOrder(log: ChunkedLog, orderId: Hash): boolean {
  const topic = log.topics[1];
  return topic !== undefined && topic.toLowerCase() === orderId.toLowerCase();
}

function assertOrderId(orderId: Hash): void {
  if (!isHash(orderId)) throw new Error("orderId must be a 32-byte hex string");
}

function fingerprintOrder(order: Order): string {
  return [
    order.srcChainId,
    order.dstChainId,
    order.status,
    order.tier,
    order.attempts,
    order.reason,
    order.reservationActive,
    order.unescrowed,
    order.maxFeeBps,
    order.feeBps,
    order.sender.toLowerCase(),
    order.recipient.toLowerCase(),
    order.amount,
    order.amountOut,
    order.deadline,
    order.openedAtMs,
    order.filledAtMs,
    order.acceptedAt,
    order.lastActionAt,
    order.completedAt,
    order.openTxHash,
    order.fillTxHash,
    order.refundTxHash,
  ].join(":");
}
