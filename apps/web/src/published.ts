import { existsSync } from "node:fs";
import { resolve } from "node:path";

import type { DeploymentLoad } from "./deployment";

/** Repo file. `pnpm --filter web` runs with the working directory in `apps/web`. */
const deploymentsFile = resolve(process.cwd(), "../../deployments/testnet.json");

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
 * Mock mode never touches the deployments file.
 * A missing or unreadable file does not throw into the page.
 */
export async function loadPublished(): Promise<DeploymentLoad> {
  if (mockRequested()) return { status: "mock" };
  if (!existsSync(deploymentsFile)) return { status: "missing" };
  try {
    const { loadDeployments } = await import("../../../packages/sdk/src/deployments");
    const deployments = loadDeployments();
    return {
      status: "ready",
      hubAddress: deployments.hub.address,
      tokens: {
        baseSepolia: deployments.spokes["84532"].token,
        unichainSepolia: deployments.spokes["1301"].token,
      },
      faucetAmount: deployments.asset.faucetAmount,
      faucetCooldownSec: deployments.asset.faucetCooldownSec,
    };
  } catch (error) {
    const message = summarize(error);
    if (/missing/i.test(message)) return { status: "missing" };
    return { status: "invalid", message };
  }
}
