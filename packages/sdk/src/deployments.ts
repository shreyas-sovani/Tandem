import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { parseDeployments, type Deployments } from "./deployments-schema.js";

export { deploymentsSchema, parseDeployments } from "./deployments-schema.js";
export type { Deployments } from "./deployments-schema.js";

function errorCode(error: unknown): string | undefined {
  if (typeof error !== "object" || error === null || !("code" in error)) return undefined;
  const { code } = error;
  return typeof code === "string" ? code : undefined;
}

function sdkPackageRoot(): string {
  let dir = dirname(fileURLToPath(import.meta.url));
  for (;;) {
    const manifestPath = resolve(dir, "package.json");
    try {
      const manifest: unknown = JSON.parse(readFileSync(manifestPath, "utf8"));
      if (
        typeof manifest === "object" &&
        manifest !== null &&
        "name" in manifest &&
        manifest.name === "@tandem/sdk"
      ) {
        return dir;
      }
    } catch (error) {
      if (errorCode(error) !== "ENOENT") throw error;
    }
    const parent = dirname(dir);
    if (parent === dir) {
      throw new Error(
        `deployments/testnet.json is missing (could not find the @tandem/sdk package root from ${fileURLToPath(import.meta.url)})`,
      );
    }
    dir = parent;
  }
}

/**
 * Absolute path of the repo file `deployments/testnet.json`
 * (`../../deployments/testnet.json` from the `@tandem/sdk` package root).
 */
export const DEPLOYMENTS_JSON_PATH = resolve(sdkPackageRoot(), "../../deployments/testnet.json");

/**
 * Read and parse `deployments/testnet.json`.
 * Throws when the file is missing. Does not invent addresses.
 */
export function loadDeployments(): Deployments {
  let text: string;
  try {
    text = readFileSync(DEPLOYMENTS_JSON_PATH, "utf8");
  } catch (error) {
    if (errorCode(error) === "ENOENT") {
      throw new Error(`deployments/testnet.json is missing at ${DEPLOYMENTS_JSON_PATH}`, {
        cause: error,
      });
    }
    throw error;
  }
  return parseDeployments(JSON.parse(text) as unknown);
}
