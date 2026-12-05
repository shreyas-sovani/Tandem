<p align="center">
  <img src="assets/loop.svg" alt="Deposit on one spoke, the Lasna hub reacts, the other spoke pays the recipient." width="920">
</p>

# Tandem

Tandem is a cross-chain stablecoin bridge between **Base Sepolia** and **Unichain Sepolia**. A single Reactive contract on **Lasna** is the solver. You escrow test tUSDC on one shore. The hub sees that event, prices the order, and tells the other shore to pay your recipient out of pooled liquidity.

There is no Tandem relayer, keeper, or solver service in the middle. Remove the hub and nothing can be priced, queued, filled, or refunded.

**Use it:** https://runtandem.vercel.app

The watcher does not employ a courier. The event is the order, and the callback is the payment.

## The problem

Moving stablecoin value between Base and Unichain still means waiting on someone who is not you. Incumbent routes depend on an off-chain relayer, an attestation service, or a solver that decides when you get paid. On this exact testnet pair those waits are the product: Circle CCTP Fast still needs an attestation and a second transaction, and Across testnet fills are typically about a minute.

The delay is not a detail. It is the time a person sits there wondering whether the other chain will ever pay them. Tandem is built so that wait is the thing being measured, and so the thing that ends it is a Reactive contract rather than a server we run.

## How a transfer works

Both directions use the same three contracts.

1. You approve tUSDC and call `bridge` on the source spoke. The spoke escrows the amount and emits `OrderOpened`. That is the moment the stopwatch starts.
2. The hub on Lasna is subscribed to that event. In `react` it checks the route, the deadline, and the fee, then decides the tier.
3. **Instant** orders (up to 25 tUSDC) are priced from inventory. If the destination pool can pay, the hub reserves liquidity and asks Reactive to call `fill` on the destination spoke. The recipient is paid from the pool, not from a mint.
4. **Verified** orders (above 25 tUSDC) are confirmed on the source spoke before the hub will fill them. A failed confirmation does not get a second reservation.
5. If the destination cannot pay yet, the order enters a per-destination FIFO queue and settles when liquidity arrives. The hub drains at most one queued order per reaction.
6. If the destination payment cannot be completed, the escrow can be voided and refunded on the source. A stuck fill can be poked. The same tUSDC cannot be both paid out and returned.

Orders are from 1 to 200 tUSDC. The bridged asset is **tUSDC** (`TandemTestUSD`), a 6-decimal test stable with a public faucet (100 tUSDC, then a one-hour cooldown). It is not Circle USDC. The contracts are asset-agnostic; this deployment bridges one asset.

## Try it

You need a wallet and a little testnet ETH on Base Sepolia or Unichain Sepolia. Gas on both networks is cheap. The app does not ask you to find USDC from Circle.

1. Open https://runtandem.vercel.app and connect. The page links the Base Sepolia and Unichain Sepolia ETH faucets if the wallet is empty.
2. Choose the chain you are starting on and press **Get test tUSDC**. The button calls `faucet()` on that chain's tUSDC.
3. Enter an amount and a recipient, approve tUSDC for the spoke, then bridge. The card stays on screen: first the source transaction, then the Lasna reaction, then the destination payment. When the fill is in, the card becomes the receipt. **OK** returns you to a fresh transfer.

Bridge the other way to see the same watcher work in reverse. Proof and pool pages can be read without sending a transaction.

## For a judge

| Question | Where the answer is |
| --- | --- |
| Does it execute? | The hosted app. Two recorded instant loops are linked below, one each way. `results/runs.jsonl` has 22 filled instant runs and 1 kept error. |
| Is Reactive load-bearing? | The hub prices, reserves, queues, refunds, and is the only caller that can ask for a destination fill. A spoke cannot pay a bridge by itself. |
| Is it useful? | A person with testnet ETH can faucet tUSDC and move it either direction, and can watch the three transactions land. The thing they feel is the wait. |
| Is it crafted? | Foundry unit, integration, and invariant tests; a typed SDK; a bench that keeps failed runs; contracts deployed and recorded in `deployments/testnet.json`. |

What this submission is honest about: the published latency set is an instant-tier sample, not a hundred-run campaign, and it does not yet include a measured head-to-head against CCTP. The numbers below are computed from `results/runs.jsonl`, not typed in by hand.

## Two loops you can open

Each row is one filled instant order of 1 tUSDC from the bench file. "You waited" is submit time to the moment the destination fill was observed. "Chain clock" is destination block time minus source block time.

