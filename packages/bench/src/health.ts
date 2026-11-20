import { baseSepolia, lasna, unichainSepolia, type Deployments } from "@tandem/sdk";

import {
  BALANCE_OF_SELECTOR,
  CHAIN_LEDGER_SELECTOR,
  DEBT_SELECTOR,
  EXTRA_GAS_SELECTOR,
  MAX_CHARGE_GAS_SELECTOR,
  RESERVES_SELECTOR,
  decodeChainLedger,
  decodeUint256,
  encodeAddressWord,
  encodeCall,
  encodeUint256Word,
  type LedgerBalances,
} from "./abi.js";

/**
 * D-6 owner-verified callback-proxy overhead. A live getter that differs is a failure.
 * `_calldataGasPerByte` and `_l1FeeOracle` revert on these older proxies and are not called.
 */
export const D6_EXTRA_GAS = 80_000n;
export const D6_MAX_CHARGE_GAS = 50_000n;

/** Hub lREACT balance at this value is still healthy. Below it, health fails (PRD §10.4). */
export const MIN_HUB_LREACT_WEI = 20n * 10n ** 18n;

export const SYSTEM_ADDRESS = "0x8888888888888888888888888888888888888888";

/** `CallbackPosted` topic0. Records can sit on either Lasna address (PRD R14, Q9). */
export const CALLBACK_POSTED_TOPIC =
  "0xc10efa04ec3c0cf80c1776fbd473f14f41fd73580045dc415ce3abb7a478d817";

export const CALLBACK_POSTED_ADDRESSES = [
  "0x0000000000000000000000000000000000fffFfF",
  SYSTEM_ADDRESS,
] as const;

/** One Lasna `eth_getLogs` window. Empty logs are not a failure. */
export const CALLBACK_LOOKBACK_BLOCKS = 2_000n;

export const FORCED_FAILURE = "FORCED FAILURE (--force-fail)";

export type RpcClient = {
  request(method: string, params: readonly unknown[]): Promise<unknown>;
};

export type HealthIo = {
  lasna: RpcClient;
  baseSepolia: RpcClient;
  unichainSepolia: RpcClient;
  readUrl(url: string): Promise<{ status: number }>;
};

export type HealthReport = {
  exitCode: number;
  text: string;
  failures: readonly string[];
};

type Read<T> = { ok: true; value: T } | { ok: false; error: string };

type SpokeSnapshot = {
  chainId: number;
  spoke: string;
  proxy: string;
  nativeSymbol: string;
  nativeDecimals: number;
  rpcChainId: Read<bigint>;
  debt: Read<bigint>;
  reserves: Read<bigint>;
  nativeBalance: Read<bigint>;
  tokenBalance: Read<bigint>;
  ledger: Read<LedgerBalances>;
  extraGas: Read<bigint>;
  maxChargeGas: Read<bigint>;
};

type CallbackProbe = {
  address: string;
  fromBlock?: bigint;
  toBlock?: bigint;
  logCount?: number;
  error?: string;
};

type Snapshot = {
  hubAddress: string;
  tokenSymbol: string;
  tokenDecimals: number;
  hubChainId: Read<bigint>;
  hubBalance: Read<bigint>;
  hubDebt: Read<bigint>;
  hubReserves: Read<bigint>;
  spokes: SpokeSnapshot[];
  callbacks: CallbackProbe[];
  web: { url: string; status?: number; error?: string };
};

const SPOKE_CHAINS = [baseSepolia, unichainSepolia] as const;

export async function runHealth(input: {
  deployments: Deployments;
  io: HealthIo;
  forceFail: boolean;
}): Promise<HealthReport> {
  const snapshot = await collect(input.deployments, input.io);
  return report(snapshot, input.forceFail);
}

