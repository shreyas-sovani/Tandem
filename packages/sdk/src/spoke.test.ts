import {
  decodeFunctionData,
  encodeAbiParameters,
  encodeEventTopics,
  type Address,
  type Hash,
  type Hex,
  type Log,
} from "viem";
import { describe, expect, it } from "vitest";

import { tandemSpokeAbi } from "./abi/tandemSpoke.js";
import {
  encodeAddLiquidity,
  encodeBridge,
  encodePoke,
  encodeReannounceDeposit,
  encodeRequestRefund,
  parseLiquidityAdded,
  parseOrderOpened,
} from "./spoke.js";

const SPOKE = "0x1111111111111111111111111111111111111111" as Address;
const SENDER = "0x2222222222222222222222222222222222222222" as Address;
const RECIPIENT = "0x3333333333333333333333333333333333333333" as Address;
const ORDER_ID = `0x${"ab".repeat(32)}` as Hash;
const DEPOSIT_ID = `0x${"cd".repeat(32)}` as Hash;
const TX = `0x${"11".repeat(32)}` as Hash;

function asTopics(topics: readonly (Hex | Hex[] | null)[]): Log["topics"] {
  const hexTopics: Hex[] = [];
  for (const topic of topics) {
    if (typeof topic !== "string") throw new Error("expected a single hex topic");
    hexTopics.push(topic);
  }
  return hexTopics as Log["topics"];
}

function log(topics: readonly (Hex | Hex[] | null)[], data: Hex, logIndex = 0): Log {
  return {
    address: SPOKE,
    blockHash: TX,
    blockNumber: 8n,
    data,
    logIndex,
    transactionHash: TX,
    transactionIndex: 0,
    removed: false,
    topics: asTopics(topics),
  };
}

describe("spoke calldata", () => {
  it("encodes bridge arguments in Solidity order", () => {
    const data = encodeBridge({
      dstChainId: 1301n,
      recipient: RECIPIENT,
      amount: 1_000_000n,
      maxFeeBps: 25n,
      deadline: 1_800_000_000n,
    });
    expect(decodeFunctionData({ abi: tandemSpokeAbi, data })).toMatchObject({
      functionName: "bridge",
      args: [1301n, RECIPIENT, 1_000_000n, 25, 1_800_000_000n],
    });
  });

  it("encodes liquidity, reannounce, refund, and poke", () => {
    expect(decodeFunctionData({ abi: tandemSpokeAbi, data: encodeAddLiquidity(5n) })).toMatchObject({
      functionName: "addLiquidity",
      args: [5n],
    });
    expect(
      decodeFunctionData({ abi: tandemSpokeAbi, data: encodeReannounceDeposit(DEPOSIT_ID) }),
    ).toMatchObject({
      functionName: "reannounceDeposit",
      args: [DEPOSIT_ID],
    });
    expect(
      decodeFunctionData({ abi: tandemSpokeAbi, data: encodeRequestRefund(ORDER_ID) }),
    ).toMatchObject({
      functionName: "requestRefund",
      args: [ORDER_ID],
    });
    expect(decodeFunctionData({ abi: tandemSpokeAbi, data: encodePoke(ORDER_ID) })).toMatchObject({
      functionName: "poke",
      args: [ORDER_ID],
    });
  });

  it("rejects an order id that is not 32 bytes", () => {
    expect(() => encodePoke("0x1234")).toThrow(/orderId/);
  });
});

describe("spoke receipts", () => {
  const opened = {
    orderId: ORDER_ID,
    sender: SENDER,
    dstChainId: 1301n,
    recipient: RECIPIENT,
    amount: 1_000_000n,
    maxFeeBps: 25n,
    deadline: 1_800_000_000n,
    senderNonce: 7n,
    openedAtMs: 1_794_865_923_600n,
    spokeBalance: 9_000_000n,
  };

  function openedLog(logIndex = 0): Log {
    const topics = encodeEventTopics({
      abi: tandemSpokeAbi,
      eventName: "OrderOpened",
      args: {
        orderId: opened.orderId,
        sender: opened.sender,
        dstChainId: opened.dstChainId,
      },
    });
    const data = encodeAbiParameters(
      [
        { type: "address" },
        { type: "uint256" },
        { type: "uint16" },
        { type: "uint64" },
        { type: "uint256" },
        { type: "uint64" },
        { type: "uint256" },
      ],
      [
        opened.recipient,
        opened.amount,
        25,
        opened.deadline,
        opened.senderNonce,
        opened.openedAtMs,
        opened.spokeBalance,
      ],
    );
    return log(topics, data, logIndex);
  }

  it("parses the single OrderOpened log", () => {
    expect(parseOrderOpened({ logs: [openedLog()] })).toEqual(opened);
  });

  it("rejects a receipt with zero or two OrderOpened logs", () => {
    expect(() => parseOrderOpened({ logs: [] })).toThrow(/found 0/);
    expect(() => parseOrderOpened({ logs: [openedLog(0), openedLog(1)] })).toThrow(/found 2/);
  });

  it("parses the single LiquidityAdded log", () => {
    const added = {
      depositId: DEPOSIT_ID,
      lp: SENDER,
      amount: 50n,
      spokeBalance: 80n,
    };
    const topics = encodeEventTopics({
      abi: tandemSpokeAbi,
      eventName: "LiquidityAdded",
      args: { depositId: added.depositId, lp: added.lp },
    });
    const data = encodeAbiParameters(
      [{ type: "uint256" }, { type: "uint256" }],
      [added.amount, added.spokeBalance],
    );
    expect(parseLiquidityAdded({ logs: [log(topics, data)] })).toEqual(added);
    expect(() => parseLiquidityAdded({ logs: [] })).toThrow(/LiquidityAdded/);
  });
});
