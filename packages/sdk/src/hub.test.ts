import {
  createPublicClient,
  custom,
  decodeFunctionData,
  encodeAbiParameters,
  encodeEventTopics,
  encodeFunctionResult,
  getAddress,
  numberToHex,
  type Address,
  type Chain,
  type Hash,
  type Hex,
} from "viem";
import { afterEach, describe, expect, it, vi } from "vitest";

import { tandemHubAbi } from "./abi/tandemHub.js";
import { baseSepolia, lasna } from "./chains.js";
import {
  DEFAULT_WATCH_INTERVAL_MS,
  findHubTxs,
  readLedger,
  readLp,
  readOrder,
  readQuote,
  watchOrder,
} from "./hub.js";
import { OrderStatus, Tier } from "./types.js";

const HUB = "0x1111111111111111111111111111111111111111" as Address;
const SENDER = "0x2222222222222222222222222222222222222222" as Address;
const RECIPIENT = "0x3333333333333333333333333333333333333333" as Address;
const LP = "0x4444444444444444444444444444444444444444" as Address;
const ORDER_ID = `0x${"ab".repeat(32)}` as Hash;
const OTHER_TOPIC = `0x${"ef".repeat(32)}` as Hash;
const TX = `0x${"cd".repeat(32)}` as Hash;

type Call = { to?: Address; data: Hex };

function orderResult(status: number) {
  return {
    srcChainId: 84532n,
    dstChainId: 1301n,
    status,
    tier: 0,
    attempts: 2,
    reason: 0,
    reservationActive: false,
    unescrowed: true,
    maxFeeBps: 25,
    feeBps: 24,
    sender: SENDER,
    recipient: RECIPIENT,
    amount: 1_000_000n,
    amountOut: 997_600n,
    deadline: 1_800_000_000n,
    openedAtMs: 1_794_865_923_600n,
    filledAtMs: 0n,
    acceptedAt: 1_700_000_000n,
    lastActionAt: 1_700_000_001n,
    completedAt: 0n,
    openTxHash: 7n,
    fillTxHash: 0n,
    refundTxHash: 0n,
  };
}

function rpcClient<chain extends Chain | undefined>(
  chain: chain,
  request: (method: string, params: readonly unknown[] | undefined) => Promise<unknown>,
) {
  return createPublicClient({
    chain,
    batch: { multicall: false },
    transport: custom(
      {
        async request({ method, params }) {
          return request(method, params as readonly unknown[] | undefined);
        },
      },
      { retryCount: 0 },
    ),
  });
}

