import { loadDeployments } from "@tandem/sdk";

import { loadRpcUrls } from "./env.js";
import { FORCED_FAILURE, runHealth, type HealthReport } from "./health.js";
import { liveIo } from "./rpc.js";

export type Dependencies = {
  write(line: string): void;
  runHealth(options: { forceFail: boolean }): Promise<HealthReport>;
};

export async function execute(
  argv: readonly string[],
  deps: Dependencies = liveDependencies(),
): Promise<number> {
  const command = argv[0] ?? "help";
  if (command !== "health") {
    deps.write(`@tandem/bench: '${command}' is not implemented yet`);
    return 0;
  }
  const parsed = parseHealthArgs(argv.slice(1));
  if ("error" in parsed) {
    deps.write(`bench health: ${parsed.error}`);
    return 1;
  }
  try {
    const report = await deps.runHealth({ forceFail: parsed.forceFail });
    deps.write(report.text);
    return report.exitCode;
  } catch (error) {
    const message =
      error instanceof Error && error.message.trim() !== "" ? error.message : "health check failed";
    deps.write(`bench health failed: ${message}`);
    if (parsed.forceFail) deps.write(`FAIL ${FORCED_FAILURE}`);
    return 1;
  }
}

export function parseHealthArgs(
  args: readonly string[],
): { forceFail: boolean } | { error: string } {
  let forceFail = false;
  for (const arg of args) {
    if (arg === "--force-fail") {
      forceFail = true;
      continue;
    }
    return { error: `unknown argument ${arg}` };
  }
  return { forceFail };
}

function liveDependencies(): Dependencies {
  return {
    write(line) {
      console.log(line);
    },
    runHealth({ forceFail }) {
      const urls = loadRpcUrls();
      return runHealth({
        deployments: loadDeployments(),
        io: liveIo(urls),
        forceFail,
      });
    },
  };
}
