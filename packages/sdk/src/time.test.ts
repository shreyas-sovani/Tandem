import { createPublicClient, custom, numberToHex } from "viem";
import { describe, expect, it } from "vitest";

import { baseSepolia, lasna } from "./chains.js";
import { blockTimestampMs } from "./time.js";

/**
 * Base Sepolia block observed 2026-11-17. `timestampMs` is a hex quantity equal to
 * `timestamp * 1000` plus a 600 ms remainder.
 */
const OBSERVED_TIMESTAMP = "0x6afb7b03";
const OBSERVED_TIMESTAMP_MS = "0x1a1e6588610";

function clientFor(chain: typeof baseSepolia | typeof lasna, block: Record<string, unknown> | null) {
  return createPublicClient({
    chain,
    batch: { multicall: false },
    transport: custom({
      request: async ({ method, params }) => {
        expect(method).toBe("eth_getBlockByNumber");
        expect(params).toEqual([numberToHex(10n), false]);
        return block as never;
      },
    }),
  });
}

describe("blockTimestampMs", () => {
  it("uses timestampMs when the block includes it", async () => {
    const client = clientFor(baseSepolia, {
      timestamp: OBSERVED_TIMESTAMP,
      timestampMs: OBSERVED_TIMESTAMP_MS,
    });
    await expect(blockTimestampMs(client, baseSepolia.id, 10n)).resolves.toBe(1_794_865_923_600);
  });

  it("multiplies timestamp by 1000 when timestampMs is absent", async () => {
    const client = clientFor(baseSepolia, { timestamp: OBSERVED_TIMESTAMP });
    await expect(blockTimestampMs(client, baseSepolia.id, 10n)).resolves.toBe(1_794_865_923_000);
  });

  it("accepts a decimal timestampMs string", async () => {
    const client = clientFor(baseSepolia, { timestamp: "0x1", timestampMs: "2500" });
    await expect(blockTimestampMs(client, baseSepolia.id, 10n)).resolves.toBe(2_500);
  });

  it("rejects a client bound to a different chain", async () => {
    const client = clientFor(lasna, { timestamp: "0x1" });
    await expect(blockTimestampMs(client, baseSepolia.id, 10n)).rejects.toThrow(/5318007/);
  });

  it("rejects a missing block", async () => {
    const client = clientFor(baseSepolia, null);
    await expect(blockTimestampMs(client, baseSepolia.id, 10n)).rejects.toThrow(/not found/);
  });
});
