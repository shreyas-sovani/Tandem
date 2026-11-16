import { httpTransport } from "@tandem/sdk";
import { createConfig } from "wagmi";
import { injected } from "wagmi/connectors";

import { rpcUrls, walletChains } from "./network";

const [baseSepolia, unichainSepolia] = walletChains;

/**
 * Wallet config for the two bridge chains only.
 * Lasna is queried with a public client and is not a switch target.
 */
export const wagmiConfig = createConfig({
  chains: [baseSepolia, unichainSepolia],
  connectors: [injected()],
  ssr: true,
  transports: {
    [baseSepolia.id]: httpTransport(rpcUrls.baseSepolia),
    [unichainSepolia.id]: httpTransport(rpcUrls.unichainSepolia),
  },
});
