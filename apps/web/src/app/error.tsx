"use client";

export default function AppError({ reset }: { error: Error & { digest?: string }; reset: () => void }) {
  return (
    <section className="mx-auto max-w-3xl px-4 py-16">
      <h1 className="font-display text-3xl text-ink">This page hit an error</h1>
      <p className="mt-3 text-muted">The desk could not finish rendering.</p>
      <button
        type="button"
        className="mt-6 inline-flex min-h-11 items-center rounded-sm border border-ink bg-ink px-3 py-2 text-sm text-paper"
        onClick={() => reset()}
      >
        Try again
      </button>
    </section>
  );
}
