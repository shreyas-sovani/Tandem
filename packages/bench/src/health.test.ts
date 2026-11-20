import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  baseSepolia,
  lasna,
  loadDeployments,
  unichainSepolia,
  type Deployments,
} from "@tandem/sdk";

import { runHealth, type HealthIo, type RpcClient } from "./health.js";

const WEB_URL = "https://health.fixture.test/tandem";
const JOURNAL = "0x0000000000000000000000000000000000fffFfF";
const SYSTEM = "0x8888888888888888888888888888888888888888";
const TOPIC = "0xc10efa04ec3c0cf80c1776fbd473f14f41fd73580045dc415ce3abb7a478d817";
const ALLOWED_SELECTORS = new Set([
  "0x9b6c56ec",
  "0xd66bd524",
  "0xe5563728",
  "0xe166e4f6",
  "0x70a08231",
  "0xecf1d728",
]);

type SpokeFixture = {
  debt: bigint;
  reserves: bigint;
  native: bigint;
  token: bigint;
  poolBalance: bigint;
  escrow: bigint;
  extraGas: bigint;
  maxChargeGas: bigint;
};

type LogFixture = number | "throw";

type Scenario = {
  hubBalance: bigint;
  hubDebt: bigint;
  hubReserves: bigint;
  base: SpokeFixture;
  unichain: SpokeFixture;
  urlStatus: number | "throw";
  urlError: string;
  block: bigint;
  logs: { journal: LogFixture; system: LogFixture };
  chainIds: { lasna: bigint; base: bigint; unichain: bigint };
};

type Seen = {
  selectors: string[];
  ledgers: bigint[];
  logs: { address: string; topic: string; fromBlock: bigint; toBlock: bigint }[];
  urls: string[];
};

const HEALTHY_SPOKE: SpokeFixture = {
  debt: 0n,
  reserves: 50_000_000_000_000_000n,
  native: 40_000_000_000_000_000n,
  token: 1_000_000n,
  poolBalance: 900_000n,
  escrow: 100_000n,
  extraGas: 80_000n,
  maxChargeGas: 50_000n,
};

function scenario(
  patch: {
    hubBalance?: bigint;
    hubDebt?: bigint;
    hubReserves?: bigint;
    base?: Partial<SpokeFixture>;
    unichain?: Partial<SpokeFixture>;
    urlStatus?: number | "throw";
    urlError?: string;
    block?: bigint;
    logs?: { journal?: LogFixture; system?: LogFixture };
    chainIds?: Partial<Scenario["chainIds"]>;
  } = {},
): Scenario {
  return {
    hubBalance: patch.hubBalance ?? 150n * 10n ** 18n,
    hubDebt: patch.hubDebt ?? 0n,
    hubReserves: patch.hubReserves ?? 0n,
    base: { ...HEALTHY_SPOKE, ...patch.base },
    unichain: { ...HEALTHY_SPOKE, ...patch.unichain },
    urlStatus: patch.urlStatus ?? 200,
    urlError: patch.urlError ?? "getaddrinfo ENOTFOUND health.fixture.test",
    block: patch.block ?? 5_000n,
    logs: {
      journal: patch.logs?.journal ?? 1,
      system: patch.logs?.system ?? 0,
    },
    chainIds: {
      lasna: patch.chainIds?.lasna ?? BigInt(lasna.id),
      base: patch.chainIds?.base ?? BigInt(baseSepolia.id),
      unichain: patch.chainIds?.unichain ?? BigInt(unichainSepolia.id),
    },
  };
}

function deployments(): Deployments {
  const loaded = loadDeployments();
  return { ...loaded, web: { url: WEB_URL } };
}

async function check(patch?: Parameters<typeof scenario>[0], forceFail = false) {
  const config = deployments();
  const picture = scenario(patch);
  const { io, seen } = createIo(config, picture);
  const report = await runHealth({ deployments: config, io, forceFail });
  return { report, seen };
}

