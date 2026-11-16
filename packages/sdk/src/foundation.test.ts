import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { encodeFunctionData } from "viem";
import { describe, expect, it } from "vitest";

import { tandemHubAbi } from "./abi/tandemHub.js";
import {
  CHAIN_BY_ID,
  baseSepolia,
  explorerAddress,
  explorerTx,
  httpTransport,
  lasna,
  unichainSepolia,
} from "./chains.js";
import { DEPLOYMENTS_JSON_PATH, loadDeployments, parseDeployments } from "./deployments.js";
import { tandemTestUsdAbi } from "./tokenAbi.js";
import {
  AckStatus,
  DestStatus,
  HUB_PARAM_FIELDS,
  OrderStatus,
  Reason,
  SourceStatus,
  Tier,
} from "./types.js";

const TX = `0x${"ab".repeat(32)}`;
const BASE_CALLBACK_PROXY = "0x476F44b11F5C942c58f4c8E3d0300E5710743585";
const BASE_MS_CLOCK = "0x4200000000000000000000000000000000000030";
const UNI_CALLBACK_PROXY = "0x775c9B990ADe401060B78D0e98684eEf8d2466C1";
const UNI_MS_CLOCK = "0x0000000000000000000000000000000000000000";

function addr(nibble: string): `0x${string}` {
  return `0x${nibble.repeat(40)}`;
}

function minimalDeployments() {
  return {
    version: 1 as const,
    network: "testnet" as const,
    asset: {
      symbol: "tUSDC" as const,
      decimals: 6 as const,
      faucetAmount: "100000000",
      faucetCooldownSec: 3600,
    },
    hub: {
      chainId: 5318007 as const,
      address: addr("1"),
      deployTx: TX,
      deployBlock: 0,
      owner: addr("2"),
    },
    spokes: {
      "84532": {
        address: addr("3"),
        token: addr("4"),
        callbackProxy: BASE_CALLBACK_PROXY,
        msClock: BASE_MS_CLOCK,
        deployTx: TX,
        deployBlock: 1,
      },
      "1301": {
        address: addr("5"),
        token: addr("6"),
        callbackProxy: UNI_CALLBACK_PROXY,
        msClock: UNI_MS_CLOCK,
        deployTx: TX,
        deployBlock: 2,
      },
    },
    web: { url: "https://tandem.vercel.app" },
    hubParams: Object.fromEntries(HUB_PARAM_FIELDS.map((field) => [field, "1"])),
    deployedAt: "2026-11-20T00:00:00Z",
    gitCommit: "abc123",
  };
}

describe("deployments schema", () => {
  it("rejects a fixture missing hub.address", () => {
    const fixture = minimalDeployments();
    const { address, ...hub } = fixture.hub;
    expect(address).toMatch(/^0x[0-9a-fA-F]{40}$/);
    expect(() => parseDeployments({ ...fixture, hub })).toThrow(/address/);
  });

  it("accepts one minimal valid fixture", () => {
    const parsed = parseDeployments(minimalDeployments());
    expect(parsed.version).toBe(1);
    expect(parsed.network).toBe("testnet");
    expect(parsed.asset).toMatchObject({ symbol: "tUSDC", decimals: 6 });
    expect(parsed.hub.address).toBe(addr("1"));
    expect(parsed.hub.chainId).toBe(5318007);
    expect(Object.keys(parsed.hubParams).sort()).toEqual([...HUB_PARAM_FIELDS].sort());
    expect(parsed.hubParams.minOrder).toBe("1");
    expect(parsed.spokes["84532"].callbackProxy.toLowerCase()).toBe(
      BASE_CALLBACK_PROXY.toLowerCase(),
    );
    expect(parsed.spokes["1301"].msClock).toBe(UNI_MS_CLOCK);
  });

  it("accepts the pinned spoke constants in lowercase", () => {
    const fixture = minimalDeployments();
    fixture.spokes["84532"].callbackProxy = BASE_CALLBACK_PROXY.toLowerCase();
    fixture.spokes["1301"].msClock = UNI_MS_CLOCK.toLowerCase();
    expect(parseDeployments(fixture).spokes["84532"].callbackProxy.toLowerCase()).toBe(
      BASE_CALLBACK_PROXY.toLowerCase(),
    );
  });

  it("reads deployments/testnet.json from the sdk package root, or reports it missing", () => {
    const expected = resolve(
      dirname(fileURLToPath(import.meta.url)),
      "../../../deployments/testnet.json",
    );
    expect(DEPLOYMENTS_JSON_PATH).toBe(expected);

    try {
      const loaded = loadDeployments();
      expect(loaded.version).toBe(1);
      expect(loaded.network).toBe("testnet");
    } catch (error) {
      expect(error).toBeInstanceOf(Error);
      if (!(error instanceof Error) || !/missing/i.test(error.message)) throw error;
      expect(error.message).toContain("deployments/testnet.json");
    }
  });
});

