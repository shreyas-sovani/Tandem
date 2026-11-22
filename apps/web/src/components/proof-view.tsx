const stages = [
  {
    key: "source",
    label: "Source",
    network: "Base Sepolia or Unichain Sepolia",
    detail: "The source transaction submits the tUSDC transfer.",
  },
  {
    key: "hub",
    label: "Hub",
    network: "Lasna",
    detail: "A Reactive contract on Lasna settles the transfer.",
  },
  {
    key: "destination",
    label: "Destination",
    network: "Unichain Sepolia or Base Sepolia",
    detail: "The destination transaction fills the transfer on the other chain.",
  },
] as const;

export function ProofView() {
  return (
    <article>
      <section
        className="hero grid items-center py-7 sm:py-16 lg:min-h-[calc(100svh-5rem)]"
        data-enter
        aria-labelledby="proof-title"
      >
        <div className="w-full">
          <div data-moment="liquid-type">
            <h1
              id="proof-title"
              className="mo-lt__type font-display text-4xl font-bold tracking-tight text-ink sm:text-6xl"
            >
              Transfer proof
            </h1>
            <p className="mt-4 max-w-xl text-base text-muted sm:text-lg">
              Follow a tUSDC transfer from the source transaction through Lasna to the destination
              fill.
            </p>
          </div>

          <ol className="mt-6 grid sm:mt-8 md:grid-cols-3" aria-label="Transfer stages">
            {stages.map((stage) => (
              <li
                key={stage.key}
                className="relative ml-1.5 min-w-0 border-l border-tide pb-4 pl-5 last:border-transparent last:pb-0 md:ml-0 md:border-l-0 md:border-t md:pb-0 md:pl-0 md:pr-4 md:pt-6 md:last:pr-0"
              >
                <span
                  className="absolute -left-1.5 top-0 block size-3 rounded-full border-2 border-tide bg-ground md:-top-1.5 md:left-0"
                  aria-hidden="true"
                />
                <div className="h-full border border-line bg-card p-4 sm:p-6">
                  <h2 className="font-display text-xl font-semibold text-ink">{stage.label}</h2>
                  <p className="mt-2 text-sm font-semibold text-tide">{stage.network}</p>
                  <p className="mt-3 text-sm leading-relaxed text-muted">{stage.detail}</p>
                </div>
              </li>
            ))}
          </ol>
        </div>
      </section>

      <section className="border border-line bg-card p-5 sm:p-8" aria-labelledby="proof-results">
        <h2
          id="proof-results"
          className="font-display text-2xl font-semibold tracking-tight text-ink"
        >
          Published results
        </h2>
        <p className="mt-4 border-l-2 border-tide bg-ground px-4 py-3 font-medium text-ink">
          No results are published yet.
        </p>
        <p className="mt-4 max-w-2xl text-sm leading-relaxed text-muted">
          Published runs will include transfer counts, median and 95th percentile latency, and
          success rates by direction. Each transfer will link to the source transaction, the Lasna
          settlement, and the destination fill in their respective block explorers.
        </p>
      </section>
    </article>
  );
}
