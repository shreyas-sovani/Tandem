import { loadDeployments } from "@tandem/sdk";

import { parseRunArgs, parseSetupArgs } from "./args.js";
import { realNow, realSleep, runCampaign, runSetup } from "./campaign.js";
import { loadBenchPrivateKeys, loadRpcUrls, loadWsUrls } from "./env.js";
import { FORCED_FAILURE, runHealth, type HealthReport } from "./health.js";
import { createLiveTransport } from "./live.js";
import {
  FILL_HTTP_POLL_MS,
  HUB_POLL_MS,
  RUN_TIMEOUT_MS,
  dryRunRecordsPath,
  liveRecordsPath,
  readBenchVersion,
  redactSecrets,
} from "./record.js";
import { liveIo } from "./rpc.js";
import { createStubTransport, type Address } from "./transport.js";

export type Dependencies = {
  write(line: string): void;
  runHealth(options: { forceFail: boolean }): Promise<HealthReport>;
  runSetup?: (options: { dryRun: boolean }) => Promise<number>;
  runBench?: (options: { dryRun: boolean }) => Promise<number>;
};

const STUB_WALLETS = [
  "0x1111111111111111111111111111111111111111",
  "0x2222222222222222222222222222222222222222",
] as const satisfies readonly Address[];

export async function execute(
  argv: readonly string[],
  deps: Dependencies = liveDependencies(),
): Promise<number> {
  const command = argv[0] ?? "help";
  if (command === "health") return runHealthCommand(argv.slice(1), deps);
  if (command === "setup") return runSetupCommand(argv.slice(1), deps);
  if (command === "run") return runBenchCommand(argv.slice(1), deps);
  deps.write(`@tandem/bench: '${command}' is not implemented yet`);
  return 0;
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

async function runHealthCommand(args: readonly string[], deps: Dependencies): Promise<number> {
  const parsed = parseHealthArgs(args);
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

async function runSetupCommand(args: readonly string[], deps: Dependencies): Promise<number> {
  const parsed = parseSetupArgs(args);
  if ("error" in parsed) {
    deps.write(parsed.error);
    return 1;
  }
  if (deps.runSetup) return deps.runSetup(parsed);
  return parsed.dryRun ? setupDry(deps.write) : setupLive(deps.write);
}

async function runBenchCommand(args: readonly string[], deps: Dependencies): Promise<number> {
  const parsed = parseRunArgs(args);
  if ("error" in parsed) {
    deps.write(parsed.error);
    return 1;
  }
  if (deps.runBench) return deps.runBench({ dryRun: parsed.dryRun });
  try {
    return parsed.dryRun ? await benchDry(parsed, deps.write) : await benchLive(parsed, deps.write);
  } catch (error) {
    const message = error instanceof Error && error.message.trim() !== "" ? error.message : "run failed";
    deps.write(`bench run failed: ${message}`);
    return 1;
  }
}

async function setupDry(write: (line: string) => void): Promise<number> {
  write("dry-run: stub transport, no public broadcast");
  const transport = createStubTransport({ faucet: "cooldown" });
  try {
    return await runSetup({
      wallets: STUB_WALLETS,
      transport,
      ...clock(write, []),
    });
  } finally {
    await transport.close();
  }
}

async function setupLive(write: (line: string) => void): Promise<number> {
  const live = openLive();
  try {
    return await runSetup({
      wallets: live.wallets,
      transport: live.transport,
      ...clock(write, live.secrets),
    });
  } finally {
    await live.transport.close();
  }
}

async function benchDry(
  parsed: Exclude<ReturnType<typeof parseRunArgs>, { error: string }>,
  write: (line: string) => void,
): Promise<number> {
  write("dry-run: stub transport, no public broadcast");
  const transport = createStubTransport();
  const deployments = loadDeployments();
  try {
    const summary = await runCampaign({
      direction: parsed.direction,
      count: parsed.count,
      amount: parsed.amount,
      tier: parsed.tier,
      intervalMs: parsed.intervalMs,
      timeoutMs: RUN_TIMEOUT_MS,
      hubPollMs: HUB_POLL_MS,
      fillPollMs: FILL_HTTP_POLL_MS,
      wallets: STUB_WALLETS,
      instantCap: BigInt(deployments.hubParams.instantCap),
      minOrder: BigInt(deployments.hubParams.minOrder),
      maxOrder: BigInt(deployments.hubParams.maxOrder),
      transport,
      recordsPath: dryRunRecordsPath(),
      benchVersion: readBenchVersion(),
      ...clock(write, []),
    });
    return summary.exitCode;
  } finally {
    await transport.close();
  }
}

async function benchLive(
  parsed: Exclude<ReturnType<typeof parseRunArgs>, { error: string }>,
  write: (line: string) => void,
): Promise<number> {
  const live = openLive();
  const deployments = loadDeployments();
  try {
    const summary = await runCampaign({
      direction: parsed.direction,
      count: parsed.count,
      amount: parsed.amount,
      tier: parsed.tier,
      intervalMs: parsed.intervalMs,
      timeoutMs: RUN_TIMEOUT_MS,
      hubPollMs: HUB_POLL_MS,
      fillPollMs: FILL_HTTP_POLL_MS,
      wallets: live.wallets,
      instantCap: BigInt(deployments.hubParams.instantCap),
      minOrder: BigInt(deployments.hubParams.minOrder),
      maxOrder: BigInt(deployments.hubParams.maxOrder),
      transport: live.transport,
      recordsPath: liveRecordsPath(),
      benchVersion: readBenchVersion(),
      ...clock(write, live.secrets),
    });
    return summary.exitCode;
  } finally {
    await live.transport.close();
  }
}

function openLive(): ReturnType<typeof createLiveTransport> & { secrets: readonly string[] } {
  const keys = loadBenchPrivateKeys();
  const rpc = loadRpcUrls();
  const ws = loadWsUrls();
  const opened = createLiveTransport({
    rpc,
    ws,
    keys,
    deployments: loadDeployments(),
  });
  return {
    ...opened,
    secrets: [...keys, rpc.lasna, rpc.base, rpc.unichain, ws.base, ws.unichain],
  };
}

function clock(write: (line: string) => void, secrets: readonly string[]) {
  return {
    now: realNow,
    sleep: realSleep,
    write,
    redact: (message: string) => redactSecrets(message, secrets),
  };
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
