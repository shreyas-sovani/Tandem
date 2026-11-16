import type { Address } from "viem";

/** Serializable deployment read. Addresses come from `deployments/testnet.json` only. */
export type DeploymentLoad =
  | { status: "mock" }
  | { status: "missing" }
  | { status: "invalid"; message: string }
  | { status: "ready"; hubAddress: Address };
