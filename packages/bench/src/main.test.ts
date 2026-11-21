import assert from "node:assert/strict";
import { describe, it } from "node:test";

import type { HealthReport } from "./health.js";
import { execute, type Dependencies } from "./main.js";

function capture(runHealth: Dependencies["runHealth"]): { deps: Dependencies; lines: string[] } {
  const lines: string[] = [];
  return {
    lines,
    deps: {
      write(line) {
        lines.push(line);
      },
      runHealth,
    },
  };
}

describe("cli", () => {
  it("passes --force-fail through and returns the health exit code", async () => {
    const { deps, lines } = capture(async ({ forceFail }) => {
      const report: HealthReport = {
        exitCode: forceFail ? 1 : 0,
        text: forceFail ? "bench health\nFAIL FORCED FAILURE (--force-fail)" : "OK",
        failures: forceFail ? ["FORCED FAILURE (--force-fail)"] : [],
      };
      return report;
    });
    const code = await execute(["health", "--force-fail"], deps);
    assert.equal(code, 1);
    assert.match(lines.join("\n"), /FORCED FAILURE \(--force-fail\)/);
  });

  it("rejects an unknown health flag before any chain read", async () => {
    let called = false;
    const { deps, lines } = capture(async () => {
      called = true;
      return { exitCode: 0, text: "OK", failures: [] };
    });
    const code = await execute(["health", "--force"], deps);
    assert.equal(code, 1);
    assert.equal(called, false);
    assert.match(lines.join("\n"), /unknown argument --force/);
  });

  it("keeps unimplemented commands on exit code 0", async () => {
    const { deps, lines } = capture(async () => ({ exitCode: 1, text: "no", failures: ["no"] }));
    for (const command of ["queue-demo", "refund-demo", "summarize", "verify-loop", "cctp"]) {
      const code = await execute([command], deps);
      assert.equal(code, 0);
    }
    assert.match(lines.join("\n"), /not implemented yet/);
  });

  it("rejects a run that is missing its flags before any chain call", async () => {
    const { deps, lines } = capture(async () => ({ exitCode: 0, text: "no", failures: [] }));
    const code = await execute(["run"], deps);
    assert.equal(code, 1);
    assert.match(lines.join("\n"), /missing --direction/);
  });

  it("still prints a forced failure when the run throws", async () => {
    const { deps, lines } = capture(async () => {
      throw new Error("lasna eth_chainId failed: HTTP 500");
    });
    const code = await execute(["health", "--force-fail"], deps);
    assert.equal(code, 1);
    const text = lines.join("\n");
    assert.match(text, /HTTP 500/);
    assert.match(text, /FAIL FORCED FAILURE \(--force-fail\)/);
  });
});
