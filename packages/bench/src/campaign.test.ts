import assert from "node:assert/strict";
import { existsSync, readFileSync, statSync } from "node:fs";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, it } from "node:test";

import { execute } from "./main.js";
import { runCampaign, runSetup } from "./campaign.js";
import { assertTierAmount, RUN_TIMEOUT_MS, liveRecordsPath, redactSecrets, validateRunJsonl } from "./record.js";
import { createStubTransport, type Address } from "./transport.js";

const WALLETS = [
  "0x1111111111111111111111111111111111111111",
  "0x2222222222222222222222222222222222222222",
] as const satisfies readonly Address[];

describe("run campaign", () => {
  it("alternates directions, keeps the deadline and fee, and validates every leg", async () => {
    const clock = { t: 5_000_000 };
    const sleeps: number[] = [];
    const lines: string[] = [];
    const dir = mkdtempSync(join(tmpdir(), "tandem-bench-"));
    const recordsPath = join(dir, "runs.jsonl");
    const transport = createStubTransport({ now: () => clock.t });
    const summary = await runCampaign({
      direction: "both",
      count: 4,
      amount: 1_000_000n,
      tier: "instant",
      intervalMs: 3000,
      timeoutMs: 120_000,
      hubPollMs: 250,
      fillPollMs: 1_000,
      wallets: WALLETS,
      instantCap: 25_000_000n,
      minOrder: 1_000_000n,
      maxOrder: 200_000_000n,
      transport,
      recordsPath,
      benchVersion: "0.0.0",
      now: () => clock.t,
      sleep: async (ms) => {
        sleeps.push(ms);
        clock.t += ms;
      },
      write: (line) => lines.push(line),
      redact: (message) => message,
    });

    assert.equal(summary.exitCode, 0);
    assert.deepEqual(
      summary.records.map((record) => record.direction),
      ["84532->1301", "1301->84532", "84532->1301", "1301->84532"],
    );
    assert.deepEqual(
      transport.bridgeCalls.map((call) => call.account),
      [WALLETS[0], WALLETS[1], WALLETS[0], WALLETS[1]],
    );
    for (const call of transport.bridgeCalls) {
      assert.equal(call.recipient, call.account);
      assert.equal(call.maxFeeBps, 100);
      assert.equal(call.deadline, 1_700_000_000n + 1200n);
      assert.equal(call.amount, 1_000_000n);
    }
    assert.equal(transport.watchCalls, 4);
    assert.equal(transport.pokeCalls.length, 0);
    assert.deepEqual(sleeps, [3000, 3000, 3000]);
    for (const record of summary.records) {
      assert.equal(record.outcome, "filled");
      assert.equal(record.legs.chainClockTotalMs, 2_500);
      assert.equal(record.legs.srcToHubMs, 1_000);
      assert.equal(record.legs.hubToDstMs, 1_500);
      assert.equal(record.legs.observerTotalMs, 150);
      assert.equal(record.legs.userPerceivedMs, 250);
      assert.equal(record.mode, "instant");
      assert.ok(record.hub.some((entry) => entry.event === "OrderFillObserved"));
    }
    assert.deepEqual(validateRunJsonl(readFileSync(recordsPath, "utf8")), []);
    assert.match(lines.join("\n"), /filled 84532->1301 2, filled 1301->84532 2/);
  });

  it("records a timeout and a pre-submit error instead of dropping them", async () => {
    const clock = { t: 0 };
    const dir = mkdtempSync(join(tmpdir(), "tandem-bench-"));
    const recordsPath = join(dir, "runs.jsonl");
    const timeoutTransport = createStubTransport({ now: () => clock.t, fill: "never" });
    const timeout = await runCampaign({
      direction: "84532-1301",
      count: 1,
      amount: 1_000_000n,
      tier: "instant",
      intervalMs: 0,
      timeoutMs: 100,
      hubPollMs: 40,
      fillPollMs: 1_000,
      wallets: WALLETS,
      instantCap: 25_000_000n,
      minOrder: 1_000_000n,
      maxOrder: 200_000_000n,
      transport: timeoutTransport,
      recordsPath,
      benchVersion: "0.0.0",
      now: () => clock.t,
      sleep: async (ms) => {
        clock.t += ms;
      },
      write: () => {},
      redact: (message) => message,
    });
    assert.equal(timeout.exitCode, 0);
    assert.equal(timeout.records[0]?.outcome, "timeout");
    assert.equal(timeout.records[0]?.legs.userPerceivedMs, undefined);
    assert.equal(timeout.records[0]?.legs.srcToHubMs, 1_000);
    assert.equal(timeoutTransport.pokeCalls.length, 1);
    assert.match(timeout.records[0]?.error ?? "", /poke 0x/);

    const failTransport = createStubTransport({ failBridges: [1] });
    const failed = await runCampaign({
      direction: "both",
      count: 2,
      amount: 1_000_000n,
      tier: "instant",
      intervalMs: 0,
      timeoutMs: 100,
      hubPollMs: 250,
      fillPollMs: 1_000,
      wallets: WALLETS,
      instantCap: 25_000_000n,
      minOrder: 1_000_000n,
      maxOrder: 200_000_000n,
      transport: failTransport,
      recordsPath: join(dir, "failed.jsonl"),
      benchVersion: "0.0.0",
      now: () => 10,
      sleep: async () => {},
      write: () => {},
      redact: (message) => message,
    });
    assert.equal(failed.records.length, 2);
    assert.equal(failed.records[0]?.outcome, "error");
    assert.equal(failed.records[0]?.src, undefined);
    assert.equal(failed.records[1]?.outcome, "filled");
    assert.deepEqual(validateRunJsonl(readFileSync(join(dir, "failed.jsonl"), "utf8")), []);
  });

  it("rejects a tier that does not match instantCap", () => {
    assert.doesNotThrow(() =>
      assertTierAmount("instant", 1_000_000n, {
        minOrder: 1_000_000n,
        maxOrder: 200_000_000n,
        instantCap: 25_000_000n,
      }),
    );
    assert.doesNotThrow(() =>
      assertTierAmount("instant", 25_000_000n, {
        minOrder: 1_000_000n,
        maxOrder: 200_000_000n,
        instantCap: 25_000_000n,
      }),
    );
    assert.throws(
      () =>
        assertTierAmount("instant", 25_000_001n, {
          minOrder: 1_000_000n,
          maxOrder: 200_000_000n,
          instantCap: 25_000_000n,
        }),
      /exceeds instantCap/,
    );
    assert.throws(
      () =>
        assertTierAmount("verified", 25_000_000n, {
          minOrder: 1_000_000n,
          maxOrder: 200_000_000n,
          instantCap: 25_000_000n,
        }),
      /must exceed instantCap/,
    );
    assert.equal(RUN_TIMEOUT_MS, 120_000);
  });
});