async function collect(deployments: Deployments, io: HealthIo): Promise<Snapshot> {
  const [hubChainId, hubBalance, hubDebt, hubReserves, spokes, callbacks, web] = await Promise.all([
    attempt(() => readChainId(io.lasna)),
    attempt(() => readNativeBalance(io.lasna, deployments.hub.address)),
    attempt(() => readUintCall(io.lasna, SYSTEM_ADDRESS, debtCall(deployments.hub.address))),
    attempt(() => readUintCall(io.lasna, SYSTEM_ADDRESS, reservesCall(deployments.hub.address))),
    Promise.all(SPOKE_CHAINS.map((chain) => readSpoke(deployments, io, chain))),
    readCallbacks(io.lasna),
    readWeb(deployments.web.url, io),
  ]);
  return {
    hubAddress: deployments.hub.address,
    tokenSymbol: deployments.asset.symbol,
    tokenDecimals: deployments.asset.decimals,
    hubChainId,
    hubBalance,
    hubDebt,
    hubReserves,
    spokes,
    callbacks,
    web,
  };
}

async function readSpoke(
  deployments: Deployments,
  io: HealthIo,
  chain: typeof baseSepolia | typeof unichainSepolia,
): Promise<SpokeSnapshot> {
  const deployment =
    chain.id === baseSepolia.id ? deployments.spokes["84532"] : deployments.spokes["1301"];
  const rpc = chain.id === baseSepolia.id ? io.baseSepolia : io.unichainSepolia;
  const [rpcChainId, debt, reserves, nativeBalance, tokenBalance, ledger, extraGas, maxChargeGas] =
    await Promise.all([
      attempt(() => readChainId(rpc)),
      attempt(() => readUintCall(rpc, deployment.callbackProxy, debtCall(deployment.address))),
      attempt(() => readUintCall(rpc, deployment.callbackProxy, reservesCall(deployment.address))),
      attempt(() => readNativeBalance(rpc, deployment.address)),
      attempt(() =>
        readUintCall(
          rpc,
          deployment.token,
          encodeCall(BALANCE_OF_SELECTOR, [encodeAddressWord(deployment.address)]),
        ),
      ),
      attempt(() => readLedger(io.lasna, deployments.hub.address, BigInt(chain.id))),
      attempt(() => readUintCall(rpc, deployment.callbackProxy, encodeCall(EXTRA_GAS_SELECTOR))),
      attempt(() =>
        readUintCall(rpc, deployment.callbackProxy, encodeCall(MAX_CHARGE_GAS_SELECTOR)),
      ),
    ]);
  return {
    chainId: chain.id,
    spoke: deployment.address,
    proxy: deployment.callbackProxy,
    nativeSymbol: chain.nativeCurrency.symbol,
    nativeDecimals: chain.nativeCurrency.decimals,
    rpcChainId,
    debt,
    reserves,
    nativeBalance,
    tokenBalance,
    ledger,
    extraGas,
    maxChargeGas,
  };
}

async function readCallbacks(rpc: RpcClient): Promise<CallbackProbe[]> {
  const head = await attempt(() => readQuantity(rpc, "eth_blockNumber", []));
  if (!head.ok) {
    return CALLBACK_POSTED_ADDRESSES.map((address) => ({ address, error: head.error }));
  }
  const toBlock = head.value;
  const fromBlock =
    toBlock + 1n > CALLBACK_LOOKBACK_BLOCKS ? toBlock + 1n - CALLBACK_LOOKBACK_BLOCKS : 0n;
  const probes = await Promise.all(
    CALLBACK_POSTED_ADDRESSES.map(async (address) => {
      const logs = await attempt(() => readLogCount(rpc, address, fromBlock, toBlock));
      if (!logs.ok) return { address, fromBlock, toBlock, error: logs.error };
      return { address, fromBlock, toBlock, logCount: logs.value };
    }),
  );
  return probes;
}

async function readWeb(url: string, io: HealthIo): Promise<Snapshot["web"]> {
  try {
    const { status } = await io.readUrl(url);
    return { url, status };
  } catch (error) {
    return { url, error: sanitize(error) };
  }
}

