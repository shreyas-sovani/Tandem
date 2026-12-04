import type { Address } from "viem";

/** tUSDC addresses from the same deployments file as the hub. No invented addresses. */
export type PublishedTokens = {
  baseSepolia: Address;
  unichainSepolia: Address;
};

/** Spoke addresses from the same deployments file. */
export type PublishedSpokes = {
  baseSepolia: Address;
  unichainSepolia: Address;
};

/** Serializable deployment read. Addresses come from `deployments/testnet.json` only. */
export type DeploymentLoad =
  | { status: "mock" }
  | { status: "missing" }
  | { status: "invalid"; message: string }
  | {
      status: "ready";
      hubAddress: Address;
      tokens: PublishedTokens;
      spokes: PublishedSpokes;
      /** Decimal strings of the published hub `minOrder` and `maxOrder`. */
      minOrder: string;
      maxOrder: string;
      /** Decimal string of the published `faucet()` mint, 6 decimals. */
      faucetAmount: string;
      faucetCooldownSec: number;
    };

export function tokenAddress(deployment: DeploymentLoad, chainId: 84532 | 1301): Address | null {
  if (deployment.status !== "ready") return null;
  return chainId === 84532 ? deployment.tokens.baseSepolia : deployment.tokens.unichainSepolia;
}

export function spokeAddress(deployment: DeploymentLoad, chainId: 84532 | 1301): Address | null {
  if (deployment.status !== "ready") return null;
  return chainId === 84532 ? deployment.spokes.baseSepolia : deployment.spokes.unichainSepolia;
}
