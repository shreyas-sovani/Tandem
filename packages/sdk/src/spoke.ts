import {
  encodeFunctionData,
  isAddress,
  isHash,
  parseEventLogs,
  type Address,
  type Hash,
  type Hex,
  type Log,
} from "viem";

import { tandemSpokeAbi } from "./abi/tandemSpoke.js";

export type BridgeCall = {
  dstChainId: bigint;
  recipient: Address;
  amount: bigint;
  maxFeeBps: bigint;
  deadline: bigint;
};

/** Decoded `OrderOpened` arguments from a bridge receipt. */
export type OrderOpenedEvent = {
  orderId: Hash;
  sender: Address;
  dstChainId: bigint;
  recipient: Address;
  amount: bigint;
  maxFeeBps: bigint;
  deadline: bigint;
  senderNonce: bigint;
  openedAtMs: bigint;
  spokeBalance: bigint;
};

/** Decoded `LiquidityAdded` arguments. */
export type LiquidityAddedEvent = {
  depositId: Hash;
  lp: Address;
  amount: bigint;
  spokeBalance: bigint;
};

/** Calldata for `bridge(dstChainId, recipient, amount, maxFeeBps, deadline)`. */
export function encodeBridge(call: BridgeCall): Hex {
  if (!isAddress(call.recipient)) throw new Error("recipient must be an address");
  return encodeFunctionData({
    abi: tandemSpokeAbi,
    functionName: "bridge",
    args: [call.dstChainId, call.recipient, call.amount, uint16(call.maxFeeBps), call.deadline],
  });
}

/** Calldata for `addLiquidity(amount)`. */
export function encodeAddLiquidity(amount: bigint): Hex {
  return encodeFunctionData({
    abi: tandemSpokeAbi,
    functionName: "addLiquidity",
    args: [amount],
  });
}

/** Calldata for `reannounceDeposit(depositId)`. */
export function encodeReannounceDeposit(depositId: Hash): Hex {
  assertBytes32(depositId, "depositId");
  return encodeFunctionData({
    abi: tandemSpokeAbi,
    functionName: "reannounceDeposit",
    args: [depositId],
  });
}

/** Calldata for `requestRefund(orderId)`. */
export function encodeRequestRefund(orderId: Hash): Hex {
  assertBytes32(orderId, "orderId");
  return encodeFunctionData({
    abi: tandemSpokeAbi,
    functionName: "requestRefund",
    args: [orderId],
  });
}

/** Calldata for `poke(orderId)`. */
export function encodePoke(orderId: Hash): Hex {
  assertBytes32(orderId, "orderId");
  return encodeFunctionData({
    abi: tandemSpokeAbi,
    functionName: "poke",
    args: [orderId],
  });
}

/** The single `OrderOpened` log in a bridge receipt. */
export function parseOrderOpened(receipt: { logs: readonly Log[] }): OrderOpenedEvent {
  const logs = parseEventLogs({
    abi: tandemSpokeAbi,
    eventName: "OrderOpened",
    logs: [...receipt.logs],
  });
  const log = onlyLog(logs, "OrderOpened");
  const args = log.args;
  return {
    orderId: field(args.orderId, "OrderOpened", "orderId"),
    sender: field(args.sender, "OrderOpened", "sender"),
    dstChainId: BigInt(field(args.dstChainId, "OrderOpened", "dstChainId")),
    recipient: field(args.recipient, "OrderOpened", "recipient"),
    amount: BigInt(field(args.amount, "OrderOpened", "amount")),
    maxFeeBps: BigInt(field(args.maxFeeBps, "OrderOpened", "maxFeeBps")),
    deadline: BigInt(field(args.deadline, "OrderOpened", "deadline")),
    senderNonce: BigInt(field(args.senderNonce, "OrderOpened", "senderNonce")),
    openedAtMs: BigInt(field(args.openedAtMs, "OrderOpened", "openedAtMs")),
    spokeBalance: BigInt(field(args.spokeBalance, "OrderOpened", "spokeBalance")),
  };
}

/** The single `LiquidityAdded` log in a deposit receipt. */
export function parseLiquidityAdded(receipt: { logs: readonly Log[] }): LiquidityAddedEvent {
  const logs = parseEventLogs({
    abi: tandemSpokeAbi,
    eventName: "LiquidityAdded",
    logs: [...receipt.logs],
  });
  const log = onlyLog(logs, "LiquidityAdded");
  const args = log.args;
  return {
    depositId: field(args.depositId, "LiquidityAdded", "depositId"),
    lp: field(args.lp, "LiquidityAdded", "lp"),
    amount: BigInt(field(args.amount, "LiquidityAdded", "amount")),
    spokeBalance: BigInt(field(args.spokeBalance, "LiquidityAdded", "spokeBalance")),
  };
}

function onlyLog<T>(logs: readonly T[], eventName: string): T {
  const log = logs[0];
  if (logs.length !== 1 || log === undefined) {
    throw new Error(`Expected one ${eventName} log, found ${logs.length}`);
  }
  return log;
}

function field<T>(value: T | undefined, eventName: string, name: string): T {
  if (value === undefined) throw new Error(`${eventName} log is missing ${name}`);
  return value;
}

function assertBytes32(value: Hex, label: string): void {
  if (!isHash(value)) throw new Error(`${label} must be a 32-byte hex string`);
}

function uint16(value: bigint): number {
  if (value < 0n || value > 65_535n) throw new Error(`maxFeeBps must fit in uint16, got ${value}`);
  return Number(value);
}