function report(snapshot: Snapshot, forceFail: boolean): HealthReport {
  const lines: string[] = ["bench health"];
  const failures: string[] = [];
  const lreact = lasna.nativeCurrency;

  if (!snapshot.hubChainId.ok) {
    lines.push(`hub ${snapshot.hubAddress} chain unread`);
    failures.push(snapshot.hubChainId.error);
  } else if (snapshot.hubChainId.value !== BigInt(lasna.id)) {
    lines.push(
      `hub ${snapshot.hubAddress} chain ${snapshot.hubChainId.value} expected ${lasna.id}`,
    );
    failures.push(`hub chain id ${snapshot.hubChainId.value} != ${lasna.id}`);
  } else {
    lines.push(`hub ${snapshot.hubAddress} chain ${lasna.id}`);
  }

  pushAmount(
    lines,
    failures,
    "  balance",
    snapshot.hubBalance,
    lreact.decimals,
    lreact.symbol,
    (value) => {
      if (value < MIN_HUB_LREACT_WEI) {
        return `hub balance ${value} wei < ${MIN_HUB_LREACT_WEI} wei (${formatUnits(MIN_HUB_LREACT_WEI, lreact.decimals)} ${lreact.symbol})`;
      }
      return undefined;
    },
  );
  pushAmount(
    lines,
    failures,
    "  debt",
    snapshot.hubDebt,
    lreact.decimals,
    lreact.symbol,
    (value) => (value !== 0n ? `hub debt ${value} wei` : undefined),
  );
  pushAmount(
    lines,
    failures,
    "  reserves",
    snapshot.hubReserves,
    lreact.decimals,
    lreact.symbol,
    () => undefined,
  );

  for (const spoke of snapshot.spokes) {
    lines.push(`spoke ${spoke.chainId} ${spoke.spoke} proxy ${spoke.proxy}`);
    if (!spoke.rpcChainId.ok) {
      lines.push("  chain unread");
      failures.push(spoke.rpcChainId.error);
    } else if (spoke.rpcChainId.value !== BigInt(spoke.chainId)) {
      lines.push(`  chain ${spoke.rpcChainId.value} expected ${spoke.chainId}`);
      failures.push(
        `spoke ${spoke.chainId} chain id ${spoke.rpcChainId.value} != ${spoke.chainId}`,
      );
    } else {
      lines.push(`  chain ${spoke.chainId}`);
    }
    pushAmount(
      lines,
      failures,
      "  debt",
      spoke.debt,
      spoke.nativeDecimals,
      spoke.nativeSymbol,
      (value) => (value !== 0n ? `spoke ${spoke.chainId} debt ${value} wei` : undefined),
    );
    pushAmount(
      lines,
      failures,
      "  reserves",
      spoke.reserves,
      spoke.nativeDecimals,
      spoke.nativeSymbol,
      () => undefined,
    );
    pushAmount(
      lines,
      failures,
      "  native",
      spoke.nativeBalance,
      spoke.nativeDecimals,
      spoke.nativeSymbol,
      () => undefined,
    );
    pushToken(lines, failures, snapshot, spoke);
    pushOverhead(lines, failures, spoke);
  }

  lines.push(`CallbackPosted topic ${CALLBACK_POSTED_TOPIC}`);
  for (const address of CALLBACK_POSTED_ADDRESSES) {
    const probe = snapshot.callbacks.find((item) => sameAddress(item.address, address));
    if (probe === undefined) {
      lines.push(`  ${address} unread`);
      failures.push(`CallbackPosted ${address} was not queried`);
      continue;
    }
    if (probe.error !== undefined) {
      lines.push(`  ${address} query failed`);
      failures.push(`CallbackPosted ${address} ${probe.error}`);
      continue;
    }
    lines.push(
      `  ${address} logs ${probe.logCount ?? 0} blocks ${probe.fromBlock}-${probe.toBlock}`,
    );
  }

  if (snapshot.web.error !== undefined) {
    lines.push(`web ${snapshot.web.url} unreachable`);
    failures.push(`web ${snapshot.web.url} unreachable: ${snapshot.web.error}`);
  } else if (
    snapshot.web.status === undefined ||
    snapshot.web.status < 200 ||
    snapshot.web.status >= 400
  ) {
    lines.push(`web ${snapshot.web.url} unreachable`);
    failures.push(`web ${snapshot.web.url} unreachable: HTTP ${snapshot.web.status ?? "none"}`);
  } else {
    lines.push(`web ${snapshot.web.url} HTTP ${snapshot.web.status}`);
  }

  if (forceFail) failures.push(FORCED_FAILURE);
  if (failures.length === 0) {
    lines.push("OK");
    return { exitCode: 0, text: lines.join("\n"), failures };
  }
  for (const failure of failures) lines.push(`FAIL ${failure}`);
  return { exitCode: 1, text: lines.join("\n"), failures };
}

