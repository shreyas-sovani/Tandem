import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

import { quoteFee, type FeeParams } from "./fee.js";

type FeeVector = {
  amount: string;
  amountOut: string;
  availableDst: string;
  availableSrc: string;
  baseFeeBps: string;
  fee: string;
  feeBps: string;
  flatFee: string;
  imbalanceSlopeBps: string;
  maxFeeBpsCap: string;
  minFeeBps: string;
  rebateBps: string;
  totalAssets: string;
  weightDstBps: string;
  weightSrcBps: string;
};

const FIELDS = [
  "amount",
  "amountOut",
  "availableDst",
  "availableSrc",
  "baseFeeBps",
  "fee",
  "feeBps",
  "flatFee",
  "imbalanceSlopeBps",
  "maxFeeBpsCap",
  "minFeeBps",
  "rebateBps",
  "totalAssets",
  "weightDstBps",
  "weightSrcBps",
] as const satisfies readonly (keyof FeeVector)[];

function loadVectors(): FeeVector[] {
  const path = resolve(
    dirname(fileURLToPath(import.meta.url)),
    "../../../contracts/test/vectors/feemath.json",
  );
  const parsed: unknown = JSON.parse(readFileSync(path, "utf8"));
  if (!Array.isArray(parsed)) throw new Error("feemath.json is not an array");
  return parsed.map((entry, index) => {
    if (typeof entry !== "object" || entry === null) {
      throw new Error(`feemath vector ${index} is not an object`);
    }
    const record = entry as Record<string, unknown>;
    for (const field of FIELDS) {
      if (typeof record[field] !== "string") {
        throw new Error(`feemath vector ${index} field ${field} is not a string`);
      }
    }
    return record as FeeVector;
  });
}

function paramsOf(vector: FeeVector): FeeParams {
  return {
    baseFeeBps: BigInt(vector.baseFeeBps),
    imbalanceSlopeBps: BigInt(vector.imbalanceSlopeBps),
    rebateBps: BigInt(vector.rebateBps),
    minFeeBps: BigInt(vector.minFeeBps),
    maxFeeBpsCap: BigInt(vector.maxFeeBpsCap),
    flatFee: BigInt(vector.flatFee),
  };
}

describe("quoteFee", () => {
  const vectors = loadVectors();

  it("matches every FeeMath golden vector", () => {
    expect(vectors.length).toBeGreaterThan(0);
    for (const [index, vector] of vectors.entries()) {
      const quote = quoteFee(
        BigInt(vector.amount),
        BigInt(vector.totalAssets),
        BigInt(vector.weightSrcBps),
        BigInt(vector.weightDstBps),
        BigInt(vector.availableSrc),
        BigInt(vector.availableDst),
        paramsOf(vector),
      );
      expect(quote.feeBps, `vector ${index} feeBps`).toBe(BigInt(vector.feeBps));
      expect(quote.fee, `vector ${index} fee`).toBe(BigInt(vector.fee));
      expect(quote.amountOut, `vector ${index} amountOut`).toBe(BigInt(vector.amountOut));
    }
  });

  it("does not use floating-point arithmetic", () => {
    const source = readFileSync(new URL("./fee.ts", import.meta.url), "utf8");
    expect(source).not.toMatch(/\b(?:Math|Number|parseFloat)\b/);
    expect(source).not.toMatch(/\d+\.\d+/);
  });
});
