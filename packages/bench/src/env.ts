import { existsSync, readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export type RpcUrls = {
  lasna: string;
  base: string;
  unichain: string;
};

const RPC_KEYS = {
  lasna: "LASNA_RPC_URL",
  base: "BASE_SEPOLIA_RPC_URL",
  unichain: "UNICHAIN_SEPOLIA_RPC_URL",
} as const;

/**
 * Parse a dotenv file. Only the returned record is kept; callers that need RPC
 * URLs must copy those keys and must not log the record (it may hold other secrets).
 */
export function parseEnvFile(text: string): Record<string, string> {
  const out: Record<string, string> = {};
  const lines = text.replace(/^\uFEFF/, "").split(/\r?\n/);
  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (line.length === 0 || line.startsWith("#")) continue;
    const body = line.startsWith("export ") ? line.slice("export ".length).trim() : line;
    const eq = body.indexOf("=");
    if (eq <= 0) continue;
    const key = body.slice(0, eq).trim();
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) continue;
    out[key] = parseEnvValue(body.slice(eq + 1).trim());
  }
  return out;
}

export function loadRpcUrls(options?: {
  env?: NodeJS.ProcessEnv;
  /** When set, this is the `.env` text. `undefined` means the file is absent. */
  readEnvText?: () => string | undefined;
}): RpcUrls {
  const env = options?.env ?? process.env;
  const text = options?.readEnvText ? options.readEnvText() : readDefaultEnvText();
  const file = text === undefined ? {} : parseEnvFile(text);
  return {
    lasna: pick(env, file, RPC_KEYS.lasna),
    base: pick(env, file, RPC_KEYS.base),
    unichain: pick(env, file, RPC_KEYS.unichain),
  };
}

function parseEnvValue(value: string): string {
  if (
    (value.startsWith('"') && value.endsWith('"') && value.length >= 2) ||
    (value.startsWith("'") && value.endsWith("'") && value.length >= 2)
  ) {
    return value.slice(1, -1);
  }
  const comment = value.search(/\s#/);
  if (comment === -1) return value;
  return value.slice(0, comment).trim();
}

function pick(env: NodeJS.ProcessEnv, file: Record<string, string>, name: string): string {
  const fromEnv = env[name];
  if (fromEnv !== undefined && fromEnv.trim() !== "") return fromEnv.trim();
  const fromFile = file[name];
  if (fromFile !== undefined && fromFile.trim() !== "") return fromFile.trim();
  throw new Error(`${name} is not set`);
}

function repoRoot(): string {
  let dir = dirname(fileURLToPath(import.meta.url));
  for (;;) {
    if (existsSync(resolve(dir, "pnpm-workspace.yaml"))) return dir;
    const parent = dirname(dir);
    if (parent === dir) throw new Error("Could not find the repository root");
    dir = parent;
  }
}

function readDefaultEnvText(): string | undefined {
  try {
    return readFileSync(resolve(repoRoot(), ".env"), "utf8");
  } catch (error) {
    if (isEnoent(error)) return undefined;
    throw new Error("Could not read .env", { cause: error });
  }
}

function isEnoent(error: unknown): boolean {
  return typeof error === "object" && error !== null && "code" in error && error.code === "ENOENT";
}
