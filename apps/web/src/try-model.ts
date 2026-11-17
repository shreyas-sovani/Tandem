/** Sample wallet on Base Sepolia: one published faucet mint (100 tUSDC). */
export const SAMPLE_BASE_BALANCE = 100_000_000n;

/** Sample wallet on Unichain Sepolia. A fixture, not a measurement. */
export const SAMPLE_UNI_BALANCE = 50_000_000n;

/** `TandemDefaults.FAUCET_AMOUNT`. The mock claim mints this and sends no transaction. */
export const SAMPLE_FAUCET_AMOUNT = 100_000_000n;

/** `TandemDefaults.FAUCET_COOLDOWN`. One hour, in seconds. */
export const SAMPLE_FAUCET_COOLDOWN_SEC = 3_600n;

/** Base Sepolia. Matches `baseSepolia.id` without importing the SDK barrel. */
export const BASE_CHAIN_ID = 84532;

/** Unichain Sepolia. Matches `unichainSepolia.id`. */
export const UNI_CHAIN_ID = 1301;

export type SampleChainId = typeof BASE_CHAIN_ID | typeof UNI_CHAIN_ID;

export type SampleBooks = {
  balances: { 84532: bigint; 1301: bigint };
  availableAt: { 84532?: bigint; 1301?: bigint };
};

export type SampleClaim =
  | { kind: "credited"; books: SampleBooks; amount: bigint; remainingSec: bigint }
  | { kind: "cooldown"; remainingSec: bigint };

/** `faucetCooldownRemaining` from `@tandem/sdk`. The page passes that function in. */
export type CooldownRead = (error: unknown, nowSec: bigint) => bigint | undefined;

/** Builds a `FaucetCooldown(availableAt)` payload. The page uses the token ABI. */
export type CooldownRevert = (availableAt: bigint) => unknown;

export function initialSampleBooks(): SampleBooks {
  return {
    balances: { 84532: SAMPLE_BASE_BALANCE, 1301: SAMPLE_UNI_BALANCE },
    availableAt: {},
  };
}

export function sampleBalance(books: SampleBooks, chainId: SampleChainId): bigint {
  return chainId === BASE_CHAIN_ID ? books.balances[84532] : books.balances[1301];
}

export function sampleAvailableAt(books: SampleBooks, chainId: SampleChainId): bigint | undefined {
  return chainId === BASE_CHAIN_ID ? books.availableAt[84532] : books.availableAt[1301];
}

/**
 * Seconds until `availableAt`, read through `read` (the SDK helper).
 * `undefined` means the claim is allowed (no deadline, or the deadline has passed).
 */
export function remainingUntil(
  availableAt: bigint | undefined,
  nowSec: bigint,
  read: CooldownRead,
  revertOf: CooldownRevert,
): bigint | undefined {
  if (availableAt === undefined) return undefined;
  return positiveRemaining(read(revertOf(availableAt), nowSec));
}

/**
 * Remaining seconds from a live `faucet()` revert.
 * The error object is passed through. It is not stringified.
 * `undefined` means the error is not a `FaucetCooldown` that is still in the future.
 */
export function cooldownFromError(error: unknown, nowSec: bigint, read: CooldownRead): bigint | undefined {
  return positiveRemaining(read(error, nowSec));
}

/** Mock claim. Updates a copy of the sample books and never describes a transaction. */
export function applySampleClaim(
  books: SampleBooks,
  chainId: SampleChainId,
  nowSec: bigint,
  read: CooldownRead,
  revertOf: CooldownRevert,
): SampleClaim {
  const waiting = remainingUntil(sampleAvailableAt(books, chainId), nowSec, read, revertOf);
  if (waiting !== undefined) return { kind: "cooldown", remainingSec: waiting };

  const availableAt = nowSec + SAMPLE_FAUCET_COOLDOWN_SEC;
  const amount = SAMPLE_FAUCET_AMOUNT;
  const current = sampleBalance(books, chainId);
  const next = withChain(books, chainId, current + amount, availableAt);
  const remaining = remainingUntil(availableAt, nowSec, read, revertOf) ?? SAMPLE_FAUCET_COOLDOWN_SEC;
  return { kind: "credited", books: next, amount, remainingSec: remaining };
}

/** Remaining time, not a revert name or a timestamp. */
export function formatRemaining(seconds: bigint): string {
  const safe = seconds > 0n ? seconds : 0n;
  if (safe > BigInt(Number.MAX_SAFE_INTEGER)) return `${safe.toString()} seconds`;
  const total = Number(safe);
  const hours = Math.floor(total / 3600);
  const minutes = Math.floor((total % 3600) / 60);
  const secs = total % 60;
  const parts: string[] = [];
  if (hours > 0) parts.push(unit(hours, "hour"));
  if (minutes > 0) parts.push(unit(minutes, "minute"));
  if (secs > 0 || parts.length === 0) parts.push(unit(secs, "second"));
  return parts.join(" ");
}

export function cooldownSentence(remainingSec: bigint): string {
  return `You can claim again in ${formatRemaining(remainingSec)}.`;
}

export function emptyEthSentence(chainName: string): string {
  return `This wallet has no ETH on ${chainName}. A claim and a bridge need a little testnet ETH for gas.`;
}

function positiveRemaining(remaining: bigint | undefined): bigint | undefined {
  if (remaining === undefined || remaining <= 0n) return undefined;
  return remaining;
}

function unit(count: number, name: string): string {
  return `${count.toString()} ${name}${count === 1 ? "" : "s"}`;
}

function withChain(books: SampleBooks, chainId: SampleChainId, balance: bigint, availableAt: bigint): SampleBooks {
  if (chainId === BASE_CHAIN_ID) {
    return {
      balances: { 84532: balance, 1301: books.balances[1301] },
      availableAt: { ...books.availableAt, 84532: availableAt },
    };
  }
  return {
    balances: { 84532: books.balances[84532], 1301: balance },
    availableAt: { ...books.availableAt, 1301: availableAt },
  };
}
