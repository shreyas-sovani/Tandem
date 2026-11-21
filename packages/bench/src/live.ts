import {
  createPublicClient,
  createWalletClient,
  encodeEventTopics,
  encodeFunctionData,
  webSocket,
  type Chain,
  type Hash,
  type Hex,
  type PublicClient,
  type Transport,
  type WalletClient,
} from "viem";
import { privateKeyToAccount, type PrivateKeyAccount } from "viem/accounts";
import {
  baseSepolia,
  blockTimestampMs,
  encodeBridge,
  encodeFaucet,
  encodePoke,
  faucetCooldownRemaining,
  findHubTxs,
  getLogsChunked,
  httpTransport,
  lasna,
  parseOrderOpened,
  tandemSpokeAbi,
  tandemTestUsdAbi,
  unichainSepolia,
  type Deployments,
} from "@tandem/sdk";

import { LASNA_CHAIN_ID, errorText, type SpokeChainId } from "./record.js";
import type {
  Address,
  ApproveAttempt,
  BenchTransport,
  BridgeRequest,
  ChainBalances,
  FaucetAttempt,
  FillObservation,
  Hash as TxHash,
  Head,
  HubObservation,
  PokeResult,
  ReceiptSnapshot,
} from "./transport.js";

const MAX_UINT256 = (1n << 256n) - 1n;
const POKE_TIMEOUT_MS = 60_000;

type RpcClient = PublicClient<Transport, Chain>;
type SigningClient = WalletClient<Transport, Chain, PrivateKeyAccount>;

type LiveOptions = {
  rpc: { lasna: string; base: string; unichain: string };
  ws: { base: string; unichain: string };
  keys: readonly `0x${string}`[];
  deployments: Deployments;
  now?: () => number;
};

/**
 * Signs only with the bench keys passed in. Those keys stay inside this object.
 */
export function createLiveTransport(options: LiveOptions): {
  transport: BenchTransport;
  wallets: readonly Address[];
} {
  if (options.keys.length === 0) throw new Error("no bench wallets");
  const accounts: PrivateKeyAccount[] = [];
  for (const key of options.keys) {
    try {
      accounts.push(privateKeyToAccount(key));
    } catch {
      throw new Error("invalid bench key");
    }
  }
  const transport = new LiveTransport(options, accounts);
  return { transport, wallets: accounts.map((account) => account.address) };
}

class LiveTransport implements BenchTransport {
  readonly label = "live" as const;
  private readonly accounts = new Map<string, PrivateKeyAccount>();
  private readonly httpClients = new Map<number, RpcClient>();
  private readonly walletClients = new Map<string, SigningClient>();
  private readonly timestamps = new Map<string, number>();
  private readonly wsClients = new Map<number, RpcClient>();
  private readonly secrets: string[];
  private readonly now: () => number;

  constructor(
    private readonly options: LiveOptions,
    accounts: readonly PrivateKeyAccount[],
  ) {
    for (const account of accounts) this.accounts.set(account.address.toLowerCase(), account);
    this.now = options.now ?? (() => Date.now());
    this.secrets = [
      ...options.keys,
      options.rpc.lasna,
      options.rpc.base,
      options.rpc.unichain,
      options.ws.base,
      options.ws.unichain,
    ];
  }

  async getHead(chainId: number): Promise<Head> {
    const block = await this.client(chainId).getBlock();
    return { blockNumber: block.number, timestampSec: block.timestamp };
  }

  async balances(chainId: SpokeChainId, account: Address): Promise<ChainBalances> {
    const client = this.client(chainId);
    const token = this.token(chainId);
    const spender = this.spoke(chainId);
    const [nativeWei, tokenBalance, allowance] = await Promise.all([
      client.getBalance({ address: account }),
      client.readContract({
        address: token,
        abi: tandemTestUsdAbi,
        functionName: "balanceOf",
        args: [account],
      }),
      client.readContract({
        address: token,
        abi: tandemTestUsdAbi,
        functionName: "allowance",
        args: [account, spender],
      }),
    ]);
    return { nativeWei, token: tokenBalance, allowance };
  }

