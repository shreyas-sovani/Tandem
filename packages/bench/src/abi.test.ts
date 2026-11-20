import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  CHAIN_LEDGER_SELECTOR,
  DEBT_SELECTOR,
  decodeChainLedger,
  decodeUint256,
  encodeAddressWord,
  encodeCall,
  encodeUint256Word,
} from "./abi.js";

const LEDGER =
  "0x000000000000000000000000a2a49c3c39aec9c45d47d54006a3466b202b16f90000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000013880000000000000000000000000000000000000000000000000000000035a4e90000000000000000000000000000000000000000000000000000000000000000010000000000000000000000000000000000000000000000000000000005f5e100000000000000000000000000000000000000000000000000000000003b9aca00000000000000000000000000000000000000000000000000000000000000002a0000000000000000000000000000000000000000000000000000000000000007";

describe("abi", () => {
  it("decodes a viem-encoded chainLedger tuple", () => {
    assert.equal(LEDGER.length, 2 + 64 * 10);
    const ledger = decodeChainLedger(LEDGER);
    assert.equal(ledger.spoke, "0xa2a49c3c39aec9c45d47d54006a3466b202b16f9");
    assert.equal(ledger.poolBalance, 900_000_000n);
    assert.equal(ledger.escrow, 100_000_000n);
  });

  it("rejects a short chainLedger payload", () => {
    assert.throws(() => decodeChainLedger("0x00"), /chainLedger|word-aligned|hex/);
  });

  it("decodes uint256 quantities and rejects empty or oversized hex", () => {
    assert.equal(decodeUint256("0x0"), 0n);
    assert.equal(decodeUint256(`0x${"0".repeat(64)}`), 0n);
    assert.equal(decodeUint256("0x512577"), 5_318_007n);
    assert.throws(() => decodeUint256("0x"), /hex/);
    assert.throws(() => decodeUint256(`0x${"1".repeat(66)}`), /32 bytes/);
  });

  it("encodes debt(address) and chainLedger(uint256) calldata", () => {
    assert.equal(
      encodeCall(DEBT_SELECTOR, [encodeAddressWord("0xA2a49c3C39AEc9c45D47D54006A3466B202b16f9")]),
      "0x9b6c56ec000000000000000000000000a2a49c3c39aec9c45d47d54006a3466b202b16f9",
    );
    assert.equal(
      encodeCall(CHAIN_LEDGER_SELECTOR, [encodeUint256Word(84_532n)]),
      `0xecf1d728${"0".repeat(59)}14a34`,
    );
  });
});
