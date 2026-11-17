import type { Metadata } from "next";

import { PoolView } from "../../components/pool-view";

export const metadata: Metadata = {
  title: "Pool",
  description: "Pool, reserved, escrow, and target balances, the fee curve, and LP shares.",
};

export default function PoolPage() {
  return <PoolView />;
}
