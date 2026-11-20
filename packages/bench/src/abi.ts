/** `debt(address)` */
export const DEBT_SELECTOR = "0x9b6c56ec";
/** `reserves(address)` */
export const RESERVES_SELECTOR = "0xd66bd524";
/** `_extraGas()` */
export const EXTRA_GAS_SELECTOR = "0xe5563728";
/** `_maxChargeGas()` */
export const MAX_CHARGE_GAS_SELECTOR = "0xe166e4f6";
/** `balanceOf(address)` */
export const BALANCE_OF_SELECTOR = "0x70a08231";
/** `chainLedger(uint256)` */
export const CHAIN_LEDGER_SELECTOR = "0xecf1d728";

const SELECTOR_RE = /^0x[0-9a-fA-F]{8}$/;
const ADDRESS_RE = /^0x[0-9a-fA-F]{40}$/;
const WORD_RE = /^[0-9a-f]{64}$/;

export type LedgerBalances = {
  spoke: `0x${string}`;
  poolBalance: bigint;
  escrow: bigint;
};

export function encodeAddressWord(address: string): string {
  if (!ADDRESS_RE.test(address)) throw new Error("invalid address");
  return address.slice(2).toLowerCase().padStart(64, "0");
}

export function encodeUint256Word(value: bigint): string {
  if (value < 0n || value >= 1n << 256n) throw new Error("uint256 out of range");
  return value.toString(16).padStart(64, "0");
}

/** `selector` includes `0x`. Each word is 32 bytes of hex without a prefix. */
export function encodeCall(selector: string, words: readonly string[] = []): string {
  if (!SELECTOR_RE.test(selector)) throw new Error("invalid selector");
  for (const word of words) {
    if (!WORD_RE.test(word)) throw new Error("invalid ABI word");
  }
  return `${selector}${words.join("")}`;
}

export function decodeUint256(data: string): bigint {
  if (!/^0x[0-9a-fA-F]+$/.test(data)) throw new Error("expected hex");
  if (data.length > 2 + 64) throw new Error("uint256 longer than 32 bytes");
  return BigInt(data);
}

/**
 * `chainLedger` returns a static tuple, so the ABI encoding is ten words in place.
 * Word 0 is the spoke, word 4 is `poolBalance`, word 6 is `escrow`.
 */
export function decodeChainLedger(data: string): LedgerBalances {
  const body = abiBody(data);
  if (body.length !== 64 * 10) {
    throw new Error(`chainLedger returned ${body.length / 2} bytes`);
  }
  return {
    spoke: addressFromWord(body.slice(0, 64)),
    poolBalance: BigInt(`0x${body.slice(64 * 4, 64 * 5)}`),
    escrow: BigInt(`0x${body.slice(64 * 6, 64 * 7)}`),
  };
}

function abiBody(data: string): string {
  if (!/^0x[0-9a-fA-F]*$/.test(data)) throw new Error("expected hex ABI data");
  const body = data.slice(2).toLowerCase();
  if (body.length % 64 !== 0) throw new Error("ABI data is not word-aligned");
  return body;
}

function addressFromWord(word: string): `0x${string}` {
  if (!word.startsWith("0".repeat(24))) throw new Error("address word has dirty high bytes");
  return `0x${word.slice(24)}`;
}
