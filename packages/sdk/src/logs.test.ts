import { readFileSync } from "node:fs";
import { numberToHex, type Address, type Hex } from "viem";
import { describe, expect, it } from "vitest";

import { baseSepolia, lasna, unichainSepolia } from "./chains.js";
import {
  LASNA_GET_LOGS_MAX_BLOCKS,
  chunkBlockRange,
  getLogsChunkSize,
  getLogsChunked,
} from "./logs.js";

const HUB = "0x1111111111111111111111111111111111111111" as Address;
const TOPIC = `0x${"ab".repeat(32)}` as Hex;
const TX = `0x${"cd".repeat(32)}` as Hex;

describe("getLogs chunk size", () => {
  it("caps Base Sepolia at 200, Unichain Sepolia at 1000, and Lasna at the measured span", () => {
    expect(getLogsChunkSize(baseSepolia.id)).toBe(200);
    expect(getLogsChunkSize(unichainSepolia.id)).toBe(1_000);
    expect(getLogsChunkSize(lasna.id)).toBe(LASNA_GET_LOGS_MAX_BLOCKS);
    expect(LASNA_GET_LOGS_MAX_BLOCKS).toBe(30_000);
    expect(getLogsChunkSize(1)).toBe(200);
  });

  it("records the Lasna probe in a comment", () => {
    const source = readFileSync(new URL("./logs.ts", import.meta.url), "utf8");
    expect(source).toContain("https://lasna-rpc.rnk.dev/");
    expect(source).toContain("User-Agent: tandem");
    expect(source).toContain("ErrGetLogsExceededMaxAllowedRange");
    expect(source).toContain("30000");
    expect(source).toContain("8520994");
  });
});

describe("chunkBlockRange", () => {
  it("counts blocks inclusively", () => {
    expect(chunkBlockRange(0n, 199n, 200)).toEqual([{ fromBlock: 0n, toBlock: 199n }]);
    expect(chunkBlockRange(0n, 200n, 200)).toEqual([
      { fromBlock: 0n, toBlock: 199n },
      { fromBlock: 200n, toBlock: 200n },
    ]);
    expect(chunkBlockRange(0n, 29_999n, 30_000)).toEqual([{ fromBlock: 0n, toBlock: 29_999n }]);
    expect(chunkBlockRange(0n, 30_000n, 30_000)).toEqual([
      { fromBlock: 0n, toBlock: 29_999n },
      { fromBlock: 30_000n, toBlock: 30_000n },
    ]);
    expect(chunkBlockRange(5n, 4n, 200)).toEqual([]);
    expect(chunkBlockRange(10n, 10n, 200)).toEqual([{ fromBlock: 10n, toBlock: 10n }]);
  });
});

describe("getLogsChunked", () => {
  it("requests Base Sepolia in chunks of 200 inclusive blocks", async () => {
    const calls: { fromBlock?: Hex; toBlock?: Hex; address?: Address }[] = [];
    const client = {
      request: async ({ method, params }: { method: string; params?: readonly unknown[] }) => {
        expect(method).toBe("eth_getLogs");
        const filter = params?.[0] as { fromBlock?: Hex; toBlock?: Hex; address?: Address };
        calls.push(filter);
        return [];
      },
    } as unknown as Parameters<typeof getLogsChunked>[0];

    await getLogsChunked(client, {
      address: HUB,
      fromBlock: 0n,
      toBlock: 450n,
      chainId: baseSepolia.id,
    });

    expect(calls.map((call) => [call.fromBlock, call.toBlock])).toEqual([
      [numberToHex(0n), numberToHex(199n)],
      [numberToHex(200n), numberToHex(399n)],
      [numberToHex(400n), numberToHex(450n)],
    ]);
    expect(calls.every((call) => call.address === HUB)).toBe(true);
  });

  it("parses hex quantities and sorts by block and log index", async () => {
    const client = {
      request: async () => [
        {
          address: HUB,
          topics: [TOPIC],
          data: "0x",
          blockNumber: "0x10",
          transactionHash: TX,
          logIndex: "0x3",
          removed: false,
        },
        {
          address: HUB,
          topics: [TOPIC],
          data: "0x",
          blockNumber: "0x10",
          transactionHash: TX,
          logIndex: "0x1",
          removed: true,
        },
      ],
    } as unknown as Parameters<typeof getLogsChunked>[0];

    const logs = await getLogsChunked(client, {
      address: HUB,
      fromBlock: 1n,
      toBlock: 1n,
      chainId: lasna.id,
    });
    expect(logs.map((log) => [log.blockNumber, log.logIndex, log.removed])).toEqual([
      [16n, 1, true],
      [16n, 3, false],
    ]);
  });
});