describe("solidity enum ordinals", () => {
  it("matches TandemTypes.sol declaration order", () => {
    expect([
      OrderStatus.None,
      OrderStatus.AwaitingConfirm,
      OrderStatus.Queued,
      OrderStatus.FillPending,
      OrderStatus.Filled,
      OrderStatus.VoidPending,
      OrderStatus.RefundPending,
      OrderStatus.Refunded,
      OrderStatus.Orphaned,
    ]).toEqual([0, 1, 2, 3, 4, 5, 6, 7, 8]);

    expect([Tier.Instant, Tier.Verified]).toEqual([0, 1]);

    expect([
      Reason.None,
      Reason.InvalidRoute,
      Reason.AmountOutOfBounds,
      Reason.DeadlineTooSoon,
      Reason.FeeTooHigh,
      Reason.Expired,
      Reason.HubPaused,
      Reason.UserRequested,
      Reason.TransferFailed,
      Reason.ConfirmFailed,
      Reason.InsufficientLiquidity,
    ]).toEqual([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);

    expect([
      SourceStatus.None,
      SourceStatus.Open,
      SourceStatus.Refunded,
      SourceStatus.Settled,
    ]).toEqual([0, 1, 2, 3]);

    expect([DestStatus.None, DestStatus.Filled, DestStatus.Voided]).toEqual([0, 1, 2]);

    expect([AckStatus.None, AckStatus.AlreadyFilled, AckStatus.AlreadyVoided]).toEqual([0, 1, 2]);
  });
});

describe("hub abi parity", () => {
  it("includes getOrder, quote, and chainLedger", () => {
    const names = tandemHubAbi.flatMap((item) => (item.type === "function" ? [item.name] : []));
    expect(names).toEqual(expect.arrayContaining(["getOrder", "quote", "chainLedger"]));
  });
});

describe("chains", () => {
  it("uses the viem testnet ids and the Lasna id", () => {
    expect(unichainSepolia.id).toBe(1301);
    expect(baseSepolia.id).toBe(84532);
    expect(lasna.id).toBe(5318007);
    expect(lasna.name).toBe("Reactive Lasna");
    expect(lasna.nativeCurrency).toMatchObject({ symbol: "lREACT", decimals: 18 });
    expect(lasna.rpcUrls.default.http[0]).toBe("https://lasna-rpc.rnk.dev/");
    expect(CHAIN_BY_ID[5318007]).toBe(lasna);
    expect(CHAIN_BY_ID[84532]).toBe(baseSepolia);
    expect(CHAIN_BY_ID[1301]).toBe(unichainSepolia);
  });

  it("builds explorer urls", () => {
    const hash = `0x${"11".repeat(32)}`;
    expect(explorerTx(84532, hash).startsWith("https://sepolia.basescan.org/tx/")).toBe(true);
    expect(explorerTx(84532, hash)).toBe(`https://sepolia.basescan.org/tx/${hash}`);
    expect(explorerTx(1301, hash)).toBe(`https://sepolia.uniscan.xyz/tx/${hash}`);
    expect(explorerAddress(5318007, addr("a"))).toBe(
      `https://lasna.reactscan.net/address/${addr("a")}`,
    );
    expect(() => explorerTx(1, hash)).toThrow(/chain id 1/);
  });

  it("sets a User-Agent header on the http transport", () => {
    const transport = httpTransport("https://sepolia.base.org");
    const configured = transport({});
    expect(configured.value?.url).toBe("https://sepolia.base.org");
    expect(configured.value?.fetchOptions?.headers).toEqual({ "User-Agent": "tandem" });
  });
});

describe("tandemTestUsdAbi", () => {
  it("includes ERC-20, permit, faucet, and mint", () => {
    const names = (type: string) =>
      tandemTestUsdAbi.flatMap((item) => (item.type === type ? [item.name] : []));

    expect(names("function")).toEqual(
      expect.arrayContaining([
        "transfer",
        "approve",
        "balanceOf",
        "decimals",
        "permit",
        "nonces",
        "DOMAIN_SEPARATOR",
        "faucet",
        "mint",
      ]),
    );
    expect(names("event")).toEqual(
      expect.arrayContaining(["Transfer", "Approval", "FaucetClaimed"]),
    );
    expect(names("error")).toContain("FaucetCooldown");

    const claimed = tandemTestUsdAbi.find(
      (item) => item.type === "event" && item.name === "FaucetClaimed",
    );
    expect(claimed).toMatchObject({
      inputs: [
        { name: "to", type: "address", indexed: true },
        { name: "amount", type: "uint256" },
      ],
    });

    const cooldown = tandemTestUsdAbi.find(
      (item) => item.type === "error" && item.name === "FaucetCooldown",
    );
    expect(cooldown).toMatchObject({
      inputs: [{ name: "availableAt", type: "uint256" }],
    });

    const zero = "0x0000000000000000000000000000000000000001" as const;
    const word = `0x${"11".repeat(32)}` as `0x${string}`;
    expect(encodeFunctionData({ abi: tandemTestUsdAbi, functionName: "faucet" })).toMatch(/^0x/);
    expect(
      encodeFunctionData({
        abi: tandemTestUsdAbi,
        functionName: "mint",
        args: [zero, 1n],
      }),
    ).toMatch(/^0x/);
    expect(
      encodeFunctionData({
        abi: tandemTestUsdAbi,
        functionName: "permit",
        args: [zero, zero, 1n, 2n, 27, word, word],
      }),
    ).toMatch(/^0x/);
  });
});
