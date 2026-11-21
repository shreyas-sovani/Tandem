import type { RunRecord } from "@tandem/sdk";

/**
 * Hub events emitted when Lasna observes a destination fill. They are after the
 * fill, so they are not the "last relevant" hub block for `hubToDstMs` (PRD §17).
 */
const AFTER_DESTINATION = new Set(["OrderFillObserved", "OrderRefundObserved"]);

export type LegHub = {
  blockTimestampMs: number;
  event?: string;
};

export type LegInput = {
  mode: RunRecord["mode"];
  submittedAtMs: number;
  src: { blockTimestampMs: number; observedAtMs: number };
  hub: readonly LegHub[];
  dst?: { blockTimestampMs: number; observedAtMs: number };
  trigger?: { blockTimestampMs: number };
};

/**
 * Last hub timestamp that belongs on the path into the destination.
 * `FillRequested` is that hop when it is present (including a resend).
 * A later `OrderFillObserved` is the hub learning about the fill, not the hop that caused it.
 */
export function lastRelevantHubMs(
  hub: readonly LegHub[],
  dstBlockTimestampMs: number,
): number | undefined {
  for (let index = hub.length - 1; index >= 0; index -= 1) {
    const entry = hub[index];
    if (entry?.event === "FillRequested") return entry.blockTimestampMs;
  }
  for (let index = hub.length - 1; index >= 0; index -= 1) {
    const entry = hub[index];
    if (entry === undefined) continue;
    if (entry.event !== undefined && AFTER_DESTINATION.has(entry.event)) continue;
    if (entry.blockTimestampMs <= dstBlockTimestampMs) return entry.blockTimestampMs;
  }
  return undefined;
}

/** PRD §12.4 / §17 leg definitions. Missing inputs omit that leg. Skew is kept. */
export function computeLegs(input: LegInput): RunRecord["legs"] {
  const legs: RunRecord["legs"] = {};
  const first = input.hub[0];
  if (first !== undefined) {
    legs.srcToHubMs = first.blockTimestampMs - input.src.blockTimestampMs;
  }
  if (input.dst === undefined) return legs;

  const origin =
    input.mode === "queue-settle" && input.trigger !== undefined
      ? input.trigger.blockTimestampMs
      : input.src.blockTimestampMs;
  legs.chainClockTotalMs = input.dst.blockTimestampMs - origin;
  legs.observerTotalMs = input.dst.observedAtMs - input.src.observedAtMs;
  legs.userPerceivedMs = input.dst.observedAtMs - input.submittedAtMs;

  const hubMs = lastRelevantHubMs(input.hub, input.dst.blockTimestampMs);
  if (hubMs !== undefined) legs.hubToDstMs = input.dst.blockTimestampMs - hubMs;
  return legs;
}
