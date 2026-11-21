# BACKLOG — Tandem (Reactive Omni Buildathon, track "Every Second Counts")

| Field | Value |
|---|---|
| Version | **v2.0** (2026-11-16). Owner + sub-agents, in-place status tracking, hosted judge deliverable, tUSDC, minimal docs. |
| Source of truth | `PRD.md` v1.1. This file sequences and verifies the work and records live status. It never changes product or interface decisions (§2). |
| Hard external deadline | **2026-12-05 20:00 UTC** (DoraHacks) |
| Internal freeze / submit | Code freeze **2026-12-04 18:00 UTC**; submission **2026-12-05 12:00 UTC** |
| Last contract redeploy | **2026-11-30 23:59 UTC**. Evidence must come from the final deployment, and there are no redeploys during judging. |
| Final deliverable | A **public hosted app** that judges use on their own (faucet → bridge both directions → live timeline), kept live and funded until results are announced. |

**How this file is used.**

- The **owner agent** reads all of it and dispatches **sub-agents** (§4).
- Each sub-agent reads §3–§5, its own tasks in §9, and the PRD sections those tasks cite.
- **Progress is recorded right here.** Every task and checkpoint has a `Status` line that the working agent updates to PASS or FAIL with a reason (§4.4). There are no other status or handoff documents.

---

## Table of contents

