import { defineChain, http, type Chain } from "viem";
import { baseSepolia, unichainSepolia } from "viem/chains";

/** Lasna JSON-RPC. Trailing slash matches the Reactive docs endpoint. */
const LASNA_RPC_URL = "https://lasna-rpc.rnk.dev/";
const LASNA_EXPLORER_URL = "https://lasna.reactscan.net";
const BASE_SEPOLIA_EXPLORER_URL = "https://sepolia.basescan.org";
const UNICHAIN_SEPOLIA_EXPLORER_URL = "https://sepolia.uniscan.xyz";

/**
 * Header required by the Base Sepolia public RPC, which returns HTTP 403
 * when `User-Agent` is absent (PRD T3).
 */
const TANDEM_USER_AGENT = "tandem";

export const lasna: Chain & { readonly id: 5318007 } = defineChain({
  id: 5318007,
  name: "Reactive Lasna",
  nativeCurrency: {
    name: "lREACT",
    symbol: "lREACT",
    decimals: 18,
  },
  rpcUrls: {
    default: { http: [LASNA_RPC_URL] },
  },
  blockExplorers: {
    default: { name: "Reactscan", url: LASNA_EXPLORER_URL },
  },
  testnet: true,
});

export { baseSepolia, unichainSepolia };

export const CHAIN_BY_ID: {
  readonly 5318007: Chain;
  readonly 84532: Chain;
  readonly 1301: Chain;
} = {
  5318007: lasna,
  84532: baseSepolia,
  1301: unichainSepolia,
};

const EXPLORER_BY_CHAIN_ID: Readonly<Record<number, string>> = {
  [lasna.id]: LASNA_EXPLORER_URL,
  [baseSepolia.id]: BASE_SEPOLIA_EXPLORER_URL,
  [unichainSepolia.id]: UNICHAIN_SEPOLIA_EXPLORER_URL,
};

function explorerOrigin(chainId: number): string {
  const origin = EXPLORER_BY_CHAIN_ID[chainId];
  if (origin === undefined) {
    throw new Error(`No block explorer for chain id ${chainId}`);
  }
  return origin;
}

export function explorerTx(chainId: number, hash: string): string {
  return `${explorerOrigin(chainId)}/tx/${hash}`;
}

export function explorerAddress(chainId: number, addr: string): string {
  return `${explorerOrigin(chainId)}/address/${addr}`;
}

/** HTTP transport that sends `User-Agent: tandem` on every JSON-RPC request. */
export function httpTransport(url: string) {
  return http(url, {
    fetchOptions: {
      headers: {
        "User-Agent": TANDEM_USER_AGENT,
      },
    },
  });
}
