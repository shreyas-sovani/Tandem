import { z } from "zod";

import { HUB_PARAM_FIELDS, type HubParamField } from "./types.js";

const ADDRESS_RE = /^0x[0-9a-fA-F]{40}$/;
const TX_HASH_RE = /^0x[0-9a-fA-F]{64}$/;
const DECIMAL_RE = /^(0|[1-9]\d*)$/;

/** PRD §12.2 / §10.1 constants, compared case-insensitively. */
const BASE_SEPOLIA_CALLBACK_PROXY = "0x476F44b11F5C942c58f4c8E3d0300E5710743585" as const;
const BASE_SEPOLIA_MS_CLOCK = "0x4200000000000000000000000000000000000030" as const;
const UNICHAIN_SEPOLIA_CALLBACK_PROXY = "0x775c9B990ADe401060B78D0e98684eEf8d2466C1" as const;
const UNICHAIN_SEPOLIA_MS_CLOCK = "0x0000000000000000000000000000000000000000" as const;

const addressSchema = z
  .string()
  .regex(ADDRESS_RE, "Expected a 0x-prefixed 20-byte address")
  .transform((value) => value as `0x${string}`);

const txHashSchema = z
  .string()
  .regex(TX_HASH_RE, "Expected a 0x-prefixed 32-byte hash")
  .transform((value) => value as `0x${string}`);

const decimalString = z.string().regex(DECIMAL_RE, "Expected a base-10 integer string");

function pinnedAddress(expected: `0x${string}`) {
  const normalized = expected.toLowerCase();
  return z
    .string()
    .regex(ADDRESS_RE, "Expected a 0x-prefixed 20-byte address")
    .refine((value) => value.toLowerCase() === normalized, `Expected ${expected}`)
    .transform((value) => value as `0x${string}`);
}

const hubParamsSchema = z.strictObject(
  Object.fromEntries(HUB_PARAM_FIELDS.map((field) => [field, decimalString])) as {
    [K in HubParamField]: typeof decimalString;
  },
);

const baseSpokeSchema = z.strictObject({
  address: addressSchema,
  token: addressSchema,
  callbackProxy: pinnedAddress(BASE_SEPOLIA_CALLBACK_PROXY),
  msClock: pinnedAddress(BASE_SEPOLIA_MS_CLOCK),
  deployTx: txHashSchema,
  deployBlock: z.int().nonnegative(),
});

const unichainSpokeSchema = z.strictObject({
  address: addressSchema,
  token: addressSchema,
  callbackProxy: pinnedAddress(UNICHAIN_SEPOLIA_CALLBACK_PROXY),
  msClock: pinnedAddress(UNICHAIN_SEPOLIA_MS_CLOCK),
  deployTx: txHashSchema,
  deployBlock: z.int().nonnegative(),
});

export const deploymentsSchema = z.strictObject({
  version: z.literal(1),
  network: z.literal("testnet"),
  asset: z.strictObject({
    symbol: z.literal("tUSDC"),
    decimals: z.literal(6),
    faucetAmount: decimalString,
    faucetCooldownSec: z.int().nonnegative(),
  }),
  hub: z.strictObject({
    chainId: z.literal(5318007),
    address: addressSchema,
    deployTx: txHashSchema,
    deployBlock: z.int().nonnegative(),
    owner: addressSchema,
  }),
  spokes: z.strictObject({
    "84532": baseSpokeSchema,
    "1301": unichainSpokeSchema,
  }),
  web: z.strictObject({
    url: z.url(),
  }),
  hubParams: hubParamsSchema,
  deployedAt: z.iso.datetime({ offset: true }),
  gitCommit: z.string().min(1),
});

export type Deployments = z.output<typeof deploymentsSchema>;

/** Throws `ZodError` when `input` does not match PRD §12.2. */
export function parseDeployments(input: unknown): Deployments {
  return deploymentsSchema.parse(input);
}

