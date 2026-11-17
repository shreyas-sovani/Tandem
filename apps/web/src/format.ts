import { formatUnits } from "viem";

import { Tier } from "@tandem/sdk";

const TUSDC_DECIMALS = 6;

function groupThousands(whole: string): string {
  return whole.replace(/\B(?=(\d{3})+(?!\d))/g, ",");
}

/** tUSDC has 6 decimals. Trailing zeroes are trimmed after two places. */
export function formatTusdc(amount: bigint): string {
  const raw = formatUnits(amount, TUSDC_DECIMALS);
  const [wholeRaw, fracRaw = ""] = raw.split(".");
  const whole = groupThousands(wholeRaw ?? "0");
  const frac = fracRaw.replace(/0+$/, "");
  if (frac.length === 0) return `${whole}.00`;
  if (frac.length === 1) return `${whole}.${frac}0`;
  return `${whole}.${frac}`;
}

/** Face value of the test stablecoin: 1 tUSDC is defined as one test dollar. */
export function formatFaceValue(amount: bigint): string {
  return `$${formatTusdc(amount)}`;
}

export function formatBps(bps: bigint): string {
  return `${bps.toString()} bps`;
}

/** `scaled` is total assets / total shares, with 6 decimal places. Null is an empty supply. */
export function formatSharePrice(scaled: bigint | null): string {
  if (scaled === null) return "Unpriced";
  return `${formatTusdc(scaled)} tUSDC per share`;
}

export function formatTier(tier: Tier): string {
  if (tier === Tier.Verified) return "Verified";
  if (tier === Tier.Instant) return "Instant";
  return "Unknown tier";
}

export function shortAddress(address: string): string {
  if (address.length < 12) return address;
  return `${address.slice(0, 6)}…${address.slice(-4)}`;
}

/** Stopwatch face: `m:ss.t`. */
export function formatElapsed(ms: number): string {
  const safe = Number.isFinite(ms) && ms > 0 ? Math.floor(ms) : 0;
  const minutes = Math.floor(safe / 60_000);
  const seconds = Math.floor(safe / 1_000) % 60;
  const tenths = Math.floor(safe / 100) % 10;
  return `${minutes}:${seconds.toString().padStart(2, "0")}.${tenths}`;
}

/** One decimal second, for an ETA label. */
export function formatEta(ms: number): string {
  if (!Number.isFinite(ms) || ms < 0) return "0.0s";
  return `${(ms / 1000).toFixed(1)}s`;
}
