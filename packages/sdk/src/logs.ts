import {
  hexToBigInt,
  hexToNumber,
  isHex,
  numberToHex,
  type Address,
  type Chain,
  type Hash,
  type Hex,
  type LogTopic,
  type PublicClient,
  type Transport,
} from "viem";

import { baseSepolia, lasna, unichainSepolia } from "./chains.js";

/**
 * Base Sepolia public RPC allows at most 200 blocks per `eth_getLogs` (PRD T3).
 * The span is inclusive: `toBlock - fromBlock + 1 <= 200`.
 */
export const BASE_SEPOLIA_GET_LOGS_MAX_BLOCKS = 200;

/**
 * Unichain Sepolia public RPC allows at most 1000 blocks per `eth_getLogs` (PRD T3).
 * The span is inclusive: `toBlock - fromBlock + 1 <= 1000`.
 */
export const UNICHAIN_SEPOLIA_GET_LOGS_MAX_BLOCKS = 1_000;

/**
 * Inclusive `eth_getLogs` span for Lasna.
 *
 * Measured 2026-11-17 against https://lasna-rpc.rnk.dev/ with header `User-Agent: tandem`.
 * Head block at probe time was 8520994 (0x820522). A filter on
 * 0x1111111111111111111111111111111111111111 accepted an inclusive span of 30000 blocks
 * and rejected 30001 with JSON-RPC error -32012 `ErrGetLogsExceededMaxAllowedRange`
 * (`details.maxAllowedRange` 30000). `details.requestRange` equalled `toBlock - fromBlock + 1`.
 */
export const LASNA_GET_LOGS_MAX_BLOCKS = 30_000;

/** Used when the chain id is not one of the three Tandem chains. */
export const DEFAULT_GET_LOGS_MAX_BLOCKS = 200;

/** Inclusive block count for one `eth_getLogs` request on `chainId`. */
export function getLogsChunkSize(chainId: number): number {
  switch (chainId) {
    case baseSepolia.id:
      return BASE_SEPOLIA_GET_LOGS_MAX_BLOCKS;
    case unichainSepolia.id:
      return UNICHAIN_SEPOLIA_GET_LOGS_MAX_BLOCKS;
    case lasna.id:
      return LASNA_GET_LOGS_MAX_BLOCKS;
    default:
      return DEFAULT_GET_LOGS_MAX_BLOCKS;
  }
}

export type BlockChunk = {
  fromBlock: bigint;
  toBlock: bigint;
};

/**
 * Split `[fromBlock, toBlock]` into inclusive chunks of at most `maxBlocks` blocks.
 * `maxBlocks` is the count `toBlock - fromBlock + 1`, not the difference alone.
 * Returns an empty list when `fromBlock > toBlock`.
 */
export function chunkBlockRange(fromBlock: bigint, toBlock: bigint, maxBlocks: number): BlockChunk[] {
  if (!Number.isInteger(maxBlocks) || maxBlocks < 1) {
    throw new Error(`maxBlocks must be a positive integer, got ${String(maxBlocks)}`);
  }
  if (fromBlock < 0n || toBlock < 0n) {
    throw new Error("block numbers must be non-negative");
  }
  if (fromBlock > toBlock) return [];

  const span = BigInt(maxBlocks);
  const chunks: BlockChunk[] = [];
  let cursor = fromBlock;
  while (cursor <= toBlock) {
    const last = cursor + span - 1n;
    const chunkTo = last > toBlock ? toBlock : last;
    chunks.push({ fromBlock: cursor, toBlock: chunkTo });
    cursor = chunkTo + 1n;
  }
  return chunks;
}

export type ChunkedLog = {
  address: Address;
  topics: Hex[];
  data: Hex;
  blockNumber: bigint;
  logIndex: number;
  transactionHash: Hash;
  removed: boolean;
};

export type GetLogsChunkedParameters = {
  address: Address;
  topics?: readonly LogTopic[] | undefined;
  fromBlock: bigint;
  toBlock: bigint;
  chainId: number;
};

/**
 * `eth_getLogs` over `[fromBlock, toBlock]`, split with {@link getLogsChunkSize}.
 * Create `client` with `httpTransport` from `./chains.ts` so the User-Agent header is set.
 */
export async function getLogsChunked<transport extends Transport, chain extends Chain | undefined>(
  client: PublicClient<transport, chain>,
  parameters: GetLogsChunkedParameters,
): Promise<ChunkedLog[]> {
  const maxBlocks = getLogsChunkSize(parameters.chainId);
  const chunks = chunkBlockRange(parameters.fromBlock, parameters.toBlock, maxBlocks);
  const logs: ChunkedLog[] = [];
  for (const chunk of chunks) {
    const page = await client.request({
      method: "eth_getLogs",
      params: [
        {
          address: parameters.address,
          ...(parameters.topics === undefined ? {} : { topics: [...parameters.topics] }),
          fromBlock: numberToHex(chunk.fromBlock),
          toBlock: numberToHex(chunk.toBlock),
        },
      ],
    });
    if (!Array.isArray(page)) {
      throw new Error(
        `eth_getLogs did not return a list for blocks ${chunk.fromBlock}-${chunk.toBlock}`,
      );
    }
    for (const entry of page) logs.push(parseRpcLog(entry));
  }
  logs.sort((left, right) => {
    if (left.blockNumber < right.blockNumber) return -1;
    if (left.blockNumber > right.blockNumber) return 1;
    return left.logIndex - right.logIndex;
  });
  return logs;
}

function parseRpcLog(value: unknown): ChunkedLog {
  if (typeof value !== "object" || value === null) {
    throw new Error("eth_getLogs returned a non-object log");
  }
  const log = value as Record<string, unknown>;
  const address = log.address;
  const data = log.data;
  const blockNumber = log.blockNumber;
  const transactionHash = log.transactionHash;
  const logIndex = log.logIndex;
  if (!isAddress(address) || !isHex(data) || !isHex(blockNumber) || !isHash(transactionHash)) {
    throw new Error("eth_getLogs returned a log missing address, data, blockNumber, or transactionHash");
  }
  if (!isHex(logIndex)) {
    throw new Error("eth_getLogs returned a log missing logIndex");
  }
  if (!Array.isArray(log.topics) || !log.topics.every(isTopic)) {
    throw new Error("eth_getLogs returned a log with malformed topics");
  }
  return {
    address,
    topics: log.topics,
    data,
    blockNumber: hexToBigInt(blockNumber),
    logIndex: hexToNumber(logIndex),
    transactionHash,
    removed: log.removed === true,
  };
}

function isAddress(value: unknown): value is Address {
  return typeof value === "string" && /^0x[0-9a-fA-F]{40}$/.test(value);
}

function isTopic(value: unknown): value is Hex {
  return isHex(value);
}

function isHash(value: unknown): value is Hash {
  return typeof value === "string" && /^0x[0-9a-fA-F]{64}$/.test(value);
}
