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

export function repoRoot(): string {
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

export type WsUrls = {
  base: string;
  unichain: string;
};

const WS_KEYS = {
  base: "BASE_SEPOLIA_WS_URL",
  unichain: "UNICHAIN_SEPOLIA_WS_URL",
} as const;

const BENCH_KEY_RE = /^0x[0-9a-fA-F]{64}$/;

export type EnvSource = {
  env?: NodeJS.ProcessEnv;
  /** When set, this is the `.env` text. `undefined` means the file is absent. */
  readEnvText?: () => string | undefined;
};

export function loadWsUrls(options?: EnvSource): WsUrls {
  const { env, file } = envFile(options);
  return {
    base: pick(env, file, WS_KEYS.base),
    unichain: pick(env, file, WS_KEYS.unichain),
  };
}

/**
 * Bench signing keys only. `DEPLOYER_PRIVATE_KEY` and `DEMO_PRIVATE_KEY` are
 * compared so they cannot be reused, and are never returned.
 */
export function loadBenchPrivateKeys(options?: EnvSource): readonly `0x${string}`[] {
  const { env, file } = envFile(options);
  const raw = pick(env, file, "BENCH_PRIVATE_KEYS");
  const keys = raw
    .split(",")
    .map((part) => part.trim())
    .filter((part) => part.length > 0);
  if (keys.length === 0) throw new Error("BENCH_PRIVATE_KEYS is empty");
  for (const key of keys) {
    if (!BENCH_KEY_RE.test(key)) throw new Error("BENCH_PRIVATE_KEYS contains an invalid key");
  }
  const forbidden = [env.DEPLOYER_PRIVATE_KEY, env.DEMO_PRIVATE_KEY, file.DEPLOYER_PRIVATE_KEY, file.DEMO_PRIVATE_KEY]
    .filter((value): value is string => typeof value === "string" && value.trim() !== "")
    .map((value) => value.trim().toLowerCase());
  for (const key of keys) {
    if (forbidden.includes(key.toLowerCase())) {
      throw new Error("BENCH_PRIVATE_KEYS must not include DEPLOYER_PRIVATE_KEY or DEMO_PRIVATE_KEY");
    }
  }
  return keys.map((key) => key as `0x${string}`);
}

function envFile(options?: EnvSource): { env: NodeJS.ProcessEnv; file: Record<string, string> } {
  const env = options?.env ?? process.env;
  const text = options?.readEnvText ? options.readEnvText() : readDefaultEnvText();
  return { env, file: text === undefined ? {} : parseEnvFile(text) };
}