describe("hub reads", () => {
  it("reads an order, a quote, the ledger, and an LP position", async () => {
    const calls: { method: string; to?: Address; functionName?: string; args?: readonly unknown[] }[] =
      [];
    const client = rpcClient(lasna, async (method, params) => {
      expect(method).toBe("eth_call");
      const [call] = params as [Call];
      const decoded = decodeFunctionData({ abi: tandemHubAbi, data: call.data });
      calls.push({
        method,
        to: call.to,
        functionName: decoded.functionName,
        args: decoded.args,
      });
      switch (decoded.functionName) {
        case "getOrder":
          return encodeFunctionResult({
            abi: tandemHubAbi,
            functionName: "getOrder",
            result: orderResult(OrderStatus.Filled),
          });
        case "quote":
          return encodeFunctionResult({
            abi: tandemHubAbi,
            functionName: "quote",
            result: {
              feeBps: 24,
              fee: 240_000n,
              amountOut: 99_760_000n,
              tier: Tier.Instant,
              fillableNow: true,
              queueLength: 2n,
              destinationAvailable: 500_000_000n,
            },
          });
        case "chainIds":
          return encodeFunctionResult({
            abi: tandemHubAbi,
            functionName: "chainIds",
            result: [84532n, 1301n],
          });
        case "totalAssets":
          return encodeFunctionResult({
            abi: tandemHubAbi,
            functionName: "totalAssets",
            result: 10n,
          });
        case "totalShares":
          return encodeFunctionResult({
            abi: tandemHubAbi,
            functionName: "totalShares",
            result: 20n,
          });
        case "chainLedger":
          return encodeFunctionResult({
            abi: tandemHubAbi,
            functionName: "chainLedger",
            result: {
              spoke: SENDER,
              active: true,
              paused: false,
              weightBps: decoded.args[0] === 84532n ? 6000 : 4000,
              poolBalance: 5n,
              reserved: 1n,
              escrow: 2n,
              lastObservedBalance: 7n,
              lastObservedBlock: 9n,
              lastObservedLogIndex: 3,
            },
          });
        case "sharesOf":
          return encodeFunctionResult({
            abi: tandemHubAbi,
            functionName: "sharesOf",
            result: 1_000n,
          });
        case "previewRedeem":
          return encodeFunctionResult({
            abi: tandemHubAbi,
            functionName: "previewRedeem",
            result: 900n,
          });
        default:
          throw new Error(decoded.functionName);
      }
    });

    const order = await readOrder(client, HUB, ORDER_ID);
    expect(order).toMatchObject({
      srcChainId: 84532n,
      dstChainId: 1301n,
      status: OrderStatus.Filled,
      tier: Tier.Instant,
      attempts: 2n,
      maxFeeBps: 25n,
      feeBps: 24n,
      sender: getAddress(SENDER),
      recipient: getAddress(RECIPIENT),
      amount: 1_000_000n,
      openTxHash: 7n,
    });

    const quote = await readQuote(client, HUB, 84532n, 1301n, 100_000_000n);
    expect(quote).toEqual({
      feeBps: 24n,
      fee: 240_000n,
      amountOut: 99_760_000n,
      tier: Tier.Instant,
      fillableNow: true,
      queueLength: 2n,
      destinationAvailable: 500_000_000n,
    });

    const ledger = await readLedger(client, HUB);
    expect(ledger.totalAssets).toBe(10n);
    expect(ledger.totalShares).toBe(20n);
    expect(ledger.chains.map((entry) => [entry.chainId, entry.ledger.weightBps])).toEqual([
      [84532n, 6000n],
      [1301n, 4000n],
    ]);
    expect(ledger.chains[0]?.ledger.lastObservedLogIndex).toBe(3n);
    expect(ledger.chains[0]?.ledger.spoke).toBe(getAddress(SENDER));

    await expect(readLp(client, HUB, LP)).resolves.toEqual({ shares: 1_000n, assets: 900n });

    expect(calls.every((call) => call.to === HUB)).toBe(true);
    expect(calls.map((call) => call.functionName)).toEqual([
      "getOrder",
      "quote",
      "chainIds",
      "totalAssets",
      "totalShares",
      "chainLedger",
      "chainLedger",
      "sharesOf",
      "previewRedeem",
    ]);
    const redeem = calls.at(-1);
    expect(redeem?.args).toEqual([1_000n]);
  });
});

describe("watchOrder", () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it("polls every 500ms, emits on change, and stops after unwatch", async () => {
    expect(DEFAULT_WATCH_INTERVAL_MS).toBe(500);
    vi.useFakeTimers();
    let status = OrderStatus.None;
    const client = rpcClient(lasna, async (method, params) => {
      expect(method).toBe("eth_call");
      const [call] = params as [Call];
      const decoded = decodeFunctionData({ abi: tandemHubAbi, data: call.data });
      expect(decoded.functionName).toBe("getOrder");
      return encodeFunctionResult({
        abi: tandemHubAbi,
        functionName: "getOrder",
        result: orderResult(status),
      });
    });
    const seen: OrderStatus[] = [];
    const unwatch = watchOrder(client, HUB, ORDER_ID, (order) => {
      seen.push(order.status);
    });

    await vi.advanceTimersByTimeAsync(0);
    expect(seen).toEqual([OrderStatus.None]);

    await vi.advanceTimersByTimeAsync(DEFAULT_WATCH_INTERVAL_MS);
    expect(seen).toEqual([OrderStatus.None]);

    status = OrderStatus.Filled;
    await vi.advanceTimersByTimeAsync(DEFAULT_WATCH_INTERVAL_MS - 1);
    expect(seen).toEqual([OrderStatus.None]);
    await vi.advanceTimersByTimeAsync(1);
    expect(seen).toEqual([OrderStatus.None, OrderStatus.Filled]);

    unwatch();
    status = OrderStatus.Refunded;
    await vi.advanceTimersByTimeAsync(5_000);
    expect(seen).toEqual([OrderStatus.None, OrderStatus.Filled]);
  });

  it("reports a read failure and keeps polling", async () => {
    vi.useFakeTimers();
    let fail = true;
    const client = rpcClient(lasna, async () => {
      if (fail) throw new Error("rpc down");
      return encodeFunctionResult({
        abi: tandemHubAbi,
        functionName: "getOrder",
        result: orderResult(OrderStatus.Queued),
      });
    });
    const seen: OrderStatus[] = [];
    const errors: unknown[] = [];
    const unwatch = watchOrder(
      client,
      HUB,
      ORDER_ID,
      (order) => {
        seen.push(order.status);
      },
      {
        intervalMs: 1_000,
        onError: (error) => {
          errors.push(error);
        },
      },
    );
    await vi.advanceTimersByTimeAsync(0);
    expect(errors).toHaveLength(1);
    expect(seen).toEqual([]);
    fail = false;
    await vi.advanceTimersByTimeAsync(1_000);
    expect(seen).toEqual([OrderStatus.Queued]);
    unwatch();
  });
});

