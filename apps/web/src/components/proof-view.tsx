export function ProofView() {
  return (
    <article className="pt-2">
      <p className="font-mono text-[0.65rem] uppercase tracking-[0.18em] text-hub">Proof</p>
      <h1 className="mt-2 font-display text-4xl font-bold tracking-tight text-ink">Measured loops</h1>
      <p className="mt-3 max-w-2xl text-muted">
        This page stays readable with no wallet. Counts and latencies appear after the bench publishes them.
        Nothing here is a measured result yet.
      </p>
      <div className="mt-8 overflow-x-auto rounded-sm border border-line">
        <table className="w-full min-w-[36rem] border-collapse text-left text-sm">
          <caption className="border-b border-line bg-card px-4 py-3 text-left font-display text-xl text-ink">
            Summary
          </caption>
          <thead className="bg-card font-mono text-[0.65rem] uppercase tracking-[0.14em] text-muted">
            <tr>
              <th className="px-4 py-2 font-medium">Mode</th>
              <th className="px-4 py-2 font-medium">Direction</th>
              <th className="px-4 py-2 font-medium">n</th>
              <th className="px-4 py-2 font-medium">p50</th>
              <th className="px-4 py-2 font-medium">p95</th>
              <th className="px-4 py-2 font-medium">Success</th>
            </tr>
          </thead>
          <tbody>
            <tr>
              <td className="px-4 py-6 text-muted" colSpan={6}>
                No results are published yet.
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <section className="mt-6 max-w-2xl">
        <h2 className="font-display text-2xl text-ink">What a loop will show</h2>
        <ul className="mt-3 list-disc space-y-2 pl-5 text-sm text-muted">
          <li>The source transaction on Base Sepolia or Unichain Sepolia.</li>
          <li>The hub transaction on Lasna.</li>
          <li>The destination fill, each with its explorer link.</li>
        </ul>
      </section>
    </article>
  );
}