  async claimFaucet(chainId: SpokeChainId, account: Address): Promise<FaucetAttempt> {
    const client = this.client(chainId);
    const token = this.token(chainId);
    try {
      await client.simulateContract({
        account: this.account(account),
        address: token,
        abi: tandemTestUsdAbi,
        functionName: "faucet",
      });
      const hash = await this.send(chainId, account, token, encodeFaucet());
      const mined = await this.waitForMining(chainId, hash, POKE_TIMEOUT_MS);
      if (mined === undefined) return { status: "skipped", reason: "faucet receipt missing" };
      if (mined.status !== "success") return { status: "skipped", reason: "faucet reverted" };
      return { status: "claimed", txHash: hash };
    } catch (error) {
      const remaining = await this.cooldown(chainId, error);
      if (remaining !== undefined) return { status: "cooldown", remainingSec: remaining };
      return { status: "skipped", reason: this.scrub(errorText(error)) };
    }
  }

  async approveMax(chainId: SpokeChainId, account: Address): Promise<ApproveAttempt> {
    try {
      const current = (await this.balances(chainId, account)).allowance;
      if (current === MAX_UINT256) return { status: "already" };
      const hash = await this.send(
        chainId,
        account,
        this.token(chainId),
        encodeFunctionData({
          abi: tandemTestUsdAbi,
          functionName: "approve",
          args: [this.spoke(chainId), MAX_UINT256],
        }),
      );
      const mined = await this.waitForMining(chainId, hash, POKE_TIMEOUT_MS);
      if (mined === undefined) return { status: "failed", reason: "approve receipt missing" };
      if (mined.status !== "success") return { status: "failed", reason: "approve reverted" };
      return { status: "approved", txHash: hash };
    } catch (error) {
      return { status: "failed", reason: this.scrub(errorText(error)) };
    }
  }

  async bridge(request: BridgeRequest): Promise<TxHash> {
    const data = encodeBridge({
      dstChainId: BigInt(request.dstChainId),
      recipient: request.recipient,
      amount: request.amount,
      maxFeeBps: BigInt(request.maxFeeBps),
      deadline: request.deadline,
    });
    return this.send(request.srcChainId, request.account, this.spoke(request.srcChainId), data);
  }

  async waitForReceipt(chainId: SpokeChainId, hash: TxHash, timeoutMs: number): Promise<ReceiptSnapshot> {
    const mined = await this.waitForMining(chainId, hash, timeoutMs);
    if (mined === undefined) return { status: "pending", txHash: hash };
    return this.toBridgeReceipt(chainId, mined);
  }

  async collectHub(orderId: TxHash, fromBlock: bigint): Promise<HubObservation[]> {
    const client = this.client(LASNA_CHAIN_ID);
    const logs = await findHubTxs(client, this.options.deployments.hub.address, orderId, fromBlock, {
      chainId: LASNA_CHAIN_ID,
    });
    const observedAtMs = this.now();
    const hub: HubObservation[] = [];
    for (const log of logs) {
      hub.push({
        txHash: log.transactionHash,
        blockNumber: toSafeNumber(log.blockNumber, "hub block"),
        blockTimestampMs: await this.timestamp(LASNA_CHAIN_ID, log.blockNumber),
        observedAtMs,
        event: log.eventName,
        logIndex: log.logIndex,
      });
    }
    return hub;
  }

  async findFill(
    chainId: SpokeChainId,
    orderId: TxHash,
    fromBlock: bigint,
  ): Promise<FillObservation | undefined> {
    const client = this.client(chainId);
    const toBlock = await client.getBlockNumber();
    if (toBlock < fromBlock) return undefined;
    const topics = encodeEventTopics({
      abi: tandemSpokeAbi,
      eventName: "OrderFilled",
      args: { orderId },
    });
    const logs = await getLogsChunked(client, {
      address: this.spoke(chainId),
      topics,
      fromBlock,
      toBlock,
      chainId,
    });
    const log = logs.find(
      (item) => !item.removed && item.topics[1]?.toLowerCase() === orderId.toLowerCase(),
    );
    if (log === undefined) return undefined;
    const observedAtMs = this.now();
    return {
      chainId,
      txHash: log.transactionHash,
      blockNumber: toSafeNumber(log.blockNumber, "destination block"),
      blockTimestampMs: await this.timestamp(chainId, log.blockNumber),
      observedAtMs,
      via: "http",
    };
  }

