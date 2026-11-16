import type { Metadata } from "next";

import { BridgeView } from "../components/bridge-view";

export const metadata: Metadata = {
  title: "Bridge",
  description: "Send test stablecoin tUSDC between Base Sepolia and Unichain Sepolia.",
};

export default function BridgePage() {
  return <BridgeView />;
}