| Direction | You waited | Chain clock | Source | Lasna | Destination |
| --- | --- | --- | --- | --- | --- |
| Base → Unichain | 4.6s | 1.8s | [source](https://sepolia.basescan.org/tx/0x719a286a202b420a855d510d43c32d27167077cfdf33f52e9bcde9ae278f2da5) | [hub](https://lasna.reactscan.net/tx/0xaed783da735a55d15bc1eb52ff292d87f9e13a891de7569092655d9cb883ab73) | [fill](https://sepolia.uniscan.xyz/tx/0x6b55d13b848d12f8c2a700c221e78c99f2cabe9dd58df91579c3c10e5eec2092) |
| Unichain → Base | 3.8s | 1.6s | [source](https://sepolia.uniscan.xyz/tx/0x3412fcee65a31188f9bb216545651338b15b1bfbaaf6c0de235ee655574f8870) | [hub](https://lasna.reactscan.net/tx/0x19e14b2377de3c2c840cc04a9882bc6c40a4a1eb16371303816fa0ff016d2272) | [fill](https://sepolia.basescan.org/tx/0x61b5fca0120509fa39b5e68686111fd9c0922a29a330293702970fb09f663e88) |

## What the sample measured

Instant tier only. 11 filled runs each direction, recorded 2026-11-21. One Unichain observation error was kept (`Block 68383622 on chain 1301 was not found`) and is not in the medians.

| Direction | n | Chain clock p50 | Chain clock p95 | You waited p50 | You waited p95 |
| --- | --- | --- | --- | --- | --- |
| Base → Unichain | 11 | 2.0s | 2.6s | 4.6s | 5.2s |
| Unichain → Base | 11 | 1.6s | 2.2s | 3.8s | 5.5s |

Chain clock is the chains agreeing on when the blocks happened. "You waited" includes the wallet, the RPC, and the watcher. `srcToHubMs` in the file is often negative: Lasna's second-resolution timestamps and the origin chain's timestamps disagree by about a second, and the bench keeps that skew instead of clipping it.

The chain-clock medians are the "about two seconds" claim. The longer number is what a person at the screen actually sat through on that sample.

## What you are trusting

- Reactive treats the origin event it saw as the order. It does not wait for a deep confirmation, and it does not undo a fill if the origin chain later reorganizes.
- The destination is paid by the callback proxy calling the spoke. That proxy is network infrastructure, not a Tandem server.
- The hub owner can pause the hub or a route. Owner admin calls do not move tUSDC. Pause does not trap a refund or a poke.
- tUSDC is a test faucet token. A balance here is not a dollar.
- Liquidity is pooled. An LP can deposit. Withdrawal of LP shares is not part of this deployment.
- This is a testnet deployment. It is not a promise about mainnet loss, regulatory status, or a production bridge.

## Contracts

Deployed 2026-11-20. Same file the app reads: [`deployments/testnet.json`](deployments/testnet.json).

| Contract | Chain | Address |
| --- | --- | --- |
| TandemHub | Lasna (5318007) | [`0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A`](https://lasna.reactscan.net/address/0xcD9cB9C32c84D12c8aC6c3B6b99ADa0e7113885A) |
| TandemSpoke | Base Sepolia (84532) | [`0xA2a49c3C39AEc9c45D47D54006A3466B202b16f9`](https://sepolia.basescan.org/address/0xA2a49c3C39AEc9c45D47D54006A3466B202b16f9) |
| tUSDC | Base Sepolia | [`0xbA95EaA5d0d2D82A144231c34ADDFCf91c456Cf0`](https://sepolia.basescan.org/address/0xbA95EaA5d0d2D82A144231c34ADDFCf91c456Cf0) |
| TandemSpoke | Unichain Sepolia (1301) | [`0x483F26FA0a2470B90f7cBe37D95Ae0223837D726`](https://sepolia.uniscan.xyz/address/0x483F26FA0a2470B90f7cBe37D95Ae0223837D726) |
| tUSDC | Unichain Sepolia | [`0xf0C4E5217fd4c57b881Bc6841d1A15260960af45`](https://sepolia.uniscan.xyz/address/0xf0C4E5217fd4c57b881Bc6841d1A15260960af45) |

## Run it

```bash
pnpm install
forge test --root contracts
pnpm -r test
pnpm --filter web dev
```

The bench reads `results/runs.jsonl` and checks funding with `pnpm bench`. The web app is the Next.js package in `apps/web`.

| Path | What it is |
| --- | --- |
| `contracts/` | Hub, spokes, tUSDC, Foundry tests |
| `packages/sdk` | Chains, ABIs, quote and order helpers |
| `packages/bench` | Latency runner |
| `apps/web` | The hosted app |
| `deployments/` | The live addresses |
| `results/` | The measured runs |

## License

MIT. See [LICENSE](LICENSE).
