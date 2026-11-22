import type { Metadata } from "next";
import { Suspense } from "react";

import { BridgeView } from "../components/bridge-view";
import { TryPanel } from "../components/try-panel";

export const metadata: Metadata = {
  title: "Bridge",
  description: "Send test stablecoin tUSDC between Base Sepolia and Unichain Sepolia.",
};

export default function BridgePage() {
  return (
    <>
      <BridgeView />
      <Suspense fallback={<p className="pt-2 text-sm text-muted">Loading the start steps.</p>}>
        <TryPanel />
      </Suspense>
    </>
  );
}