function pushToken(
  lines: string[],
  failures: string[],
  snapshot: Snapshot,
  spoke: SpokeSnapshot,
): void {
  if (!spoke.tokenBalance.ok) {
    lines.push("  token unread");
    failures.push(spoke.tokenBalance.error);
  } else {
    lines.push(
      `  token ${spoke.tokenBalance.value} (${formatUnits(spoke.tokenBalance.value, snapshot.tokenDecimals)} ${snapshot.tokenSymbol})`,
    );
  }
  if (!spoke.ledger.ok) {
    lines.push("  ledger unread");
    failures.push(spoke.ledger.error);
    return;
  }
  const { poolBalance, escrow, spoke: ledgerSpoke } = spoke.ledger.value;
  const expected = poolBalance + escrow;
  lines.push(`  ledger poolBalance ${poolBalance} escrow ${escrow}`);
  if (!sameAddress(ledgerSpoke, spoke.spoke)) {
    failures.push(`spoke ${spoke.chainId} ledger spoke ${ledgerSpoke} != ${spoke.spoke}`);
  }
  if (spoke.tokenBalance.ok) {
    const drift = spoke.tokenBalance.value - expected;
    lines.push(
      `  drift ${drift} (token ${spoke.tokenBalance.value}, poolBalance+escrow ${expected})`,
    );
    if (drift < 0n) {
      failures.push(
        `spoke ${spoke.chainId} drift ${drift} (token ${spoke.tokenBalance.value}, poolBalance+escrow ${expected})`,
      );
    }
  }
}

function pushOverhead(lines: string[], failures: string[], spoke: SpokeSnapshot): void {
  if (!spoke.extraGas.ok) {
    lines.push("  _extraGas unread");
    failures.push(spoke.extraGas.error);
  } else {
    lines.push(`  _extraGas ${spoke.extraGas.value} expected ${D6_EXTRA_GAS}`);
    if (spoke.extraGas.value !== D6_EXTRA_GAS) {
      failures.push(`spoke ${spoke.chainId} _extraGas ${spoke.extraGas.value} != ${D6_EXTRA_GAS}`);
    }
  }
  if (!spoke.maxChargeGas.ok) {
    lines.push("  _maxChargeGas unread");
    failures.push(spoke.maxChargeGas.error);
  } else {
    lines.push(`  _maxChargeGas ${spoke.maxChargeGas.value} expected ${D6_MAX_CHARGE_GAS}`);
    if (spoke.maxChargeGas.value !== D6_MAX_CHARGE_GAS) {
      failures.push(
        `spoke ${spoke.chainId} _maxChargeGas ${spoke.maxChargeGas.value} != ${D6_MAX_CHARGE_GAS}`,
      );
    }
  }
}