describe("setup", () => {
  it("continues when the faucet is on cooldown and still approves", async () => {
    const lines: string[] = [];
    const code = await runSetup({
      wallets: WALLETS,
      transport: createStubTransport({ faucet: "cooldown" }),
      now: () => 0,
      sleep: async () => {},
      write: (line) => lines.push(line),
      redact: (message) => message,
    });
    const text = lines.join("\n");
    assert.equal(code, 0);
    assert.match(text, /faucet cooldown 1200s/);
    assert.match(text, /84532 base-sepolia/);
    assert.match(text, /1301 unichain-sepolia/);
    assert.match(text, new RegExp(WALLETS[0]));
    assert.match(text, new RegExp(WALLETS[1]));
    assert.match(text, /tUSDC 100000000/);
    assert.match(text, /0\.02 ETH/);
    assert.match(text, /allowance max/);
  });

  it("reports an approval failure without skipping the other wallet", async () => {
    const lines: string[] = [];
    const code = await runSetup({
      wallets: WALLETS,
      transport: createStubTransport({ failApprove: true }),
      now: () => 0,
      sleep: async () => {},
      write: (line) => lines.push(line),
      redact: (message) => message,
    });
    const text = lines.join("\n");
    assert.equal(code, 1);
    assert.match(text, /approve failed: approve reverted/);
    assert.match(text, new RegExp(WALLETS[1]));
  });
});

describe("dry-run command", () => {
  it("uses the stub path and does not broadcast or touch results/runs.jsonl", async () => {
    const live = liveRecordsPath();
    const before = existsSync(live) ? statSync(live).mtimeMs : null;
    const originalFetch = globalThis.fetch;
    const originalSocket = globalThis.WebSocket;
    let fetches = 0;
    let sockets = 0;
    globalThis.fetch = (() => {
      fetches += 1;
      throw new Error("public fetch");
    }) as typeof fetch;
    globalThis.WebSocket = class {
      constructor() {
        sockets += 1;
        throw new Error("public websocket");
      }
    } as unknown as typeof WebSocket;
    const lines: string[] = [];
    try {
      const code = await execute(
        ["run", "--direction", "both", "--count", "2", "--amount", "1000000", "--tier", "instant", "--interval-ms", "0", "--dry-run"],
        {
          write: (line) => lines.push(line),
          runHealth: async () => ({ exitCode: 1, text: "no", failures: ["no"] }),
        },
      );
      assert.equal(code, 0);
    } finally {
      globalThis.fetch = originalFetch;
      globalThis.WebSocket = originalSocket;
    }
    const text = lines.join("\n");
    assert.equal(fetches, 0);
    assert.equal(sockets, 0);
    assert.match(text, /dry-run: stub transport, no public broadcast/);
    assert.match(text, /fill via ws/);
    assert.match(text, /filled 84532->1301 1, filled 1301->84532 1/);
    const after = existsSync(live) ? statSync(live).mtimeMs : null;
    assert.equal(after, before);
    const path = text.match(/-> (.+)/)?.[1];
    assert.ok(path);
    assert.equal(path.startsWith(tmpdir()), true);
    assert.deepEqual(validateRunJsonl(readFileSync(path, "utf8")), []);
  });

  it("dry-run setup does not broadcast", async () => {
    const originalFetch = globalThis.fetch;
    let fetches = 0;
    globalThis.fetch = (() => {
      fetches += 1;
      throw new Error("public fetch");
    }) as typeof fetch;
    const lines: string[] = [];
    try {
      const code = await execute(["setup", "--dry-run"], {
        write: (line) => lines.push(line),
        runHealth: async () => ({ exitCode: 1, text: "no", failures: ["no"] }),
      });
      assert.equal(code, 0);
    } finally {
      globalThis.fetch = originalFetch;
    }
    assert.equal(fetches, 0);
    assert.match(lines.join("\n"), /faucet cooldown/);
  });
});

describe("redaction", () => {
  it("removes a key and its bare hex from messages", () => {
    const secret = `0x${"11".repeat(32)}`;
    const text = redactSecrets(`sign ${secret} bare ${secret.slice(2)}`, [secret]);
    assert.equal(text.includes(secret), false);
    assert.equal(text.includes(secret.slice(2)), false);
    assert.match(text, /\[redacted\]/);
  });
});