  watchFill(
    chainId: SpokeChainId,
    orderId: TxHash,
    fromBlock: bigint,
    onFill: (fill: FillObservation) => void,
    onError: (error: unknown) => void,
  ): () => void {
    let stopped = false;
    const client = this.wsClient(chainId);
    let unwatch = () => {};
    try {
      unwatch = client.watchContractEvent({
        address: this.spoke(chainId),
        abi: tandemSpokeAbi,
        eventName: "OrderFilled",
        args: { orderId },
        fromBlock,
        onLogs: (logs) => {
          const log = logs.find((item) => item.removed !== true && item.transactionHash && item.blockNumber != null);
          if (stopped || log?.transactionHash === undefined || log.blockNumber == null) return;
          const observedAtMs = this.now();
          const txHash = log.transactionHash;
          const blockNumber = log.blockNumber;
          void this.timestamp(chainId, blockNumber)
            .then((blockTimestampMs) => {
              if (stopped) return;
              onFill({
                chainId,
                txHash,
                blockNumber: toSafeNumber(blockNumber, "destination block"),
                blockTimestampMs,
                observedAtMs,
                via: "ws",
              });
            })
            .catch((error: unknown) => {
              if (!stopped) onError(error);
            });
        },
        onError: (error) => {
          if (!stopped) onError(error);
        },
      });
    } catch (error) {
      onError(error);
    }
    return () => {
      stopped = true;
      unwatch();
    };
  }

  async poke(chainId: SpokeChainId, account: Address, orderId: TxHash): Promise<PokeResult> {
    try {
      const hash = await this.send(chainId, account, this.spoke(chainId), encodePoke(orderId));
      const mined = await this.waitForMining(chainId, hash, POKE_TIMEOUT_MS);
      if (mined === undefined) return { ok: false, error: `poke receipt missing ${hash}` };
      if (mined.status !== "success") return { ok: false, error: `poke reverted ${hash}` };
      return { ok: true, txHash: hash };
    } catch (error) {
      return { ok: false, error: this.scrub(errorText(error)) };
    }
  }

  async close(): Promise<void> {
    const clients = [...this.wsClients.values()];
    this.wsClients.clear();
    await Promise.race([
      Promise.all(clients.map((client) => closeSocket(client))),
      new Promise<void>((resolve) => {
        setTimeout(resolve, 3_000);
      }),
    ]);
  }

  private async waitForMining(chainId: SpokeChainId, hash: TxHash, timeoutMs: number) {
    const client = this.client(chainId);
    try {
      if (timeoutMs <= 0) return await client.getTransactionReceipt({ hash });
      return await client.waitForTransactionReceipt({
        hash,
        timeout: timeoutMs,
        pollingInterval: 250,
      });
    } catch (error) {
      if (!isTimeout(error)) throw this.scrubbed(error);
      try {
        return await client.getTransactionReceipt({ hash });
      } catch {
        return undefined;
      }
    }
  }

  private async toBridgeReceipt(
    chainId: SpokeChainId,
    receipt: {
      status: "success" | "reverted";
      transactionHash: Hash;
      blockNumber: bigint;
      logs: Parameters<typeof parseOrderOpened>[0]["logs"];
    },
  ): Promise<ReceiptSnapshot> {
    const observedAtMs = this.now();
    const blockTimestampMs = await this.timestamp(chainId, receipt.blockNumber);
    const blockNumber = toSafeNumber(receipt.blockNumber, "source block");
    const base = {
      txHash: receipt.transactionHash,
      blockNumber,
      blockTimestampMs,
      observedAtMs,
    };
    if (receipt.status !== "success") {
      return { status: "reverted", ...base, error: "source transaction reverted" };
    }
    try {
      const opened = parseOrderOpened(receipt);
      return { status: "success", ...base, orderId: opened.orderId };
    } catch (error) {
      return {
        status: "reverted",
        ...base,
        error: `source receipt had no OrderOpened log: ${this.scrub(errorText(error))}`,
      };
    }
  }

  private async send(chainId: SpokeChainId, account: Address, to: Address, data: Hex): Promise<TxHash> {
    try {
      const hash = await this.wallet(chainId, account).sendTransaction({ to, data });
      return hash;
    } catch (error) {
      throw this.scrubbed(error);
    }
  }

  private async cooldown(chainId: SpokeChainId, error: unknown): Promise<bigint | undefined> {
    let nowSec: bigint;
    try {
      nowSec = (await this.client(chainId).getBlock()).timestamp;
    } catch {
      nowSec = 0n;
    }
    return faucetCooldownRemaining(error, nowSec);
  }