describe("bench health", () => {
  it("exits 0 for a funded chain and queries both CallbackPosted locations", async () => {
    const { report, seen } = await check();
    assert.equal(report.exitCode, 0);
    assert.deepEqual(report.failures, []);
    assert.match(report.text, new RegExp(`hub ${deployments().hub.address} chain ${lasna.id}`));
    assert.match(report.text, /balance 150000000000000000000 wei \(150 lREACT\)/);
    assert.match(report.text, /debt 0 wei \(0 lREACT\)/);
    assert.match(report.text, /reserves 0 wei \(0 lREACT\)/);
    assert.match(report.text, /drift 0 \(token 1000000, poolBalance\+escrow 1000000\)/);
    assert.match(report.text, /_extraGas 80000 expected 80000/);
    assert.match(report.text, /_maxChargeGas 50000 expected 50000/);
    assert.match(report.text, new RegExp(`${JOURNAL} logs 1 blocks 3001-5000`));
    assert.match(report.text, new RegExp(`${SYSTEM} logs 0 blocks 3001-5000`));
    assert.match(report.text, new RegExp(`CallbackPosted topic ${TOPIC}`));
    assert.match(report.text, new RegExp(`web ${WEB_URL} HTTP 200`));
    assert.match(report.text, /\nOK$/);
    assert.deepEqual(seen.urls, [WEB_URL]);
    assert.deepEqual(
      seen.logs.map((log) => log.address.toLowerCase()).sort(),
      [JOURNAL.toLowerCase(), SYSTEM.toLowerCase()].sort(),
    );
    for (const log of seen.logs) {
      assert.equal(log.topic, TOPIC);
      assert.equal(log.fromBlock, 3_001n);
      assert.equal(log.toBlock, 5_000n);
    }
    assert.deepEqual(
      seen.ledgers.sort(),
      [BigInt(baseSepolia.id), BigInt(unichainSepolia.id)].sort(),
    );
    for (const selector of seen.selectors) assert.ok(ALLOWED_SELECTORS.has(selector), selector);
    assert.equal(seen.selectors.includes("0x90195f44"), false);
    assert.equal(seen.selectors.includes("0x7d2a2556"), false);
  });

  it("exits 0 when one CallbackPosted address is empty and when both are empty", async () => {
    const emptyJournal = await check({ logs: { journal: 0, system: 4 } });
    assert.equal(emptyJournal.report.exitCode, 0);
    assert.match(emptyJournal.report.text, new RegExp(`${JOURNAL} logs 0 blocks`));
    assert.match(emptyJournal.report.text, new RegExp(`${SYSTEM} logs 4 blocks`));

    const bothEmpty = await check({ logs: { journal: 0, system: 0 } });
    assert.equal(bothEmpty.report.exitCode, 0);
    assert.equal(bothEmpty.seen.logs.length, 2);
  });

  it("exits 1 when a CallbackPosted query errors instead of returning an empty list", async () => {
    const { report, seen } = await check({ logs: { journal: 0, system: "throw" } });
    assert.equal(report.exitCode, 1);
    assert.equal(seen.logs.length, 2);
    assert.match(report.text, new RegExp(`${JOURNAL} logs 0 blocks`));
    assert.match(report.text, new RegExp(`${SYSTEM} query failed`));
    assert.match(report.failures.join("\n"), /log request rejected/);
  });

  it("exits 1 on hub debt and on spoke proxy debt", async () => {
    const hub = await check({ hubDebt: 4n });
    assert.equal(hub.report.exitCode, 1);
    assert.deepEqual(hub.report.failures, ["hub debt 4 wei"]);

    const spoke = await check({ unichain: { debt: 7n } });
    assert.equal(spoke.report.exitCode, 1);
    assert.deepEqual(spoke.report.failures, [`spoke ${unichainSepolia.id} debt 7 wei`]);
  });

  it("exits 1 below 20 lREACT and 0 at exactly 20 lREACT", async () => {
    const low = await check({ hubBalance: 20n * 10n ** 18n - 1n });
    assert.equal(low.report.exitCode, 1);
    assert.match(
      low.report.failures.join("\n"),
      /hub balance 19999999999999999999 wei < 20000000000000000000 wei \(20 lREACT\)/,
    );

    const exact = await check({ hubBalance: 20n * 10n ** 18n });
    assert.equal(exact.report.exitCode, 0);
    assert.deepEqual(exact.report.failures, []);
  });

  it("exits 1 on negative drift and 0 on positive drift", async () => {
    const negative = await check({ base: { token: 10n, poolBalance: 7n, escrow: 4n } });
    assert.equal(negative.report.exitCode, 1);
    assert.deepEqual(negative.report.failures, [
      `spoke ${baseSepolia.id} drift -1 (token 10, poolBalance+escrow 11)`,
    ]);

    const positive = await check({ base: { token: 16n, poolBalance: 7n, escrow: 4n } });
    assert.equal(positive.report.exitCode, 0);
    assert.match(positive.report.text, /drift 5 \(token 16, poolBalance\+escrow 11\)/);
  });

  it("exits 1 when either proxy overhead getter differs from the D-6 values", async () => {
    const extra = await check({ base: { extraGas: 80_001n } });
    assert.equal(extra.report.exitCode, 1);
    assert.deepEqual(extra.report.failures, [`spoke ${baseSepolia.id} _extraGas 80001 != 80000`]);

    const maxCharge = await check({ unichain: { maxChargeGas: 49_999n } });
    assert.equal(maxCharge.report.exitCode, 1);
    assert.deepEqual(maxCharge.report.failures, [
      `spoke ${unichainSepolia.id} _maxChargeGas 49999 != 50000`,
    ]);
  });

  it("exits 1 when the hosted URL is unreachable", async () => {
    const status = await check({ urlStatus: 503 });
    assert.equal(status.report.exitCode, 1);
    assert.deepEqual(status.report.failures, [`web ${WEB_URL} unreachable: HTTP 503`]);

    const thrown = await check({ urlStatus: "throw" });
    assert.equal(thrown.report.exitCode, 1);
    assert.deepEqual(thrown.report.failures, [
      `web ${WEB_URL} unreachable: getaddrinfo ENOTFOUND health.fixture.test`,
    ]);
  });

  it("exits 1 on --force-fail after printing a healthy chain", async () => {
    const { report, seen } = await check(undefined, true);
    assert.equal(report.exitCode, 1);
    assert.deepEqual(report.failures, ["FORCED FAILURE (--force-fail)"]);
    assert.match(report.text, /balance 150000000000000000000 wei/);
    assert.match(report.text, /FAIL FORCED FAILURE \(--force-fail\)/);
    assert.equal(report.text.includes("\nOK"), false);
    assert.equal(seen.urls.length, 1);
    assert.equal(seen.logs.length, 2);
  });

  it("exits 1 when a spoke RPC is not the deployment chain", async () => {
    const { report } = await check({ chainIds: { base: 1n } });
    assert.equal(report.exitCode, 1);
    assert.ok(report.failures.includes(`spoke ${baseSepolia.id} chain id 1 != ${baseSepolia.id}`));
  });
});

