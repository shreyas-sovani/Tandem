import type { SpokeChainId } from "./record.js";

export type Hash = `0x${string}`;
export type Address = `0x${string}`;

export type Head = {
  blockNumber: bigint;
  timestampSec: bigint;
};

export type FaucetAttempt =
  | { status: "claimed"; txHash: Hash }
  | { status: "cooldown"; remainingSec: bigint }
  | { status: "skipped"; reason: string };

export type ApproveAttempt =
  | { status: "approved"; txHash: Hash }
  | { status: "already" }
  | { status: "failed"; reason: string };

export type ChainBalances = {
  nativeWei: bigint;
  token: bigint;
  allowance: bigint;
};

export type BridgeRequest = {
  srcChainId: SpokeChainId;
  dstChainId: SpokeChainId;
  account: Address;
  recipient: Address;
  amount: bigint;
  maxFeeBps: number;
  deadline: bigint;
};

export type ReceiptSnapshot =
  | {
      status: "success";
      txHash: Hash;
      blockNumber: number;
      blockTimestampMs: number;
      observedAtMs: number;
      orderId: Hash;
    }
  | {
      status: "reverted";
      txHash: Hash;
      blockNumber: number;
      blockTimestampMs: number;
      observedAtMs: number;
      error: string;
    }
  | { status: "pending"; txHash: Hash };

export type HubObservation = {
  txHash: Hash;
  blockNumber: number;
  blockTimestampMs: number;
  observedAtMs: number;
  event: string;
  logIndex: number;
};

export type FillObservation = {
  chainId: number;
  txHash: Hash;
  blockNumber: number;
  blockTimestampMs: number;
  observedAtMs: number;
  via: "ws" | "http";
};

export type PokeResult = { ok: true; txHash: Hash } | { ok: false; error: string };

export type BenchTransport = {
  readonly label: "live" | "stub";
  getHead(chainId: number): Promise<Head>;
  balances(chainId: SpokeChainId, account: Address): Promise<ChainBalances>;
  claimFaucet(chainId: SpokeChainId, account: Address): Promise<FaucetAttempt>;
  approveMax(chainId: SpokeChainId, account: Address): Promise<ApproveAttempt>;
  bridge(request: BridgeRequest): Promise<Hash>;
  waitForReceipt(chainId: SpokeChainId, hash: Hash, timeoutMs: number): Promise<ReceiptSnapshot>;
  collectHub(orderId: Hash, fromBlock: bigint): Promise<HubObservation[]>;
  findFill(chainId: SpokeChainId, orderId: Hash, fromBlock: bigint): Promise<FillObservation | undefined>;
  watchFill(
    chainId: SpokeChainId,
    orderId: Hash,
    fromBlock: bigint,
    onFill: (fill: FillObservation) => void,
    onError: (error: unknown) => void,
  ): () => void;
  poke(chainId: SpokeChainId, account: Address, orderId: Hash): Promise<PokeResult>;
  close(): Promise<void>;
};

const STUB_NATIVE = 20_000_000_000_000_000n;
const STUB_TOKEN = 100_000_000n;
const STUB_MAX = (1n << 256n) - 1n;

export type StubOptions = {
  now?: () => number;
  /** 1-based bridge call indexes that throw before a transaction exists. */
  failBridges?: readonly number[];
  fill?: "immediate" | "never";
  faucet?: "cooldown" | "claimed";
  failApprove?: boolean;
};

/**
 * In-memory chain. Dry-run uses this so the command path never opens a public RPC.
 */
