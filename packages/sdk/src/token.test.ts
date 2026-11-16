import {
  ContractFunctionExecutionError,
  ContractFunctionRevertedError,
  RawContractError,
  createPublicClient,
  custom,
  decodeFunctionData,
  encodeErrorResult,
  encodeFunctionResult,
  toFunctionSelector,
  type Address,
  type Hex,
} from "viem";
import { describe, expect, it } from "vitest";

import { baseSepolia } from "./chains.js";
import { encodeFaucet, faucetCooldownRemaining, readBalance } from "./token.js";
import { tandemTestUsdAbi } from "./tokenAbi.js";

const TOKEN = "0x4444444444444444444444444444444444444444" as Address;
const ACCOUNT = "0x5555555555555555555555555555555555555555" as Address;
const AVAILABLE_AT = 1_700_000_000n;

function cooldownData(): Hex {
  return encodeErrorResult({
    abi: tandemTestUsdAbi,
    errorName: "FaucetCooldown",
    args: [AVAILABLE_AT],
  });
}

describe("token helpers", () => {
  it("encodes faucet()", () => {
    expect(encodeFaucet()).toBe(toFunctionSelector("faucet()"));
  });

  it("reads the cooldown remaining from a FaucetCooldown revert", () => {
    const data = cooldownData();
    const reverted = new ContractFunctionRevertedError({
      abi: tandemTestUsdAbi,
      data,
      functionName: "faucet",
    });
    const wrapped = new ContractFunctionExecutionError(reverted, {
      abi: tandemTestUsdAbi,
      functionName: "faucet",
      contractAddress: TOKEN,
    });
    const raw = new RawContractError({ data, message: "execution reverted" });

    expect(faucetCooldownRemaining(reverted, AVAILABLE_AT - 1_000n)).toBe(1_000n);
    expect(faucetCooldownRemaining(wrapped, AVAILABLE_AT - 1_000n)).toBe(1_000n);
    expect(faucetCooldownRemaining(raw, AVAILABLE_AT - 40n)).toBe(40n);
    expect(faucetCooldownRemaining(data, AVAILABLE_AT)).toBe(0n);
    expect(faucetCooldownRemaining(data, AVAILABLE_AT + 5n)).toBe(0n);
    expect(faucetCooldownRemaining(new Error("rpc down"), 0n)).toBeUndefined();
    expect(faucetCooldownRemaining("0x1234", 0n)).toBeUndefined();
  });

  it("reads balanceOf through the token ABI", async () => {
    const client = createPublicClient({
      chain: baseSepolia,
      batch: { multicall: false },
      transport: custom({
        request: async ({ method, params }) => {
          expect(method).toBe("eth_call");
          const [call] = params as [{ data: Hex; to: Address }];
          expect(call.to).toBe(TOKEN);
          const decoded = decodeFunctionData({ abi: tandemTestUsdAbi, data: call.data });
          expect(decoded.functionName).toBe("balanceOf");
          expect(decoded.args).toEqual([ACCOUNT]);
          return encodeFunctionResult({
            abi: tandemTestUsdAbi,
            functionName: "balanceOf",
            result: 42n,
          });
        },
      }),
    });

    await expect(readBalance(client, TOKEN, ACCOUNT)).resolves.toBe(42n);
  });
});
