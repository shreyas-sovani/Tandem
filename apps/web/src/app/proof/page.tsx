import type { Metadata } from "next";

import { ProofView } from "../../components/proof-view";

export const metadata: Metadata = {
  title: "Proof",
  description:
    "Follow Tandem transfers from the source chain through Lasna to the destination, and see published testnet results.",
};

export default function ProofPage() {
  return <ProofView />;
}