function pushAmount(
  lines: string[],
  failures: string[],
  label: string,
  read: Read<bigint>,
  decimals: number,
  symbol: string,
  fail: (value: bigint) => string | undefined,
): void {
  if (!read.ok) {
    lines.push(`${label} unread`);
    failures.push(read.error);
    return;
  }
  lines.push(`${label} ${read.value} wei (${formatUnits(read.value, decimals)} ${symbol})`);
  const failure = fail(read.value);
  if (failure !== undefined) failures.push(failure);
}

function debtCall(account: string): string {
  return encodeCall(DEBT_SELECTOR, [encodeAddressWord(account)]);
}

function reservesCall(account: string): string {
  return encodeCall(RESERVES_SELECTOR, [encodeAddressWord(account)]);
}

async function readLedger(rpc: RpcClient, hub: string, chainId: bigint): Promise<LedgerBalances> {
  const data = await ethCall(
    rpc,
    hub,
    encodeCall(CHAIN_LEDGER_SELECTOR, [encodeUint256Word(chainId)]),
  );
  return decodeChainLedger(data);
}

async function readUintCall(rpc: RpcClient, to: string, data: string): Promise<bigint> {
  return decodeUint256(await ethCall(rpc, to, data));
}

async function ethCall(rpc: RpcClient, to: string, data: string): Promise<string> {
  const result = await rpc.request("eth_call", [{ to, data }, "latest"]);
  if (typeof result !== "string" || !/^0x[0-9a-fA-F]*$/.test(result)) {
    throw new Error("eth_call did not return hex");
  }
  return result;
}

async function readNativeBalance(rpc: RpcClient, address: string): Promise<bigint> {
  return readQuantity(rpc, "eth_getBalance", [address, "latest"]);
}

async function readChainId(rpc: RpcClient): Promise<bigint> {
  return readQuantity(rpc, "eth_chainId", []);
}

async function readQuantity(
  rpc: RpcClient,
  method: string,
  params: readonly unknown[],
): Promise<bigint> {
  const result = await rpc.request(method, params);
  if (typeof result !== "string") throw new Error(`${method} did not return hex`);
  return decodeUint256(result);
}

async function readLogCount(
  rpc: RpcClient,
  address: string,
  fromBlock: bigint,
  toBlock: bigint,
): Promise<number> {
  const result = await rpc.request("eth_getLogs", [
    {
      address,
      topics: [CALLBACK_POSTED_TOPIC],
      fromBlock: hexQuantity(fromBlock),
      toBlock: hexQuantity(toBlock),
    },
  ]);
  if (!Array.isArray(result)) throw new Error("eth_getLogs did not return a list");
  return result.length;
}

function hexQuantity(value: bigint): string {
  if (value < 0n) throw new Error("negative quantity");
  return `0x${value.toString(16)}`;
}

async function attempt<T>(run: () => Promise<T>): Promise<Read<T>> {
  try {
    return { ok: true, value: await run() };
  } catch (error) {
    return { ok: false, error: sanitize(error) };
  }
}

function sanitize(error: unknown): string {
  const message =
    error instanceof Error && error.message.trim() !== "" ? error.message : "request failed";
  return message.replace(/\s+/g, " ").trim().slice(0, 240);
}

function sameAddress(left: string, right: string): boolean {
  return left.toLowerCase() === right.toLowerCase();
}

function formatUnits(value: bigint, decimals: number): string {
  if (!Number.isInteger(decimals) || decimals < 0 || decimals > 36) {
    throw new Error(`invalid decimals ${decimals}`);
  }
  const sign = value < 0n ? "-" : "";
  const abs = value < 0n ? -value : value;
  if (decimals === 0) return `${sign}${abs}`;
  const scale = 10n ** BigInt(decimals);
  const whole = abs / scale;
  const fraction = (abs % scale).toString().padStart(decimals, "0").replace(/0+$/, "");
  return fraction.length === 0 ? `${sign}${whole}` : `${sign}${whole}.${fraction}`;
}
