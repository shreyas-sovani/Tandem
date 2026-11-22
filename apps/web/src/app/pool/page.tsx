import type { Metadata } from "next";

import { PoolView } from "../../components/pool-view";

export const metadata: Metadata = {
  title: "Pool",
  description:
    "Compare tUSDC liquidity on Base Sepolia and Unichain Sepolia, explore fees, and preview a liquidity deposit.",
};

export default function PoolPage() {
  return <PoolView />;
}
