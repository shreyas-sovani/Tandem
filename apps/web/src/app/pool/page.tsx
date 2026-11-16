import type { Metadata } from "next";

import { PoolView } from "../../components/pool-view";

export const metadata: Metadata = {
  title: "Pool",
  description: "Pool, reserved, escrow, and target balances read from the Lasna hub.",
};

export default function PoolPage() {
  return <PoolView />;
}