function createIo(config: Deployments, picture: Scenario): { io: HealthIo; seen: Seen } {
  const seen: Seen = { selectors: [], ledgers: [], logs: [], urls: [] };
  const io: HealthIo = {
    lasna: client("lasna"),
    baseSepolia: client("base"),
    unichainSepolia: client("unichain"),
    async readUrl(url) {
      seen.urls.push(url);
      if (picture.urlStatus === "throw") throw new Error(picture.urlError);
      return { status: picture.urlStatus };
    },
  };
  return { io, seen };

  function client(kind: "lasna" | "base" | "unichain"): RpcClient {
    return {
      async request(method, params) {
        if (method === "eth_chainId") return hex(picture.chainIds[kind]);
        if (method === "eth_blockNumber") {
          if (kind !== "lasna") throw new Error(`${kind} block number`);
          return hex(picture.block);
        }
        if (method === "eth_getBalance") return hex(balanceOf(kind, addressParam(params)));
        if (method === "eth_call") return ethCall(kind, params);
        if (method === "eth_getLogs") return getLogs(kind, params);
        throw new Error(`unexpected ${method}`);
      },
    };
  }

  function ethCall(kind: "lasna" | "base" | "unichain", params: readonly unknown[]): string {
    const { to, data } = callParams(params);
    const selector = data.slice(0, 10).toLowerCase();
    seen.selectors.push(selector);
    if (!ALLOWED_SELECTORS.has(selector)) throw new Error(`unexpected selector ${selector}`);
    if (selector === "0xecf1d728") {
      if (kind !== "lasna") throw new Error("chainLedger on spoke rpc");
      const chainId = uintArg(data);
      seen.ledgers.push(chainId);
      const spoke = spokeFixture(chainId);
      const deployment = spokeDeployment(chainId);
      return encodeLedger(deployment.address, spoke.poolBalance, spoke.escrow);
    }
    if (selector === "0x9b6c56ec" || selector === "0xd66bd524") {
      return hexUint(
        payable(kind, to, addressArg(data), selector === "0x9b6c56ec" ? "debt" : "reserves"),
      );
    }
    if (selector === "0x70a08231") return hexUint(tokenBalance(kind, to, addressArg(data)));
    if (selector === "0xe5563728") return hexUint(proxyField(kind, to, "extraGas"));
    if (selector === "0xe166e4f6") return hexUint(proxyField(kind, to, "maxChargeGas"));
    throw new Error(`unhandled selector ${selector}`);
  }

  function getLogs(kind: "lasna" | "base" | "unichain", params: readonly unknown[]): unknown[] {
    if (kind !== "lasna") throw new Error("logs on spoke rpc");
    const filter = params[0];
    if (typeof filter !== "object" || filter === null) throw new Error("bad filter");
    if (
      !("address" in filter) ||
      !("topics" in filter) ||
      !("fromBlock" in filter) ||
      !("toBlock" in filter)
    ) {
      throw new Error("bad filter");
    }
    const { address, topics, fromBlock, toBlock } = filter;
    if (
      typeof address !== "string" ||
      !Array.isArray(topics) ||
      typeof fromBlock !== "string" ||
      typeof toBlock !== "string"
    ) {
      throw new Error("bad filter fields");
    }
    const topic = topics[0];
    if (topics.length !== 1 || topic !== TOPIC) throw new Error("unexpected topic");
    seen.logs.push({
      address,
      topic: String(topic),
      fromBlock: BigInt(fromBlock),
      toBlock: BigInt(toBlock),
    });
    const count =
      address.toLowerCase() === JOURNAL.toLowerCase() ? picture.logs.journal : picture.logs.system;
    if (
      address.toLowerCase() !== JOURNAL.toLowerCase() &&
      address.toLowerCase() !== SYSTEM.toLowerCase()
    ) {
      throw new Error(`unexpected log address ${address}`);
    }
    if (count === "throw") throw new Error("log request rejected");
    return Array.from({ length: count }, () => ({}));
  }

  function balanceOf(kind: "lasna" | "base" | "unichain", address: string): bigint {
    if (kind === "lasna") {
      if (!same(address, config.hub.address))
        throw new Error(`unexpected lasna balance ${address}`);
      return picture.hubBalance;
    }
    const deployment = kind === "base" ? config.spokes["84532"] : config.spokes["1301"];
    if (!same(address, deployment.address))
      throw new Error(`unexpected ${kind} balance ${address}`);
    return (kind === "base" ? picture.base : picture.unichain).native;
  }

  function payable(
    kind: "lasna" | "base" | "unichain",
    to: string,
    account: string,
    field: "debt" | "reserves",
  ): bigint {
    if (same(to, SYSTEM)) {
      if (kind !== "lasna" || !same(account, config.hub.address))
        throw new Error("unexpected system payable");
      return field === "debt" ? picture.hubDebt : picture.hubReserves;
    }
    const spoke = proxySpoke(kind, to);
    if (!same(account, spoke.address)) throw new Error("payable account is not the spoke");
    const fixture = spoke.chainId === baseSepolia.id ? picture.base : picture.unichain;
    return field === "debt" ? fixture.debt : fixture.reserves;
  }

  function tokenBalance(
    kind: "lasna" | "base" | "unichain",
    token: string,
    account: string,
  ): bigint {
    if (kind === "lasna") throw new Error("token balance on lasna");
    const deployment = kind === "base" ? config.spokes["84532"] : config.spokes["1301"];
    if (!same(token, deployment.token) || !same(account, deployment.address)) {
      throw new Error("unexpected token balance");
    }
    return (kind === "base" ? picture.base : picture.unichain).token;
  }

  function proxyField(
    kind: "lasna" | "base" | "unichain",
    to: string,
    field: "extraGas" | "maxChargeGas",
  ): bigint {
    const spoke = proxySpoke(kind, to);
    const fixture = spoke.chainId === baseSepolia.id ? picture.base : picture.unichain;
    return fixture[field];
  }

  function proxySpoke(kind: "lasna" | "base" | "unichain", to: string) {
    if (kind === "lasna") throw new Error("proxy call on lasna");
    const deployment = kind === "base" ? config.spokes["84532"] : config.spokes["1301"];
    if (!same(to, deployment.callbackProxy)) throw new Error(`unexpected proxy ${to}`);
    return { ...deployment, chainId: kind === "base" ? baseSepolia.id : unichainSepolia.id };
  }

  function spokeFixture(chainId: bigint): SpokeFixture {
    if (chainId === BigInt(baseSepolia.id)) return picture.base;
    if (chainId === BigInt(unichainSepolia.id)) return picture.unichain;
    throw new Error(`unexpected ledger chain ${chainId}`);
  }

  function spokeDeployment(chainId: bigint) {
    if (chainId === BigInt(baseSepolia.id)) return config.spokes["84532"];
    if (chainId === BigInt(unichainSepolia.id)) return config.spokes["1301"];
    throw new Error(`unexpected ledger chain ${chainId}`);
  }
}