1. [The final deliverable for judges](#1-the-final-deliverable-for-judges)
2. [Precedence and PRD reconciliation notes](#2-precedence-and-prd-reconciliation-notes)
3. [Documentation protocol (mandatory)](#3-documentation-protocol-mandatory)
4. [Team, workflow, and status recording](#4-team-workflow-and-status-recording)
5. [Paths, ownership, and frozen interfaces](#5-paths-ownership-and-frozen-interfaces)
6. [Dependencies and parallel execution plan](#6-dependencies-and-parallel-execution-plan)
7. [Checkpoints (with status)](#7-checkpoints-with-status)
8. [Metrics and thresholds](#8-metrics-and-thresholds)
9. [Task breakdown (with status)](#9-task-breakdown-with-status)
10. [Integration contracts between components](#10-integration-contracts-between-components)
11. [Failure handling and escalation](#11-failure-handling-and-escalation)
12. [Final acceptance checklist](#12-final-acceptance-checklist)
13. [Unresolved assumptions register](#13-unresolved-assumptions-register)
14. [Appendix: commands and dispatch template](#14-appendix-commands-and-dispatch-template)

---

## 1. The final deliverable for judges

The definition of done for the whole project is this list. Everything else exists to make it true.

1. **A public URL** (Vercel; `deployments/testnet.json` → `web.url`; first link in the README). On it, a judge with a wallet holding a little testnet ETH on Base Sepolia or Unichain Sepolia can:
   - click **"Get test tUSDC"** (in-app faucet; PRD §11.7);
   - bridge Base Sepolia ⇄ Unichain Sepolia in either direction;
   - watch the source tx, the Lasna hub reaction, and the destination payout appear with explorer links and a stopwatch;
   - try a large amount to see the Verified tier;
   - add liquidity and see shares credited.
2. **No wallet needed** for `/proof` (measured latency, recent loops with three explorer links each, verified addresses) and `/order/<id>` (any order's full timeline read from the hub on Lasna).
3. **Kept alive until results are announced.** Hub funded (≥ 150 lREACT at submission, alert below 20), spokes funded, ≥ 10,000 tUSDC liquidity per chain, and a scheduled health check (every 6 h) that opens a GitHub issue for HUMAN on any problem.
4. **Supporting evidence:** judge-first `README.md` with ≥ 5 full-loop tx triples and measured latency (n ≥ 100 per direction); verified contracts; public MIT repo; video under 3 minutes.

Product summary for orientation (PRD §1, §9):

```
Base Sepolia TandemSpoke ──events──▶ Lasna TandemHub (reactive: ledger · shares · fee · queue · state machine) ──callbacks──▶ Unichain Sepolia TandemSpoke
(and the reverse). tUSDC (TandemTestUSD) on both chains. Off-chain: packages/sdk · packages/bench · apps/web (hosted).
```

---

## 2. Precedence and PRD reconciliation notes

**Precedence** (highest first):

1. PRD §22 ADRs, for the decisions they record.
2. PRD §11 (contract specification, incl. §11.7 tUSDC).
3. PRD §10 (Reactive integration).
4. PRD §12, §15, §16, §17.
5. PRD §1–§9.
6. This backlog.

Sponsor documentation outranks the PRD **only on platform facts**. If they conflict, stop and escalate (§11).

**Reconciliation notes.** These clarify wording without changing behaviour. ADR-018…ADR-023 are already recorded in PRD §22.

| # | Item | Resolution |
|---|---|---|
| N1 | PRD §5 (A1) calls the CCTP rebalancer a "P1-gated spike" | P2 per §8.3 / ADR-009, and effectively out of scope with tUSDC (ADR-020). |
| N2 | PRD §5 (A4) and §9.2 mention an "order hash" | Superseded by the content-bound `orderId` (§11.3). No `orderHash` exists. |
| N3 | PRD §12.1 repo root `tandem/` | The repo root is **this workspace**. `PRD.md`, `BACKLOG.md`, `info.txt`, `reactivity_docs.md`, and `docs/omni/` stay where they are. |
| N4 | `bench summarize` outputs | Copies **both** `summary.json` and `runs.jsonl` into `apps/web/public/results/`. |
| N5 | Web stack versions | Current stable majors (ADR-019): Next.js 16.x, wagmi 3.x, viem 2.x (viem exports `unichainSepolia`, verified). |
| N6 | Browser access to the RPCs | CORS verified on Lasna, Base Sepolia, and Unichain Sepolia (2026-11-16). No backend. |
| N7 | `bench run` uses "pre-approved" wallets | F-1 adds `bench setup` (faucet claims or owner mint, approvals). |
| N8 | §11.6 per-operation gas numbers | **Targets.** The hard gate is H-INV-6 (worst-case `react()` ≤ 600,000 gas). `react(OrderOpened)` target is 600k (ADR-024), not 250k. |
| N9 | P1 contract features vs. immutable contracts | They ship only if included in the deployment that is final by Nov 30. Decision at CP2. |
| N10 | Default `maxDrainPerReact` | **1** (ADR-025), not 3. Range stays `[1,10]`. |

---

## 3. Documentation protocol (mandatory)

**Never rely on memory** for Reactive Network, Base, Circle, viem, wagmi, Next.js, Foundry, or OpenZeppelin APIs. Check the current documentation.

### 3.1 Sources

- **Sponsor docs:** local snapshot `docs/omni/` (from `Reactive-Network/documentation` @ `0ac3064f`). The index is `reactivity_docs.md`.
- **Freshness, rechecked 2026-11-17:** the live HEADs of `documentation` (`0ac3064f`) and `reactive-lib-omni` (`3ade0dcf`) still equal the pins; `system-smart-contracts` (`72710d2b`) and `reactive-test-lib` (`2ff9b2a6`) unchanged from the 2026-11-16 check.
- **Library docs:** use the Context7 MCP (`resolve-library-id` → `query-docs`) or the official sites.

| Topic | Local | Live / source |
|---|---|---|
| Reactive contracts, `subscribe`, `react()`, `LogRecord`, callbacks, CRON | `docs/omni/reactive-contracts.mdx`, `components/cron-table.js` | https://dev.reactive.network/reactive-contracts |
| Callback receivers, auth modifiers, deployment order | `docs/omni/callback-contracts.mdx` | https://dev.reactive.network/callback-contracts |
| Fees, debt, reserves, `depositTo`, `coverDebt`, gas limits | `docs/omni/economy.mdx` | https://dev.reactive.network/economy |
| Chain ids, callback proxies | `docs/omni/origins-and-destinations.mdx`, `components/origins-destinations-testnet-omni.js` | https://dev.reactive.network/origins-and-destinations |
| Lasna RPC, faucet | `docs/omni/reactive-mainnet.mdx` | https://dev.reactive.network/reactive-mainnet |
| `rnk_*` RPC | `docs/omni/rnk-rpc-methods.md` | https://dev.reactive.network/rnk-rpc-methods |
| Debugging | `docs/omni/debugging.md` | https://dev.reactive.network/debugging |
| Library source | `docs/omni/lib/Abstract*.sol`, `I*.sol` | https://github.com/Reactive-Network/reactive-lib-omni/tree/3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8 |
| Real system contract and proxy (harness fidelity) | — | https://github.com/Reactive-Network/system-smart-contracts/tree/72710d2b5f4e15e445da782aaef9f8bae59f4af9/src/omni |
| Base 200 ms blocks, BaseTime `timestampMs()` | — | https://docs.base.org/upgrades/denim/200ms-blocks |
| Circle USDC and CCTP (P1 benchmark only) | — | https://developers.circle.com/cctp/references/contract-addresses (+ `/required-block-confirmations`, `/concepts/fees`) |
| viem / wagmi / Next.js / Vercel / Foundry / OpenZeppelin 5.x | — | viem.sh, wagmi.sh, nextjs.org/docs, vercel.com/docs, getfoundry.sh, docs.openzeppelin.com/contracts/5.x |

### 3.2 Legacy or incorrect material — do not copy

- `docs/omni/lib/BasicDemo*.sol` and `basic-README.md`: legacy (`vm`, `vmOnly`, `emit Callback`, `rvmIdOnly`).
- `docs/omni/testing.md` and `reactive-test-lib`: legacy-only (wrong system address, deprecated events, wrong CRON topics). Use our harness (ADR-006).
- The `reactive-smart-contract-demos` repo and every `/legacy/` page.
- `economy.mdx` "Inspecting Callbacks": live records are on `0x0000000000000000000000000000000000fffFfF`, not `0x8888…` (PRD R14).

### 3.3 Verification duty

- When behaviour matters (addresses, gas, topics, proxy behaviour), verify it on-chain with `cast` and put the command plus its result in your status evidence.
- If live behaviour contradicts the docs or the PRD, live wins for implementation. Tell the owner, who updates the PRD.
- At the start of any Reactive-dependent task, run:

  ```bash
  git ls-remote https://github.com/Reactive-Network/documentation.git HEAD
  git ls-remote https://github.com/Reactive-Network/reactive-lib-omni.git HEAD
  ```

  If either no longer matches the pinned commit above, read what changed first.

---

## 4. Team, workflow, and status recording

### 4.1 Roles (PRD §19.1, ADR-021)

| Role | Responsibility | Tasks |
|---|---|---|
| **OWNER** (one agent) | Orchestrates: dispatches sub-agents; owns frozen interfaces and root config; re-verifies every task; makes one commit per task; signs off checkpoints; writes `README.md`, `OPERATIONS.md`, and the video script; keeps PRD §21/§22 current | W0-*, H-2, H-3 (script), H-5, H-6, checkpoints |
| **SA-CONTRACTS** | Spoke, hub, fee/share math, tUSDC token. May run as **two instances** at once (spoke and token vs. hub and math), because they touch disjoint files. | TK-1, A-*, B-1..B-6, B-8, B-9 |
| **SA-QA** | Omni harness and test doubles; spec-first hub tests (written independently of SA-CONTRACTS); invariants; gas | C-*, QA-1, B-7 |
| **SA-OPS** | Spikes, deployment scripts and deployments, verification, gas calibration, scheduled health workflow | SPK-1, SPK-3, D-* |
| **SA-APP** | SDK and bench (incl. health command and CCTP benchmark) | SPK-2, E-*, F-* |
| **SA-WEB** | Hosted web app, judge self-serve panel, Vercel deployment | G-* |
| **SA-REVIEW** | Security review, conformance, reproducibility, judge dry run. **A fresh instance each time; never reviews code it wrote.** | R-* |
| **HUMAN** (project owner) | Faucets with captchas, wallets, Telegram, GitHub/Vercel accounts, the J0 run with a real browser wallet, video recording, submission, top-ups during judging | OPS-*, H-3 (recording), H-4 |

**Concurrency:** at most **4 sub-agents running at once**. The owner picks them from the current wave (§6.2), prioritising the critical path.

### 4.2 Shared-workspace rules (all sub-agents)

1. **One workspace, branch `main`, no worktrees.** Sub-agents **never** run state-changing git commands (`commit`, `checkout`, `reset`, `stash`, `rebase`, `pull`). Only the OWNER does.
2. **Edit only your role's paths (§5.1)** plus **your own tasks' `Status` lines in this file.** Change a status line with an exact-match replace of that one line, plus its indented evidence bullets if any. Never rewrite, reformat, or reorder `BACKLOG.md`.
3. **Avoid build collisions.**
   - Foundry: use per-role output dirs, e.g. `forge test --out out-qa --cache-path cache-qa` (both patterns are git-ignored).
   - Web dev server: SA-WEB uses port 3000; anyone else needing a dev server uses 3001+.
4. **Dependencies:** sub-agents do not add npm packages or git submodules themselves. They request them in their report, and the OWNER adds them so the lockfile stays consistent.
5. **Frozen interfaces (§5.2)** change only via the OWNER (an interface change request in your report; the OWNER records an ADR in PRD §22).
6. **Never weaken someone else's tests** to make your code pass. If you think a test is wrong, report it; SA-QA and the OWNER decide.
7. **Secrets:**
   - Never commit `.env` or keys.
   - Only SA-OPS and HUMAN use `DEPLOYER_PRIVATE_KEY`; only SA-APP uses `BENCH_PRIVATE_KEYS`.
   - One writer per key at a time (no nonce collisions). The OWNER schedules key use.

### 4.3 Owner loop (per task)

1. **Dispatch.** Use the template in §14.2: role, task IDs, PRD sections, owned paths, verification commands.
2. **Receive the report.** The sub-agent has updated its status line(s) and returns a short report: files changed, evidence, deviations, blockers, interface change requests.
3. **Re-verify.** Re-run the task's Verify commands (at minimum the tests and builds; for live tasks, open the tx links).
4. **If verification holds:**
   - append `· owner-verified <date> <short-sha>` to the status line;
   - commit with message `<TASK-ID>: <summary>` (Conventional-Commit prefix allowed). One commit per task (two at most), small and incremental: commit history is evidence that the project was built during the event.
5. **If verification fails:** change the status to `FAIL` with the reason, then re-dispatch or fix.
6. **At each checkpoint:** evaluate the exit conditions (§7), update the checkpoint status line, and run the slip protocol (§11.3) on failure.

### 4.4 Status line format (the only progress record)

Every task and checkpoint carries exactly one status line, initially:

```
- [ ] **Status:** TODO
```

The working agent updates it to one of:

```
- [ ] **Status:** IN PROGRESS — SA-QA — started 2026-11-17
- [x] **Status:** PASS — SA-QA — 2026-11-18 — <one-line reason: what was proven> — evidence: <tests "142 passed, 0 failed" | tx links | URL>
- [ ] **Status:** FAIL — SA-OPS — 2026-11-22 — <one-line reason it failed> — next: <planned action or blocker>
- [ ] **Status:** BLOCKED — SA-WEB — <what it is waiting for (task ID / human action)>
- [ ] **Status:** DROPPED — OWNER — <reason; ADR if scope change>
```

- **PASS** requires every Success criterion met **and** the Verify steps actually executed. "Compiles" is not PASS.
- The OWNER appends `· owner-verified <date> <sha>` after re-verifying. A task counts as Done only once it carries both PASS and owner-verified.
- If more detail is unavoidable (spike findings, review findings), add up to ~8 indented bullets under the status line. Nothing longer, and no separate files.
- **Never** mark PASS to unblock others, and never delete a FAIL history line: when retrying, replace the line and keep the previous reason as `(prev FAIL: …)`.

### 4.5 Execution rules for every agent

1. Read your task, the PRD sections it cites, and the docs in §3 before writing code.
2. Inspect the existing code and tests in the paths you will touch.
3. Use engineering judgement for internals (structure, helpers, gas tricks, libraries in off-chain code, test organisation). Every externally visible behaviour must match the PRD exactly: signatures, events, storage semantics, state transitions, defaults, invariants.
4. Run the Verify commands and observe real behaviour (tests, tx receipts, the running app).
5. Record PASS or FAIL with the reason and evidence (§4.4). Report blockers, failed tests, and deviations instead of hiding them.
6. Never claim completion without verification.

---

## 5. Paths, ownership, and frozen interfaces

### 5.1 Path ownership

| Path | Owner |
|---|---|
| Root config (`package.json`, `pnpm-workspace.yaml`, `pnpm-lock.yaml`, `tsconfig.base.json`, `.gitignore`, `Makefile`, `.github/workflows/ci.yml`, `scripts/abi-sync.*`), `contracts/foundry.toml`, `remappings.txt`, `lib/**` | OWNER |
| `contracts/src/types/**`, `src/interfaces/**`, `src/libraries/OrderLib.sol`, `src/config/TandemDefaults.sol`, `test/unit/{OrderLib,InterfaceConformance}.t.sol` — **frozen after CP1** | OWNER |
| `contracts/src/token/**`, `src/spoke/**`, `src/hub/**`, `src/libraries/{FeeMath,ShareMath}.sol`, `test/unit/{Spoke*,FeeMath,ShareMath,TandemTestUSD}.t.sol` | SA-CONTRACTS |
| `contracts/test/harness/**` (incl. `mocks/`), `test/integration/**`, `test/invariant/**`, `test/unit/{HubRouting,HubAdmin}.t.sol` | SA-QA |
| `contracts/test/vectors/**` | Generated by tests (W0-3, B-1) |
| `contracts/src/spike/**`, `contracts/script/**`, `deployments/**`, `.github/workflows/health.yml` | SA-OPS |
| `packages/sdk/**`, `packages/bench/**`, `results/**`, `apps/web/public/results/*` (written only by `bench summarize`) | SA-APP |
| `apps/web/**` (except `public/results`) | SA-WEB |
| `README.md`, `OPERATIONS.md`, `PRD.md` §21/§22, the non-status parts of `BACKLOG.md` | OWNER |
| Your own tasks' status lines in `BACKLOG.md` | The task's agent |

### 5.2 Frozen shared interfaces (from CP1)

These change only via the OWNER and an ADR:

- `TandemTypes.sol` (enums, structs, constants);
- `ITandemSpoke.sol`, `ITandemHub.sol`, `IMsClock.sol` (every event, error, and signature);
- `OrderLib.orderId`;
- `TandemDefaults.sol` values;
- callback payload signatures (PRD §10.3);
- the `deployments/testnet.json` schema (PRD §12.2);
- the `RunRecord` and `Summary` schemas (PRD §12.4);
- the golden vectors in `contracts/test/vectors/*.json`;
- the tUSDC public interface (`faucet()`, `mint`, ERC-20 + permit; PRD §11.7).

---

## 6. Dependencies and parallel execution plan

### 6.1 Dependency table

"(soft)" means the task may start but cannot finish without it.

| Task | Depends on | Task | Depends on |
|---|---|---|---|
| OPS-1 | — | B-3 / B-4 / B-5 / B-6 | B-2 |
| OPS-2 | — | QA-1 | W0-3, C-3 |
| OPS-3 | — | B-7 | B-3, B-4, B-5, B-6, QA-1 |
| OPS-4 | — | B-8 (P1) | B-5, B-7, CP2 go |
| OPS-5 | OPS-2 (soft), D-3 (for tUSDC) | B-9 (P1) | B-6, A-4, CP2 go |
| OPS-6 | H-4 | R-1 | B-7, A-3, TK-1 |
| SPK-1 | OPS-1, W0-2 | R-2 | D-9, F-6 |
| SPK-2 (P1) | OPS-2 (soft) | R-3 | D-9, F-6, G-5 |
| SPK-3 | SPK-1 | R-4 | H-2, G-5, H-5 |
| W0-1 | — | D-1 | A-3, B-6, TK-1 (skeleton after W0-3) |
| W0-2 | W0-1 | D-3 | D-1, R-1, OPS-2, SPK-1 |
| W0-3 | W0-2 | D-4 / D-5 / D-6 | D-3 |
| W0-4 | W0-1, OPS-4 (soft) | D-9 | CP4 inputs (see task) |
| C-1 / C-2 | W0-3 | D-10 | F-5, OPS-4 |
| C-4 | W0-2 | E-1 | W0-3 |
| C-3 | C-1, C-2, C-4 | E-2 | E-1, B-1, W0-3 |
| TK-1 | W0-2 | F-1 | E-2, D-4, OPS-5 |
| A-1 | W0-3, C-4 | F-2 / F-3 | F-1 |
| A-2 | A-1, C-2 | F-4 (P1) | E-2, SPK-2 |
| A-3 | A-1 | F-5 | E-2, D-4 |
| A-4 (P1) | A-2, CP2 go | F-6 | F-1, F-2, F-3, F-5, D-6, D-9 |
| A-5 (P1) | A-1, TK-1, CP2 go | G-1 | E-1 |
| B-1 | W0-3 | G-2 / G-3 / G-7 | G-1, E-2 (live: D-4) |
| B-2 | B-1, C-3, A-2 | G-4 | G-1, F-3 |
| H-2 | F-3, F-6, D-5, G-5 | G-5 | G-2, G-3, G-4, G-7, OPS-4 |
| H-3 | G-5, F-6 | G-6 (P1) | G-4 (+ F-4 / B-9 / A-5 as applicable) |
| H-4 | R-4, H-3 | H-5 | OPS-4, H-2 |
| H-6 | D-3, F-5, D-10 | — | — |

### 6.2 Waves (UTC; at most 4 sub-agents at once)

| Wave | Window | Candidates (critical path first) | Entry |
|---|---|---|---|
| 0 | Nov 16 | OWNER: W0-1 → W0-2. HUMAN: OPS-1, OPS-2, OPS-3, OPS-4. | — |
| 1 | Nov 16–17 | OWNER: **W0-3**, W0-4. SA-OPS: SPK-1. SA-QA: C-4. SA-CONTRACTS: TK-1. | W0-2 |
| 2 | Nov 17–19 | SA-QA: C-1, C-2 → C-3. SA-CONTRACTS: A-1 → A-2 → A-3 and B-1 (second instance). SA-APP: E-1 → E-2. SA-WEB: G-1 (mock mode). | **CP1** |
| 3 | Nov 18–21 | SA-CONTRACTS: B-2 → B-3 → B-4 → B-5 → B-6. SA-QA: QA-1. SA-WEB: G-2, G-3, G-7 (mocks). SA-OPS: D-1 skeleton, SPK-3. | C-3 |
| 4 | Nov 21–23 | SA-QA: B-7. SA-REVIEW: R-1. SA-OPS: D-1 final → D-3 → D-4/D-5/D-6. SA-CONTRACTS: P1 contracts if CP2 says go. SA-APP: F-1, F-5 code. | **CP2** |
| 5 | Nov 23–27 | SA-APP: F-1, F-2, F-3, F-5. SA-WEB: G-2/G-3/G-7 live, G-4, **G-5 (Vercel)**. SA-OPS: D-10. HUMAN: J0 run (CP4). | **CP3** |
| 6 | Nov 27 – Dec 1 | SA-OPS: D-9 (by Nov 30). SA-APP: F-6 campaign (+ P1 F-4/SPK-2). SA-WEB: G-6 (P1). SA-REVIEW: R-2, R-3. OWNER: H-6. | **CP4** |
| 7 | Dec 1–5 | OWNER: H-2, H-3 script, H-5. SA-REVIEW: R-4. HUMAN: video recording and H-4. | **CP5** |
| 8 | Dec 5 → results | HUMAN: OPS-6 (respond to health issues, top up). | **CP6** |

### 6.3 Critical path

```
W0-1 → W0-2 → W0-3 → C-1/C-2/C-4 → C-3 → A-2 → B-2 → B-3..B-6 → B-7 → R-1 → D-3 → D-4 → F-1/G-5 → D-9 → F-6 → H-2/H-3 → R-4 → H-4 → OPS-6
Side chains that must not lag: OPS-1 → SPK-1 (by Nov 18); OPS-2 lREACT ≥ 160 by Nov 22; G-7/G-5 hosted self-serve by Nov 27.
```

---

## 7. Checkpoints (with status)

A checkpoint passes only when **every** exit condition is met with evidence; the OWNER updates its status line. Attempted work does not count.

### CP1 — Foundation · target 2026-11-18 12:00 UTC
- **Exit:**
  1. W0-1..W0-4 PASS.
  2. Interfaces frozen: `InterfaceConformance.t.sol` green.
  3. CI green (or `make ci` locally until the GitHub remote exists, at the latest by CP2).
  4. **G1:** SPK-1 recorded ≥ 3 complete live loops.
  5. OPS-1 PASS; OPS-3 questions posted.
- **Verify:** `forge build && forge test`; `pnpm install && pnpm -r typecheck`; the SPK-1 tx links open.
- **Fail:** if SPK-1 fails → S1 escalation (§11). If W0-3 is late, Wave 2 waits.
- [ ] **Status:** TODO

### CP2 — Core components · target 2026-11-21 23:59 UTC
- **Exit:**
  1. TK-1, C-1..C-4, A-1..A-3, B-1..B-6, QA-1 PASS.
  2. Every PRD §15.2 P0 case is mapped (QA-1) and green.
  3. B-7 PASS: invariants green at 256×50; worst-case `react()` ≤ 600k gas.
  4. E-1 PASS; G-1 builds in mock mode; D-1 compiles.
  5. **P1 contract go/no-go** (B-8, A-4/B-9, A-5) recorded by the OWNER as an ADR.
- **Verify:** `forge test` (0 failed); invariant and gas commands (§14.1); `pnpm -r typecheck && pnpm --filter web build`.
- [ ] **Status:** TODO

### CP3 — Integration on live testnet · target 2026-11-23 23:59 UTC
- **Exit:**
  1. R-1 has no open Critical or High findings.
  2. D-3 PASS: tUSDC, hub, and spokes deployed; `rnk_getFilters` shows both spoke filters; registry locked.
  3. D-4, D-5, D-6 PASS.
  4. G2-core executed live with tx triples: Instant both directions, Verified, queue → settle, refund (`attempts == 0`).
  5. E-2 reads the live hub.
- **Verify:** explorer links; `cast logs … InvariantAlarm` returns nothing; `pnpm --filter @tandem/sdk test`.
- [ ] **Status:** TODO

### CP4 — Functional MVP, hosted for judges · target 2026-11-27 23:59 UTC
- **Exit:**
  1. **G-5 PASS: the app is public on Vercel.**
  2. **HUMAN completed J0 on the hosted URL with a fresh browser wallet:** faucet → bridge both directions → completed timelines → `/proof` and `/order/<id>` render. Status evidence: the tx links.
  3. G-2, G-3, G-4, G-7 PASS.
  4. F-1, F-2, F-3, F-5 PASS. **G2 complete**: void → refund and poke recovery also executed live.
  5. `bench health` exits 0.
- **Verify:** the J0 tx links; `pnpm bench health; echo $?`.
- [ ] **Status:** TODO

### CP5 — Testing, security, regression · target 2026-12-01 23:59 UTC
- **Exit:**
  1. D-9 PASS: final deployment fixed (no redeploys after Nov 30).
  2. **G3:** F-6 PASS; `pnpm bench summarize --check` exits 0.
  3. R-2 PASS: 0 open Critical or High; Medium findings fixed or disclosed in the README.
  4. R-3 PASS: fresh clone reproduces; extended invariant run green; live audit clean.
  5. D-10 PASS: scheduled health workflow running and green.
  6. Every P1 item is PASS or DROPPED (ADR).
- [ ] **Status:** TODO

### CP6 — Demo-ready and submitted · freeze 2026-12-04 18:00, submit 2026-12-05 12:00 UTC
- **Exit:**
  1. H-2, H-3, H-5, H-6 PASS.
  2. R-4 PASS (judge dry run on the hosted URL).
  3. Hub ≥ 150 lREACT and no debt anywhere.
  4. Repo public.
  5. H-4 PASS (submitted).
- [ ] **Status:** TODO

### Uptime — until results are announced (C6, ADR-022)
- **Exit:**
  1. OPS-6 maintained: every health issue resolved within 24 h.
  2. Hosted URL reachable.
  3. Weekly status refresh below (date, hub balance, issues handled).
- [ ] **Status:** TODO

---

## 8. Metrics and thresholds

**Hard** = failing it fails the checkpoint. **Target** = report the actual value; a miss requires a one-line note in the status but does not block. Every threshold traces to its source; none is invented.

| # | Metric | Threshold | Type | Source |
|---|---|---|---|---|
| M1 | **Judge self-serve (J0) on the hosted URL** | Fresh wallet: faucet → bridge both directions → completed timelines with 3 explorer links each; `/proof` and `/order/<id>` render without a wallet | Hard | User requirement; PRD §1, §7.0, §15.4 G4 |
| M2 | **Uptime through judging** | URL reachable; hub and spoke debt 0; hub ≥ 20 lREACT at every health run; health issues resolved within 24 h | Hard (post-submission) | PRD C6, ADR-022 |
| M3 | On-chain loop evidence in the README | ≥ 5 triples: Instant ×2 directions, Verified, queue-settle, refund | Hard | `info.txt`; PRD §18.3 |
| M4 | Live P0 flow coverage (G2) | Instant ×2, Verified, queue-settle, direct refund, void → refund, poke recovery: each ≥ 1 on the final deployment | Hard | PRD §15.4 |
| M5 | Safety | 0 invariant failures; 0 `InvariantAlarm` events on the live hub; 0 orders both paid on the destination and refunded on the source | Hard | H-INV-1, H4y, S-INV-1 |
| M6 | Benchmark samples | Instant ≥ 100 per direction; Verified ≥ 20; queue-settle ≥ 10; refund ≥ 5 | Hard | PRD §15.4 G3 |
| M7 | Benchmark success rate per group (timeouts count as failures) | ≥ 98 % | Hard | PRD §6.5 |
| M8 | Instant loop, chain clock, per direction | p50 ≤ 3.5 s, p95 ≤ 6 s | Target | PRD §6.5 (other teams' live loops: 1.0–2.2 s, R15) |
| M9 | Verified loop / queue settle | p50 ≤ 7 s / ≤ 3.5 s | Target | PRD §6.5 |
| M10 | Worst-case `react()` gas | ≤ 600,000 | Hard | H-INV-6 (900k cap) |
| M11 | Per-operation gas | PRD §11.6 numbers | Target | N8 |
| M12 | Required test cases | 100 % of PRD §15.2 cases and H1..H12 rows mapped and passing | Hard | PRD §15.2, §11.5.4 |
| M13 | Foundry test count | ≥ 100 (never padded) | Target | PRD §6.5 |
| M14 | CI | Green on `main` at freeze; invariants 256×50 | Hard | PRD §15.5 |
| M15 | Reproducibility | Fresh clone: `forge test`, `pnpm -r test`, web build pass; `verify-loop` works without keys | Hard | PRD §17.8 |
| M16 | Contracts verified | Hub, both spokes, both tUSDC tokens | Hard | PRD P0-8 |
| M17 | Messaging guardrails | 0 banned claims; every published number traceable to `results/` | Hard | PRD §6.4 |
| M18 | Video | ≤ 2:59 | Hard | `info.txt` |
| M19 | Submission time | ≤ 2026-12-05 12:00 UTC | Hard | PRD C5 |

Unresolved: M8 and M9 depend on network conditions on campaign days. The `react(OrderOpened)` ≤ 250k target may be tight (if missed, optimise storage packing first, then raise the target by ADR; M10 is unaffected).

---

## 9. Task breakdown (with status)

**Field legend:** Obj · PRD (sections to read) · Owner · Deps · Deliverables · Success · Failure · Verify · Status. Priority is P0 unless marked.

### 9.1 OPS — human operations

#### OPS-1 · Fund the deployer for the spike
- **Obj:** Unblock SPK-1 (G1) on Day 1.
- **PRD:** §16.2, R20.
- **Owner:** HUMAN (+ SA-OPS for the faucet `cast` call).
- **Deps:** —
- **Deliverables:** deployer EOA (key only in local `.env`) holding ≥ 2 lREACT on Lasna and ≥ 0.02 ETH on Base Sepolia. Record the address in the status.
- **Success:** balances verified.
- **Failure:** key committed or pasted into chat.
- **Verify:** `cast balance $DEPLOYER --rpc-url $LASNA_RPC_URL` (≥ 2e18); same for Base Sepolia (≥ 2e16).
- [x] **Status:** PASS — HUMAN — 2026-11-21 — deployer `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A` holds lREACT and Base Sepolia ETH above the spike floors — evidence: `cast balance` Lasna `177749506288000000000` and Base Sepolia `1019709718781889176` · owner-verified 2026-11-21 2246172

#### OPS-2 · Full funding (lREACT and ETH)
- **Obj:** Deployment, campaign, and ≈ 4 weeks of judge use.
- **PRD:** §16.2, §10.4, ADR-022.
- **Owner:** HUMAN.
- **Deps:** —
- **Deliverables:** by **2026-11-22**:
  - deployer ≥ 160 lREACT (≈ 1.6 SepETH via the faucet; ≤ 5 ETH per tx);
  - ≥ 0.3 ETH on Base Sepolia and ≥ 0.2 ETH on Unichain Sepolia.

  Circle USDC (≥ 40 per chain) only if F-4 (P1) is pursued. **No tUSDC collection is needed** (owner mint).
- **Success:** balances verified.
- **Failure:** D-3 blocked by funds.
- **Verify:** §14.1 balance commands.
- [x] **Status:** PASS — HUMAN — 2026-11-21 — deployer `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A` holds campaign balances — evidence: Lasna `177749506288000000000` lREACT, Base Sepolia `1019709718781889176`, Unichain Sepolia `500000000000000000`; faucet tx `0xc738b5f1a3a5bf007c0d249588df0dff3916cc7bfa95819589dd0fe9192b0a4f` status `0x1` (1.6 SepETH to `0x9b9BB25f1A81078C544C829c5EB7822d747Cf434`) · owner-verified 2026-11-21 a8057f8

#### OPS-3 · Questions to the organizers and the Reactive team
- **Obj:** Resolve eligibility and platform semantics.
- **PRD:** §21 Q1–Q3, Q10.
- **Owner:** HUMAN.
- **Deps:** —
- **Deliverables:** posted in `t.me/reactivedevs`:
  - Q1: may a project enter multiple tracks, or a team submit multiple projects?
  - Q2: are events missed while a contract is in debt replayed?
  - Q3: are events delivered in per-chain order?
  - Q10: how long does judging last?

  The OWNER mirrors the answers into PRD §21.
- **Success:** posted by CP1; answers (or "no answer") recorded by CP3.
- **Verify:** link or screenshot in the status.
- [ ] **Status:** TODO

#### OPS-4 · GitHub and Vercel accounts; publication policy
- **Obj:** CI and the scheduled health check need GitHub; the judge deliverable needs Vercel.
- **PRD:** C4, §16.5.
- **Owner:** HUMAN + OWNER.
- **Deps:** — (before the first push).
- **Deliverables:**
  - a private GitHub repo with Actions enabled and notifications on for HUMAN (for health issues);
  - a Vercel account linked to the repo;
  - a publication decision, defaulting to:
    - `docs/omni/` **git-ignored from the first commit** (the sponsor docs repo has no LICENSE file);
    - `PRD.md`, `BACKLOG.md`, `info.txt`, and `reactivity_docs.md` tracked.
- **Success:** remote exists; first push contains no `docs/omni/` or `.env`.
- **Failure:** sponsor docs or secrets in history.
- **Verify:** `git ls-files | grep -E '^docs/omni/|(^|/)\.env$'` prints nothing.
- [x] **Status:** PASS — OWNER — 2026-11-21 — `main` is on https://github.com/shreyas-sovani/Tandem and Vercel project `tandem` is connected to that repo — evidence: `git ls-files | grep -E '^docs/omni/|(^|/)\.env$'` prints nothing; production https://tandem-eta-eight.vercel.app
  - `docs/omni/` is already in history on the remote from `4798cb4` and `e2ad4cf`. This push did not rewrite that history.
  - `.env` and `.env.local` stay gitignored. The Vercel link wrote a local OIDC token into `.env.local` and it is not tracked.

#### OPS-5 · Bench and demo wallets
- **Obj:** Separate keys for the benchmark and the video.
- **PRD:** §12.4, §16.1.
- **Owner:** HUMAN + SA-APP.
- **Deps:** OPS-2 (soft); D-3 (tUSDC exists).
- **Deliverables:** 2–3 bench wallets and 1 browser demo wallet, each with ETH on both chains and tUSDC on both chains (faucet or owner mint). Bench keys only in `.env` (`BENCH_PRIVATE_KEYS`).
- **Success:** balances verified.
- **Failure:** the bench uses the deployer key.
- [x] **Status:** PASS — OWNER — 2026-11-21 — two bench wallets and one demo wallet hold 0.02 ETH and 100 tUSDC on Base Sepolia and Unichain Sepolia — evidence: bench `0x76C98982FB58608165700BC3339D8fDbb6C19dAE`, `0xBC8087a2b7Cf48e90f074be4F6512B5b58413058`; demo `0xa14a673f3072cc2EF8DD92a0fb808F82BBdACdD6` · owner-verified 2026-11-21 be76f43
  - Keys are only in gitignored `.env`: `BENCH_PRIVATE_KEYS` is the two bench keys; `DEMO_PRIVATE_KEY` is the demo wallet. The deployer key is not one of them.
  - Each address balance is `20000000000000000` wei and `100000000` tUSDC on both chains. Base ETH `0x8da21d38…`, `0x2cd6d498…`, `0x135affbf…`; Base mints `0xcc949a4b…`, `0x8128e459…`, `0xbbe11143…`. Unichain ETH `0xe1af5b67…`, `0xb3ebea17…`, `0x20423930…`; Unichain mints `0x9bb213e2…`, `0xcc35184b…`, `0xc7868b0c…`. All receipts status `0x1`.
  - Owner recheck 2026-11-21: the same three addresses each read `20000000000000000` wei and `100000000` tUSDC on both chains after the retry mints. `.env` is gitignored. None of the addresses is the deployer.

#### OPS-6 · Uptime duty during judging (Dec 5 → results)
- **Obj:** Judges can always use the app.
- **PRD:** C6, ADR-022, `OPERATIONS.md`.
- **Owner:** HUMAN.
- **Deps:** H-4.
- **Deliverables:**
  - respond to every `health` GitHub issue within 24 h (top up via `SYSTEM.depositTo(hub)`, `proxy.depositTo(spoke)`, or `mint` + `addLiquidity`; then close the issue);
  - check the hosted URL weekly;
  - append a weekly line to the Uptime checkpoint status.
- **Success:** M2 holds until results.
- **Failure:** the app is broken for more than 24 h while unattended.
- [ ] **Status:** TODO

### 9.2 SPK — spikes (timeboxed)

#### SPK-1 · Live Omni loop probe — gate G1
- **Obj:** Prove the full loop on today's network; resolve several [U] items early.
- **PRD:** R2, R10, R14, Q4, Q9, T1.
- **Owner:** SA-OPS.
- **Deps:** OPS-1, W0-2.
- **Timebox:** 1 day.
- **Deliverables:** `contracts/src/spike/{ProbeOrigin,ProbeReactive,ProbeCallback}.sol` plus a deploy script. Findings go as bullets under the status line:
  1. ≥ 3 loop triples with per-leg timings;
  2. `react()` and callback `gasUsed`;
  3. delay from `subscribe` to first delivery (Q4);
  4. where `CallbackPosted` / `getCallbacks` records live (Q9);
  5. the outcome of a 100k-gas callback on the Base Sepolia proxy (revert vs. `CallbackFailure`; R10);
  6. whether BaseTime `timestampMs()` is callable from a contract.
- **Success:** item 1 achieved; items 2–6 answered or marked "not reached".
- **Failure:** no callback within 30 min with funded contracts and an active filter → **S1** (§11).
- **Verify:** explorer links; `cast logs` / `cast receipt` output.
- **Docs:** `reactive-contracts.mdx`, `callback-contracts.mdx`, `economy.mdx`, `rnk-rpc-methods.md`, Base Denim.
- [x] **Status:** PASS — SA-OPS — 2026-11-21 — three live loops landed (nonces 3–5) — evidence: reactive `0x4D0118660fC744Cb8861Aba9b1dbfc0063E8F665`, origin `0x280EDcf6b3AF1cf30f025060A351CBBA74262555`, packed callback `0x3b05a2fF8351CA6D8782E892a55e616A7F41E6A8` · owner-verified 2026-11-21 1b6a06f
  - 1. Nonce 3: origin `0x38a9de9c2df3403bb8fd6da3f97ff170b1562263ea2c75370544b051f22e4987` block 61417299 `timestampMs` 1795205328600; react `0x42bf151f4fdc68d5a847d54459d5be5e5919c1a25b01373440a38be62400db7f` block 8837228 at 1795205327; callback `0x67f44a993c761683261160a1eeb8aa91f28f9aa698c16934c58d47fe042fcb57` block 61417304 `timestampMs` 1795205329600 (1000 ms). Nonce 4: origin `0x5d55df2ce34a30c1b63a4570ff6c4d983344dcea5f92b87a6490cc00af005b89` 61417525 at 1795205373800 ms; react `0x86dc3f22db5514fc4eca49c69545bca641751a19b60079d79737fa23c6a4e088` 8837272 at 1795205373; callback `0xf3579e7d0d539581ec7cc07fc00c4ea21211a64d231adb0d36b378cff7007758` 61417532 at 1795205375200 ms (1400 ms). Nonce 5: origin `0xae27a71ceacc79e84e68cd38864cbd40b57691fa240fc9ff9981fa0e0113c8a3` 61417598 at 1795205388400 ms; react `0xfa10b4488f8736bde219b48da88a04185fe55f57017f3c7941b85cd173366684` 8837286 at 1795205388; callback `0x1650d79183c0657b94308501357ecad7e36c8671f1fc79123b84c29223740bcb` 61417606 at 1795205390000 ms (1600 ms). Nonces 1–2 on the first callback `0x0870993BcD873B376240563Cd886bb01f93253a0` emitted `CallbackFailure` (dest `0x81a52a5145903e047a6b70ca96108f7806bdd6562c681b4d4f55e191fddf29ac`, `0x82e7d366676ba032c8c22c649e091a94d57bdc1abde2371887e466d754f14d8a`; both status 0x1, gasUsed 137220) and were not replayed.
  - 2. `react()` gasUsed 46076 on nonces 3–5 (tx gasUsed 114973 / 114949 / 114961). Callback tx gasUsed 85822 on each. Nonce 1 `react()` was 63176 while `seenNonce` and `reactCount` were cold (tx `0xd09221949ecd0261d370305f1afa1efb0a91e184c6f0fc6bb1ee557f0c50be51`, tx gasUsed 132049).
  - 3. Subscribe `0xfb81626dca9ac985dcd9ad8bd45d579a6f46f70ec327b281aae5f68e19f0a1b1` block 8836317 timestamp 1795204365. The next `rnk_getFilters` already listed both origin filters Active (Ping `0x3024135d0f87e5c655ccd2f06c56d564`, HeavyPing `0xf83aa7355ce0f455bfc44a88ab48b3c9`). Upper bound 10 s; no inactive sample (Q4).
  - 4. `getCallbacks(0x42bf151f4fdc68d5a847d54459d5be5e5919c1a25b01373440a38be62400db7f)` is populated on `0x0000000000000000000000000000000000fffFfF` and returns `[]` on `0x8888888888888888888888888888888888888888`. The record's `reactiveContract` is `address(0)` and `err` is empty on the successful deliveries (Q9, R14).
  - 5. 100000-gas callback reverted. Origin `0x94ab53d1d8afba09eccad4159460cda7046ec97f9ac8d7647f47ab10a9938b6c`; react `0x77faf0ff6d5d2ad9887da94030efb72a3e851d9d5e8eb662bcd2ea947fd9b9bd`; dest `0xfdd1c77e3b40de53b10efc05c656725064b420a80d2721190c96dd910721e6bd` status 0x0, gasUsed 43485, tx gas limit 100000. Revert `InsufficientGas(55764, 130000)`. No `CallbackFailure`. `heavySeen` stayed false (R10).
  - 6. `timestampMs()` (selector `0x5745a677`) is callable from `ProbeOrigin`. On-chain: `clockCallOk=true`, `clockDecoded=true`, `clockMs=1795204340000`, code size 2059. Deploy `0x1bff0b8fadfa84dbb8e900fd43ae0c6593565c9edf1ce22c01e6c2b1c093bf0c` (T1).

#### SPK-2 (P1) · CCTP API discovery for the head-to-head benchmark
- **Obj:** Pin the exact CCTP v2 testnet flow for F-4. (The P2-1 rebalancer is out of scope with tUSDC.)
- **PRD:** T5, Q6.
- **Owner:** SA-APP.
- **Deps:** OPS-2 (soft; needs a little Circle USDC).
- **Timebox:** 3 h; by 2026-11-26.
- **Deliverables:** status bullets with doc URLs and dates (Iris sandbox base URL, message/attestation endpoint, fee endpoint, rate limits) and one manual Fast transfer Base Sepolia → Unichain Sepolia with timings.
- **Success:** F-4 can be implemented without guessing.
- **Failure:** unclear by Nov 26 → F-4 DROPPED; the README cites the docs (~8 s).
- [ ] **Status:** TODO

#### SPK-3 · Debt-replay and ordering probe
- **Obj:** Replace assumptions Q2/Q3 with evidence.
- **PRD:** R17, Q2, Q3, §14.
- **Owner:** SA-OPS.
- **Deps:** SPK-1.
- **Timebox:** 3 h; by CP3.
- **Deliverables:** status bullets answering:
  1. Unfunded probe → emit origin events → fund it afterwards: are the missed events delivered?
  2. 10 rapid events in one block and across blocks: delivery order on Lasna?

  The OWNER updates PRD §21.
- **Success:** both answered with tx evidence.
- [x] **Status:** PASS — SA-OPS — 2026-11-21 — events emitted while the probe was in debt were not delivered and were not replayed after funding; per-origin order held for both batches — evidence: origin `0xcEbe3CE43db694f2313445999648B1FbbBf20890`, reactive `0x94E7F1324D87BA28D8Fc556BD5C9be9E598680c0` · owner-verified 2026-11-21 36732be
  - 1. Fresh contracts. Origin deploy `0xaa03a76cd6c1abb74cccb3d2cce00646198536de33a39ebf4ba1685ff9486d94`. Reactive deploy `0x23023e4eee60c50f888bfdf08b21159989d3e3e36a429f96b894a0c9a26245ba` block 8846908 with balance, reserves, and debt all 0. Filter `0x2723be68f2bdf7d5ae794342f68df93a` was Active before the first `Probe`. SPK-1 addresses were not called.
  - 2. Q2: nonce 1, sent while debt was still 0 (origin `0x172284c831acad74c6889b1d51b5d9ceaddd895715f56fc2cce0e01620ef2992` block 61468884), was delivered. React `0x98089f59f105ad506f272faebd875eb339046c29198ae451777ece0330395756` block 8846968 then opened debt `22534900000000000` (`PaymentFailure` + `BlacklistContract` in that tx). The filter went inactive. A zero-debt contract still receives the event that creates the debt.
  - 3. Q2 missed window, emitted only after that debt and the inactive filter: nonce 2 `0x540b7ec1d86c73d8e528e5c1d891f0d13709df4d1ae99fce7d55b8712c22d94e` block 61469161; nonce 3 `0x4c380371fa3055f4d626913e7d0cc4d64bfc0c2578d9d6d905418283a1e0fbfa` block 61469169; nonce 4 `0x23c55163d470409e3f4a6897ee1c7569be8fb79c36ffea122922ebae971993fb` block 61469179. `deliveryCount` stayed 1 through Lasna block 8847258. Those events were not delivered.
  - 4. Q2 fund: `depositTo` 1.5 lREACT `0xf5d0664fddb330f568de1e1fc60592607536c9179017abb7581c56b1e90fda52` block 8847292. Debt returned to 0, reserves `1477465100000000000`, `WhitelistContract`, filter Active again. Count was still 1 through Lasna block 8847618. Final `deliveryCount` 21 has no nonce 2, 3, or 4. The missed events were not replayed.
  - 5. Q3 one origin tx `0x2aa5eb710e3533353e6d79defb5eafae086648de3bddbe6208b79c7290738ece` block 61472509, log index 0–9 = nonces 100–109. All ten reacts are in Lasna block 8847648, tx index 1–10, in nonce order: `0x585c6416a862ba639cc407a60400c75962ed0b57a64b062a13cc253e471352d5`, `0x328caf4ffa68ad5587b577ae8c747ed2420ef5ec0259994b63121d2d5d19867d`, `0x418fb0b35a428b4dc5185b3fdd0c3a0d1e6603dd7324fe3c69ae61f954bc7881`, `0x9e22baeac5fe067f06392b3c9a34a6a4e05ae06377e16e8fd5b5e6e57b3be8de`, `0xa5cf4bd0688697728c57236e95e7b7be863768f4f553fb0bdd5db2bc8996ebc3`, `0x2970d77963a2173a4f607deb67a9251824d75c93de2e3d30f46bf7717fa7f0ec`, `0x0c4f5243e2e90185b267dc557066c4d414f9e39d0a663dac6e6a0f192bbc34ae`, `0xe59019c332d54e9b240303804b6008eb7cc09bacce5294a18ed3c8cdd038d82f`, `0x4516a3b68147e42030ce931d1e20d753ddf232352db12855ae39f928fe9b772b`, `0x7845508e4a976c31990deedd64adc755f7b8e9130ebc0c2099e13a501f6bfb91`. Order held.
  - 6. Q3 ten origin txs in distinct blocks 61472608, 61472617, 61472626, 61472635, 61472644, 61472653, 61472663, 61472675, 61472685, 61472695 (nonces 200–209). Lasna delivery followed that order, blocks 8847667, 8847669, 8847671, 8847672, 8847674, 8847676, 8847678, 8847680, 8847682, 8847684: `0xa429c06bdb291318e4d6330b653940151937bee825a0e42de9abbbecf78adf91`, `0xfe55244f2b68e4c759c313a849a2fc75f310672a7478e11e71f7fa8161d212cb`, `0x6b43ea63665c10437658d176e79ca387f23b73fa4a8fd0327f994523c25bb588`, `0x89dae10e06edd31c7a4c1d68bef8f0efce8e174b1b9b4adfb64fbd1f9b22aa57`, `0x1c4e012a7f55b5c84788a9ee1f386d63c43846223f7f697fb833cfbddd263a79`, `0xfc44123d1971aae1c4e3ef6660d8bc59a01da9b364806ecf823cd6593e4e49f8`, `0x4af3b687d8134a51519b6743fb3be3f609942d81a246314ca7c39bb1b2b9483a`, `0x1d7ee713cd50b032367d261f1ed017796da4920661a77cf94f8d32fa83106ba1`, `0x0a3321a547dda7d45f9f5eff8cb213c1b162dcb5a3d8e0ff0eb0080bd2e6be33`, `0x03b017ff1c5d754a61f840bacfb5a0b2cbeec2de92217b4fce114fd732f033e7`. Order held.
  - 7. Deployer Lasna balance `25096493787999202801` → `23540022387998638087` (1.5 lREACT `depositTo` plus `564714000000564714` wei gas). Probe left with debt 0 and reserves `1066937100000000000`. Hub `0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A` balance stayed `149321997100000000000`, reserves 0, debt 0. No callback.
  - Owner recheck 2026-11-21: `deliveryCount` 21, nonces `1, 100–109, 200–209`. Nonces 2–4 are absent. Probe debt 0, reserves `1066937100000000000`. Hub balance `149321997100000000000`, hub debt 0. Batch reacts share Lasna block 8847648 at indexes 1 and 10. PRD §21 records Q2 resolved and Q3 observed, with state guards kept.

### 9.3 W0 — foundation (OWNER)

#### W0-1 · Repository scaffold
- **Obj:** A clean monorepo.
- **PRD:** §12.1, §16.1, C4.
- **Owner:** OWNER.
- **Deps:** —
- **Deliverables:**
  - `git init` (`main`);
  - `.gitignore`: `node_modules`, `.env*` except `.env.example`, `contracts/out*`, `contracts/cache*`, `.next`, `coverage`, `docs/omni/` (per OPS-4);
  - pnpm workspaces (`packages/*`, `apps/*`); root scripts (`build`, `lint`, `typecheck`, `test`, `abi:sync`, `bench`);
  - strict `tsconfig.base.json`; ESLint and Prettier; `Makefile` (`build`, `test`, `ci`);
  - MIT `LICENSE`; `README.md` stub; `.env.example` per PRD §16.1;
  - empty `deployments/` and `results/`; package shells for `packages/sdk`, `packages/bench`, `apps/web`.
- **Success:** `pnpm install` and `pnpm -r typecheck` pass; `.env` is ignored; `docs/omni/` untouched.
- **Verify:** `git check-ignore .env docs/omni/index.md`; `pnpm -r typecheck`.
- [x] **Status:** PASS — OWNER — 2026-11-17 — monorepo typechecks; `.env` and `docs/omni/` are ignored — evidence: `pnpm -r typecheck` ok; `git check-ignore` printed both paths · owner-verified 2026-11-17 e2ad4cf
  - TypeScript pinned at 5.9.3 because `typescript-eslint@8.73.0` rejects TypeScript 7 (`>=4.8.4 <6.1.0`).
  - `docs/omni/` stays on disk. It was already in origin/main `4798cb4`; this commit only untracks it. History still contains the snapshot until a rewrite (OPS-4).

#### W0-2 · Foundry project and pinned dependencies
- **Obj:** A reproducible contract toolchain.
- **PRD:** §11.1, §10.1, R2.
- **Owner:** OWNER.
- **Deps:** W0-1.
- **Deliverables:**
  - `contracts/foundry.toml`: solc 0.8.30, optimizer 200, `cancun`, `fs_permissions` as in PRD §11.1, `[invariant] runs=256 depth=50`;
  - submodules: forge-std (pinned tag), OpenZeppelin v5.x (pinned tag, recorded in the status), reactive-lib-omni @ `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8`;
  - `remappings.txt`;
  - the R2 probe pair compiles.
- **Success:** `forge build` passes; `git submodule status` shows the pins.
- **Failure:** floating versions; `via_ir` enabled without an ADR.
- [x] **Status:** PASS — OWNER — 2026-11-17 — forge build and R2 probe pass on pinned libs — evidence: `forge test --match-contract R2ProbeTest` "1 passed, 0 failed"; forge-std v1.9.7 `77041d2`, OpenZeppelin v5.7.0 `cab19933`, reactive-lib-omni `3ade0dcf`; solc 0.8.30, `via_ir = false` · owner-verified 2026-11-17 f44b988
  - `IReactive.react` is `calldata`. PRD R1, R2, and §11.5.3 were corrected; a `memory` override does not compile against the pin.

#### W0-3 · Shared types, interfaces, defaults, OrderLib — **interface freeze**
- **Obj:** Every cross-agent artefact is frozen, so work can run in parallel.
- **PRD:** §10.3, §11.1–§11.5 (signatures), §11.7 (tUSDC interface), §12.2, ADR-018.
- **Owner:** OWNER.
- **Deps:** W0-2.
- **Deliverables:**
  - `TandemTypes.sol` (verbatim §11.2) and `TandemDefaults.sol`;
  - `ITandemSpoke.sol` (all events and errors; all functions incl. P1 withdrawals);
  - `ITandemHub.sol`, `IMsClock.sol`, `OrderLib.sol`;
  - stub `TandemSpoke` / `TandemHub` bodies reverting `NotImplemented()`, so final ABIs exist;
  - `OrderLib.t.sol` writing `test/vectors/orderlib.json`;
  - `InterfaceConformance.t.sol`: asserts every event selector against the exact PRD signature string, and every callback selector against PRD §10.3;
  - `scripts/abi-sync.mjs` generating `packages/sdk/src/abi/*.ts`.
- **Success:** builds; conformance and vector tests pass.
- **Failure:** any signature, field order, enum ordinal, or default differs from the PRD.
- **Verify:** `forge test --match-contract 'InterfaceConformance|OrderLib'`; `pnpm abi:sync && git diff --exit-code packages/sdk/src/abi`.
- [x] **Status:** PASS — OWNER — 2026-11-17 — selectors, defaults, order vectors, and ABI sync match the PRD — evidence: `forge test --match-contract 'InterfaceConformance|OrderLib'` "7 passed, 0 failed"; `pnpm abi:sync` is deterministic (second run, identical checksums) · owner-verified 2026-11-17 1184456
  - Callback selectors match §10.3. `IMsClock.timestampMs` selector is `0x5745a677`.
  - `TandemDefaults` includes hub params, spoke min/max/buffers, and tUSDC faucet defaults (`100e6`, 1 hour) from §11.7.
  - `TandemSpoke` and `TandemHub` are ABI stubs. Every non-getter body reverts `NotImplemented()`.
  - `PendingWithdrawal` is declared on `ITandemHub` (§11.5.1) so `withdrawals(bytes32)` can return it. A public mapping getter does not satisfy that signature.

#### W0-4 · Continuous integration
- **Obj:** Every commit is verified automatically.
- **PRD:** §15.5.
- **Owner:** OWNER.
- **Deps:** W0-1; OPS-4 (soft).
- **Deliverables:** `.github/workflows/ci.yml` with two jobs:
  - `contracts`: submodules, `forge fmt --check`, `forge build --sizes`, `forge test`;
  - `ts`: install, lint, typecheck, test, web build.

  Plus an ABI drift check, a tracked-`.env` check, and `make ci` running the same steps locally.
- **Success:** green run on `main`.
- **Verify:** Actions run link; `make ci` exits 0.
- [ ] **Status:** BLOCKED — OWNER — 2026-11-17 — `make ci` exits 0 (forge test 8 passed, lint, typecheck, web build, ABI drift, no tracked `.env`). GitHub Actions has not run because these commits are not pushed — next: push `main` when asked, then record the Actions URL

### 9.4 C — Omni test harness (SA-QA)

#### C-1 · `OmniMockSystem`
- **Obj:** A faithful stand-in for the system contract at `0x8888…`.
- **PRD:** §15.1, R3, R4.
- **Owner:** SA-QA.
- **Deps:** W0-3.
- **Deliverables:** `test/harness/OmniMockSystem.sol`, etched to `0x8888…`, with:
  - `subscribe` / `unsubscribe` (exact-match removal);
  - `requestCallbackV_1_0` and `requestCallback`, recording `requester = msg.sender` and emitting `CallbackRequest` (topic0 `0xef94dbc6…b133`);
  - `debt() = 0`, `depositTo`, `receive`;
  - helpers `matches(...)` and `takePending()`.
- **Success:** tests prove the semantics, the topic equality, and that an `AbstractReactive` contract works against it.
- **Verify:** `forge test --match-path 'test/harness/*' --out out-qa --cache-path cache-qa`.
- **Docs:** `SystemContract.sol` (§3.1 link).
- [x] **Status:** PASS — SA-QA — 2026-11-17 — etched system contract matches exact subscribe removal, `CallbackRequest` topic0, and an `AbstractReactive` `react` — evidence: `forge test --match-path 'test/harness/*'` "21 passed, 0 failed" · owner-verified 2026-11-17 b63f2f0
  - `matches` treats chain id `0` and `address(0)` as exact. Live `ISubscriptionService` treats both as wildcards. C-3 must not assume the mock widens those two criteria.

#### C-2 · `MockCallbackProxy`
- **Obj:** Reproduce callback delivery, including first-argument injection and failure modes.
- **PRD:** §15.1, R5, R9, X8.
- **Owner:** SA-QA.
- **Deps:** W0-3.
- **Deliverables:**
  - `deliver(cb)` overwrites payload bytes [4:36] with the requester and calls with `gasLimit − overhead` (default 130,000);
  - `CallbackFailure` (topic0 `0xc8313f69…99db`) on failure;
  - an `inDebt` revert without an event; an `InsufficientGas` revert;
  - `debt`, `reserves`, `depositTo`, `receive` stubs.
- **Success:** the injected address equals the requester even when the payload carried another address; each failure mode is tested.
- **Docs:** `CallbackProxy.sol`, `callback-contracts.mdx`.
- [x] **Status:** PASS — SA-QA — 2026-11-17 — requester is injected at payload bytes [4:36]; in-debt and insufficient-gas revert with no `CallbackFailure` — evidence: `forge test --match-path test/harness/MockCallbackProxy.t.sol` "10 passed, 0 failed" · owner-verified 2026-11-17 4ae9ec1
  - `CallbackFailure` topic0 is `0xc8313f695443128e273f1edfcec40b94b7deea8dfbeafd0043290d6601d999db`.
  - `depositTo` and `receive` pay debt down, then credit reserves. Delivery itself does not charge the recipient.

#### C-3 · `TandemHarness` — multi-chain simulator with adversarial delivery
- **Obj:** Run full loops on a single EVM under hostile delivery.
- **PRD:** §15.1, §15.2, H-INV-5, H-INV-6.
- **Owner:** SA-QA.
- **Deps:** C-1, C-2, C-4.
- **Deliverables:** abstract base providing:
  - fixtures: mock system, two proxies, token doubles, MockMsClock, hub (Lasna context), spokes (84532 / 1301 contexts), registration, seeding; plus a stub mode for use before the real contracts exist;
  - `onChain()` context switching;
  - chain-tagged log capture;
  - `LogRecord` construction (monotonic per-chain `blockNumber`, `logIndex`, synthetic unique `txHash`, `opCode` = topic count);
  - `pump(policy)` with **FIFO, LIFO, Shuffle(seed), Duplicate(p), Drop(predicate), Delay(n)**, applied separately to events and callbacks;
  - `heal()` to re-deliver dropped items;
  - a gas probe asserting ≤ 600k per `react`;
  - helpers `userBridge`, `lpDeposit`, `requestRefund`, `poke`, `warp`, `expectOrderStatus`;
  - a self-test suite using echo contracts.
- **Success:** each policy is demonstrably applied; deterministic for a fixed seed; SA-CONTRACTS and QA-1 confirm the API is sufficient.
- **Failure:** production code needs changes to be testable.
- [x] **Status:** PASS — SA-QA — 2026-11-17 — FIFO, LIFO, shuffle, duplicate, drop, delay, and heal behave as specified on echo contracts — evidence: harness rewrite rechecked, `TandemHarness` "22 passed, 0 failed"; `test/harness/*` "53 passed, 0 failed" · owner-verified 2026-11-17 098b0bc
  - Stub mode is the tested path. Chain id `0` and `address(0)` stay exact matches. The live hub/spoke wiring is present and untested.

#### C-4 · Test doubles: `MockToken`, `MockMsClock`
- **Obj:** Doubles for the failure-path tests.
- **PRD:** §11.1, §11.7, X12.
- **Owner:** SA-QA.
- **Deps:** W0-2.
- **Deliverables:** `test/harness/mocks/MockToken.sol` (6 decimals, mint, switchable transfer failure in both return-false and revert modes); `test/harness/mocks/MockMsClock.sol` (settable `timestampMs()`). **Never deployed.**
- **Success:** unit tests cover both failure modes.
- [x] **Status:** PASS — SA-QA — 2026-11-17 — return-false and revert transfer modes leave balances unchanged; clock returns the set millisecond value — evidence: `forge test --match-path test/harness/Mocks.t.sol` "8 passed, 0 failed" · owner-verified 2026-11-17 fbb2b07

### 9.5 TK / A — tUSDC token and `TandemSpoke` (SA-CONTRACTS)

#### TK-1 · `TandemTestUSD` (tUSDC)
- **Obj:** The judge-facing asset, with a self-serve faucet.
- **PRD:** §11.7, ADR-020, X15.
- **Owner:** SA-CONTRACTS.
- **Deps:** W0-2.
- **Deliverables:** `src/token/TandemTestUSD.sol`:
  - OpenZeppelin `ERC20` + `ERC20Permit`; name `Tandem Test USD`, symbol `tUSDC`, 6 decimals;
  - `faucet()` mints `FAUCET_AMOUNT` (default `100e6`) with a per-address `FAUCET_COOLDOWN` (default 1 h), reverting `FaucetCooldown(availableAt)` early, and emitting `FaucetClaimed`;
  - owner-only `mint`;
  - no pause, blacklist, or fee-on-transfer;
  - `test/unit/TandemTestUSD.t.sol` covering faucet amount, cooldown (warp), mint access, permit signature flow, and decimals.
- **Success:** tests pass; no owner path moves balances.
- **Failure:** faucet without a cooldown; owner able to move balances.
- **Verify:** `forge test --match-contract TandemTestUSD`.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-17 — faucet amount, cooldown, owner-only mint, and permit match §11.7 — evidence: `forge test --match-contract TandemTestUSD` "8 passed, 0 failed" · owner-verified 2026-11-17 e302683

#### A-1 · Spoke user functions
- **Obj:** Escrow orders and LP deposits; emit hub-routable events.
- **PRD:** §11.3, §11.4.1–§11.4.3, S-INV-4/5.
- **Owner:** SA-CONTRACTS.
- **Deps:** W0-3, C-4.
- **Deliverables:**
  - constructor and storage;
  - `bridge` with the content-bound `orderId`;
  - `addLiquidity` (`depositId`), `reannounceDeposit`, `requestRefund`, `poke` (Open/Refunded, cooldown, `MAX_POKES` shared with `requestRefund`), `coverDebt`;
  - `_nowMs()` with fallback;
  - `test/unit/Spoke*.t.sol`: every precondition revert, and every emitted event decoded against the exact field order.
- **Success:** the Spoke user-function cases from PRD §15.2 pass; `bridge` gas measured (target ≤ 150k).
- **Failure:** `orderId` mismatches the vectors; block-number timers (violates C2).
- **Verify:** `forge test --match-path 'test/unit/Spoke*' --out out-contracts --cache-path cache-contracts`.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-17 — user functions, shared poke budget, and order ids match the vectors — evidence: `SpokeUserTest` "31 passed, 0 failed"; bridge gas 133,273 (target 150,000) · owner-verified 2026-11-17 6f34104
  - `SourceOrder` is packed into two slots so `bridge` stays under the gas target. Event field order is unchanged.
  - `InterfaceConformance` expects an unsupported `bridge` to revert `UnsupportedDestination`. Direct callback calls revert `NotAuthorized`. `releaseWithdrawal` still reverts `NotImplemented`.

#### A-2 · Spoke callbacks
- **Obj:** Execute hub instructions idempotently, never reverting for business reasons.
- **PRD:** §11.4.4, S-INV-1..3, X1, X12, ADR-015.
- **Owner:** SA-CONTRACTS.
- **Deps:** A-1, C-2.
- **Deliverables:**
  - `fill` (exact 6 steps; `FillRejected` ⇒ Voided), `voidOrder`, `confirmOrder(address,bytes32)`, `settle` (no event), `refund` (idempotent re-emit);
  - `_tryTransfer` via low-level call;
  - both auth modifiers on every callback.
- **Success:** all callback cases from PRD §15.2 pass, incl. wrong caller, wrong injected sender, `FillAck` paths, transfer failure → Voided, refund failure → Open. `fill` gas measured (target ≤ 120k).
- **Failure:** any business-condition revert.
- **Docs:** `callback-contracts.mdx`.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-17 — callbacks are idempotent and revert only on auth — evidence: `SpokeCallbackTest` "24 passed, 0 failed"; `SpokeUserTest` "31 passed"; fill gas 68,769 (target 120,000) · owner-verified 2026-11-17 f8e08d5
  - `amountOut` above `uint128` max is voided with `TransferFailed` so the callback does not revert on the storage cast.

#### A-3 · Spoke admin
- **Obj:** Owner controls that can never move tokens.
- **PRD:** §11.4.5, ADR-012.
- **Owner:** SA-CONTRACTS.
- **Deps:** A-1.
- **Deliverables:** `setPaused`, `setBounds`, `setSupportedDst`, `setPokeCooldown`, `setMinDeadlineBuffer`, `setOwner`, `withdrawNative`, plus a fuzz test asserting the token balance is unchanged by any owner call, and pause semantics (callbacks, refunds, pokes still work while paused).
- **Success:** tests pass.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-17 — owner calls do not move tUSDC, and pause still allows callbacks, refunds, and pokes — evidence: `forge test --match-path 'test/unit/Spoke*'` "63 passed, 0 failed" (SpokeAdmin 8, including fuzz at 256 runs) · owner-verified 2026-11-17 6038ee3

#### A-4 (P1) · Spoke-side LP withdrawals
- **Obj:** LPs can exit on either chain (pairs with B-9).
- **PRD:** §11.4.3, §11.4.4.
- **Owner:** SA-CONTRACTS.
- **Deps:** A-2; CP2 go.
- **Deliverables:** `requestWithdrawal`, `pokeWithdrawal`, `releaseWithdrawal` with terminal statuses, plus tests.
- **Success:** LpFlow withdrawal cases pass together with B-9.
- **Failure:** deployed without B-9.
- [ ] **Status:** TODO

#### A-5 (P1) · `bridgeWithPermit`
- **Obj:** One-transaction bridging (tUSDC supports permit, so Q8 is resolved).
- **PRD:** P1-4, §11.7.
- **Owner:** SA-CONTRACTS.
- **Deps:** A-1, TK-1; CP2 go (interface addition via OWNER/ADR).
- **Deliverables:** the function plus a signature-based test.
- **Success:** the test passes; a live permit bridge succeeds after deployment.
- [ ] **Status:** TODO

### 9.6 B / QA — `TandemHub`, math, conformance (SA-CONTRACTS; QA-1 and B-7 by SA-QA)

PRD §11.5 is normative, including structural rules R-1..R-3 and the helper semantics. SA-CONTRACTS is the single writer of `TandemHub.sol`.

#### B-1 · `FeeMath` and `ShareMath`
- **Obj:** Deterministic pricing and LP accounting, shared with the SDK.
- **PRD:** §11.5.5, §11.5.6, X10.
- **Owner:** SA-CONTRACTS.
- **Deps:** W0-3.
- **Deliverables:**
  - both libraries;
  - `FeeMath.t.sol`: the worked example exactly (24 bps, fee 240000, amountOut 99_760_000, then 5 bps), clamps, `T == 0`, `amountOut == 0`, monotonicity and bounds fuzz; writes `test/vectors/feemath.json` (≥ 50 cases);
  - `ShareMath.t.sol`: first deposit, proportional deposits, rounding, inflation attack.
- **Success:** tests pass; vectors written.
- **Verify:** `forge test --match-contract 'FeeMath|ShareMath'`; `jq length contracts/test/vectors/feemath.json`.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-17 — worked example is 24 bps then 5 bps, and share conversion rounds down — evidence: `forge test --match-contract 'FeeMath|ShareMath'` "12 passed, 0 failed"; `jq length contracts/test/vectors/feemath.json` = 81 · owner-verified 2026-11-17 4511ea8

#### B-2 · Hub core, routing, Instant path
- **Obj:** Accept, validate, price, reserve, fill, finalize.
- **PRD:** §10.2, §10.3, §11.5.1, §11.5.3, §11.5.4 rows H1/H1′/H1a/H1c/H4/H4x/H4y, the helpers they use, plus `quote`, `getOrder`, `chainLedger`, `registerSpoke`.
- **Owner:** SA-CONTRACTS.
- **Deps:** B-1, C-3, A-2.
- **Deliverables:** implementation; foreign logs ignored without reverting; routing via `ITandemSpoke.<Event>.selector`; `OrderOpened` requires `opCode == 4`; every payload starts with `address(0)`.
- **Success:** QA-1 `InstantFlow` and the routing parts of `HubRouting` pass; worst-case `react` ≤ 600k; `react(OrderOpened)` gas measured (target ≤ 600k, ADR-024).
- **Failure:** `react` reverts on a well-formed or foreign log.
- **Docs:** `reactive-contracts.mdx`, `lib/AbstractReactive.sol`.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-17 — instant orders fill and `react(OrderOpened)` stays under the 600k cap; ADR-024 retires the 250k target — evidence: `HubCore` "9 passed, 0 failed"; `InstantFlow` "5 passed, 0 failed"; gasTotalUsed 573,121 · owner-verified 2026-11-17 fb12f0f
  - H1, H1′, H1a, H1c, H4, H4x, and H4y are implemented. Verified confirm and balance observation stay for later tasks; queue drain is B-3.
  - 253,649 of that gas is the mock `requestCallbackV_1_0`; hub-side is 319,472. `InterfaceConformance` calls `quote` and expects `lockRegistry` to revert `NotImplemented` until B-6.

#### B-3 · FIFO queue and drain
- **Obj:** Withdrawal queues that settle the moment they can (track brief).
- **PRD:** §11.5.4 queue helpers, `_liveHead` / SENTINEL, `_drainQueue`, drain triggers.
- **Owner:** SA-CONTRACTS.
- **Deps:** B-2.
- **Success:** QA-1 `QueueFlow` passes (tombstones, > 16 tombstones, strict FIFO, drain bound, expired head, `Queued ⇒ attempts == 0`).
- **Failure:** a queued order filled with `attempts > 0` or after its deadline.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-17 — FIFO drain, tombstones, H8/H9-queued/H10b/H11-expired, pause drains; ADR-025 sets `maxDrainPerReact` default to 1 — evidence: `forge test --match-path test/integration/QueueFlow.t.sol` "14 passed, 0 failed" · owner-verified 2026-11-17 70e686e

#### B-4 · Verified tier
- **Obj:** Explicit origin finality for large orders.
- **PRD:** §11.5.4 H1b/H2/H3, §7.2, ADR-004.
- **Owner:** SA-CONTRACTS.
- **Deps:** B-2.
- **Success:** QA-1 `VerifiedFlow` passes.
- **Failure:** a fill before `OrderConfirmed`.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-20 — verified orders request source `confirmOrder` and fill only after `OrderConfirmed`; `OrderConfirmFailed` orphans with escrow cleared and attempts 0 — evidence: `forge test --match-contract VerifiedFlow --out out-contracts --cache-path cache-contracts` "3 passed, 0 failed"; regression `InstantFlow|QueueFlow|HubCore` "28 passed, 0 failed" · owner-verified 2026-11-20 676ca42
  - Staleness 2026-11-20: documentation `0ac3064f8a56760e67aec75abf67f485f7859698` and reactive-lib-omni `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8` match the §3.1 pins. No doc drift.
  - H1b `_requestConfirm`: `lastActionAt`, `AwaitingConfirm`, `ConfirmRequested`, source callback `confirmOrder(address(0), id)` with `gasConfirm`. H2 calls `_tryFillOrQueue(id, false)` only from `AwaitingConfirm` and does not bump `attempts`. H3 releases `escrow[src]`, sets `completedAt`, drops the active entry, emits `OrderOrphaned`, status `Orphaned`; no fill, queue, or refund.
  - `amount == instantCap` stays Instant. `OrderRefunded` while `AwaitingConfirm` is still ignored by `_onRefunded`.
  - Confirm-setup follow-up: `_awaitingConfirm` and H9c now `pump(fifo(), drop())` with `dropConfirm`, matching VerifiedFlow H3. The two HubRouting confirm tests pass. H9c passes after B-5.

#### B-5 · Refund, void, ack, poke, settle, H12 stubs
- **Obj:** Recovery, and the safety rule H-INV-1.
- **PRD:** §11.5.4 H5–H10c, H12, §14, ADR-003, ADR-015..017.
- **Owner:** SA-CONTRACTS.
- **Deps:** B-2.
- **Success:** QA-1 `RefundFlow` and `PokeRecovery` pass (incl. attempts saturation at 255, the H12 stub, and a late `OrderOpened` arriving after a stub).
- **Failure:** a refund requested with `attempts > 0` without a destination-final non-fill.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-20 — void, ack, poke, and H12 stubs recover without a second reservation; attempts saturate at 255 — evidence: `forge test --match-contract 'RefundFlow|PokeRecovery' --out out-owner --cache-path cache-owner` "20 passed, 0 failed"; regression `VerifiedFlow|InstantFlow|QueueFlow|HubCore` "31 passed, 0 failed" · owner-verified 2026-11-20 06ac78f
  - Staleness 2026-11-20: documentation `0ac3064f8a56760e67aec75abf67f485f7859698` and reactive-lib-omni `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8` match the §3.1 pins. No doc drift.
  - (prev FAIL: H7 asserted source Open and Settled after the same pump). Owner removed the Open assert. H7 still checks the user was not refunded, the fill tx is unknown, and the source is Settled. `_finalizeFilled` requests settle in that pump.
  - RefundFlow 15/0. PokeRecovery 5/0, including attempts saturation at 255 and H10c settle recovery. H9c passes with `dropConfirm`.
  - Regression `forge test --match-contract 'VerifiedFlow|InstantFlow|QueueFlow|HubCore' --out out-contracts --cache-path cache-contracts` "31 passed, 0 failed".
  - HubRouting topic subset (FillRejected, OrderVoided, FillAck, OrderPoked, RefundRequested, confirm, unlisted) "10 passed, 0 failed".
  - H5 pauses the destination and refunds `InsufficientLiquidity`. H6/H7b `_finalizeVoided` releases, refunds, and drains dst. H9b voids `Expired` and keeps the reservation. H9d/H10 resend the current stage after `retryAfter` (30s). H10c and `adminResend` have no `retryAfter` guard. Attempts saturate at 255. H12 stub is unescrowed; a late `OrderOpened` stays ignored.
  - `dropConfirm = true` was already in `RefundFlow.test_H9c` and `HubRouting._awaitingConfirm`. Left in place. H9c passed. `adminResendWithdrawal` is still `NotImplemented` (B-6). No external interface change.

#### B-6 · LP deposits/shares, drift observation, admin, views
- **Obj:** The unified LP pool, operational controls, and the full read surface for the app and bench.
- **PRD:** §11.5.5, §11.5.7, ADR-013.
- **Owner:** SA-CONTRACTS.
- **Deps:** B-2.
- **Success:** QA-1 `LpFlow` (deposit part) and `HubAdmin` pass; every view callable.
- **Failure:** a duplicate `LiquidityAdded` credited twice; registration allowed after `lockRegistry`.
- [x] **Status:** PASS — SA-CONTRACTS — 2026-11-20 — deposits mint shares once and the HubAdmin owner surface is live — evidence: `forge test --match-contract 'LpFlow|HubAdmin' --out out-contracts --cache-path cache-contracts` "22 passed, 8 failed" (HubAdmin 19/0; the 8 are `test_p1_*`); regression `RefundFlow|PokeRecovery|VerifiedFlow|InstantFlow|QueueFlow|HubCore` "51 passed, 0 failed" · owner-verified 2026-11-20 b8b2369
  - Staleness 2026-11-20: documentation `0ac3064f8a56760e67aec75abf67f485f7859698` and reactive-lib-omni `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8` match the §3.1 pins. No doc drift.
  - HubAdmin 19/0. LpFlow deposits pass: `test_depositsOnBothChains_mintShares`, `test_reannounceDeposit_duplicateLiquidityAddedCreditedOnce`, `test_sharePriceRisesAfterFees`.
  - LpFlow failures are only `test_p1_*` (B-9): `test_p1_withdrawalApprovedReleasedAndExcludedFromTotalAssets`, `test_p1_withdrawalDeniedWhenSharesExceedBalance`, `test_p1_withdrawalDeniedWhenPaused`, `test_p1_withdrawalDeniedWhenChainIsShort`, `test_p1_withdrawalFailedRemintsAtPreReleasePrice`, `test_p1_duplicateWithdrawalIgnored`, `test_p1_pokeWithdrawalResendsRelease`, `test_p1_spokeRequestWithdrawalAndPoke`.
  - `adminResendWithdrawal` is `onlyOwner` and still reverts `NotImplemented`. No release, deny, or remint. `setCronEnabled` is unchanged. `cronSubscribed()` stays false.
  - `react(OrderOpened)` gasTotalUsed 583,995 and callerDelta 589,584, both under 600,000. Order state machine, queue drain, confirm path, and `maxDrainPerReact` were not changed.
  - Drift runs only on the existing `(known, observe, spokeBalance)` path. A cursor that is not newer is ignored. `DriftObserved` fires only when `spokeBalance < poolBalance + escrow`.
  - `registerSpoke` subscribe arguments are unchanged. `deactivateSpoke` unsubscribes with the same four `REACTIVE_IGNORE` topics. Shares use `totalAssets()` before the pool increase.

#### QA-1 · Hub conformance suites (spec-first, independent author)
- **Obj:** Tests written from the PRD by someone other than the implementer.
- **PRD:** §11.5, §14, §15.2 rows `HubRouting`, `HubAdmin`, `InstantFlow`, `VerifiedFlow`, `QueueFlow`, `RefundFlow`, `PokeRecovery`, `LpFlow`.
- **Owner:** SA-QA.
- **Deps:** W0-3, C-3.
- **Deliverables:** the listed test files. They may fail until B-2..B-6 land. Traceability goes as status bullets mapping every PRD §15.2 case and every H1..H12 row to test names (compact: `H5 → RefundFlow.test_fillRejected_pausesRouteAndRefunds`).
- **Success:** 100 % mapped; all pass after B-6.
- **Failure:** an unmapped row; tests edited by SA-CONTRACTS without SA-QA's agreement.
- [ ] **Status:** IN PROGRESS — SA-QA — 2026-11-20 — P0 hub suites are green after B-6; 11 P1 withdrawal tests remain for B-9 — evidence: `forge test --match-contract 'HubRouting|HubAdmin|InstantFlow|VerifiedFlow|QueueFlow|RefundFlow|PokeRecovery|LpFlow' --out out-owner --cache-path cache-owner` "82 passed, 11 failed" (93) · owner-rechecked 2026-11-20 b8b2369
  - InstantFlow 5/0. QueueFlow 14/0. VerifiedFlow 3/0. RefundFlow 15/0. PokeRecovery 5/0. HubAdmin 19/0.
  - LpFlow deposits 3/0: both-chain mint, duplicate `LiquidityAdded`, share price after fees. The 8 failures are `test_p1_*` withdrawals (B-9).
  - HubRouting 18/3. The 3 failures are withdrawal topics (B-9).
  - Not PASS: QA-1 still requires every mapped row green, and the P1 withdrawal rows are open.
  - Traceability: H5 → `RefundFlow.test_H5_*`; H6–H9d/H12 → `RefundFlow.test_H*`; H10/H10c → `PokeRecovery.test_H10*`; H10b/H11/queue → `QueueFlow.test_*`. Not PASS until green after B-6.

#### B-7 · Invariant suite and gas
- **Obj:** Prove safety under adversarial delivery before testnet.
- **PRD:** §15.2 (`TandemInvariant`, `Gas`), §11.5.8, §11.4.6, §11.6.
- **Owner:** SA-QA.
- **Deps:** B-3..B-6, QA-1.
- **Deliverables:**
  - `TandemInvariant.t.sol` and its handler, with every PRD action and invariant, including heal followed by "every order terminal";
  - `Gas.t.sol` reporting the §11.6 operations plus a worst-case search;
  - a gas table (measured vs. target) as status bullets.
- **Success:** green at 256×50; worst case ≤ 600k.
- **Failure:** invariants or actions removed to get green.
- **Verify:** `forge test --match-path 'test/invariant/*'`; `forge test --match-path test/integration/Gas.t.sol -vv`.
- [x] **Status:** PASS — SA-QA — 2026-11-20 — invariant campaign holds at 256×50 and every measured react stays under 600k — evidence: `forge test --match-path 'test/invariant/*' --out out-qa --cache-path cache-qa` "1 passed, 0 failed" (runs: 256, calls: 12800, reverts: 0); `forge test --match-path test/integration/Gas.t.sol -vv --out out-qa --cache-path cache-qa` "5 passed, 0 failed" · owner-verified 2026-11-20 e98e716
  - Gas (gasTotalUsed / callerDelta, both ≤ target): `bridge` 110,907 / 116,176 ≤ 150,000; spoke `fill` 64,189 / 69,358 ≤ 120,000; `react(OrderOpened)` instant fillable 575,537 / 581,121 ≤ 600,000; `react(OrderFilled)` drain 1 509,243 / 511,459 ≤ 600,000.
  - Worst `react()` measured: `react(OrderOpened)` instant fillable, gasTotalUsed 575,537, callerDelta 581,120. Also under 600k: verified open 457,615 / 463,223; fee-refund open 509,336 / 514,967; `OrderFilled` with an empty queue 224,698 / 225,832; `OrderFilled` drain 1 509,243 / 511,552; `LiquidityAdded` drain 1 348,825 / 352,151; `LiquidityAdded` with 16 tombstones plus one fill 358,590 / 362,601.
  - Campaign checks H-INV-1, S-INV-1/2/4/5, H-INV-2, H-INV-3, H-INV-4 after heal, H-INV-5 on logs the harness delivers, H-INV-7, the deposit half of H-INV-8, token conservation, and a terminal book (Filled, Refunded, or Orphaned) after poke / reannounce / requestRefund. `calls / runs = 50`. No `FOUNDRY_INVARIANT_*` override.
  - ADR-025: the fill-reaction row is one queued fill under the default `maxDrainPerReact` of 1. The three-fill row stays superseded. `maxDrainPerReact` was not raised.
  - H-INV-7 is the ShareMath offset price `(totalAssets + 1) / (totalShares + 1e6)`. With shares unchanged that is assets not falling. A raw `totalAssets/totalShares` check false-failed on a correct deposit: the mint matched `ShareMath.toShares` and the offset price rose, while the raw product dipped by less than one wei.
  - H-INV-8 checks that each `depositId` is credited at most once and that `totalShares` and known LP balances never fall. Withdrawal `requestId`s wait on B-9 (`NotImplemented`; no withdrawal actions).
  - Heal is poke, `reannounceDeposit`, and `requestRefund` after deadlines. S-INV-3 is the spoke balance identity. H-INV-6 inside the campaign is the harness `ReactGasExceeded` cap on caller delta. Transfer-failure `Open` restore and foreign logs are not injected.

#### B-8 (P1) · CRON100 sweep with dynamic subscription
- **Obj:** Automatic retry and refund; subscribe only while active orders exist.
- **PRD:** P1-1, §10.2, H11, R12.
- **Owner:** SA-CONTRACTS.
- **Deps:** B-5, B-7; CP2 go.
- **Success:** tests show subscribe and unsubscribe with exact arguments on 0→1 and 1→0 active orders; invariants stay green.
- **Failure:** the subscription stays active while idle.
- **Docs:** `reactive-contracts.mdx` (CRON), `cron-table.js`.
- [ ] **Status:** TODO

#### B-9 (P1) · Hub-side LP withdrawals
- **Obj:** Complete the LP lifecycle.
- **PRD:** §11.5.5 withdrawal bullets, `adminResendWithdrawal`, H-INV-8.
- **Owner:** SA-CONTRACTS (tests extended by SA-QA).
- **Deps:** B-6, A-4; CP2 go.
- **Success:** approve, deny, release, fail, and poke cases pass; `pendingWithdrawalAssets` excluded from `totalAssets`.
- [ ] **Status:** TODO

### 9.7 R — independent review (SA-REVIEW, fresh instance each time)

#### R-1 · Pre-deployment security review (gate for D-3)
- **Obj:** Catch exploitable issues before deployment; redeploys are expensive (ADR-008).
- **PRD:** §13 (X1–X16), §11.4.6, §11.5.8, §11.7.
- **Owner:** SA-REVIEW.
- **Deps:** B-7, A-3, TK-1.
- **Timebox:** 4 h.
- **Deliverables:** findings as status bullets (`[High] TandemHub.sol:L… — scenario — fix`), covering at least:
  - callback auth;
  - foreign-log handling and `react` revert surfaces;
  - reservation and escrow accounting;
  - owner powers and the registry lock;
  - `_tryTransfer`;
  - reentrancy;
  - griefing budgets and tUSDC faucet abuse;
  - FeeMath and ShareMath edge cases.
- **Success:** 0 open Critical or High (fixed by owners, each with a regression test; re-checked).
- **Failure:** the reviewer authored the code under review.
- [x] **Status:** PASS — SA-REVIEW — 2026-11-20 — no open Critical or High; callback auth, fill/refund exclusion, and reservation accounting hold on the committed hub, spokes, and tUSDC — evidence: review of TandemHub.sol, TandemSpoke.sol, TandemTestUSD.sol, FeeMath.sol, ShareMath.sol, AbstractCallback.sol (B-7 0a0f4ba) · owner-verified 2026-11-20 8647e6d
  - [Medium] contracts/src/spoke/TandemSpoke.sol:156 — one dust deposit can be reannounced with no cooldown or poke cap; each log still runs react and _observeBalance writes storage, so hub lREACT can be drained outside the X9 budget — cap reannounces per deposit and skip storage writes once the deposit is credited
  - [Low] contracts/src/spoke/TandemSpoke.sol:147 — addLiquidity accepts any amount above 0, so each 1-unit deposit is a hub reaction cheaper than minOrder — reject amounts below minOrder or a dedicated minimum
  - [Low] contracts/src/hub/TandemHub.sol:452 — a fill proceeds when feeBps <= maxFeeBps even if flatFee (FeeMath.sol:58) charges more than that cap; owner setParams can raise flatFee after the quote — also refund when the total fee exceeds amount * maxFeeBps / 10000
  - [Low] contracts/src/hub/TandemHub.sol:201 — setOwner accepts address(0) and permanently locks pause, resend, params, and withdrawReact — revert on the zero address, as the spoke does
  - [Low] contracts/src/spoke/TandemSpoke.sol:230 — fill treats a transfer to the spoke itself as success while the balance does not fall, and the hub still debits poolBalance, freezing amountOut with no skim — void when the recipient is this contract or the balance does not drop by amountOut
  - [Low] contracts/src/hub/TandemHub.sol:64 — the constructor stores HubParams without the setParams checks, so maxDrainPerReact of 0 or minFeeBps > maxFeeBpsCap can be deployed — run the same InvalidParams checks in the constructor

#### R-2 · Final security, conformance, and messaging review
- **Obj:** The final deployment equals the reviewed code, the PRD, and honest claims.
- **PRD:** §8, §11, §13, §6.4.
- **Owner:** SA-REVIEW.
- **Deps:** D-9, F-6.
- **Deliverables:** status bullets covering:
  - verified source vs. the release commit;
  - review of changes since R-1;
  - P0 conformance;
  - a banned-claims grep across the README, app, and video script ("trustless", "relayer-free", "fastest", "first", tUSDC called "USDC").
- **Success:** 0 open Critical or High; guardrails clean.
- [ ] **Status:** TODO

#### R-3 · Regression and reproducibility
- **Obj:** A judge can reproduce everything; nothing regressed after the final deployment.
- **PRD:** §15, §17.8, §18.2.
- **Owner:** SA-REVIEW.
- **Deps:** D-9, F-6, G-5.
- **Deliverables:** status bullets covering:
  1. a fresh `git clone --recurse-submodules` passes `forge test`, `pnpm install && pnpm -r test`, and the web build;
  2. an extended invariant run (higher runs and depth than CI; record the parameters);
  3. a live audit: every orderId in `runs.jsonl` is terminal on the hub; none is Filled while its source is Refunded; 0 `InvariantAlarm` events;
  4. `bench verify-loop` works with no keys set.
- **Success:** all four pass.
- [ ] **Status:** TODO

#### R-4 · Judge-path dry run on the hosted URL (no prior context)
- **Obj:** Simulate a judge holding only the README.
- **PRD:** §7.0, §18.2, §15.4 G4.
- **Owner:** SA-REVIEW (a new instance).
- **Deps:** H-2, G-5, H-5.
- **Deliverables:** status bullets covering:
  - whether every README link resolves (link checker);
  - whether `/proof` and every `/order/<id>` triple render on the hosted URL;
  - whether each "For judges" criterion is answerable within 5 minutes;
  - confusing spots.

  The wallet part of J0 is covered by HUMAN at CP4 and again during CP6.
- **Success:** every link works; every criterion is answerable; issues fixed by the OWNER and re-checked.
- [ ] **Status:** TODO

### 9.8 D — deployment and operations (SA-OPS)

#### D-1 · Deployment scripts
- **Obj:** A deterministic, ordered deployment (PRD §16.3).
- **PRD:** §16.1, §16.3, §10.4, §11.7, ADR-013.
- **Owner:** SA-OPS.
- **Deps:** A-3, B-6, TK-1 (a skeleton may start after W0-3).
- **Deliverables:**
  - `script/Config.s.sol` (env + `TandemDefaults`);
  - `DeployToken.s.sol` (tUSDC);
  - `DeployHub.s.sol` (`{value: HUB_FUNDING_WEI}`);
  - `DeploySpoke.s.sol`, `ConfigureSpoke.s.sol`, `RegisterSpokes.s.sol`;
  - `SeedLiquidity.s.sol` (owner `mint` + `addLiquidity`, `TUSD_SEED_PER_CHAIN`);
  - a lock-registry step;
  - a deployments writer producing the PRD §12.2 schema;
  - Makefile targets;
  - a dry run against anvil forks of all three chains.
- **Success:** the full dry run completes; the JSON validates in the SDK schema.
- **Failure:** manual re-ordering needed; hardcoded keys.
- **Docs:** `reactive-contracts.mdx` (Sourcify flags), `economy.mdx` (`depositTo`).
- [x] **Status:** PASS — SA-OPS — 2026-11-20 — three-anvil dry run broadcast through lockRegistry; deploymentsSchema.parse accepted out-ops/deployments-dry-run.json — evidence: lockRegistry tx 0x89cd5eae59436f00960e2729ffe80c77035de795a3e80450c3401a6d79c338b4 status 0x1 block 4, RegistryLockedSet, registryLocked()==true · owner-verified 2026-11-20 318e57c
  - Staleness 2026-11-20: `git ls-remote` documentation HEAD `0ac3064f8a56760e67aec75abf67f485f7859698` and reactive-lib-omni HEAD `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8` match the §3.1 pins. No doc drift. No script edits; the hub calls match B-6.
  - Anvil `127.0.0.1:8545/8546/8547`, chain ids 5318007/84532/1301. Signer was anvil account 0 (10000 ETH). Repo `.env` was not loaded. Invocation was `forge script --root contracts --out out-ops --cache-path cache-ops`.
  - Mined: tUSDC 84532 `0x6899790b600b8b60cc4d7acd5b8520dbbceba6f618074f13c7224fa8e5c2eac9` block 1 and 1301 `0x43328ad1d148a362ba633d463b544dd4f9fe7c144a7806e5aea40bbf0af9f207` block 1, both at `0x5FbDB2315678afecb367f032d93F642f64180aa3`. Hub value 150e18 `0xd51ca850e2335559e1b6fbae207cbd354e8fd56dd5848c0cde377d5269d1a766` block 1, balance 150e18. Spokes `0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512`, txs `0x2b131c22b5fa1a13301f904ee317875e83f9e354e30066552e03d982176f909e` and `0x7c294699af4edf3b13e1e01602f4c24767a32373071f5b125752db05ca93d826`, block 2. `setSupportedDst` true both ways.
  - `depositTo` of 50000000000000000 wei; `reserves(spoke)==50000000000000000` on both pinned proxies. `registerSpoke` `0x948bf730d8b1f82b6f9b20faaef3d1c90f5f66b8e7b07841986e06ba1c89f65d` (84532) and `0x9b3db80631288b88e74597e50d74298b62c4b64c36c96dd1391de0f95b554738` (1301), both status 0x1. Ledgers active, weight 5000, poolBalance 0.
  - Seed `mint` + `addLiquidity` of 10000000000. Spoke tUSDC balances 10000000000. On-chain `addLiquidity` selectors `0x51c6590a`: `0x8a794864689d6237fc224d7227426807749fb554956a9b7d1941fe566b8182f1` (84532, to the spoke) and `0x76a992f15b728140f73cb68e35496d919f4d958d3e89b827da3693e0c1deb843` (1301). The 84532 broadcast JSON swaps that hash with the approve tx `0xca36c9e4…` in the same block; the mined input is the source of truth.
  - `cast receipt 0x89cd5eae59436f00960e2729ffe80c77035de795a3e80450c3401a6d79c338b4` on 127.0.0.1:8545: status `0x1`, blockNumber `0x4`, to hub, log topic0 `0xe8cd6e279860bd2acc449e1fdc10c05b567d51fe47c70f447a82b0d0747baac5` = `keccak256("RegistryLockedSet()")`. `registryLocked()==true`.
  - `vm.writeFile` wrote `contracts/out-ops/deployments-dry-run.json`. `parseDeployments` accepted it: version 1, network testnet, 19 hubParams, pinned proxies and ms clocks. `web.url` is `https://example.com` because G-5 is not live. No `deployments/testnet.json`.
  - Local anvil had no system or proxy code, so the harness `OmniMockSystem` was etched at `0x8888…8888` and `MockCallbackProxy` at the script-pinned proxies. Hub `poolBalance` stays 0: share credit is in `react()` on `LiquidityAdded`, and this anvil does not relay logs. `rnk_getFilters` and the smoke stay in D-3. Makefile `forge --root … script` is rejected by forge 1.5.1 (`unexpected argument '--root'`); not edited. (prev: dry run stopped before lockRegistry on insufficient funds.)
  - Owner recheck 2026-11-20: fresh anvils, same script order, repo `.env` not loaded. Live `cast receipt` of `0x89cd5eae59436f00960e2729ffe80c77035de795a3e80450c3401a6d79c338b4` on `127.0.0.1:8545`: status `0x1`, block `0x4`, topic0 `0xe8cd6e279860bd2acc449e1fdc10c05b567d51fe47c70f447a82b0d0747baac5` (`RegistryLockedSet()`), `registryLocked()==true`, hub balance `150e18`, both spoke balances `10000000000`, both reserves `50000000000000000`. `WriteDeployments` rewrote `out-ops/deployments-dry-run.json`. `parseDeployments` accepted version 1, network testnet, 19 hubParams. No `deployments/testnet.json`.

#### D-3 · Testnet deployment v1 (PRD §16.3 steps 1–9b)
- **Obj:** Live Tandem on Lasna, Base Sepolia, and Unichain Sepolia.
- **PRD:** §16.3, §10.2, Q4.
- **Owner:** SA-OPS.
- **Deps:** D-1, R-1, OPS-2, SPK-1.
- **Deliverables:**
  - in strict order: tUSDC ×2; hub (150 lREACT); spokes; spoke config; proxy `depositTo` (0.05 ETH each); `registerSpoke` ×2;
  - **wait until `rnk_getFilters` shows both filters**;
  - seed 10,000 tUSDC per chain; smoke 1 tUSDC each way; `lockRegistry()`;
  - every tx link as status bullets.
- **Success:** filters active; ledger matches the seeds; smoke triples complete; `registryLocked() == true`; no debt.
- **Failure:** seeding before the filters are active; locking before the smoke passes.
- [x] **Status:** PASS — SA-OPS — 2026-11-21 — live v1 on Lasna, Base Sepolia, and Unichain Sepolia; both filters Active; seed credited 10000000000 each; both 1 tUSDC smokes filled; registry locked; SYSTEM.debt(hub) 0 — evidence: lock `0x6f3b6bb986299dc3adfd27835c3a402217f610ab7325ff06215a45da4dc69140` · owner-verified 2026-11-21 94dd6a6
  - Addresses: deployer `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A`. tUSDC Base `0xbA95EaA5d0d2D82A144231c34ADDFCf91c456Cf0`, Unichain `0xf0C4E5217fd4c57b881Bc6841d1A15260960af45`. Hub `0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A`. Spoke Base `0xA2a49c3C39AEc9c45D47D54006A3466B202b16f9`, Unichain `0x483F26FA0a2470B90f7cBe37D95Ae0223837D726`. No `deployments/testnet.json`.
  - DeployToken Base `0x2f096ede0972fd350b3dbb95c75881ec510eea6d5ac25d6510e95040ed2468d2` status 0x1 block `0x3a9364a`. DeployToken Unichain `0x86b191912626457d4f52ab8608c311c7a60e56529e87dc92c98d85b5195d65c8` status 0x1 block `0x412fea1`.
  - DeployHub `0x156e2acf63cb730bd9b1c5432cc42076bd2d12641f1b0743b86a3298f1609f2a` status 0x1 block `0x86dc1b`, value 150e18, hub balance `150000000000000000000`. Lasna public RPC rejects a tx fee above 1 ETH and a tip of 0. Default forge estimate was 200 gwei (~1.37 ETH) and was rejected before inclusion (nonce stayed 19). Landed with `--with-gas-price 100gwei --priority-gas-price 1`. Same fee flags on the later Lasna scripts. No script edits.
  - DeploySpoke Base `0x3a28125215e38800eda2c0b743a2b67b5a6319715ab00cccfe5da0a84a5d0c9e` status 0x1 block `0x3a93b4a`. DeploySpoke Unichain `0x235856a66d5f2f41a4597cd66ef466b563e504e94991e49b92726a1c7e81d704` status 0x1 block `0x412ff9a`.
  - ConfigureSpoke Base `0x1a05089ca4c626f69ed551cd608c60a771dbd01fddfb6980d37cfcfc360cf55d` status 0x1 block `0x3a93c1c`, `supportedDst(1301)==true`. ConfigureSpoke Unichain `0xcfbd81efd374f1bd7d078437883041e55667065c9b16044978c881609eb0b002` status 0x1 block `0x412ffc0`, `supportedDst(84532)==true`.
  - `depositTo` 0.05 ETH: Base proxy `0xe6c9d14c9f5766a842cbd26338f4785fdf1c5cb3e59239f99cd3b0e7be72cd86` status 0x1 block `0x3a93cb4`; Unichain proxy `0x682f0f1cb6b28db2b06e32b5a0ad388c1e6c64b97d1f8df461dc5f740d86d918` status 0x1 block `0x412ffd1`. Both `reserves(spoke)==50000000000000000`.
  - `registerSpoke` weight 5000: Base `0xf46078d4d40d44e1ab3f2748f0ba33b46d15e97937c28a1596febe1f0aac0f81` status 0x1 block `0x86dca5` timestamp 1795206462; Unichain `0x7eb8318f032f8cace2055e06ca73b881e9bc6d1d31e3c0539333a15b1941ebb8` status 0x1 block `0x86dca7` timestamp 1795206464. Ledgers active, poolBalance 0, before seed.
  - Filter wait: first `rnk_getFilters` sample parsed for these spokes already had both Active (poll elapsed 2.04 s; no inactive sample). Base uid `0x17961ff98810ce21a471917efd48f44f`, Unichain uid `0xe742cfeaf4850bc8892727dc978707c1`, wildcard topics, hub config Active. Upper bound from the Unichain register block timestamp 1795206464 to that sample is 54 s, including the gap before the focused poll. Held 60 s after the active sample (wall 1795206518 → 1795206578) before seed (Q4).
  - Seed Base 10000000000: mint `0xe5c1a2c8519bf4d3d5e232b4cdc5e564ccdf96155cf0f7e36897942786699d4e`, approve `0x484e4f128279c86c24f938e81916d77ccb304aae4bd4a07d8df966b3d516ae6a`, `addLiquidity` `0x47f828aeff6e4e5be20f743afcc787ba2230a92dbdcda2fea8d27011cc5fa49f` (selector `0x51c6590a`, depositId `0xe50570902d9c15dacc5166741b25bf562e51b7dfda28b67e996de6e3378a2d31`). React `LiquidityCredited` `0x69fed5c0464e31b769d894749d73d4e02351b1a494562f0f3fd54de400e68f29` block `0x86dd24`. Seed Unichain: mint `0x394af6c8eaba8a5f5192736a15f682253a8d95a7740cfc275de7887b697ee473`, approve `0xaccfa47bcf9b913c25ba641571470692409e922dfa0e6f0264818dac7e771a8d`, `addLiquidity` `0xa1b2a947687e8da16ae4a6f6d753c649f89acffeff64b2fada9332b850b95003` (depositId `0xf5d461afc11e4bb37ae33e5f939a4a951fbb42f24b7d80bc908a71803751ecf1`). React `0x6d12d9a12ba9e3c3eea5f7ac1600846b36f2d08d41aa869c4af13dd04f960477` block `0x86dd52`. Both `poolBalance` values were `10000000000` before smoke.
  - Smoke Base→Unichain, 1000000, maxFeeBps 100, deadline 1795207934 (source timestamp + 1200). Owner mint `0xdd99250d000272027bd8cb51449ded5a75cf607a28aeafe049439764b90d61ab`, approve `0x020773a4f499df3d63a1d6491ad56f01154cdcc6cdc9182b6f5d0c4937c4cd51`, origin `0xf7cd915c59d5e05de914fa604936141902132f3afeea385467564ec99be93782` block `0x3a942d0`, order `0x053dac2933642232aba8852f80a22983957fbeb5b874c8293f6dd876f0de865b`. React `0x42bd3c954529d9083be9d160959d49b60425ce6dce4666fcc46fc2970823113a` block `0x86dda6`. Fill `0xacd8f24b8a5e6c2b67132e8d2872c9d7d5e3649b688d6a640d05356b012a9fff` status 0x1 block `0x4130106` to the Unichain proxy. Status Filled, amountOut 999500, fee 5 bps. Recipient Unichain balance 0 → 999500. openedAtMs 1795206736000, filledAtMs 1795206738000. First poll at 3 s already Filled.
  - Smoke Unichain→Base, 1000000, maxFeeBps 100, deadline 1795208002 (source timestamp + 1200). Owner mint `0x85ecfdd8703e3b572f90c19d0d9e1faf4eba9017c73251e891c03eee257b50b2`, approve `0x684e56b17134e8e753d77fdd16c041ea7bed940badae337bc40095642309d47e`, origin `0xafa23d742a624283363962d89bbe96465348125ef564757af4ce765ae7ea903c` block `0x413014a`, order `0x42e79251e91cd31e1721e04c2dfed7ab04aef14910f83f19d22cb17505047a1c`. React `0x4e663af0cb06313487228ffbea4f737db333856e09dfb913a0a1cc0fdd836f98` block `0x86dde7`. Fill `0xca95714a06f8e2d93c18b20a4c8d4bb09f153b96bbc6da148be5d0ce8c731f9c` status 0x1 block `0x3a94435` to the Base proxy. Status Filled, amountOut 999500, fee 5 bps. Recipient Base balance 0 → 999500. openedAtMs 1795206806000, filledAtMs 1795206807400. First poll at 2 s already Filled.
  - After both smokes, each `poolBalance` is `10000000500` (the 500 fee from each direction stayed in that pool). `lockRegistry` `0x6f3b6bb986299dc3adfd27835c3a402217f610ab7325ff06215a45da4dc69140` status 0x1 block `0x86de30`, topic0 `0xe8cd6e279860bd2acc449e1fdc10c05b567d51fe47c70f447a82b0d0747baac5` (`RegistryLockedSet()`). `registryLocked()==true`. `SYSTEM.debt(hub)==0`. Hub balance `149813136800000000000`.
  - Owner recheck 2026-11-21: `registryLocked()==true`, `debt(hub)==0`, hub balance `149813136800000000000`. Both ledgers active, weight 5000, `poolBalance` `10000000500`. Lock receipt status `0x1` block `0x86de30`. Fill receipts `0xacd8f24b…` and `0xca95714a…` status `0x1`. Deployer tUSDC `999500` on each chain. Spoke reserves are `49998976861400000` and `49999761381950000` after the callback gas. No script edits.

#### D-4 · Deployments JSON and ABI sync
- **Obj:** One machine-readable source of addresses.
- **PRD:** §12.2.
- **Owner:** SA-OPS.
- **Deps:** D-3.
- **Deliverables:** `deployments/testnet.json` (incl. `web.url`, added once G-5 is live); `pnpm abi:sync`.
- **Success:** the SDK `loadDeployments()` validates; CI drift check clean.
- [x] **Status:** PASS — SA-OPS — 2026-11-21 — `loadDeployments()` accepts `deployments/testnet.json` — evidence: version 1, network testnet, 19 hubParams, five live addresses, pinned proxies and clocks; `pnpm abi:sync` refreshed hub and spoke ABIs · owner-verified 2026-11-21 b05985f
  - `WriteDeployments` wrote `deployments/testnet.json` with no broadcast. One-off vitest: `loadDeployments()` and `parseDeployments()` accepted it (1 passed). version 1, network `testnet`, 19 `hubParams`.
  - Hub `0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A` owner `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A`. Deploy receipt `0x156e2acf63cb730bd9b1c5432cc42076bd2d12641f1b0743b86a3298f1609f2a` status `0x1` block `0x86dc1b` (8838171). On-chain `owner()` matches.
  - Base tUSDC `0xbA95EaA5d0d2D82A144231c34ADDFCf91c456Cf0`, token receipt `0x2f096ede0972fd350b3dbb95c75881ec510eea6d5ac25d6510e95040ed2468d2` status `0x1` block `0x3a9364a`. Spoke `0xA2a49c3C39AEc9c45D47D54006A3466B202b16f9`, receipt `0x3a28125215e38800eda2c0b743a2b67b5a6319715ab00cccfe5da0a84a5d0c9e` status `0x1` block `0x3a93b4a` (61422410).
  - Unichain tUSDC `0xf0C4E5217fd4c57b881Bc6841d1A15260960af45`, token receipt `0x86b191912626457d4f52ab8608c311c7a60e56529e87dc92c98d85b5195d65c8` status `0x1` block `0x412fea1`. Spoke `0x483F26FA0a2470B90f7cBe37D95Ae0223837D726`, receipt `0x235856a66d5f2f41a4597cd66ef466b563e504e94991e49b92726a1c7e81d704` status `0x1` block `0x412ff9a` (68353946).
  - Pins: Base callback proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585`, Base ms clock `0x4200000000000000000000000000000000000030`, Unichain callback proxy `0x775c9B990ADe401060B78D0e98684eEf8d2466C1`, Unichain ms clock `0x0000000000000000000000000000000000000000`.
  - `deployedAt` `2026-11-20T20:34:42Z` from lock `0x6f3b6bb986299dc3adfd27835c3a402217f610ab7325ff06215a45da4dc69140` status `0x1` block `0x86de30` timestamp 1795206882. `gitCommit` `de7f7a6`. `web.url` `https://example.com`.
  - `pnpm abi:sync` wrote 4 ABI files. `tandemHub.ts` and `tandemSpoke.ts` changed. `erc20.ts` and `msClock.ts` stayed the same. A second `pnpm abi:sync` matched those bytes.
  - Owner recheck 2026-11-21: `loadDeployments()` accepted the file (version 1, 19 hubParams, the five live addresses). `pnpm --filter @tandem/sdk test` "44 passed". Another `pnpm abi:sync` left that same hub and spoke diff.

#### D-5 · Contract verification
- **Obj:** Judges can read the source.
- **PRD:** §16.3 step 11, Q7.
- **Owner:** SA-OPS.
- **Deps:** D-3.
- **Deliverables:** hub (Sourcify `--chain-id 5318007`), both spokes, and both tUSDC verified (Sourcify, or explorer verification if unsupported; record which).
- **Success:** all five contracts show verified source.
- **Docs:** `reactive-contracts.mdx` (Verifying).
- [x] **Status:** PASS — SA-OPS — 2026-11-21 — all five live contracts show Sourcify exact_match source — evidence: hub matchId 59614619; Base tUSDC 59614683; Base spoke 59614682; Unichain tUSDC 59614685; Unichain spoke 59614686 · owner-verified 2026-11-21 46a5408
  - Verifier: `forge verify-contract --verifier sourcify` from `contracts/`. solc `0.8.30+commit.73712a01`, optimizer on, optimizer_runs 200, viaIR false, evm cancun. Sourcify lists 5318007, 84532, and 1301 as supported (Q7). Each job returned `exact_match`.
  - Constructor args are the ABI-encoded suffix of each creation input after a byte-for-byte prefix match with the local init code. Receipts are status `0x1` and `contractAddress` matches the live address. Hub deploy value `0x821ab0d4414980000` (150e18) is `msg.value`.
  - TandemHub Lasna 5318007 `0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A`, tx `0x156e2acf63cb730bd9b1c5432cc42076bd2d12641f1b0743b86a3298f1609f2a`. Args: owner `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A`; HubParams minOrder 1000000, maxOrder 200000000, instantCap 25000000, flatFee 0, baseFeeBps 5, imbalanceSlopeBps 95, rebateBps 5, minFeeBps 0, maxFeeBpsCap 100, minDeadlineBuffer 60, retryAfter 30, maxDrainPerReact 1, cronSweepBatch 5, gasFill 350000, gasVoid 250000, gasConfirm 250000, gasRefund 300000, gasRelease 300000, gasSettle 150000. API: creationMatch `exact_match`, runtimeMatch `exact_match`, verifiedAt `2026-11-20T20:55:47Z`, matchId `59614619`. `?fields=stdJsonInput` serves `src/hub/TandemHub.sol` (`contract TandemHub`, 39683 bytes). https://sourcify.dev/server/v2/contract/5318007/0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A
  - TandemTestUSD Base Sepolia 84532 `0xbA95EaA5d0d2D82A144231c34ADDFCf91c456Cf0`, tx `0x2f096ede0972fd350b3dbb95c75881ec510eea6d5ac25d6510e95040ed2468d2`. Args: owner `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A`, faucetAmount 100000000, faucetCooldown 3600. API: both matches `exact_match`, verifiedAt `2026-11-20T20:56:13Z`, matchId `59614683`. `?fields=stdJsonInput` serves `src/token/TandemTestUSD.sol` (`contract TandemTestUSD`). https://sourcify.dev/server/v2/contract/84532/0xbA95EaA5d0d2D82A144231c34ADDFCf91c456Cf0
  - TandemSpoke Base Sepolia 84532 `0xA2a49c3C39AEc9c45D47D54006A3466B202b16f9`, tx `0x3a28125215e38800eda2c0b743a2b67b5a6319715ab00cccfe5da0a84a5d0c9e`. Args: callback proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585`, hub `0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A`, token `0xbA95EaA5d0d2D82A144231c34ADDFCf91c456Cf0`, ms clock `0x4200000000000000000000000000000000000030`, min 1000000, max 200000000, owner `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A`. API: both matches `exact_match`, verifiedAt `2026-11-20T20:56:12Z`, matchId `59614682`. `?fields=stdJsonInput` serves `src/spoke/TandemSpoke.sol` (`contract TandemSpoke`). https://sourcify.dev/server/v2/contract/84532/0xA2a49c3C39AEc9c45D47D54006A3466B202b16f9
  - TandemTestUSD Unichain Sepolia 1301 `0xf0C4E5217fd4c57b881Bc6841d1A15260960af45`, tx `0x86b191912626457d4f52ab8608c311c7a60e56529e87dc92c98d85b5195d65c8`. Args: owner `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A`, faucetAmount 100000000, faucetCooldown 3600. API: both matches `exact_match`, verifiedAt `2026-11-20T20:56:16Z`, matchId `59614685`. https://sourcify.dev/server/v2/contract/1301/0xf0C4E5217fd4c57b881Bc6841d1A15260960af45
  - TandemSpoke Unichain Sepolia 1301 `0x483F26FA0a2470B90f7cBe37D95Ae0223837D726`, tx `0x235856a66d5f2f41a4597cd66ef466b563e504e94991e49b92726a1c7e81d704`. Args: callback proxy `0x775c9B990ADe401060B78D0e98684eEf8d2466C1`, hub `0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A`, token `0xf0C4E5217fd4c57b881Bc6841d1A15260960af45`, ms clock `0x0000000000000000000000000000000000000000`, min 1000000, max 200000000, owner `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A`. API: both matches `exact_match`, verifiedAt `2026-11-20T20:56:17Z`, matchId `59614686`. https://sourcify.dev/server/v2/contract/1301/0x483F26FA0a2470B90f7cBe37D95Ae0223837D726
  - `?fields=compilation` on each record: compiler `0.8.30+commit.73712a01`, optimizer enabled runs 200, viaIR false, evmVersion cancun. Append `?fields=stdJsonInput` to any URL above to read the source.
  - Owner recheck 2026-11-21: Sourcify v2 returned creationMatch and runtimeMatch `exact_match` for all five (matchIds 59614619, 59614683, 59614682, 59614685, 59614686). Compiler `0.8.30+commit.73712a01`, optimizer runs 200, viaIR false, cancun. `?fields=stdJsonInput` serves `src/hub/TandemHub.sol`, both `src/token/TandemTestUSD.sol`, and both `src/spoke/TandemSpoke.sol`. No contract source edits.

#### D-6 · Callback gas calibration
- **Obj:** Gas limits that never starve callbacks on the older testnet proxies (R10).
- **PRD:** §10.3, R10, Q5.
- **Owner:** SA-OPS.
- **Deps:** D-3.
- **Deliverables:**
  - measured `gasUsed` per callback type per chain;
  - live `_extraGas` and `_maxChargeGas` read;
  - new limits ≥ 1.5 × measured + overhead, applied via `setParams`;
  - the table as status bullets.
- **Success:** every callback type succeeds live with the new limits.
- [x] **Status:** PASS — SA-OPS — 2026-11-21 — all five v1 callbacks succeeded on both chains under the final limits; gasSettle 150000→185467; maxDrainPerReact still 1; debt still 0 — evidence: setParams `0x67f3e8e1dbddc619a0c24b66ef01168c63040469a06bc52eb12456e0da689642` · owner-verified 2026-11-21 a4df247
  - Both proxies: `_extraGas` 80000, `_maxChargeGas` 50000, coeff 1100, same runtime `0x58346a43df5dfbbb297192e5cebf1617cdef9eade8463ae8896d481819649858`. No failure-event getter. `_calldataGasPerByte` and `_l1FeeOracle` revert. The live check is `gasleft() <= 130000` (`InsufficientGas`). Probe `0xfdd1c77e3b40de53b10efc05c656725064b420a80d2721190c96dd910721e6bd` is `InsufficientGas(55764, 130000)`.
  - Overhead used = 130000 reserve + gas already spent before that check (fill 46446/46434, settle and confirm 45707/45696, void and refund 45863/45851, Base/Unichain) + 1000 for the gap between the check and the child CALL. Limit = max(current, ceil(1.5×spoke + that overhead)). `gasRelease` left 300000. Non-gas fields and `maxDrainPerReact` 1 unchanged.
  - Table (type, chain, dest gasUsed, spoke, final limit). fill Base 116694 / 54598 / 350000 (`0x1a2ad01e6b6c75d895ed8cf17bb8cfbfe501da241bef0f3fa3f2d69b62302887`); fill Unichain 106290 / 44194 / 350000 (`0xddbe60b6c4b103c7868676f12fdc6b9589dbd5fd9487b9623a1010797d230c7b`). Smoke fills were higher (Base 133806 spoke 71698, Unichain 123390 spoke 61294) and 350000 still clears 1.5× those. void Base 86016 / 24513 / 250000 (`0x3bbeb77fade9fc694c44d733e5b902a8d7e3c5e605798b08c0ea17e116bff790`); void Unichain 86004 / 24513 / 250000 (`0xe8561085c86e43d7a48cb3fb5054a6e9485d2afe38c549d83be3b27dd5872126`).
  - confirm Base 65277 / 3950 / 250000 (`0x7ae66fde446e9e7d42c316bbc1203b51cf349c281867c5e78b3516251d28f76f`); confirm Unichain 65277 / 3950 / 250000 (`0x67755fbd524a47a06bd81ea0f44d960ea0f49e847d3a47df0a82a36c6e827916`). refund Base 89043 / 27540 / 300000 (`0xde6feba8dd03011e677bdfbb403419dec814a76794783d61701f8c8ae76c8004`); refund Unichain 89031 / 27540 / 300000 (`0xf6c82826db1aa2b5fdc008c1be8dfcd0c5880803ad77d4c244e7524bc2f382f4`). settle Base 67179 / 5840 / 185467 (`0x651ee51542b9fe599b957cf93e02c3ad8a2690bf7dcf30fab65e2cf9f72289d1`); settle Unichain 67155 / 5840 / 185467 (`0x1251f0dd04fe0f2c67e9b3d3a6ab12f360fb372fc3e0dc318b12c8593291993d`). Every receipt status `0x1` and gasLimit equals the final field.
  - Smoke settles at 150000 reverted before the spoke: Base `0x05cc3b24413dc25745bd0e42d3520739125501b7d672f9ae8465ebd235ead462` `InsufficientGas(104605, 130000)`; Unichain `0x01b45009a07b18b97c52c1187276a430f700f8e16a5f627ed75cd94a3b1200a9` `InsufficientGas(104617, 130000)`. Source orders stayed Open until the post-setParams settles above.
  - Void path, one chain at a time: `gasFill` temporarily 100000 so the fill reverted `InsufficientGas` and the order stayed FillPending (`0x768870fc4e72370dfa8d57a1ce541153f5f557774823e797e6dc0b734b8e1371`, `0x985f6a614019a62f1fa7d185f9c47eb5659e69c6fc0b867bb5a1d2e138dfd949`). After the source deadline, `requestRefund`. `gasVoid` and `gasRefund` stayed at the final 250000/300000. Restored `gasFill` 350000 after Base `0xf9e4d08a36768d9203c4b0ee1b1049a2fe24426312c3291aa5a6102c5a1aa64f` and after Unichain `0x7503ec5d3e1da6ca569c53bbb8a35dfff4e460968de2dfb5b46a76c5825a0292`.
  - After the last tx: `SYSTEM.debt(hub)=0`, both `debt(spoke)=0`, reserves Base `49993960485200000` and Unichain `49998541621100000`, `maxDrainPerReact` 1, hub not paused. No `depositTo`. `1.5×spoke+130000` alone is short because the proxy compares `gasleft()`, so the precheck is included once and not added on top of dest `gasUsed`.
  - Owner recheck 2026-11-21: `params()` is gasFill 350000, gasVoid 250000, gasConfirm 250000, gasRefund 300000, gasRelease 300000, gasSettle 185467, maxDrainPerReact 1, paused false. Hub debt 0 and both spoke debts 0. setParams status 1 block 8841738. Each listed callback receipt is status 1 and its gas limit matches that final field. Both smoke settles are status 0 at gas limit 150000. `deployments/testnet.json` still has the constructor gasSettle 150000.

#### D-9 · Final deployment decision (cutoff 2026-11-30 23:59 UTC)
- **Obj:** All evidence references the deployment judges will use.
- **PRD:** ADR-008, §16.3.
- **Owner:** SA-OPS + OWNER.
- **Deps:** CP4 inputs, P1 outcomes, R-1 fixes.
- **Deliverables:** either v1 declared final, or a v2 full redeploy (D-3 procedure) before the cutoff; the release commit tagged; the final addresses in the status.
- **Success:** a single final deployment; `deployments/testnet.json.gitCommit` equals the tag.
- **Failure:** a redeploy after the cutoff without an S1 reason and a HUMAN decision.
- [ ] **Status:** TODO

#### D-10 · Scheduled health check (GitHub Actions)
- **Obj:** Automatic alerting so judges never meet a broken app.
- **PRD:** §16.5, ADR-022, M2.
- **Owner:** SA-OPS.
- **Deps:** F-5, OPS-4.
- **Deliverables:** `.github/workflows/health.yml`:
  - `schedule` every 6 h plus `workflow_dispatch`;
  - runs `pnpm bench health` with public RPCs only (no secrets);
  - on failure, opens or updates one issue labelled `health` with the failing checks; on recovery, comments and closes it.
- **Success:** a manual dispatch with a forced-failure flag opens an issue; a normal run is green; the issue closes on recovery.
- **Failure:** secrets required; silent failures.
- **Verify:** Actions run links.
- [ ] **Status:** TODO

### 9.9 E — SDK (SA-APP)

#### E-1 · SDK foundation
- **Obj:** The single off-chain source of chains, ABIs, addresses, and types.
- **PRD:** §12.3, N5, T3.
- **Owner:** SA-APP.
- **Deps:** W0-3.
- **Deliverables:**
  - `lasna` via `defineChain`; `baseSepolia` and `unichainSepolia` from viem; explorer helpers;
  - an HTTP transport with a `User-Agent` header (Base Sepolia returns 403 otherwise);
  - runtime schema validation of `deployments/testnet.json`;
  - enums parity-checked against the ABI;
  - `RunRecord` / `Summary` types;
  - token ABI (tUSDC incl. `faucet`).
- **Success:** typecheck passes; parity test passes; the schema rejects bad fixtures.
- **Verify:** `pnpm --filter @tandem/sdk test && pnpm --filter @tandem/sdk typecheck`.
- [x] **Status:** PASS — SA-APP — 2026-11-17 — chains, deployment schema, enum ordinals, and tUSDC ABI match the PRD — evidence: `pnpm --filter @tandem/sdk test` "10 passed"; typecheck and lint clean · owner-verified 2026-11-17 0ab72dc

#### E-2 · SDK helpers, timing, stats, math ports
- **Obj:** Shared logic for bench and web, bit-exact with the contracts.
- **PRD:** §12.3, §15.3, T1, T3.
- **Owner:** SA-APP.
- **Deps:** E-1, B-1, W0-3.
- **Deliverables:**
  - `hub.ts`, `spoke.ts`, `token.ts` (faucet call, cooldown remaining, balances), `time.ts`, `stats.ts`, `fee.ts`, `orderId.ts`;
  - `getLogs` chunking (≤ 200 blocks Base Sepolia, ≤ 1000 Unichain Sepolia; measure Lasna's limit and record it).
- **Success:** `orderId.ts` and `fee.ts` match `contracts/test/vectors/*.json` exactly; after D-4, a live smoke script reads the ledger and a quote.
- **Failure:** floating-point arithmetic in the fee port.
- [x] **Status:** PASS — SA-APP — 2026-11-17 — fee and order-id ports match the golden vectors — evidence: `pnpm --filter @tandem/sdk test` "44 passed"; typecheck and lint clean · owner-verified 2026-11-17 3d3d10f
  - Lasna `eth_getLogs` inclusive limit measured at 30,000 blocks (`-32012` at 30,001) on 2026-11-17. Base Sepolia chunks at 200, Unichain Sepolia at 1000.

### 9.10 F — bench (SA-APP)

#### F-1 · `bench setup` and `bench run`
- **Obj:** Trustworthy loop records.
- **PRD:** §12.4, §17, N7.
- **Owner:** SA-APP.
- **Deps:** E-2, D-4, OPS-5.
- **Deliverables:**
  - `setup` (faucet claims and approvals; balance report);
  - `run` with the PRD flags: WebSocket watch with polling fallback, 120 s timeout followed by an automatic poke, direction alternation;
  - append-only `results/runs.jsonl`;
  - `--dry-run` against anvil.
- **Success:** ≥ 10 successful runs per direction live; records validate; leg math unit-tested.
- **Failure:** failed runs dropped.
- **Verify:** `pnpm bench run --direction both --count 20 --amount 1000000 --tier instant`.
- [x] **Status:** PASS — SA-APP — 2026-11-21 — 11 filled instant runs each direction, JSONL validates, leg math tested — evidence: `pnpm --filter @tandem/bench test` "39 passed, 0 failed"; typecheck clean; live `pnpm bench run --direction both --count 20 --amount 1000000 --tier instant` 10 filled each direction, exit 0 · owner-verified 2026-11-21 6ffefe4
  - Dry-run `pnpm bench run --direction both --count 2 --amount 1000000 --tier instant --interval-ms 0 --dry-run` printed `dry-run: stub transport, no public broadcast` and wrote only a temp JSONL. The dry-run test asserts `fetch` and `WebSocket` stay at 0 and `results/runs.jsonl` is untouched.
  - `pnpm bench health` exited 0 before the campaign (hub 149.3219971 lREACT, debt 0, both drifts 0, proxies 80000/50000, example.com HTTP 200).
  - `results/runs.jsonl` has 23 lines and `validateRunJsonl` reports none. Filled 84532->1301: 11. Filled 1301->84532: 11. Error: 1 (kept). Timeout: 0. The error is `Block 68383622 on chain 1301 was not found` for src `0xff8a6e90f71495f4a2ff6738bb0c7b53a94d9be0052447c6459cca2eb7fb2eb2`.
  - Campaign sample 84532->1301 order `0x701881218d75ae36a3dfa11ed30b7a1779edec76509085ab66ea2c5236fb9893`, src `0x3726aaa1c4234a9082c872a7606aa7bf2ed9aecde11255c8675884897d1f78b1`, dst `0x091d9656a78f18a184efa8baeb589ec919f90ed5c5b385d7cbdd0f414ee42275`, userPerceivedMs 3920. Sample 1301->84532 order `0x6cfabc47598922fb0e3efa96b35c03d2977d29075148143af873c313ae229942`, src `0x6a144ec1e21103ac2521da5c058e0d1071e95267e560791177c8edb26b0ecb40`, dst `0x87884af1a848d218a99bfff9e9222ad73a05f1d1d6f3a1305bdd8f8881577b29`, userPerceivedMs 4975.
  - Filled-leg ranges: chainClockTotalMs 1200–2600, srcToHubMs −1400–0, hubToDstMs 2000–4000, observerTotalMs 2077–3667, userPerceivedMs 3375–5950. Every fill in the campaign was observed via WebSocket.
  - Setup claimed the faucet and approved both bench wallets on both chains (Base approve `0x0151c0e39071bde6a1244fd4a40bd041f58fb5f7a43611879cb54f29fc4fe215`, Unichain approve `0xedc956350168f4405357900292dabf8ebf8e623cf6e1d690e7bdb7284db99de1`). A same-report Unichain allowance read was 0; a later `cast call` showed max uint256.
  - Deviations: dry-run is an in-memory stub, not an anvil fork. `hubToDstMs` uses the last `FillRequested`, not a later `OrderFillObserved`. Missing Unichain blocks are retried for 15s. Negative `srcToHubMs` is kept (clock skew). viem is resolved from `@tandem/sdk`'s install. Docs pins unchanged (`documentation` `0ac3064f`, `reactive-lib-omni` `3ade0dcf`).
  - Owner recheck 2026-11-21: `pnpm --filter @tandem/bench test` "39 passed", typecheck clean. `results/runs.jsonl` has 23 lines: 11 filled 84532->1301, 11 filled 1301->84532, and the kept error for src `0xff8a6e90f71495f4a2ff6738bb0c7b53a94d9be0052447c6459cca2eb7fb2eb2`. Sample receipts `0x3726aaa1…`, `0x091d9656…`, `0x6a144ec1…`, and `0x87884af1…` are status 1. No private keys in the record.

#### F-2 · `queue-demo` and `refund-demo` (incl. `--with-void`)
- **Obj:** Evidence for queue-settle, direct refund, and void → refund.
- **PRD:** §12.4, §15.4 G2, SPK-1 finding 5.
- **Owner:** SA-APP.
- **Deps:** F-1. `--with-void` uses the deployer key, scheduled with SA-OPS by the OWNER.
- **Deliverables:** both commands; `--with-void` restores params in a `finally` block and records both `setParams` txs.
- **Success:** ≥ 1 live record of each flow before CP4; `params()` identical before and after.
- [ ] **Status:** TODO

#### F-3 · `summarize`, `--check`, `verify-loop`
- **Obj:** Judge-ready evidence.
- **PRD:** §12.4, §17, N4.
- **Owner:** SA-APP.
- **Deps:** F-1.
- **Deliverables:**
  - `summarize` writes `results/summary.json` and copies both files into `apps/web/public/results/`;
  - `--check` exits non-zero if any M6/M7 threshold is unmet;
  - `verify-loop <id> [--markdown]` works **without keys** and emits README-ready rows.
- **Success:** correct on pass and fail fixtures and on 5 live orders.
- **Verify:** `pnpm bench summarize --check; echo $?`; `env -u BENCH_PRIVATE_KEYS -u DEPLOYER_PRIVATE_KEY pnpm bench verify-loop <id>`.
- [ ] **Status:** TODO

#### F-4 (P1) · `bench cctp`
- **Obj:** A measured head-to-head with CCTP v2 Fast on the same route.
- **PRD:** P1-3, §17.7.
- **Owner:** SA-APP.
- **Deps:** E-2, SPK-2.
- **Deliverables:** `cctp-fast` records in `results/cctp-runs.jsonl`, included in the summary.
- **Success:** ≥ 20 runs per direction with the same wallets and clocks.
- **Failure:** comparison numbers not produced by this command.
- [ ] **Status:** TODO

#### F-5 · `bench health`
- **Obj:** Detect funding, debt, drift, and URL problems.
- **PRD:** §12.4 (`health`), §10.4, Q5, Q9.
- **Owner:** SA-APP.
- **Deps:** E-2, D-4.
- **Deliverables:** checks for:
  - hub balance, debt, and reserves;
  - per spoke: proxy debt, reserves, native balance, token balance vs. `poolBalance + escrow`;
  - live `_extraGas` / `_maxChargeGas` vs. the D-6 values;
  - hosted URL reachable;
  - support for both `CallbackPosted` locations.

  Exits non-zero on any debt, hub < 20 lREACT, negative drift, or an unreachable URL. Includes a `--force-fail` flag for testing D-10.
- **Success:** correct exit codes on healthy and unhealthy fixtures; a live run exits 0.
- [x] **Status:** PASS — SA-APP — 2026-11-21 — fixture exit codes match the health rules and live `pnpm bench health` exited 0 — evidence: 23 passed, 0 failed; live hub 149.3219971 lREACT, debt 0, both drifts 0, proxies 80000/50000, example.com HTTP 200 · owner-verified 2026-11-21 059076a
  - Fixtures exit 1 for hub debt, spoke debt, hub balance 20 lREACT−1, negative drift, `_extraGas` 80001, `_maxChargeGas` 49999, HTTP 503, and a thrown URL. Exactly 20 lREACT and positive drift exit 0.
  - Both `CallbackPosted` addresses are queried (topic `0xc10efa04ec3c0cf80c1776fbd473f14f41fd73580045dc415ce3abb7a478d817`). An empty result is not a failure; a query error is.
  - Live hub `0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A` balance 149321997100000000000 wei, debt 0, reserves 0. Both spokes debt 0 and drift 0 (token 10000013500 = poolBalance 10000013500 + escrow 0).
  - Live proxies match D-6 (`_extraGas` 80000, `_maxChargeGas` 50000). Journal `0x…fffFfF` had 61 logs and `0x8888…` had 0 in blocks 8844310–8846309. `https://example.com` HTTP 200. Exit 0.
  - `pnpm bench health --force-fail` still ran the checks, printed `FAIL FORCED FAILURE (--force-fail)`, and exited 1.
  - `_calldataGasPerByte` and `_l1FeeOracle` are not called. Constructor `gasSettle` 150000 vs live 185467 is not treated as drift.
  - Owner recheck 2026-11-21: selectors match `cast sig`. `pnpm --filter @tandem/bench test` "23 passed", typecheck and lint clean. Live `pnpm bench health` exited 0 (hub 149321997100000000000 wei, both debts 0, both drifts 0, overhead 80000/50000, example.com HTTP 200). `--force-fail` exited 1.
  - Docs pins unchanged (`documentation` `0ac3064f`, `reactive-lib-omni` `3ade0dcf`). `@tandem/sdk` is a `workspace:^` dependency; `pnpm install` updated the lockfile for the owner.
  - Node cannot strip-load the SDK (enums, `.js` specifiers). `pnpm bench` uses `--experimental-transform-types` and `packages/bench/ts-resolve.mjs`.

#### F-6 · Benchmark campaign — gate G3
- **Obj:** The headline latency evidence.
- **PRD:** §15.4 G3, §17, §6.5.
- **Owner:** SA-APP.
- **Deps:** F-1, F-2, F-3, F-5, D-6, D-9.
- **Deliverables:**
  - a campaign on **≥ 2 separate days** on the final deployment: Instant ≥ 100 per direction, Verified ≥ 20, queue-settle ≥ 10, refund ≥ 5 (+ CCTP if F-4 is done);
  - `results/` ready for the OWNER to commit;
  - `bench health` green afterwards;
  - counts, success rates, and anomalies as status bullets.
- **Success:** `pnpm bench summarize --check` exits 0.
- **Failure:** reruns used to hide failures; a non-final deployment.
- [ ] **Status:** TODO

### 9.11 G — hosted web app (SA-WEB)

Stack per PRD §12.5 and ADR-019. No backend (CORS verified).

#### G-1 · Web scaffold
- **Obj:** The app shell.
- **PRD:** §12.5.
- **Owner:** SA-WEB.
- **Deps:** E-1.
- **Deliverables:**
  - `apps/web` with SDK chains and an injected connector; network switching;
  - layout and navigation (Bridge, Pool, Proof);
  - global states: no wallet, wrong network, RPC error with backoff, hub paused, route paused;
  - a **mock mode** (`NEXT_PUBLIC_MOCK=1`) that works before D-4.
- **Success:** `pnpm --filter web build` and lint pass; all pages render in mock mode.
- **Failure:** secrets in client code.
- **Docs:** wagmi and Next.js current docs (Context7).
- [x] **Status:** PASS — SA-WEB — 2026-11-17 — mock shell builds and the three routes render — evidence: `pnpm --filter web build`, lint, and typecheck clean; HTTP 200 for `/`, `/pool`, `/proof` with `NEXT_PUBLIC_MOCK=1`, including hub-paused, route-paused, and rpc-error · owner-verified 2026-11-17 7373fe2
  - Wallet switching is limited to Base Sepolia and Unichain Sepolia. Lasna is read-only. No contract addresses are hardcoded.

#### G-7 · Judge self-serve panel and in-app faucet
- **Obj:** Judges can use Tandem with zero prior setup beyond testnet ETH.
- **PRD:** §7.0 (J0), §12.5 (judge self-serve elements), §11.7.
- **Owner:** SA-WEB.
- **Deps:** G-1, E-2 (live: D-4).
- **Deliverables:**
  - a "Try it in 3 steps" panel on `/`: (1) connect a wallet, with links to Base Sepolia and Unichain Sepolia ETH faucets; (2) **"Get test tUSDC"**, calling `faucet()` on the selected chain and showing the cooldown remaining after `FaucetCooldown`; (3) bridge;
  - tUSDC balances on both chains;
  - a "no wallet? see Proof" link;
  - a clear error when the wallet has no ETH.
- **Success:** a live faucet claim updates the balance within one refresh; a cooldown revert renders as remaining time, not a raw error.
- [ ] **Status:** IN PROGRESS — SA-WEB — started 2026-11-17 — mock panel only; a live faucet claim waits on D-4
  - Mock `/` (`NEXT_PUBLIC_MOCK=1`): "Try it in 3 steps", injected connect, Base Sepolia ETH faucet `https://portal.cdp.coinbase.com/onchain-tools/faucet`, Unichain Sepolia ETH faucet `https://console.optimism.io/faucet/`, sample tUSDC 100.00 and 50.00 labelled sample data, "No wallet? See Proof" to `/proof`, step 3 to the existing `#bridge-desk`. `?eth=empty` shows the no-ETH error with no wallet. HTTP 200 for `/`, `/?eth=empty`, `/pool`, and `/proof`.
  - Mock Get test tUSDC credits the sample balance and a 1 hour cooldown and does not call `writeContract`. A second claim renders `FaucetCooldown` as remaining time through `faucetCooldownRemaining` (`59 minutes 59 seconds` one second later). `node --experimental-strip-types apps/web/try-model.check.ts` passed. That button was not clicked in a browser.
  - A missing deployment stays unpublished (`data-try-panel="unpublished"`, `data-deployment="missing"`): claim disabled, no sample balances, no second RPC client. HTTP 200. When the deployment is ready and wagmi's public client for that chain exists, Get test tUSDC calls `faucet()`. `pnpm --filter web lint`, `typecheck`, and `build` passed 2026-11-17. Not PASS. A live faucet claim waits on D-4.
  - Owner recheck 2026-11-17: lint, typecheck, build, and `try-model.check.ts` passed. HTTP 200 for `/` and `/?eth=empty` with `NEXT_PUBLIC_MOCK=1`; the empty-ETH copy is present only on `?eth=empty`. The sample claim button was not clicked.

#### G-2 · Bridge page and live timeline
- **Obj:** The core journeys J1–J5.
- **PRD:** §7.1–§7.5, §12.5 `/`.
- **Owner:** SA-WEB.
- **Deps:** G-1, E-2 (live: D-4).
- **Deliverables:**
  - inputs: direction, amount, recipient, deadline, max fee;
  - live quote (3 s refresh), tier badge, fillable/queue position, ETA from `summary.json` p50;
  - Approve → Bridge;
  - Timeline with stopwatch and per-step explorer links;
  - queued, refund (after the deadline), and stuck > 30 s (Poke) states.
- **Success:** live bridges in both directions complete in the UI; the timeline matches `verify-loop` for the same order within one block interval per chain.
- **Failure:** "filled" shown before the destination `OrderFilled` is observed; buttons offered that would revert.
- [ ] **Status:** IN PROGRESS — SA-WEB — started 2026-11-17
  - Mock desk on `/` (`NEXT_PUBLIC_MOCK=1`): 3s quote refresh, Approve and Bridge advance a local timeline and send no transaction, Filled only after a destination step, and Queue / refund-after-deadline / stuck-then-Poke are reachable without a wallet. `pnpm --filter web lint`, `typecheck`, and `build` passed 2026-11-17. Not PASS.
  - Live quote is not called. No public hub client is wired, and `deployments/testnet.json` is absent, so `/` shows “A live quote appears after the hub is published.” and Approve/Bridge stay disabled (`flow-unpublished`).
  - Live bridges and the verify-loop match wait on D-4 and F-3. `public/results/summary.json` is absent, so the ETA label is the sample fixture, not a measured p50.
  - Owner recheck 2026-11-17: `pnpm --filter web lint`, `typecheck`, and `build` passed; `node --experimental-strip-types apps/web/bridge-model.check.ts` passed. HTTP 200 for `/`, `/pool`, `/proof`, and the hub-paused, route-paused, and rpc-error previews with `NEXT_PUBLIC_MOCK=1`. The 30s Poke click-through was not repeated.

#### G-3 · Pool page and LP deposit
- **Obj:** Make "liquidity moves to where it's needed" visible.
- **PRD:** §12.5 `/pool`, §11.5.5, §11.5.6.
- **Owner:** SA-WEB.
- **Deps:** G-1, E-2 (live: D-4).
- **Deliverables:** per-chain bars (pool, reserved, escrow, target); totals; share price; fee curve from `fee.ts` for both directions; LP panel (shares, value, Add liquidity); Withdraw shown only if B-9/A-4 are deployed.
- **Success:** values equal `cast call` outputs; the fee curve at the current state equals `hub.quote`; a live deposit updates shares.
- [ ] **Status:** IN PROGRESS — SA-WEB — started 2026-11-17 — mock only; live deposit waits on D-4
  - Mock `/pool` (`NEXT_PUBLIC_MOCK=1`): per-chain pool, reserved, escrow, and target bars from the fixture ledgers; totals 5,000.00 tUSDC and 5,000.00 shares; share price 1.00 tUSDC per share. Labelled sample data.
  - Fee curve calls SDK `quoteFee` both ways. `node --experimental-strip-types apps/web/pool-model.check.ts` passed: 10 tUSDC is 69 bps Base to Uni and 2 bps Uni to Base; §11.5.6 worked example is 24 bps then 5 bps.
  - Add liquidity advances a local ShareMath deposit and updates shares, value, bars, and the curve. Headless click: 100 tUSDC on Uni mints 100.019999 shares and the 10 tUSDC fee falls from 69 bps to 66. No transaction. Clear restores the fixture. Withdraw is hidden; B-9 and A-4 are not deployed.
  - A missing deployment stays unpublished (`data-deployment="missing"`): no sample balances, no deposit form, no pool RPC client.
  - `pnpm --filter web lint`, `typecheck`, and `build` passed 2026-11-17. Not PASS. A live deposit and cast-call equality wait on D-4. Hub share minting is still B-6.
  - Owner recheck 2026-11-17: lint, typecheck, build, and `pool-model.check.ts` passed. HTTP 200 for `/pool` with `NEXT_PUBLIC_MOCK=1` includes Add liquidity, share price, and both chain names. The Add liquidity click-through was not repeated.

#### G-4 · Proof and order pages
- **Obj:** In-app evidence that needs no wallet.
- **PRD:** §12.5 `/proof`, `/order/[orderId]`.
- **Owner:** SA-WEB.
- **Deps:** G-1, F-3.
- **Deliverables:**
  - `/proof`: summary table, histogram, per-leg bars, latest-20 loops with 3 explorer links each, verified addresses, caveats (all from `public/results/*` and the deployments JSON);
  - `/order/[id]`: hub `getOrder`, `findHubTxs`, spoke receipts.
- **Success:** renders the committed results; `/order/<id>` works for every README triple.
- [ ] **Status:** TODO

#### G-5 · Public deployment on Vercel (P0)
- **Obj:** The judge deliverable is live.
- **PRD:** P0-7, §16.5, ADR-022.
- **Owner:** SA-WEB (HUMAN for account access).
- **Deps:** G-2, G-3, G-4, G-7, OPS-4.
- **Deliverables:**
  - Vercel project for `apps/web` (production from `main`; `NEXT_PUBLIC_*` env only);
  - URL recorded in the status (the OWNER adds it to the README; SA-OPS adds it to `deployments/testnet.json` → `web.url`);
  - a scripted no-wallet smoke test (e.g., Playwright) against the hosted URL: `/` loads with a live quote, `/proof` renders, one `/order/<id>` renders.
- **Success:** the smoke test passes on the hosted URL; the hub address shown equals `deployments/testnet.json`; HUMAN's J0 run (CP4) succeeds.
- **Failure:** the hosted site points to stale deployments or results.
- [ ] **Status:** IN PROGRESS — OWNER — 2026-11-21 — production https://tandem-eta-eight.vercel.app (`shreyas-sovanis-projects/tandem`, root `apps/web`). Hub address renders from the bundled deployments file. `/proof` is still the empty shell, `/order/[id]` does not exist, and the no-wallet smoke test has not passed.
  - Vercel Authentication was on for `*.vercel.app`. It is turned off so the production alias is public. Firewall and DDoS mitigation stay on.

#### G-6 (P1) · Proof extensions and P1 UI
- **Obj:** Show the "why Omni" model and the CCTP comparison; expose P1 contract features if deployed.
- **PRD:** P1-5, §17.6, §17.7.
- **Owner:** SA-WEB.
- **Deps:** G-4 (+ F-4 / B-9 / A-5).
- **Deliverables:** a **modelled** "why Omni" chart, clearly labelled; a CCTP chart from measured data only; Withdraw UI; permit flow.
- **Success:** each chart cites its data source.
- **Failure:** a model presented as a measurement.
- [ ] **Status:** TODO

### 9.12 H — README, operations, video, submission (OWNER, HUMAN)

#### H-2 · Judge-first `README.md`
- **Obj:** The single product document for judges.
- **PRD:** §18.2, §13.1, §17.
- **Owner:** OWNER.
- **Deps:** F-3, F-6, D-5, G-5.
- **Deliverables:** README per PRD §18.2:
  - **live URL first**, then the 3-step "Try it yourself" guide and the "For judges" table;
  - ≥ 5 triples from `verify-loop --markdown`;
  - measured latency plus how it is measured;
  - how it works; trust model and limitations (with the registry-lock tx); verified addresses;
  - run-it-yourself; credits.
- **Success:** R-4 passes; every number comes from `results/`.
- **Failure:** hand-typed numbers or links.
- [ ] **Status:** TODO

#### H-6 · `OPERATIONS.md` (one page)
- **Obj:** HUMAN can keep the app alive through judging.
- **PRD:** §14, §16.4, §16.5.
- **Owner:** OWNER (commands from SA-OPS).
- **Deps:** D-3, F-5, D-10.
- **Deliverables:** health check; what to do when a `health` issue opens; top-up commands (hub, spokes); add tUSDC liquidity; pause/unpause; poke and admin resend; the redeploy rule.
- **Success:** each command was executed at least once on testnet.
- [ ] **Status:** TODO

#### H-3 · Demo video (≤ 2:59)
- **Obj:** Submission requirement and first impression.
- **PRD:** §18.1.
- **Owner:** OWNER (script and shot list); HUMAN (recording and upload).
- **Deps:** G-5, F-6.
- **Deliverables:** a script following PRD §18.1, including the faucet → bridge on the hosted URL and "try it yourself at <URL>"; the unlisted upload link in the status.
- **Success:** ≤ 2:59; every number on screen matches `summary.json`.
- [ ] **Status:** TODO

#### H-5 · Public-release hygiene
- **Obj:** Safe and legal to publish.
- **PRD:** C4.
- **Owner:** OWNER + HUMAN.
- **Deps:** OPS-4, H-2.
- **Deliverables:**
  - MIT `LICENSE`;
  - no secrets in history (`git log -p | grep -E 'PRIVATE_KEY=0x[0-9a-fA-F]{64}'` returns nothing);
  - `docs/omni/` untracked per OPS-4;
  - attributions for submodules;
  - repo switched to public; description and topics set.
- **Success:** a logged-out browser can open the repo; checks clean.
- [ ] **Status:** TODO

#### H-4 · DoraHacks submission
- **Obj:** Submit with every required field.
- **PRD:** §18.3, `info.txt`.
- **Owner:** HUMAN.
- **Deps:** R-4, H-3.
- **Deliverables:** submission for **Every Second Counts** with:
  - **the live app URL**;
  - the public repo;
  - addresses (hub, spokes, tUSDC);
  - ≥ 5 triples;
  - the video link.

  Confirmation noted in the status.
- **Success:** submitted by 2026-12-05 12:00 UTC.
- [ ] **Status:** TODO

### 9.13 P2 — stretch (not before CP5; only if the date is ≤ Dec 1)

| ID | Item | Note |
|---|---|---|
| P2-1 | CCTP rebalancer | Out of scope with tUSDC (ADR-020) |
| P2-2 | Guardian escape hatch | Contract change ⇒ redeploy before the cutoff |
| P2-3 | Third chain (Ethereum Sepolia) | Registry locked ⇒ redeploy before the cutoff |
| P2-4 | ERC-7683-shaped order interface | Re-read the draft spec; contract change |
| P2-5 | Rolling-window caps | Contract change |

- [ ] **Status (P2 decision at CP5):** TODO

---

## 10. Integration contracts between components

- **Hub ↔ spoke:** only events (§11.4.2) and payloads (§10.3), both frozen. `InterfaceConformance.t.sol` stays green. Neither side assumes delivery order; the harness policies prove it.
- **Contracts → SDK, bench, web:**
  - ABIs only via `pnpm abi:sync` (CI drift check);
  - golden vectors in `contracts/test/vectors/*.json` (changes need an ADR);
  - addresses only from `deployments/testnet.json` through `loadDeployments()`. Hardcoded app addresses are a defect, except the platform constants in the SDK.
- **Bench → web and README:** `results/*` is written only by the bench; `summarize` copies both files into `apps/web/public/results/`; README numbers and triples come from `summary.json` and `verify-loop --markdown`.
- **Ops → everyone:** after any deployment, SA-OPS updates `deployments/testnet.json` and runs `pnpm abi:sync`. The OWNER commits and notes the deployment version in the D-3 or D-9 status.
- **Web ↔ hosting:** production deploys from `main`. Any change to deployments or results requires a fresh Vercel deploy plus the G-5 smoke test.

---

## 11. Failure handling and escalation

### 11.1 Severity

| Severity | Definition | Response |
|---|---|---|
| **S1** | Critical-path or safety threat, or a false platform assumption (SPK-1 cannot loop; live proxy contradicts R9/R10; `InvariantAlarm` on the live hub; app down during judging) | Report to the OWNER immediately. The OWNER informs HUMAN the same hour; HUMAN contacts Reactive support if the platform is at fault. |
| **S2** | Blocks one task or checkpoint (failing tests, CI red, RPC limits, funding) | FAIL or BLOCKED status within 2 h; the OWNER re-plans |
| **S3** | Quality issue that blocks nothing | Note it in the status |

### 11.2 Pre-approved fallbacks

| Situation | Timebox | Fallback |
|---|---|---|
| Sourcify unsupported for 84532/1301 | 2 h | Explorer verification |
| Public WebSocket RPC unreliable | 2 h | HTTP polling, with the lag disclosed in caveats |
| Lasna or testnet outage | 4 h | Pause the campaign; retry the next day; keep the dates in the status |
| Callback gas starvation | — | Recalibrate via `setParams` (no redeploy) |
| CCTP API unclear (SPK-2) | Nov 26 | F-4 DROPPED; the README cites docs (~8 s) |
| Bug found before the cutoff | Nov 30 | Fix → focused re-review → full redeploy → re-run smoke and campaign |
| Bug found after the cutoff or during judging | — | Parameter mitigation (pause a route, adjust caps) plus disclosure. A redeploy only for S1 safety issues, by HUMAN decision; the README is then updated with the new addresses. |
| Vercel blocked | 4 h | Another static host (e.g., Netlify or GitHub Pages via static export), same smoke test. The hosted judge deliverable is not optional. |
| `react(OrderOpened)` gas target missed | 4 h of optimisation | ADR raises the target; M10 unchanged |
| Spec ambiguity | 4 h | The OWNER decides and records an ADR |

### 11.3 Checkpoint slip protocol

When a checkpoint fails, the OWNER sets its status to FAIL with the root cause, a new date, and the scope cuts, in this order:

1. P2 items (already excluded);
2. P1 items;
3. polish (G-6, extra charts).

**P0 is never cut.** The hosted judge deliverable (G-5, G-7) is P0. HUMAN approves. The CP6 freeze and submission dates do not move.

### 11.4 Honesty rules

- Never mark PASS to unblock others.
- Never edit `results/` by hand.
- Never discard failed benchmark runs.
- Never publish a number the bench did not produce.
- Never delete a FAIL reason when retrying (keep it as `(prev FAIL: …)`).

---

## 12. Final acceptance checklist

The OWNER ticks each item **with an evidence link** at CP6.

**Judge deliverable**
- [ ] Hosted URL live; the README's first link points to it; `deployments/testnet.json.web.url` matches.
- [ ] HUMAN completed J0 on the hosted URL with a fresh wallet: faucet → bridge both directions → completed timelines (tx links recorded).
- [ ] `/proof` and `/order/<id>` render without a wallet for every README triple.
- [ ] Hub ≥ 150 lREACT, no debt; spokes funded, no debt; ≥ 10,000 tUSDC liquidity per chain.
- [ ] The scheduled health workflow is green, and a forced-fail test opened and closed an issue.

**Contracts and evidence**
- [ ] Final deployment declared (D-9); hub, spokes, and tUSDC verified; registry locked (tx in the README).
- [ ] G2: all P0 flows executed live on the final deployment.
- [ ] G3: `pnpm bench summarize --check` exits 0; `results/` committed.
- [ ] 0 `InvariantAlarm` events; R-3 live audit clean.

**Quality**
- [ ] CI green on the release commit; invariants 256×50 green.
- [ ] R-1 and R-2: 0 open Critical or High.
- [ ] R-3 reproducibility passes; QA-1 traceability 100 %.

**Docs and submission**
- [ ] README per PRD §18.2; R-4 passed; guardrails clean.
- [ ] `OPERATIONS.md` present and exercised.
- [ ] Video ≤ 2:59, linked.
- [ ] Repo public, MIT licensed, no secrets.
- [ ] DoraHacks submitted (live URL, repo, addresses, triples, video) by 2026-12-05 12:00 UTC.

---

## 13. Unresolved assumptions register

| ID | Unknown | Resolved by | Default |
|---|---|---|---|
| Q1 | Multi-track or multi-project eligibility | OPS-3 | Every Second Counts only |
| Q2 | Missed events replayed after a debt is cleared? | SPK-3, OPS-3 | Assume dropped; recovery via poke, H12, `reannounceDeposit`, CRON |
| Q3 | Per-chain delivery order | SPK-3, OPS-3 | Assume none (harness tests reordering) |
| Q4 | Subscription activation delay | SPK-1, D-3 | Wait for `rnk_getFilters` + 60 s |
| Q5 | Testnet proxy upgrades | F-5 / D-10 monitoring | Recalibrate (D-6) |
| Q6 | Circle Iris v2 sandbox API | SPK-2 | F-4 dropped; cite docs |
| Q7 | Sourcify for 84532/1301 | D-5 | Explorer verification |
| Q9 | `CallbackPosted` location | SPK-1, F-5 | Support both addresses |
| Q10 | Judging duration | OPS-3 | ≈ 4 weeks of funding |
| R10 | 100k-gas callback behaviour on the old proxies | SPK-1 | `--with-void` accepts either revert or `CallbackFailure` |
| U1 | Lasna `eth_getLogs` range limit | E-2 | Small recent ranges; document the measured limit |
| U2 | Sponsor docs license (none found) | OPS-4 | Keep `docs/omni/` out of the public repo |
| U3 | `react(OrderOpened)` ≤ 250k feasible? | B-2, B-7 | Resolved by ADR-024: target raised to the 600,000 hard cap |
| — | Resolved: Q8 permit (tUSDC has permit); viem `unichainSepolia`; browser CORS; sponsor sources unchanged | — | — |

---

## 14. Appendix: commands and dispatch template

### 14.1 Common commands

```bash
# contracts (use a per-role out/cache when running in parallel)
cd contracts && forge build && forge test --out out-$ROLE --cache-path cache-$ROLE
forge test --match-path 'test/invariant/*'
forge test --match-path test/integration/Gas.t.sol -vv
forge fmt --check

# TS
pnpm install && pnpm -r typecheck && pnpm -r lint && pnpm -r test
pnpm abi:sync && git diff --exit-code packages/sdk/src/abi
pnpm --filter web build

# balances / health
cast balance $ADDR --rpc-url $LASNA_RPC_URL
cast balance $ADDR --rpc-url $BASE_SEPOLIA_RPC_URL
cast balance $ADDR --rpc-url $UNICHAIN_SEPOLIA_RPC_URL
cast call 0x8888888888888888888888888888888888888888 "debt(address)(uint256)" $HUB --rpc-url $LASNA_RPC_URL
cast call $BASE_SEPOLIA_CALLBACK_PROXY "debt(address)(uint256)" $BASE_SPOKE --rpc-url $BASE_SEPOLIA_RPC_URL
pnpm bench health; echo "exit=$?"

# top-ups (also in OPERATIONS.md)
cast send 0x8888888888888888888888888888888888888888 "depositTo(address)" $HUB --value 10ether --rpc-url $LASNA_RPC_URL --private-key $DEPLOYER_PRIVATE_KEY
cast send $BASE_SEPOLIA_CALLBACK_PROXY "depositTo(address)" $BASE_SPOKE --value 0.02ether --rpc-url $BASE_SEPOLIA_RPC_URL --private-key $DEPLOYER_PRIVATE_KEY

# subscriptions / callbacks / safety
curl -s -X POST $LASNA_RPC_URL -H 'Content-Type: application/json' --data '{"jsonrpc":"2.0","method":"rnk_getFilters","params":[],"id":1}'
cast call 0x0000000000000000000000000000000000fffFfF "getCallbacks(uint256)((uint256,address,uint256,uint256,uint256,bytes)[])" $(cast to-dec $REACTIVE_TX) --rpc-url $LASNA_RPC_URL
cast logs --address $HUB "InvariantAlarm(bytes32,uint8)" --from-block $HUB_DEPLOY_BLOCK --rpc-url $LASNA_RPC_URL

# lREACT faucet (1 ETH -> 100 lREACT; never > 5 ETH per tx)
cast send 0x2afaFD298b23b62760711756088F75B7409f5967 "request(address)" $ADDR --value 0.5ether --rpc-url $BASE_SEPOLIA_RPC_URL --private-key $DEPLOYER_PRIVATE_KEY

# bench
pnpm bench setup
pnpm bench run --direction both --count 20 --amount 1000000 --tier instant
pnpm bench summarize --check; echo "exit=$?"
pnpm bench verify-loop <orderId> --markdown
```

Explorers: Lasna https://lasna.reactscan.net · Base Sepolia https://sepolia.basescan.org · Unichain Sepolia https://sepolia.uniscan.xyz

### 14.2 Sub-agent dispatch template (used by the OWNER)

```text
You are <ROLE> on the Tandem project (workspace: /Users/shreyas/Desktop/Reactive_Omni_Buildathon).
Tasks: <IDs> (BACKLOG.md §9). Read BACKLOG.md §3–§5 and your task blocks, then PRD sections: <list>.
Sponsor docs: <files from BACKLOG §3.1>; run the §3.3 staleness check first if Reactive-dependent.
You may edit ONLY: <paths from §5.1> and the Status lines of your tasks in BACKLOG.md (exact-line replace; never reformat).
Do NOT run git state-changing commands, add dependencies, or edit frozen interfaces (§5.2) — request them in your report.
Use forge --out out-<role> --cache-path cache-<role> when running Foundry.
Done means: Success criteria met AND Verify commands executed. Then set your Status line to PASS (or FAIL/BLOCKED) with a one-line reason and evidence (§4.4).
Final message to the owner: files changed; verification evidence; deviations; blockers; interface change requests; dependency requests.
```