export function createStubTransport(options?: StubOptions): BenchTransport & {
  bridgeCalls: BridgeRequest[];
  pokeCalls: Hash[];
  watchCalls: number;
  httpFillCalls: number;
} {
  const now = options?.now ?? (() => Date.now());
  const failBridges = new Set(options?.failBridges ?? []);
  const fill = options?.fill ?? "immediate";
  const faucet = options?.faucet ?? "cooldown";
  const bridgeCalls: BridgeRequest[] = [];
  const pokeCalls: Hash[] = [];
  const approved = new Set<string>();
  let watches = 0;
  let httpFills = 0;
  let sequence = 0;

  function nextHash(): Hash {
    sequence += 1;
    return `0x${sequence.toString(16).padStart(64, "0")}`;
  }

  const transport: BenchTransport & {
    bridgeCalls: BridgeRequest[];
    pokeCalls: Hash[];
    watchCalls: number;
    httpFillCalls: number;
  } = {
    label: "stub",
    bridgeCalls,
    pokeCalls,
    get watchCalls() {
      return watches;
    },
    get httpFillCalls() {
      return httpFills;
    },
    async getHead(chainId) {
      const base = chainId === 5318007 ? 8_000_000n : 60_000_000n;
      return { blockNumber: base, timestampSec: 1_700_000_000n };
    },
    async balances(chainId, account) {
      return {
        nativeWei: STUB_NATIVE,
        token: STUB_TOKEN,
        allowance: approved.has(`${chainId}:${account.toLowerCase()}`) ? STUB_MAX : 0n,
      };
    },
    async claimFaucet() {
      if (faucet === "cooldown") return { status: "cooldown", remainingSec: 1200n };
      return { status: "claimed", txHash: nextHash() };
    },
    async approveMax(chainId, account) {
      if (options?.failApprove) return { status: "failed", reason: "approve reverted" };
      approved.add(`${chainId}:${account.toLowerCase()}`);
      return { status: "approved", txHash: nextHash() };
    },
    async bridge(request) {
      bridgeCalls.push(request);
      if (failBridges.has(bridgeCalls.length)) throw new Error("stub bridge rejected");
      return nextHash();
    },
    async waitForReceipt(_chainId, hash) {
      const opened = hashToOrder(hash);
      return {
        status: "success",
        txHash: hash,
        blockNumber: 61_000_010,
        blockTimestampMs: 1_700_000_100_000,
        observedAtMs: now() + 100,
        orderId: opened,
      };
    },
    async collectHub(orderId) {
      void orderId;
      const observedAtMs = now() + 150;
      return [
        hub(1, "OrderAccepted", observedAtMs),
        hub(2, "FillRequested", observedAtMs),
        hub(3, "OrderFillObserved", observedAtMs + 50),
      ];
    },
    async findFill(chainId, orderId) {
      void orderId;
      httpFills += 1;
      if (fill !== "immediate") return undefined;
      return {
        chainId,
        txHash: nextHash(),
        blockNumber: 70_000_020,
        blockTimestampMs: 1_700_000_102_500,
        observedAtMs: now() + 250,
        via: "http",
      };
    },
    watchFill(chainId, orderId, fromBlock, onFill) {
      void orderId;
      void fromBlock;
      watches += 1;
      if (fill === "immediate") {
        onFill({
          chainId,
          txHash: nextHash(),
          blockNumber: 70_000_020,
          blockTimestampMs: 1_700_000_102_500,
          observedAtMs: now() + 250,
          via: "ws",
        });
      }
      return () => {};
    },
    async poke(_chainId, _account, orderId) {
      pokeCalls.push(orderId);
      return { ok: true, txHash: nextHash() };
    },
    async close() {},
  };
  return transport;
}

function hub(logIndex: number, event: string, observedAtMs: number): HubObservation {
  return {
    txHash: `0x${(0x1000 + logIndex).toString(16).padStart(64, "0")}`,
    blockNumber: 8_100_000 + (event === "OrderFillObserved" ? 2 : 0),
    blockTimestampMs: event === "FillRequested" || event === "OrderAccepted" ? 1_700_000_101_000 : 1_700_000_104_000,
    observedAtMs,
    event,
    logIndex,
  };
}

function hashToOrder(hash: Hash): Hash {
  const body = hash.slice(2).replace(/0/g, "a");
  return `0x${body.padStart(64, "a").slice(0, 64)}`;
}
