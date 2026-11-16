import { baseSepolia, lasna, unichainSepolia } from "@tandem/sdk";
import type { Chain } from "viem";

/** Chains the wallet may switch to. Lasna is intentionally absent. */
export const walletChains = [baseSepolia, unichainSepolia] as const;

export type WalletChainId = (typeof walletChains)[number]["id"];

function readRpc(envValue: string | undefined, fallback: string | undefined, label: string): string {
  const trimmed = envValue?.trim();
  if (trimmed) return trimmed;
  if (fallback !== undefined && fallback.length > 0) return fallback;
  throw new Error(`${label} has no public RPC URL`);
}

export const rpcUrls = {
  lasna: readRpc(
    process.env.NEXT_PUBLIC_LASNA_RPC_URL,
    lasna.rpcUrls.default.http[0],
    lasna.name,
  ),
  baseSepolia: readRpc(
    process.env.NEXT_PUBLIC_BASE_SEPOLIA_RPC_URL,
    baseSepolia.rpcUrls.default.http[0],
    baseSepolia.name,
  ),
  unichainSepolia: readRpc(
    process.env.NEXT_PUBLIC_UNICHAIN_SEPOLIA_RPC_URL,
    unichainSepolia.rpcUrls.default.http[0],
    unichainSepolia.name,
  ),
} as const;

export function isBridgeChain(chainId: number): chainId is WalletChainId {
  return chainId === baseSepolia.id || chainId === unichainSepolia.id;
}

export function chainLabel(chainId: number): string {
  if (chainId === baseSepolia.id) return "Base Sepolia";
  if (chainId === unichainSepolia.id) return "Unichain Sepolia";
  if (chainId === lasna.id) return "Reactive Lasna";
  return `Chain ${chainId}`;
}

export const readProbes: readonly { chain: Chain; url: string; label: string }[] = [
  { chain: lasna, url: rpcUrls.lasna, label: "Reactive Lasna" },
  { chain: baseSepolia, url: rpcUrls.baseSepolia, label: "Base Sepolia" },
  { chain: unichainSepolia, url: rpcUrls.unichainSepolia, label: "Unichain Sepolia" },
];
