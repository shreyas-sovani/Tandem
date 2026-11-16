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

export function formatTier(tier: Tier): string {
  if (tier === Tier.Verified) return "Verified";
  if (tier === Tier.Instant) return "Instant";
  return "Unknown tier";
}

export function shortAddress(address: string): string {
  if (address.length < 12) return address;
  return `${address.slice(0, 6)}…${address.slice(-4)}`;
}
