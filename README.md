# Tandem

Cross-chain intents between Base Sepolia and Unichain Sepolia, filled by a Reactive contract on Lasna (Reactive Omni buildathon, track **Every Second Counts**).

https://runtandem.vercel.app

## What this is

A user escrows tUSDC (`TandemTestUSD`) on one spoke. The hub on Lasna prices the order, reserves destination liquidity, and asks the destination spoke to pay the recipient. Large orders take an extra source confirmation (Verified tier). If the destination cannot pay, the order waits in a queue and settles when liquidity arrives.

```
Base Sepolia TandemSpoke ──events──▶ Lasna TandemHub ──callbacks──▶ Unichain Sepolia TandemSpoke
```

Deployed addresses are in `deployments/testnet.json`.

## Repository

| Path             | Role                                     |
| ---------------- | ---------------------------------------- |
| `contracts/`     | Hub, spokes, tUSDC (Foundry)             |
| `packages/sdk`   | Chains, ABIs, shared types               |
| `packages/bench` | Latency campaign CLI                     |
| `apps/web`       | Hosted Next.js app                       |
| `deployments/`   | `testnet.json` written by deploy tooling |
| `results/`       | Benchmark outputs written by the bench   |

## License

MIT. See `LICENSE`.
