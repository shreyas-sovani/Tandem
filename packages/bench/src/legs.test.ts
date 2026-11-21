import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { computeLegs } from "./legs.js";

const src = { blockTimestampMs: 1_000_000, observedAtMs: 5_000 };

describe("computeLegs", () => {
  it("computes every instant leg from source, hub, and destination clocks", () => {
    const legs = computeLegs({
      mode: "instant",
      submittedAtMs: 4_000,
      src,
      hub: [
        { event: "OrderAccepted", blockTimestampMs: 1_001_500 },
        { event: "FillRequested", blockTimestampMs: 1_001_500 },
      ],
      dst: { blockTimestampMs: 1_003_000, observedAtMs: 6_250 },
    });
    assert.deepEqual(legs, {
      srcToHubMs: 1_500,
      chainClockTotalMs: 3_000,
      hubToDstMs: 1_500,
      observerTotalMs: 1_250,
      userPerceivedMs: 2_250,
    });
  });

  it("uses the last FillRequested and ignores the post-fill hub observation", () => {
    const legs = computeLegs({
      mode: "verified",
      submittedAtMs: 0,
      src: { blockTimestampMs: 10_000, observedAtMs: 100 },
      hub: [
        { event: "OrderAccepted", blockTimestampMs: 11_000 },
        { event: "ConfirmRequested", blockTimestampMs: 11_000 },
        { event: "FillRequested", blockTimestampMs: 12_000 },
        { event: "FillRequested", blockTimestampMs: 13_000 },
        { event: "OrderFillObserved", blockTimestampMs: 16_000 },
      ],
      dst: { blockTimestampMs: 14_500, observedAtMs: 400 },
    });
    assert.equal(legs.srcToHubMs, 1_000);
    assert.equal(legs.hubToDstMs, 1_500);
    assert.equal(legs.chainClockTotalMs, 4_500);
    assert.equal(legs.observerTotalMs, 300);
    assert.equal(legs.userPerceivedMs, 400);
  });

  it("measures a queue-settle loop from the liquidity trigger", () => {
    const legs = computeLegs({
      mode: "queue-settle",
      submittedAtMs: 50,
      src: { blockTimestampMs: 1_000, observedAtMs: 10 },
      hub: [{ event: "FillRequested", blockTimestampMs: 5_000 }],
      trigger: { blockTimestampMs: 4_000 },
      dst: { blockTimestampMs: 5_250, observedAtMs: 80 },
    });
    assert.equal(legs.chainClockTotalMs, 1_250);
    assert.equal(legs.srcToHubMs, 4_000);
    assert.equal(legs.hubToDstMs, 250);
    assert.equal(legs.userPerceivedMs, 30);
    assert.equal(legs.observerTotalMs, 70);
  });

  it("keeps negative clock skew", () => {
    const legs = computeLegs({
      mode: "instant",
      submittedAtMs: 2_000,
      src: { blockTimestampMs: 5_000, observedAtMs: 100 },
      hub: [{ event: "FillRequested", blockTimestampMs: 4_000 }],
      dst: { blockTimestampMs: 4_500, observedAtMs: 90 },
    });
    assert.equal(legs.srcToHubMs, -1_000);
    assert.equal(legs.hubToDstMs, 500);
    assert.equal(legs.chainClockTotalMs, -500);
    assert.equal(legs.observerTotalMs, -10);
    assert.equal(legs.userPerceivedMs, -1_910);
  });

  it("omits destination legs when the run has no fill", () => {
    const legs = computeLegs({
      mode: "instant",
      submittedAtMs: 10,
      src: { blockTimestampMs: 100, observedAtMs: 20 },
      hub: [{ event: "OrderAccepted", blockTimestampMs: 250 }],
    });
    assert.deepEqual(legs, { srcToHubMs: 150 });
  });

  it("omits hub legs when Lasna has not been observed", () => {
    const legs = computeLegs({
      mode: "instant",
      submittedAtMs: 10,
      src: { blockTimestampMs: 100, observedAtMs: 20 },
      hub: [],
      dst: { blockTimestampMs: 400, observedAtMs: 50 },
    });
    assert.deepEqual(legs, {
      chainClockTotalMs: 300,
      observerTotalMs: 30,
      userPerceivedMs: 40,
    });
  });
});
