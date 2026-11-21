# Tandem

Cross-chain intents between Base Sepolia and Unichain Sepolia, filled by a Reactive contract on Lasna (Reactive Omni buildathon, track **Every Second Counts**).

The hosted app is not live yet. When it is, its URL will be the first line of this file (task H-2). Until then, judges cannot complete the self-serve flow from this repository alone.

## What this is

A user escrows tUSDC (`TandemTestUSD`) on one spoke. The hub on Lasna prices the order, reserves destination liquidity, and asks the destination spoke to pay the recipient. Large orders take an extra source confirmation (Verified tier). If the destination cannot pay, the order waits in a queue and settles when liquidity arrives.

```
Base Sepolia TandemSpoke ──events──▶ Lasna TandemHub ──callbacks──▶ Unichain Sepolia TandemSpoke
```

## Current build (2026-11-21)

Live status is tracked in `BACKLOG.md`. Snapshot:

| Area | State |
| ---- | ----- |
| Spoke + tUSDC | Done (unit suites green) |
| Hub instant path + FIFO queue drain | Done (`InstantFlow` 5/0, `QueueFlow` 14/0); `react(OrderOpened)` ≤ 600k (ADR-024); `maxDrainPerReact` default 1 (ADR-025) |
| Verified tier | Done (`VerifiedFlow` 3/0): confirm on the source, then fill; failed confirm orphans |
| Recovery | Done (`RefundFlow` 15/0, `PokeRecovery` 5/0) |
| LP deposits and hub admin | Done (`HubAdmin` 19/0; deposit `LpFlow` 3/3). Withdrawals are P1 (B-9) |
| Invariant and gas suite | Done (256×50, 0 failures). Worst `react()` is an instant open at 575,537 gas |
| Pre-deploy review | No open Critical or High. One Medium: unbounded `reannounceDeposit` can keep writing hub storage |
| Deploy scripts | Local three-chain dry run through `lockRegistry`. Deployer is funded |
| Omni probe | Three live Base Sepolia loops in 1.0–1.6 s. A 100k-gas callback reverts `InsufficientGas`. Events emitted while a separate probe was in debt were not replayed |
| Deployer | `0xFeAf5C921996FC53f4DEf35e181E766e6D74690A`. Hub holds 149.32 lREACT |
| Bench health | `pnpm bench health` exits 0: debt 0, both spokes drift 0, proxy overhead 80000/50000 |
| Bench wallets | Two bench wallets and one demo wallet, separate from the deployer, each hold 0.02 ETH and 100 tUSDC on both spokes |
| Bench runs | 11 instant fills each direction in `results/runs.jsonl`. User-perceived time on the campaign was 3.4–6.0 s |
| Web | Mock shell + bridge/pool/judge panel; live wiring waits on a hosted URL (`web.url` is still `https://example.com`) |
| Testnet | Live and registry-locked. Addresses are in `deployments/testnet.json`. Both 1 tUSDC smokes filled. All five contracts are Sourcify exact matches. Live `gasSettle` is 185467; the file still has the constructor value 150000. No hosted URL yet |

## Repository map

| Path             | Role                                     |
| ---------------- | ---------------------------------------- |
| `PRD.md`         | Product and interface specification      |
| `BACKLOG.md`     | Task sequence and live status            |
| `contracts/`     | Hub, spokes, tUSDC (Foundry)             |
| `packages/sdk`   | Chains, ABIs, shared types               |
| `packages/bench` | Latency campaign CLI                     |
| `apps/web`       | Hosted Next.js app                       |
| `deployments/`   | `testnet.json` written by deploy tooling |
| `results/`       | Benchmark outputs written by the bench   |

`docs/omni/` is a local snapshot of the Reactive Network docs (`documentation@0ac3064f`) and is not part of the published tree. Pins still match upstream HEAD as of 2026-11-17.

## License

MIT. See `LICENSE`.
