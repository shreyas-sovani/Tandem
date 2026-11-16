import {
  BaseError,
  decodeErrorResult,
  encodeFunctionData,
  isHex,
  type Address,
  type Chain,
  type Hex,
  type PublicClient,
  type Transport,
} from "viem";

import type { Deployments } from "./deployments.js";
import { tandemTestUsdAbi } from "./tokenAbi.js";

/**
 * tUSDC address. Pass `deployments.spokes[chainId].token` once
 * `deployments/testnet.json` exists.
 */
export type TokenAddress = Deployments["spokes"]["84532"]["token"];

/** Calldata for `faucet()`. */
export function encodeFaucet(): Hex {
  return encodeFunctionData({ abi: tandemTestUsdAbi, functionName: "faucet" });
}

/**
 * Seconds until a `FaucetCooldown(availableAt)` revert allows another claim.
 * `nowSec` is a unix timestamp in seconds, matching `block.timestamp` and `availableAt`.
 * Returns `0n` when `nowSec` is already at or past `availableAt`.
 * Returns `undefined` when `error` is not that revert.
 */
export function faucetCooldownRemaining(error: unknown, nowSec: bigint): bigint | undefined {
  const availableAt = readAvailableAt(error);
  if (availableAt === undefined) return undefined;
  if (nowSec >= availableAt) return 0n;
  return availableAt - nowSec;
}

/**
 * `balanceOf(account)`. Create `client` with `httpTransport` from `./chains.ts`.
 */
export async function readBalance<transport extends Transport, chain extends Chain | undefined>(
  client: PublicClient<transport, chain>,
  token: TokenAddress,
  account: Address,
): Promise<bigint> {
  return client.readContract({
    address: token,
    abi: tandemTestUsdAbi,
    functionName: "balanceOf",
    args: [account],
  });
}

function readAvailableAt(error: unknown): bigint | undefined {
  const decoded = decodedCooldown(error);
  if (decoded !== undefined) return decoded;
  const data = revertData(error);
  if (data === undefined) return undefined;
  try {
    return availableAtFromDecoded(decodeErrorResult({ abi: tandemTestUsdAbi, data }));
  } catch {
    return undefined;
  }
}

function decodedCooldown(error: unknown): bigint | undefined {
  if (!(error instanceof BaseError)) return undefined;
  const reverted = error.walk((candidate) => {
    return Boolean(candidate && typeof candidate === "object" && "data" in candidate && isDecoded(candidate.data));
  });
  if (reverted === null || typeof reverted !== "object" || !("data" in reverted)) return undefined;
  return availableAtFromDecoded(reverted.data);
}

function availableAtFromDecoded(decoded: unknown): bigint | undefined {
  if (!isDecoded(decoded) || decoded.errorName !== "FaucetCooldown") return undefined;
  const args = decoded.args;
  if (typeof args !== "object" || args === null) return undefined;
  const record = args as { availableAt?: unknown; 0?: unknown };
  const value = record.availableAt ?? record[0];
  if (typeof value === "bigint") return value;
  if (typeof value === "number" && Number.isSafeInteger(value)) return BigInt(value);
  return undefined;
}

function isDecoded(value: unknown): value is { errorName: string; args?: unknown } {
  return typeof value === "object" && value !== null && "errorName" in value && typeof value.errorName === "string";
}

function revertData(error: unknown): Hex | undefined {
  const direct = hexData(error);
  if (direct !== undefined) return direct;
  if (error instanceof BaseError) {
    const found = error.walk((candidate) => hexData(candidate) !== undefined || nestedHex(candidate) !== undefined);
    return found === null ? undefined : (hexData(found) ?? nestedHex(found));
  }
  return nestedHex(error);
}

function nestedHex(value: unknown): Hex | undefined {
  if (typeof value !== "object" || value === null) return undefined;
  if ("raw" in value) {
    const raw = hexData(value.raw);
    if (raw !== undefined) return raw;
  }
  if (!("data" in value)) return undefined;
  const data = value.data;
  const direct = hexData(data);
  if (direct !== undefined) return direct;
  if (typeof data === "object" && data !== null && "data" in data) return hexData(data.data);
  return undefined;
}

function hexData(value: unknown): Hex | undefined {
  if (typeof value !== "string" || !isHex(value) || value.length < 10) return undefined;
  return value;
}
