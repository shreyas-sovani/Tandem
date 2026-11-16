import { httpTransport, lasna, tandemHubAbi, unichainSepolia } from "@tandem/sdk";
import {
  BaseError,
  ContractFunctionExecutionError,
  ContractFunctionRevertedError,
  ContractFunctionZeroDataError,
  createPublicClient,
  HttpRequestError,
  TimeoutError,
  type Address,
  type Chain,
  type PublicClient,
} from "viem";

import { readProbes, rpcUrls, walletChains } from "./network";

const PROBE_TIMEOUT_MS = 8_000;

export const RPC_BACKOFF_BASE_MS = 1_000;
export const RPC_BACKOFF_MAX_MS = 30_000;
export const HEALTHY_REFRESH_MS = 20_000;

export function rpcBackoffMs(attempt: number): number {
  const shift = Math.min(Math.max(attempt, 0), 5);
  return Math.min(RPC_BACKOFF_MAX_MS, RPC_BACKOFF_BASE_MS * 2 ** shift);
}

export type HubReading =
  | { phase: "running" }
  | { phase: "paused" }
  | { phase: "unpublished" }
  | { phase: "invalid"; message: string }
  | { phase: "unavailable"; message: string };

export type RouteReading =
  | { phase: "known"; pausedChainIds: readonly number[] }
  | { phase: "unpublished" }
  | { phase: "unimplemented" }
  | { phase: "invalid" }
  | { phase: "unavailable"; message: string };

export type PublicStatus =
  | { phase: "checking" }
  | { phase: "error"; message: string; retryMs: number; attempt: number }
  | { phase: "ready"; hub: HubReading; routes: RouteReading };

export const CHECKING_STATUS: PublicStatus = { phase: "checking" };

export type StatusInput = {
  mock: boolean;
  hubAddress: Address | null;
  invalidMessage: string | null;
  previewRpcError: boolean;
};

function withTimeout<T>(promise: Promise<T>, ms: number): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      reject(new Error("Timed out"));
    }, ms);
    promise.then(
      (value) => {
        clearTimeout(timer);
        resolve(value);
      },
      (error: unknown) => {
        clearTimeout(timer);
        reject(error instanceof Error ? error : new Error("Request failed"));
      },
    );
  });
}

async function ping(chain: Chain, url: string, label: string): Promise<string | null> {
  try {
    const client = createPublicClient({
      chain,
      transport: httpTransport(url),
    });
    const id = await withTimeout(client.getChainId(), PROBE_TIMEOUT_MS);
    if (id !== chain.id) return `${label} RPC returned chain ${id}.`;
    return null;
  } catch (error) {
    if (error instanceof Error && error.message === "Timed out") return `${label} RPC timed out.`;
    return `${label} RPC did not respond.`;
  }
}

function revertName(error: unknown): string | undefined {
  if (!(error instanceof BaseError)) return undefined;
  const revert = error.walk((err) => err instanceof ContractFunctionRevertedError);
  if (!(revert instanceof ContractFunctionRevertedError)) return undefined;
  return revert.data?.errorName;
}

function isNotImplemented(error: unknown): boolean {
  if (revertName(error) === "NotImplemented") return true;
  return error instanceof BaseError && error.shortMessage.includes("NotImplemented");
}

function isRpcTransportError(error: unknown): boolean {
  if (!(error instanceof BaseError)) return true;
  if (error.walk((err) => err instanceof HttpRequestError || err instanceof TimeoutError)) return true;
  if (
    error.walk(
      (err) =>
        err instanceof ContractFunctionRevertedError ||
        err instanceof ContractFunctionZeroDataError ||
        err instanceof ContractFunctionExecutionError,
    )
  ) {
    return false;
  }
  return true;
}

function ledgerPaused(value: unknown): boolean | undefined {
  if (Array.isArray(value)) {
    const flag = value[2];
    return typeof flag === "boolean" ? flag : undefined;
  }
  if (typeof value === "object" && value !== null && "paused" in value) {
    const flag = value.paused;
    return typeof flag === "boolean" ? flag : undefined;
  }
  return undefined;
}

async function readRouteFlag(
  client: PublicClient,
  hubAddress: Address,
  chainId: number,
): Promise<"open" | "paused" | "unimplemented"> {
  try {
    const ledger = await client.readContract({
      address: hubAddress,
      abi: tandemHubAbi,
      functionName: "chainLedger",
      args: [BigInt(chainId)],
    });
    const paused = ledgerPaused(ledger);
    if (paused === undefined) return "unimplemented";
    return paused ? "paused" : "open";
  } catch (error) {
    if (isNotImplemented(error)) return "unimplemented";
    if (isRpcTransportError(error)) throw error;
    return "unimplemented";
  }
}

function combineRoutes(
  flags: readonly { chainId: number; flag: "open" | "paused" | "unimplemented" }[],
): RouteReading {
  if (flags.every((item) => item.flag === "unimplemented")) return { phase: "unimplemented" };
  return {
    phase: "known",
    pausedChainIds: flags.filter((item) => item.flag === "paused").map((item) => item.chainId),
  };
}

const unreadHub: HubReading = {
  phase: "unavailable",
  message: "The hub did not return a pause flag.",
};
const unreadRoutes: RouteReading = {
  phase: "unavailable",
  message: "The hub did not return route flags.",
};

async function readHub(hubAddress: Address): Promise<{ hub: HubReading; routes: RouteReading }> {
  const client = createPublicClient({
    chain: lasna,
    transport: httpTransport(rpcUrls.lasna),
  });
  try {
    const paused = await client.readContract({
      address: hubAddress,
      abi: tandemHubAbi,
      functionName: "paused",
    });
    if (typeof paused !== "boolean") return { hub: unreadHub, routes: unreadRoutes };
    const flags = await Promise.all(
      walletChains.map(async (chain) => ({
        chainId: chain.id,
        flag: await readRouteFlag(client, hubAddress, chain.id),
      })),
    );
    return {
      hub: paused ? { phase: "paused" } : { phase: "running" },
      routes: combineRoutes(flags),
    };
  } catch (error) {
    if (isRpcTransportError(error)) throw error;
    return { hub: unreadHub, routes: unreadRoutes };
  }
}

export async function loadPublicStatus(input: StatusInput): Promise<PublicStatus> {
  if (input.previewRpcError) {
    throw new Error("Previewing an RPC failure.");
  }

  const failures = (
    await Promise.all(readProbes.map((probe) => ping(probe.chain, probe.url, probe.label)))
  ).filter((failure): failure is string => failure !== null);

  if (failures.length > 0) {
    throw new Error(failures.join(" "));
  }

  if (input.mock) {
    return {
      phase: "ready",
      hub: { phase: "running" },
      routes: { phase: "known", pausedChainIds: [] },
    };
  }

  if (input.invalidMessage) {
    return {
      phase: "ready",
      hub: { phase: "invalid", message: input.invalidMessage },
      routes: { phase: "invalid" },
    };
  }

  if (!input.hubAddress) {
    return {
      phase: "ready",
      hub: { phase: "unpublished" },
      routes: { phase: "unpublished" },
    };
  }

  const reading = await readHub(input.hubAddress);
  return { phase: "ready", hub: reading.hub, routes: reading.routes };
}

export function previewPausedChainId(): number {
  return unichainSepolia.id;
}