describe("findHubTxs", () => {
  function acceptedLog(topic1: Hash, removed = false) {
    const topics = encodeEventTopics({
      abi: tandemHubAbi,
      eventName: "OrderAccepted",
      args: { orderId: topic1, srcChainId: 84532n, dstChainId: 1301n },
    });
    const data = encodeAbiParameters(
      [{ type: "uint8" }, { type: "uint256" }, { type: "uint256" }],
      [Tier.Instant, 1_000_000n, 99n],
    );
    return {
      address: HUB,
      topics,
      data,
      blockNumber: "0x2a",
      transactionHash: TX,
      logIndex: "0x4",
      removed,
    };
  }

  it("filters topic1, drops removed logs, and decodes the hub event", async () => {
    const filters: { topics?: unknown; address?: Address }[] = [];
    const client = rpcClient(baseSepolia, async (method, params) => {
      expect(method).toBe("eth_getLogs");
      const [filter] = params as [{ topics?: unknown; address?: Address }];
      filters.push(filter);
      return [acceptedLog(ORDER_ID), acceptedLog(OTHER_TOPIC), acceptedLog(ORDER_ID, true)];
    });

    const txs = await findHubTxs(client, HUB, ORDER_ID, 0n, { toBlock: 10n });
    expect(filters[0]).toMatchObject({ address: HUB, topics: [null, ORDER_ID] });
    expect(txs).toHaveLength(1);
    expect(txs[0]).toMatchObject({
      eventName: "OrderAccepted",
      transactionHash: TX,
      blockNumber: 42n,
      logIndex: 4,
      address: getAddress(HUB),
    });
    expect(txs[0]?.args).toMatchObject({
      orderId: ORDER_ID,
      srcChainId: 84532n,
      dstChainId: 1301n,
      amount: 1_000_000n,
      openTxHash: 99n,
    });
  });

  it("chunks Base Sepolia getLogs at 200 blocks", async () => {
    const ranges: { fromBlock?: Hex; toBlock?: Hex }[] = [];
    const client = rpcClient(baseSepolia, async (method, params) => {
      expect(method).toBe("eth_getLogs");
      const [filter] = params as [{ fromBlock?: Hex; toBlock?: Hex }];
      ranges.push(filter);
      return [];
    });
    await expect(findHubTxs(client, HUB, ORDER_ID, 0n, { toBlock: 450n })).resolves.toEqual([]);
    expect(ranges.map((range) => [range.fromBlock, range.toBlock])).toEqual([
      [numberToHex(0n), numberToHex(199n)],
      [numberToHex(200n), numberToHex(399n)],
      [numberToHex(400n), numberToHex(450n)],
    ]);
  });

  it("requires a chain id", async () => {
    const client = rpcClient(undefined, async () => {
      throw new Error("should not request");
    });
    await expect(findHubTxs(client, HUB, ORDER_ID, 0n)).rejects.toThrow(/chain id/);
  });
});
