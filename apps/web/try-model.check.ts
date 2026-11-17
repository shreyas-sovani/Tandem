/**
 * Sample claim, cooldown copy, and the panel's faucet wiring.
 * Run: node --experimental-strip-types apps/web/try-model.check.ts
 */
import { readFileSync } from "node:fs";

import { decodeErrorResult, encodeErrorResult, type Hex } from "viem";

import { tandemTestUsdAbi } from "../../packages/sdk/src/tokenAbi.ts";
import {
  SAMPLE_BASE_BALANCE,
  SAMPLE_FAUCET_AMOUNT,
  SAMPLE_FAUCET_COOLDOWN_SEC,
  SAMPLE_UNI_BALANCE,
  applySampleClaim,
  cooldownFromError,
  cooldownSentence,
  emptyEthSentence,
  formatRemaining,
  initialSampleBooks,
  sampleBalance,
  type CooldownRead,
} from "./src/try-model.ts";

const NOW = 1_700_000_000n;

function expect(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function revertOf(availableAt: bigint): Hex {
  return encodeErrorResult({
    abi: tandemTestUsdAbi,
    errorName: "FaucetCooldown",
    args: [availableAt],
  });
}

/** Decodes the hex the mock path builds. A non-hex error is not a cooldown. */
const readHex: CooldownRead = (error, nowSec) => {
  if (typeof error !== "string") return undefined;
  try {
    const decoded = decodeErrorResult({ abi: tandemTestUsdAbi, data: error as Hex });
    if (decoded.errorName !== "FaucetCooldown") return undefined;
    const availableAt = decoded.args[0];
    if (typeof availableAt !== "bigint") return undefined;
    if (nowSec >= availableAt) return 0n;
    return availableAt - nowSec;
  } catch {
    return undefined;
  }
};

const opened = initialSampleBooks();
expect(sampleBalance(opened, 84532) === SAMPLE_BASE_BALANCE, "base sample");
expect(sampleBalance(opened, 1301) === SAMPLE_UNI_BALANCE, "uni sample");

const first = applySampleClaim(opened, 84532, NOW, readHex, revertOf);
expect(first.kind === "credited", "first claim credits");
if (first.kind !== "credited") throw new Error("narrow");
expect(first.amount === SAMPLE_FAUCET_AMOUNT, "faucet amount");
expect(first.remainingSec === SAMPLE_FAUCET_COOLDOWN_SEC, "cooldown starts at one hour");
expect(sampleBalance(first.books, 84532) === SAMPLE_BASE_BALANCE + SAMPLE_FAUCET_AMOUNT, "base grew");
expect(sampleBalance(first.books, 1301) === SAMPLE_UNI_BALANCE, "other chain stays");
expect(sampleBalance(opened, 84532) === SAMPLE_BASE_BALANCE, "input books stay put");

const again = applySampleClaim(first.books, 84532, NOW + 1n, readHex, revertOf);
expect(again.kind === "cooldown", "second claim is a cooldown");
if (again.kind !== "cooldown") throw new Error("narrow");
expect(again.remainingSec === SAMPLE_FAUCET_COOLDOWN_SEC - 1n, "one second elapsed");
expect(cooldownSentence(again.remainingSec) === "You can claim again in 59 minutes 59 seconds.", "rendered time");
expect(!cooldownSentence(again.remainingSec).includes("FaucetCooldown"), "sentence hides the revert name");
expect(!cooldownSentence(again.remainingSec).includes("0x"), "sentence hides revert data");

const later = applySampleClaim(first.books, 84532, NOW + SAMPLE_FAUCET_COOLDOWN_SEC, readHex, revertOf);
expect(later.kind === "credited", "claim opens again at the deadline");

const readFixed: CooldownRead = () => 7n;
const forced = applySampleClaim(first.books, 84532, NOW + 1n, readFixed, revertOf);
expect(forced.kind === "cooldown" && forced.remainingSec === 7n, "remaining time comes from the reader");

let seen: unknown;
const readObject: CooldownRead = (error) => {
  seen = error;
  return undefined;
};
const raw = new Error("FaucetCooldown(1700000040)");
expect(cooldownFromError(raw, NOW, readObject) === undefined, "raw text is not a cooldown");
expect(seen === raw, "the error object is passed through");

expect(formatRemaining(3600n) === "1 hour", "one hour");
expect(formatRemaining(3661n) === "1 hour 1 minute 1 second", "mixed");
expect(formatRemaining(90n) === "1 minute 30 seconds", "minute and seconds");
expect(formatRemaining(45n) === "45 seconds", "seconds");

const eth = emptyEthSentence("Base Sepolia");
expect(eth.includes("no ETH"), "names the empty balance");
expect(eth.includes("Base Sepolia"), "names the chain");
expect(!eth.includes("FaucetCooldown"), "eth error is not a revert");

const panel = readFileSync(new URL("./src/components/try-panel.tsx", import.meta.url), "utf8");
const claimAt = panel.indexOf("function onClaim");
const claimBody = panel.slice(claimAt, panel.indexOf("const hold = claimHold", claimAt));
expect(claimBody.includes("if (mock)"), "mock branch");
expect(claimBody.indexOf("if (mock)") < claimBody.indexOf("writeContract"), "mock branch precedes faucet()");
expect(claimBody.includes("No transaction was sent."), "mock claim names that no transaction was sent");
expect(claimBody.includes('functionName: "faucet"'), "live path calls faucet()");
expect(panel.includes("faucetCooldownRemaining"), "cooldown uses the sdk helper");
expect(!panel.includes("createPublicClient"), "panel does not open a second rpc client");
expect(!panel.includes("WalletConnect"), "no WalletConnect");
expect(panel.includes('href="/proof"') || panel.includes("href=\"/proof\""), "proof link");

console.log("try-model.check: ok");
