# Tandem

Cross-chain intents between Base Sepolia and Unichain Sepolia, filled by a Reactive contract on Lasna (Reactive Omni buildathon, track **Every Second Counts**).

The hosted app is not live yet. When it is, its URL will be the first line of this file (task H-2). Until then, judges cannot complete the self-serve flow from this repository alone.

## What this is

A user escrows tUSDC (`TandemTestUSD`) on one spoke. The hub on Lasna prices the order, reserves destination liquidity, and asks the destination spoke to pay the recipient. Large orders take an extra source confirmation (Verified tier). If the destination cannot pay, the order waits in a queue and settles when liquidity arrives.

```
Base Sepolia TandemSpoke ──events──▶ Lasna TandemHub ──callbacks──▶ Unichain Sepolia TandemSpoke
```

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

`docs/omni/` is a local snapshot of the Reactive Network docs and is not part of the published tree.

## License

MIT. See `LICENSE`.