function callParams(params: readonly unknown[]): { to: string; data: string } {
  const tx = params[0];
  if (
    params[1] !== "latest" ||
    typeof tx !== "object" ||
    tx === null ||
    !("to" in tx) ||
    !("data" in tx)
  ) {
    throw new Error("bad eth_call");
  }
  if (typeof tx.to !== "string" || typeof tx.data !== "string")
    throw new Error("bad eth_call fields");
  return { to: tx.to, data: tx.data };
}

function addressParam(params: readonly unknown[]): string {
  const address = params[0];
  if (params[1] !== "latest" || typeof address !== "string") throw new Error("bad balance");
  return address;
}

function addressArg(data: string): string {
  const word = data.slice(10);
  if (!/^[0-9a-fA-F]{64}$/.test(word)) throw new Error("expected an address word");
  return `0x${word.slice(24)}`;
}

function uintArg(data: string): bigint {
  const word = data.slice(10);
  if (!/^[0-9a-fA-F]{64}$/.test(word)) throw new Error("expected a uint word");
  return BigInt(`0x${word}`);
}

function encodeLedger(spoke: string, pool: bigint, escrow: bigint): string {
  const word = (value: bigint) => value.toString(16).padStart(64, "0");
  const words = [
    spoke.slice(2).toLowerCase().padStart(64, "0"),
    word(1n),
    word(0n),
    word(0n),
    word(pool),
    word(0n),
    word(escrow),
    word(0n),
    word(0n),
    word(0n),
  ];
  return `0x${words.join("")}`;
}

function hexUint(value: bigint): string {
  return `0x${value.toString(16).padStart(64, "0")}`;
}

function hex(value: bigint): string {
  return `0x${value.toString(16)}`;
}

function same(left: string, right: string): boolean {
  return left.toLowerCase() === right.toLowerCase();
}
