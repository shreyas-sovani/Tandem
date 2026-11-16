import { numberToHex, type Chain, type PublicClient, type Transport } from "viem";

const MAX_SAFE = BigInt(Number.MAX_SAFE_INTEGER);

/**
 * Milliseconds for `blockNumber` on `chainId`.
 *
 * Uses the raw block's `timestampMs` when the RPC includes it (Base Sepolia returns a
 * hex quantity; observed 2026-11-17 on `https://sepolia.base.org`, where the field was
 * `timestamp * 1000` plus the sub-second remainder). Otherwise uses `timestamp * 1000`.
 *
 * Create `client` with `httpTransport` from `./chains.ts` so every request sends
 * `User-Agent: tandem`. The Base Sepolia public RPC returns HTTP 403 without that header.
 */
export async function blockTimestampMs<
  transport extends Transport,
  chain extends Chain | undefined,
>(
  client: PublicClient<transport, chain>,
  chainId: number,
  blockNumber: bigint,
): Promise<number> {
  if (!Number.isInteger(chainId)) {
    throw new Error(`chainId must be an integer, got ${String(chainId)}`);
  }
  if (blockNumber < 0n) {
    throw new Error(`blockNumber must be non-negative, got ${blockNumber}`);
  }
  if (client.chain !== undefined && client.chain.id !== chainId) {
    throw new Error(`Public client is on chain ${client.chain.id}, not ${chainId}`);
  }

  const block = await client.request({
    method: "eth_getBlockByNumber",
    params: [numberToHex(blockNumber), false],
  });
  if (block === null) {
    throw new Error(`Block ${blockNumber} on chain ${chainId} was not found`);
  }

  const milliseconds = readTimestampMs(block);
  if (milliseconds !== undefined) return milliseconds;

  const seconds = parseQuantity(block.timestamp);
  if (seconds === undefined) {
    throw new Error(`Block ${blockNumber} on chain ${chainId} has no timestamp`);
  }
  return quantityToNumber(seconds * 1000n, "timestamp");
}

function readTimestampMs(block: object): number | undefined {
  if (!("timestampMs" in block)) return undefined;
  const value = block.timestampMs;
  if (value == null) return undefined;
  const parsed = parseQuantity(value);
  if (parsed === undefined) {
    throw new Error("Block timestampMs is present but not a quantity");
  }
  return quantityToNumber(parsed, "timestampMs");
}

function parseQuantity(value: unknown): bigint | undefined {
  if (typeof value === "bigint") return value;
  if (typeof value === "number" && Number.isSafeInteger(value)) return BigInt(value);
  if (typeof value === "string") {
    if (/^0x[0-9a-fA-F]+$/.test(value)) return BigInt(value);
    if (/^(0|[1-9]\d*)$/.test(value)) return BigInt(value);
  }
  return undefined;
}

function quantityToNumber(value: bigint, label: string): number {
  if (value < 0n || value > MAX_SAFE) {
    throw new Error(`${label} ${value} does not fit in a safe integer`);
  }
  return Number(value);
}
