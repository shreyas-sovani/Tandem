import type { Metadata } from "next";

import { ProofView } from "../../components/proof-view";

export const metadata: Metadata = {
  title: "Proof",
  description: "Measured Tandem loops. Readable with no wallet.",
};

export default function ProofPage() {
  return <ProofView />;
}
