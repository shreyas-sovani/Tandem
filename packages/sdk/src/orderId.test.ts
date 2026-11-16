import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { keccak256, stringToHex, type Address } from "viem";
import { describe, expect, it } from "vitest";

import { ORDER_TYPEHASH_V1, computeOrderId } from "./orderId.js";

type OrderVector = {
  srcChainId: string;
  srcSpoke: string;
  sender: string;
  senderNonce: string;
  recipient: string;
  dstChainId: string;
  amount: string;
  maxFeeBps: string;
  deadline: string;
  orderId: string;
};

const FIELDS = [
  "srcChainId",
  "srcSpoke",
  "sender",
  "senderNonce",
  "recipient",
  "dstChainId",
  "amount",
  "maxFeeBps",
  "deadline",
  "orderId",
] as const satisfies readonly (keyof OrderVector)[];

const TYPE_STRING =
  "TandemOrderV1(uint256 srcChainId,address srcSpoke,address sender,uint256 senderNonce,address recipient,uint256 dstChainId,uint256 amount,uint16 maxFeeBps,uint64 deadline)";

function loadVectors(): OrderVector[] {
  const path = resolve(
    dirname(fileURLToPath(import.meta.url)),
    "../../../contracts/test/vectors/orderlib.json",
  );
  const parsed: unknown = JSON.parse(readFileSync(path, "utf8"));
  if (!Array.isArray(parsed)) throw new Error("orderlib.json is not an array");
  return parsed.map((entry, index) => {
    if (typeof entry !== "object" || entry === null) {
      throw new Error(`orderlib vector ${index} is not an object`);
    }
    const record = entry as Record<string, unknown>;
    for (const field of FIELDS) {
      if (typeof record[field] !== "string") {
        throw new Error(`orderlib vector ${index} field ${field} is not a string`);
      }
    }
    return record as OrderVector;
  });
}

describe("computeOrderId", () => {
  const vectors = loadVectors();

  it("uses the Solidity ORDER_TYPEHASH_V1 preimage", () => {
    expect(ORDER_TYPEHASH_V1).toBe(keccak256(stringToHex(TYPE_STRING)));
  });

  it("matches every OrderLib golden vector", () => {
    expect(vectors.length).toBeGreaterThan(1);
    const ids = new Set<string>();
    for (const [index, vector] of vectors.entries()) {
      const orderId = computeOrderId(
        BigInt(vector.srcChainId),
        vector.srcSpoke as Address,
        vector.sender as Address,
        BigInt(vector.senderNonce),
        vector.recipient as Address,
        BigInt(vector.dstChainId),
        BigInt(vector.amount),
        BigInt(vector.maxFeeBps),
        BigInt(vector.deadline),
      );
      expect(orderId.toLowerCase(), `vector ${index}`).toBe(vector.orderId.toLowerCase());
      ids.add(orderId.toLowerCase());
    }
    expect(ids.size).toBe(vectors.length);
  });
});
