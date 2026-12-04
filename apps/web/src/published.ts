import { parseDeployments } from "@tandem/sdk";

import rawDeployments from "../../../deployments/testnet.json" with { type: "json" };

import type { DeploymentLoad } from "./deployment";

/**
 * Computed access so Next does not inline the flag at build time.
 * A later `next start` can set NEXT_PUBLIC_MOCK=1 without rebuilding.
 */
function mockRequested(): boolean {
  return process.env["NEXT_PUBLIC_MOCK"] === "1";
}

function summarize(error: unknown): string {
  const message = error instanceof Error ? error.message : "Could not read deployments";
  const line = message.split("\n")[0] ?? message;
  return line.length > 180 ? `${line.slice(0, 177)}…` : line;
}

/**
 * Mock mode ignores the bundled deployments.
 * A file that fails the schema does not throw into the page.
 */
export async function loadPublished(): Promise<DeploymentLoad> {
  if (mockRequested()) return { status: "mock" };
  try {
    const deployments = parseDeployments(rawDeployments);
    return {
      status: "ready",
      hubAddress: deployments.hub.address,
      tokens: {
        baseSepolia: deployments.spokes["84532"].token,
        unichainSepolia: deployments.spokes["1301"].token,
      },
      spokes: {
        baseSepolia: deployments.spokes["84532"].address,
        unichainSepolia: deployments.spokes["1301"].address,
      },
      minOrder: deployments.hubParams.minOrder,
      maxOrder: deployments.hubParams.maxOrder,
      faucetAmount: deployments.asset.faucetAmount,
      faucetCooldownSec: deployments.asset.faucetCooldownSec,
    };
  } catch (error) {
    const message = summarize(error);
    if (/missing/i.test(message)) return { status: "missing" };
    return { status: "invalid", message };
  }
}