  private async timestamp(chainId: number, blockNumber: bigint): Promise<number> {
    const key = `${chainId}:${blockNumber}`;
    const cached = this.timestamps.get(key);
    if (cached !== undefined) return cached;
    // Unichain's public `latest` can lag the receipt by a few seconds (PRD T2).
    const deadline = this.now() + 15_000;
    let last: unknown;
    for (;;) {
      try {
        const value = await blockTimestampMs(this.client(chainId), chainId, blockNumber);
        this.timestamps.set(key, value);
        return value;
      } catch (error) {
        last = error;
        if (!isMissingBlock(error) || this.now() >= deadline) break;
        await new Promise<void>((resolve) => {
          setTimeout(resolve, 400);
        });
      }
    }
    throw last instanceof Error ? last : new Error(`Block ${blockNumber} on chain ${chainId} was not found`);
  }

  private client(chainId: number): RpcClient {
    const existing = this.httpClients.get(chainId);
    if (existing !== undefined) return existing;
    const client = createPublicClient({
      chain: chainFor(chainId),
      transport: httpTransport(this.rpcUrl(chainId)),
      pollingInterval: 250,
    });
    this.httpClients.set(chainId, client);
    return client;
  }

  private wallet(chainId: SpokeChainId, account: Address) {
    const key = `${chainId}:${account.toLowerCase()}`;
    const existing = this.walletClients.get(key);
    if (existing !== undefined) return existing;
    const client: SigningClient = createWalletClient({
      account: this.account(account),
      chain: chainFor(chainId),
      transport: httpTransport(this.rpcUrl(chainId)),
    });
    this.walletClients.set(key, client);
    return client;
  }

  private wsClient(chainId: SpokeChainId): RpcClient {
    const existing = this.wsClients.get(chainId);
    if (existing !== undefined) return existing;
    const client = createPublicClient({
      chain: chainFor(chainId),
      transport: webSocket(this.wsUrl(chainId), { reconnect: false, timeout: 20_000 }),
      pollingInterval: 250,
    });
    this.wsClients.set(chainId, client);
    return client;
  }

  private account(address: Address): PrivateKeyAccount {
    const account = this.accounts.get(address.toLowerCase());
    if (account === undefined) throw new Error("bench wallet is not loaded");
    return account;
  }

  private token(chainId: SpokeChainId): Address {
    return this.options.deployments.spokes[chainId === 84532 ? "84532" : "1301"].token;
  }

  private spoke(chainId: SpokeChainId): Address {
    return this.options.deployments.spokes[chainId === 84532 ? "84532" : "1301"].address;
  }

  private rpcUrl(chainId: number): string {
    if (chainId === 84532) return this.options.rpc.base;
    if (chainId === 1301) return this.options.rpc.unichain;
    if (chainId === LASNA_CHAIN_ID) return this.options.rpc.lasna;
    throw new Error(`no RPC for chain ${chainId}`);
  }

  private wsUrl(chainId: SpokeChainId): string {
    return chainId === 84532 ? this.options.ws.base : this.options.ws.unichain;
  }

  private scrub(message: string): string {
    let out = message;
    for (const secret of this.secrets) {
      const trimmed = secret.trim();
      if (trimmed.length === 0) continue;
      out = out.split(trimmed).join("[redacted]");
      const bare = trimmed.startsWith("0x") || trimmed.startsWith("0X") ? trimmed.slice(2) : trimmed;
      if (bare.length > 0) out = out.split(bare).join("[redacted]");
    }
    return out.replace(/\s+/g, " ").trim();
  }

  private scrubbed(error: unknown): Error {
    return new Error(this.scrub(errorText(error)));
  }
}

function chainFor(chainId: number): Chain {
  if (chainId === 84532) return baseSepolia;
  if (chainId === 1301) return unichainSepolia;
  if (chainId === LASNA_CHAIN_ID) return lasna;
  throw new Error(`unsupported chain ${chainId}`);
}

function toSafeNumber(value: bigint, label: string): number {
  if (value < 0n || value > BigInt(Number.MAX_SAFE_INTEGER)) {
    throw new Error(`${label} does not fit in a safe integer`);
  }
  return Number(value);
}

function isTimeout(error: unknown): boolean {
  if (!(error instanceof Error)) return false;
  return error.name.includes("Timeout") || /timed out/i.test(error.message);
}

function isMissingBlock(error: unknown): boolean {
  return error instanceof Error && /not found/i.test(error.message);
}

async function closeSocket(client: RpcClient): Promise<void> {
  const transport = client.transport as { getRpcClient?: () => Promise<{ close: () => void }> };
  if (transport.getRpcClient === undefined) return;
  try {
    const rpc = await transport.getRpcClient();
    rpc.close();
  } catch {
    // A closed socket should not keep the CLI alive.
  }
}
