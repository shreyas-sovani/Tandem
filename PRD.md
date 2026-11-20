# PRD — Tandem: cross-chain intents, filled by Reactive in about two seconds

| Field | Value |
|---|---|
| Document status | **Final v1.1 — source of truth for implementation** (v1.1: judge self-serve hosted app, tUSDC asset, uptime through judging, owner + sub-agent execution, minimal docs — ADR-020…ADR-025) |
| Date | 2026-11-17 |
| Judge deliverable | A **public hosted web app** (Vercel) that judges use on their own: connect a wallet, claim test tUSDC from the in-app faucet, bridge Base Sepolia ⇄ Unichain Sepolia, and watch every loop on-chain. Kept live and funded until results are announced. |
| Execution plan | `BACKLOG.md` (owner agent + sub-agents; task status recorded in-place) |
| Hackathon | Reactive Omni Buildathon (DoraHacks), submission deadline **2026-12-05 20:00 UTC** |
| Target track | **Every Second Counts** ($2,000 first / $250 runner-up, paid in REACT) |
| Objective | Maximize expected cash winnings |
| Networks | Reactive **Lasna** testnet (5318007) + **Base Sepolia** (84532) + **Unichain Sepolia** (1301) |
| Change control | Any change to an interface, event, enum, storage layout, or parameter default in this document must be recorded in [§22 Decision Log](#22-decision-log-adrs) before code diverges from it. |

**Evidence labels used throughout:** **[V]** verified from a primary source, source code, or a live-chain command we ran; **[I]** reasonable inference from verified facts; **[U]** unverified — must be checked during implementation (each one has a task in `BACKLOG.md` or an entry in §21).

---

## Table of contents

1. [Executive summary](#1-executive-summary)
2. [Hackathon context and hard constraints](#2-hackathon-context-and-hard-constraints)
3. [Research findings](#3-research-findings)
4. [Candidate evaluation and decision](#4-candidate-evaluation-and-decision)
5. [Adversarial review and resolutions](#5-adversarial-review-and-resolutions)
6. [Product definition](#6-product-definition)
7. [User journeys](#7-user-journeys)
8. [Scope: P0 / P1 / P2 and non-goals](#8-scope-p0--p1--p2-and-non-goals)
9. [System architecture](#9-system-architecture)
10. [Reactive Network integration specification](#10-reactive-network-integration-specification)
11. [Smart contract specification](#11-smart-contract-specification)
12. [Off-chain components specification](#12-off-chain-components-specification)
13. [Security model and threat analysis](#13-security-model-and-threat-analysis)
14. [Error handling, edge cases, and recovery](#14-error-handling-edge-cases-and-recovery)
15. [Testing and verification strategy](#15-testing-and-verification-strategy)
16. [Environment, infrastructure, and deployment](#16-environment-infrastructure-and-deployment)
17. [Latency measurement methodology](#17-latency-measurement-methodology)
18. [Demo and submission strategy](#18-demo-and-submission-strategy)
19. [Implementation plan, dependencies, and milestones](#19-implementation-plan-dependencies-and-milestones)
20. [Risks and mitigations](#20-risks-and-mitigations)
21. [Open questions](#21-open-questions)
22. [Decision log (ADRs)](#22-decision-log-adrs)
23. [Glossary](#23-glossary)
24. [References](#24-references)

---

## 1. Executive summary

**What we are building.** Tandem is a cross-chain stablecoin bridge between Base Sepolia and Unichain Sepolia in which **a single Reactive contract on Lasna is the solver, the settlement layer, the liquidity ledger, the price-setter, and the queue**. On testnet the bridged asset is **tUSDC**, Tandem's 6-decimal test stablecoin with a built-in rate-limited faucet (ADR-020); the contracts are asset-agnostic. A user deposits tUSDC into the Tandem *spoke* contract on the source chain. The *hub* reactive contract sees the deposit event, decides whether and how to fill it, and asks Reactive to call the spoke on the destination chain, which pays the recipient out of pooled LP liquidity. No off-chain relayer, solver, keeper, or oracle is operated by Tandem.

**Why this product.**

- Track fit: it implements two of the Every Second Counts brief's listed ideas at once — *"liquidity that moves to wherever it's needed"* (inventory-aware pricing across two chains) and *"withdrawal queues that settle the moment they can"* (orders that cannot be filled yet are queued and settle the instant liquidity arrives). Latency is the product: it is the time a user waits for their money.
- Integration: the reactive contract is the protocol, not a notifier. Remove it and nothing can be filled, priced, queued, refunded, or accounted.
- Differentiation: of roughly 100+ public buildathon repos (as of 2026-11-15), none is a pooled-liquidity intent bridge **[V, GitHub search, §3.3]**. The crowded categories (stop-loss, drain guards, payments, dead-man switches, arbitrage, "AI risk score then freeze") are avoided.
- Judge alignment: the Reactive team publicly frames reactive contracts as making "the solver's bet" once at the protocol level ("origin finality") **[V, §3.1]**. Tandem makes that trade-off explicit with two finality tiers and a provably safe refund rule — a direct, credible answer to the question the judges themselves wrote about.

**What judges get.** A public URL. With any wallet holding a little testnet ETH on Base Sepolia or Unichain Sepolia, a judge clicks "Get test tUSDC", bridges in either direction, and watches the source tx, the Lasna reaction, and the destination payout appear with explorer links and a stopwatch. The Proof and Order pages need no wallet. The deployment stays live and funded until results are announced (ADR-022).

**What wins the prize (in priority order).** (1) Flawless on-chain execution with many complete loops, which judges can reproduce themselves on the hosted app; (2) the reactive contract visibly doing all the work; (3) reproducible latency evidence (n ≥ 100 per direction, p50/p95, legs) including a head-to-head against Circle CCTP v2 Fast Transfer on the same testnet route; (4) craft on par with the strongest competitors (CI, ≥ 100 tests incl. invariant fuzzing with adversarial message delivery, hosted self-serve app, judge-oriented README, < 3 min video).

---

## 2. Hackathon context and hard constraints

### 2.1 Verified facts

| Item | Fact | Source |
|---|---|---|
| Dates | Nov 5 – Dec 5 2026; deadline **2026-12-05 20:00 UTC** | [DoraHacks detail](https://dorahacks.io/hackathon/reactive-omni-buildathon/detail) **[V]** |
| Track brief | "Low-latency DeFi on Unichain Sepolia or Base Sepolia… Every loop runs from an event, through Reactive, to a callback." Ideas: arbitrage on price gaps; stop-loss/take-profit; vaults that rebalance; **liquidity that moves to wherever it's needed**; **withdrawal queues that settle the moment they can**. Looking for: a working prototype on Unichain Sepolia, Base Sepolia, or both; **latency numbers measured across the full loop, showing why the idea needs Reactive Omni**. | [DoraHacks tracks](https://dorahacks.io/hackathon/reactive-omni-buildathon/tracks) **[V]** |
| Network rule | "Every Second Counts runs on Lasna testnet." | [Announcement blog](https://blog.reactive.network/reactive-omni-buildathon-thirty-days-to-find-out-what-one-second-buys/) **[V]** |
| Judging | Execution, Integration, Usefulness, Craft; each 1–5, equal weight. "Entries without [reactive transactions and the callbacks they trigger on-chain] aren't scored further." Judged by the Reactive team. | `info.txt`, DoraHacks **[V]** |
| Submission | Public repo; deployed contract addresses; tx hashes showing the full loop origin event → callback; demo video < 3 min | `info.txt` **[V]** |
| Ground rules | Public + open-source by submission; built during the event (prior work only as a dependency); on Base Sepolia use timestamps not block counts (200 ms blocks) | `info.txt` **[V]** |
| Prizes | Paid in REACT, denominated in USD | `info.txt` **[V]** |
| Registrations | 186 hackers registered (2026-11-16) | DoraHacks **[V]** |

### 2.2 Constraints derived for this project

- C1. All Tandem reactive contracts are deployed on **Lasna**. Spokes are deployed on **Base Sepolia and Unichain Sepolia**.
- C2. Every timer, deadline, or cooldown on Base Sepolia and Unichain Sepolia uses `block.timestamp` (seconds), never block numbers.
- C3. All code is written from scratch during the event. The user's prior public repo `shreyas-sovani/Automata-hook` (March 2026, a Reactive-driven Uniswap v4 dynamic-fee hook) is **not** reused; Tandem's concept is deliberately unrelated to it to avoid any "prior work as submission" concern.
- C4. Repository must be public with an OSI license (MIT) by submission.
- C5. Internal code freeze **2026-12-04 18:00 UTC**; submission target **2026-12-05 12:00 UTC** (8 h buffer).
- C6. The judge-facing deployment (hosted app, hub, spokes, tUSDC, liquidity) must remain usable from submission until results are announced; budget ≈ 4 weeks after 2026-12-05 (ADR-022).

---

## 3. Research findings

### 3.1 Reactive Omni — verified technical facts

Local docs snapshot: `docs/omni/*` at documentation commit `0ac3064f8a56760e67aec75abf67f485f7859698`. Source clones used for verification: `reactive-lib-omni@3ade0dcf`, `system-smart-contracts@72710d2b`, `reactive-test-lib@2ff9b2a6`, `reactive-smart-contract-demos@6fd02ce5`.

| # | Fact | Evidence |
|---|---|---|
| R1 | Reactive contracts inherit `AbstractReactive`; `SYSTEM = 0x8888888888888888888888888888888888888888`; `REACTIVE_IGNORE = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad`; `react(LogRecord calldata log_) external onlySystem`. | `reactive-lib-omni@3ade0dcf` `IReactive.sol` (calldata, re-checked 2026-11-17). The earlier "memory" wording does not compile against the pin. **[V]** |
| R2 | A minimal Omni reactive + callback pair using `reactive-lib-omni` compiles with solc 0.8.30 and the `calldata` override of `react`. | `contracts/test/R2Probe.t.sol` against pin `3ade0dcf` **[V]** |
| R3 | `SYSTEM.subscribe(chainId, contract, topic0..3)` is equality-only; `REACTIVE_IGNORE` wildcard; at least one criterion must be specific; subscriptions live in the node (not readable on-chain); callable from any function of the reactive contract at any time, including `react()`. `SystemContract.subscribe` just emits `Subscribe(msg.sender, …)`. | `reactive-contracts.mdx`; `system-smart-contracts/src/omni/SystemContract.sol` L174–185 **[V]** |
| R4 | `SYSTEM.requestCallbackV_1_0({chainId, recipient, gasLimit, payload})` emits `CallbackRequest(uint256 indexed chainId, address indexed sender, address indexed recipient, CallbackVersion version, bytes configuration)`, topic0 `0xef94dbc611c4b95bf4b8ba34b413972180c2faf26fbb480befacedd83e07b133`. No recipient allow-list exists: **any** reactive contract can request callbacks to **any** recipient. | `SystemContract.sol` L237–247, L336–344; `cast keccak` **[V]** |
| R5 | The network overwrites the first 160 bits of the callback payload's first argument with the requesting reactive contract's address. Payloads must reserve an `address` first argument and pass `address(0)`. | `reactive-contracts.mdx` **[V]**; confirmed in a live payload by the adversarial reviewer **[V]** |
| R6 | `trigger()` (called only by the node-injected address) reverts `InDebt` if the reactive contract has debt, calls `react{gas: gasInit - _extraGas}`, catches reverts (emits `ReactiveContractReverted`), then charges `(_extraGas + gasUsed) × price × coeff/1000`. Reverting `react()` is still billed. | `SystemContract.sol` L250–286 **[V]** |
| R7 | Lasna live parameters: `_extraGas` = 100000, `_gasPriceCoeffPer1000` = 1000, `_maxChargeGas` = 50000; gas price 100 gwei; chain id 0x512577 = 5318007. | `cast call` / `cast gas-price` on 2026-11-16 **[V]** |
| R8 | Reactive tx max gas 900,000; callback gas limit minimum 100,000 (lower requests ignored). | `economy.mdx` **[V]** |
| R9 | Callback proxy `_callback`: reverts `InDebt` (no event) if recipient in debt; reverts `NotAContract` if no code; computes overhead `_extraGas + _maxChargeGas + failureEventGas`, reverts `InsufficientGas` if gas too low; calls recipient with the remainder; emits `CallbackFailure(address indexed target, bytes payload)` only on failure (topic0 `0xc8313f695443128e273f1edfcec40b94b7deea8dfbeafd0043290d6601d999db`); **charges the recipient in all non-reverting cases**. There is no success event, no nonce, no replay protection, no ordering, no on-chain retry. | `system-smart-contracts/src/omni/CallbackProxy.sol` L143–192 **[V]** |
| R10 | Testnet callback proxies (Base Sepolia `0x476F44b11F5C942c58f4c8E3d0300E5710743585`, Unichain Sepolia `0x775c9B990ADe401060B78D0e98684eEf8d2466C1`): `_extraGas` 80000, `_maxChargeGas` 50000, `_gasPriceCoeffPer1000` 1100. `_calldataGasPerByte()` and `_l1FeeOracle()` **revert** → these proxies run an older implementation than the repo head. | `cast call` 2026-11-16 **[V]** |
| R11 | Proxy/system expose `depositTo(address) payable`, `debt(address)`, `reserves(address)`, owner-only `blacklist/whitelist`. Both testnet proxies are owned by an EOA (`0xD06cf06D1cF132F5F0b974be13Ad3bdcc633992c`) that can upgrade them and blacklist recipients. All observed testnet callback deliveries came from one signer EOA `0xf7e866d726658f6c3f14b8ee537fe268a4d91ddb`. | `system-smart-contracts/src/omni/base/AbstractProxiedPayableBridge.sol` L64–97 **[V]**; adversarial reviewer on-chain checks **[V]** |
| R12 | CRON: legacy system contract `0x0000000000000000000000000000000000fffFfF` emits `Cron1/10/100/1000/10000(uint256)` on Lasna. Topics verified: Cron1 `0xf02d6ea5c22a71cffe930a4523fcb4f129be6c804db50e4202fb4e0b07ccb514`, Cron10 `0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687`, **Cron100 `0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70`**, Cron1000 `0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4`, Cron10000 `0xd214e1d84db704ed42d37f538ea9bf71e44ba28bc1cc088b2f5deca654677a56`. Live: 201 Cron1, 20 Cron10, 2 Cron100 events in the last 200 Lasna blocks. | `cast keccak`; `eth_getLogs` 2026-11-16 **[V]** |
| R13 | Lasna block time measured over 29 blocks: mean **1.07 s** (values 0–2 s; timestamps have 1 s resolution). | live sampling **[V]** |
| R14 | **Docs/live discrepancy:** callback delivery records (`CallbackPosted(uint256 indexed blockNumber, address indexed reactiveContract, uint256 indexed rvmTxHash, uint256 callbackIx, uint256 destChainId, uint256 destTxHash, bytes err)`, topic0 `0xc10efa04ec3c0cf80c1776fbd473f14f41fd73580045dc415ce3abb7a478d817`) and `getCallbacks(uint256)` are found on **`0x…fffFfF`**, not on `0x8888…` as `economy.mdx` states (`getCallbacks` on `0x8888` returned `[]`). The `reactiveContract` field was zero in sampled records. Records post 4–5 Lasna blocks after the reactive tx. | live `eth_getLogs` / `cast call` **[V]** |
| R15 | **Live full-loop latency of other teams' loops (n=24, 2026-11-16):** origin (Unichain Sepolia) event → destination callback on Base Sepolia: **1.0–2.2 s** (by block timestamps); Lasna block → destination: 1.8–3.0 s (Lasna 1 s resolution); origin → Lasna reactive tx: −1 s…+1 s (timestamp rounding/skew). CRON-originated loops: 3.4–3.6 s. | `/tmp/reactive-research/latency.py` output **[V]** |
| R16 | **Origin finality:** Reactive treats an observed origin event as canonical even if the origin chain later reorganizes; it does not retroactively invalidate observations ("I witnessed both"). No confirmation depth is documented. Reactive picks up origin events within ~1 s (R15), i.e., at/near the unsafe head. | [Intents, Solvers, and Borrowed Certainty](https://blog.reactive.network/intents-solvers-and-borrowed-certainty/); [Roadmap: technical details](https://blog.reactive.network/reactive-network-roadmap-a-closer-look-at-the-technical-details/) **[V]** |
| R17 | Debt semantics: "A contract in debt receives nothing." Whether events/callbacks missed during debt are replayed later is **undocumented**. | `economy.mdx` **[V]**; replay behavior **[U]** |
| R18 | `reactive-test-lib` is legacy-only: `SERVICE_ADDR = 0x…fffFfF`, parses only deprecated `Callback(uint256,address,uint64,bytes)` events, `MockSystemContract` lacks `requestCallbackV_1_0`, and its CRON constants differ from the documented topics. **It cannot test Omni contracts as-is.** Official demos repo is also still legacy (`vmOnly`, `emit Callback`). | `reactive-test-lib/src/constants/ReactiveConstants.sol`, `src/mock/MockSystemContract.sol` **[V]** |
| R19 | RNK RPC methods available: `rnk_getFilters`, `rnk_getFilterById`, `rnk_getCallBackLogs`, `rnk_getBlockSequences`, `rnk_getCommittedSequenceFrontier` (latter verified live). | `docs/omni/rnk-rpc-methods.md` **[V]** |
| R20 | lREACT faucet: send SepETH to `0x9b9BB25f1A81078C544C829c5EB7822d747Cf434` (Ethereum Sepolia) or `0x2afaFD298b23b62760711756088F75B7409f5967` (Base Sepolia) or call `request(address)` with value; 1 ETH → 100 lREACT; max 5 ETH per tx. Both faucets have code and recent successful requests (2026-11-15). | `reactive-mainnet.mdx` **[V]**; fact-check agent **[V]** |

### 3.2 Target-chain facts

| # | Fact | Evidence |
|---|---|---|
| T1 | Base Sepolia: 200 ms blocks since Denim (2026-10-21). `block.timestamp` stays in seconds (≈5 consecutive blocks share a value). Milliseconds via **BaseTime predeploy `0x4200000000000000000000000000000000000030`** `timestampMs() returns (uint64)` (selector `0x5745a677`), and RPC fields `timestampMs` (blocks) / `blockTimestampMs` (logs, txs). Flashblocks retired on Base. | [Base Denim 200 ms blocks](https://docs.base.org/upgrades/denim/200ms-blocks) **[V]**; live `cast call` returned ms values **[V]** |
| T2 | Unichain Sepolia: 1 s blocks, seconds-only timestamps; Flashblocks preconfirmations via `pending` tag. Public RPC `latest` lagged wall clock by 2.4–3.2 s in sampling. | [Unichain Flashblocks](https://developers.uniswap.org/llms.mdx/docs/unichain/technical-information/flashblocks) **[V]**; sampling **[V]** |
| T3 | Public RPC limits: `https://sepolia.base.org` `eth_getLogs` max **200 blocks** (~40 s); `https://sepolia.unichain.org` max **1000 blocks**. Neither official public endpoint accepts WebSocket; `wss://base-sepolia-rpc.publicnode.com` and `wss://unichain-sepolia-rpc.publicnode.com` deliver `newHeads` subscriptions. Base Sepolia public RPC returns HTTP 403 to requests without a User-Agent header. | Research agents + our probes **[V]** |
| T4 | Circle testnet USDC (6 decimals): Base Sepolia `0x036CbD53842c5426634e7929541eC2318f3dCF7e`; Unichain Sepolia `0x31d0220469e10c4E71834a79b1f276d740d3768F`. Circle faucet: **20 USDC per address per chain every 2 h**, supports Base Sepolia and Unichain Sepolia. | [Circle USDC addresses](https://developers.circle.com/stablecoins/usdc-contract-addresses), [faucet.circle.com](https://faucet.circle.com) **[V]** |
| T5 | CCTP v2 testnet: `TokenMessengerV2` `0x8FE6B999Dc680CcFDD5Bf7EB0974218be2542DAA`, `MessageTransmitterV2` `0xE737e5cEBEEBa77EFE34D4aa090756590b1CE275`, `TokenMessengerWithFees` `0x8745D906D67C346E5eb1aEEED38Eb87F34DF0C0A` on both chains; domains Base Sepolia = **6**, Unichain Sepolia = **10**. Fast Transfer ≈ 8 s attestation at 1 confirmation; fee 1.3–2 bps (mainnet), Standard free (~15–19 min). | [Circle CCTP contract addresses](https://developers.circle.com/cctp/references/contract-addresses), [block confirmations](https://developers.circle.com/cctp/required-block-confirmations), [fees](https://developers.circle.com/cctp/concepts/fees) **[V]** |
| T6 | Across supports Base Sepolia and Unichain Sepolia, but "Testnet fills typically take around 1 minute… relayer settlement does not occur on the testnet." Mainnet: sub-2 s fills, relayers repaid ~every 1.5 h; HubPool liveness 1800 s. | [Across supported chains](https://docs.across.to/reference/supported-chains) **[V]** |
| T7 | No native Base ↔ Unichain messaging exists (Base left the OP Stack; OP interop pairs OP Sepolia with Unichain Sepolia, targeted 2026-12-10). | [Base Azul](https://docs.base.org/upgrades/azul/overview), [OP interop notice](https://docs.optimism.io/notices/interop-prep) **[V]** |
| T8 | Gas prices observed: Base Sepolia ~0.006 gwei, Unichain Sepolia ~0.0015 gwei (callback costs negligible). | research agent **[V]** |

### 3.3 Competitive landscape (this buildathon)

GitHub search (repos created after 2026-10-27 whose README mentions Lasna/Reactive; 166 repos scanned, ~115 genuine) **[V for README text; on-chain claims of competitors not verified]**:

| Category | ~Count | Notable entries | Saturation |
|---|---|---|---|
| Stop-loss / take-profit / trailing / OCO | 19 | ripcord (v4 LP exit, 122 tests, live app, 50/50 loops median 2 s), Parallax (44/44 loops, 1.4 s), tripwire-reactive | High |
| Drain guards / circuit breakers | 16 | apeirs/tripwire (Reactive **mainnet**, live monitor), guardian-angel | High |
| AI "risk score → freeze" | ≥ 9 of ~13 AI entries | neural-watchdog, aegis-reactive | High |
| Recurring payments / payroll | 11 | payday-autopilot, autopay-vault | High |
| Dead-man's switch | 7 | heirloom (landing page, judge page, CI, CodeQL) | High |
| Base ↔ Unichain arbitrage | 7 | gap-catcher (p50 2.0 s, n=50), reflexarb (1.6 s) | High |
| Withdrawal queues | 2 | emilhuseyn/reactive-omni, instant-queue | Medium |
| Cross-chain lending clearing house | 1 | **Lien** (Lasna ledger, two-phase commit Base/Unichain, 53 tests incl. fuzz, CI, dashboard, 32 runs) | Low (strong single entry) |
| **Pooled-liquidity cross-chain bridge** | **0 found** | — | **None found** |

Key takeaways: (a) every serious competitor reports 1–2 s loops — **latency alone is not a differentiator**; (b) the polish bar is very high (CI badges, judge walkthroughs, live apps, ≥ 50 measured runs); (c) private repos are invisible, so "0 found" is a lower bound **[I]**.

### 3.4 Prior Reactive winners and what judges reward

| Program | Notable winners | Source |
|---|---|---|
| Reactive Hackathon 2024 (74 projects) | Non-Locking FlashLoan (1st), Flash-Profit-Extractor (arbitrage), Reactor (no-code deployer), Crypto AutoPay | [blog](https://blog.reactive.network/the-best-of-reactive-hackathon-2024/) **[V]** |
| BUIDL With REACT 2025 (31 builds) | **GoBridge** (relayer-free burn/mint bridge, Innovation 1st $2,500 + Arbitrum $500), Reactivate (auto-refill, 2nd + Base), NFT SUB | [blog](https://blog.reactive.network/buidl-with-react-the-winners/) **[V]** |
| Reactive Bounties 2.0 | Echo (cross-chain oracle), Auto-Looper, Reactive Lending Vault | [blog](https://blog.reactive.network/third-reactive-bounty-winners-revealed/) **[V]** |
| UHI9 Reactive track | Only 6 projects had callbacks firing (EvenFlow, Unistrata, TrancheShield, lambda, Maestro, Veritas) | [blog](https://blog.reactive.network/reactive-contracts-uniswap-hooks-the-first-wave-from-the-uhi9-hookathon/) **[V]** |

Patterns **[V quotes / I synthesis]**: on-chain proof is a hard gate; Reactive must be load-bearing ("whether the project would have been simpler without us" — [Reactive Circuit](https://blog.reactive.network/reactive-circuit-incentive-program-for-working-integrations/)); "most comprehensive implementation with the clearest demonstration of its workflow (transactions)" wins; "less toy demos, more systems you could realistically imagine running with real value"; honest limitations are praised; prizes are sometimes withheld; bridges/settlement layers have won before (GoBridge).

### 3.5 Ecosystem needs relevant to Tandem

- Fast cross-chain value transfer is a top user need; incumbents rely on off-chain relayers/solvers (Across, Relay), attestation services (CCTP), or messaging networks (Stargate/LayerZero) **[V, §3.2 T5–T6]**.
- On the exact testnet route, the alternatives are slow: CCTP Fast ≈ 8 s attestation + a separate mint transaction; Across testnet ≈ 1 minute **[V]** → a measurable head-to-head advantage for Tandem on the judges' own testnet **[I]**.
- Reactive's own blog identifies origin-chain finality as the central unsolved trust question for intent systems **[V]** → a design that writes the assumption down (tiers, caps, refund invariant) is aligned with judges' thinking **[I]**.

---

## 4. Candidate evaluation and decision

### 4.1 Candidates (7 distinct + 1 baseline)

| # | Candidate | Track | One-line description |
|---|---|---|---|
| C1 | **Tandem — Reactive-settled intent bridge** | ESC | Pooled USDC liquidity on two chains; the hub reactive contract fills, prices, queues, refunds, and accounts |
| C2 | LP Autopilot | SIFI | Personal Uniswap v4 LP manager: auto-compound, re-range, exit, alerts |
| C3 | Keeperless liquidation engine | ESC | Lending market whose liquidations are triggered by Reactive from cross-chain price events |
| C4 | One-second batch auction | ESC | Reactive contract as a uniform-price matching engine settling ~1 s batches |
| C5 | Instant withdrawal-queue vault (Aave on Base Sepolia) | ESC | ERC-4626 vault whose queue settles the instant Aave liquidity returns |
| C6 | Learning fee shield | AI / ESC | v4 dynamic fee set by an on-chain learning model fed cross-chain flow |
| C7 | Governance / upgrade exit sentinel | SIFI / AI | Exit a protocol before a risky timelocked proposal executes |
| C8 (baseline) | Twin-pool Base ↔ Unichain arbitrage | ESC | Inventory arbitrage between twin pools |

### 4.2 Comparison matrix

Scores 1–5 (5 = best). "Judging fit" = expected average of Execution/Integration/Usefulness/Craft for a well-executed build. P(1st)/P(2nd) are explicit judgment calls informed by §3.3 crowding counts; EV = prize₁·P(1st) + prize₂·P(2nd).

| # | Judging fit | Demand evidence | Differentiation | Sponsor-tech use | Feasibility (19 d) | Demo potential | Long-term usefulness | P(1st) | P(2nd) | **EV (USD)** |
|---|---|---|---|---|---|---|---|---|---|---|
| C1 Tandem | 4.5 | 4 | 4 | 5 | 3.5 | 5 | 4 | 0.20 | 0.15 | **~437** |
| C2 LP Autopilot | 4.25 | 4.5 | 3 | 4 | 3 | 4 | 4.5 | 0.15 | 0.12 | ~330 |
| C3 Liquidation engine | 4 | 3 | 3 (Lien overlaps) | 5 | 2 | 4 | 3.5 | 0.08 | 0.08 | ~180 |
| C4 Batch auction | 3.5 | 2.5 | 5 | 4.5 | 3 | 3.5 | 2.5 | 0.10 | 0.10 | ~225 |
| C5 Queue vault | 3.5 | 3 | 2 | 4 | 3.5 | 3 | 3 | 0.06 | 0.07 | ~137 |
| C6 Learning fee shield | 3.5 | 3 | 3 (prior-work conflict) | 4 | 2.5 | 4 | 3 | 0.25 (AI) | — | ~250 |
| C7 Governance sentinel | 3.5 | 3 | 3 | 4 | 3 | 3.5 | 3 | 0.08 | 0.08 | ~180 |
| C8 Twin-pool arb | 4 | 3 | 1 | 5 | 4 | 4 | 2 | 0.03 | 0.05 | ~72 |

### 4.3 Trade-offs and decision

- **C2 (LP Autopilot)** is the strongest alternative: real evidenced pain, can run on mainnet in Set It and Forget It. It loses on differentiation (lp-guard, ripcord, Revert) and on "would it be simpler without Reactive?" (a self-hosted bot does the same job on one chain).
- **C3** overlaps Lien (already polished) and is the hardest build. **C4** has weak usefulness. **C5** is partially taken. **C6** risks resembling the user's prior AutomataHook project and pays only $1,000. **C7** is rare-event, hypothetical usefulness. **C8** is saturated.
- **Decision: build C1, Tandem, in Every Second Counts.** It has the best combination of zero direct competition, Integration that is undeniable, a latency story that maps to user-felt wait time, two listed brief ideas, and alignment with the judges' published thinking on intents and origin finality.

---

## 5. Adversarial review and resolutions

An independent reviewer was instructed to argue against Tandem. Verdict: **BUILD WITH CHANGES**. Every material objection and its resolution:

| # | Objection (severity) | Evidence | Resolution in this PRD |
|---|---|---|---|
| A1 | One-directional flow drains the destination; queue only clears on opposite flow or LP deposits (Major) | Design analysis **[V]** | Inventory-aware fees with a rebate for rebalancing flow (§11.5); queue settles on any inventory increase (§11.4.6); CCTP-based rebalancer as **P1-gated spike** (§8, S2); the demo shows both directions plus a queued → settled transfer |
| A2 | CCTP v2 Fast (~8 s) and Across (sub-2 s mainnet) cover the route; "no wrapped tokens" isn't unique (Major) | Circle/Across docs **[V]** | Positioning changed (§6.4): Tandem's claims are (a) **measured** ~2–3 s vs CCTP Fast on the same testnet route (P1 head-to-head bench), (b) no off-chain infrastructure operated by Tandem, (c) LP capital is recycled within the same loop (no 30-min liveness / ~1.5 h repayment as in Across), (d) asset-agnostic design. No claim of being faster than Across mainnet. |
| A3 | "Relayer-free/trustless" is inaccurate — one Reactive signer EOA delivers callbacks; proxies are EOA-owned and upgradable (Major) | On-chain checks **[V]** | Banned claims list (§6.4); explicit trust-model doc (§13.1) |
| A4 | Single-observation fills at the unsafe head; Reactive's own `react-bridge` uses confirmation round-trips (Major) | `react-bridge` source; R16 **[V]** | **Two finality tiers** (§11.4.3): Instant ≤ `instantCap`; Verified tier adds a `confirmOrder` round trip that re-checks the order hash against canonical source state before filling |
| A5 | Novelty: GoBridge won with a similar pitch; react-bridge has a liquidity mode; Lien is an architectural sibling (Major) | Blog/source **[V]** | Differentiators made explicit (§6.3): pooled two-sided LP liquidity with unified share ledger on Reactive, inventory-aware pricing, queue that settles the moment liquidity arrives, finality tiers, provable refund invariant, CCTP head-to-head. README credits GoBridge and react-bridge. |
| A6 | Stuck orders if Reactive stops serving (debt, missed events, `InDebt` reverts with no event) (Major) | R9, R17 **[V]** | Idempotent destination; permissionless `poke(orderId)`; user `requestRefund` after deadline; CRON sweep (P1) subscribed only while work exists; public `coverDebt()` everywhere; health CLI; honest "no escape hatch" limitation + P2 guardian |
| A7 | Subscribing to `CallbackFailure` is forgeable and lets attackers burn hub REACT (Major) | R4, R9 **[V]** | **Hub does not subscribe to `CallbackFailure`.** Recovery is driven by poke/timeouts. Callback recipients never revert on business conditions (they emit events instead). |
| A8 | Scope too large for 19 days (Major) | — | Strict P0/P1/P2 (§8); rolling-window caps, ERC-7683 interface, guardian escape hatch, third chain moved to P2; LP withdrawals P1 |
| A9 | Latency not differentiating (Minor) | §3.3 **[V]** | Evidence emphasizes head-to-head vs CCTP Fast on the same route, per-leg breakdown, n ≥ 100, verified tier cost, queue-settle latency |
| A10 | RPC limits, Unichain 1 s timestamps, Circle faucet limits (Minor) | T3, T4 **[V]** | Paid RPC optional; observer clocks + chain clocks (§17); small order sizes; tUSDC with built-in faucet removes the Circle-faucet dependency (ADR-020) |
| A11 | Dust-order griefing costs hub REACT and spoke gas (Minor) | — | `minOrder` = 1 USDC; per-order `poke` cooldown; spoke ETH reserves kept small; health monitoring |
| A12 | Any reactive contract can direct failing callbacks at our spokes, draining their native-gas reserve (platform-level) (Minor) | R4, R9 **[V]** | Documented platform risk; keep spoke reserves modest (0.05 ETH); health CLI and scheduled health check alert; cannot be fixed at app level |

A second independent review of this specification (state-machine safety, accounting, and internal consistency) found 15 defects, including duplicate-LP-credit, reservation leaks, queue tombstones, unrecoverable refunds, lREACT griefing, and non-content-bound order ids. All were resolved in §11 and recorded as ADR-013 to ADR-017.

---

## 6. Product definition

### 6.1 Problem statement

Moving value between two L2s quickly requires someone to front capital on the destination and then be repaid. Today that someone is an off-chain relayer or solver (Across, Relay) whose repayment depends on optimistic oracles or attestations, or an attestation service with its own delay (CCTP). On the Base Sepolia ↔ Unichain Sepolia route, the available options take ~8 s (CCTP Fast + manual mint) to ~1 min (Across testnet). Every fast option requires an operator to run off-chain infrastructure.

### 6.2 Target users

| User | Need | What Tandem gives them |
|---|---|---|
| Bridge user (primary) | Move a stablecoin between Base and Unichain in seconds, with a clear fee and a guaranteed outcome (delivered or refunded) | ~2–3 s fills (target), quote before signing, live timeline with explorer links, refund path |
| LP | Earn fees on idle stablecoins without running bots | Deposit on either chain, unified pool shares, fees accrue automatically |
| Judge / verifier | Use the product themselves and confirm the reactive contract does the work | Hosted app with in-app tUSDC faucet and self-serve bridging; every order's full timeline readable from the hub on Lasna; README maps each criterion to evidence |
| Operator (team) | Keep it running through judging | `bench health`, scheduled health alert, funded contracts, pause switches, `OPERATIONS.md` |

### 6.3 Value proposition and differentiators

**One-liner:** *"Cross-chain intents, filled by Reactive in about two seconds — no relayer, solver, or keeper to run."*

1. **The reactive contract is the bridge.** It holds the only cross-chain ledger (pool balances, reservations, escrow, LP shares), decides every fill/refund, sets prices, and runs the queue.
2. **Liquidity moves to where it's needed.** Fees rise as a transfer drains the destination below its target and fall (rebate) when a transfer replenishes a depleted source.
3. **Queues that settle the moment they can.** Orders that cannot be filled yet wait in a FIFO queue on the hub and are filled in the same Reactive transaction that observes new liquidity.
4. **Origin finality, written down.** Instant tier (≤ `instantCap`) accepts Reactive's origin-finality assumption; Verified tier re-checks, one Reactive round trip later, that the exact order (content-bound id) is still escrowed in canonical source-chain state before paying. It narrows, but does not eliminate, unsafe-head reorg exposure.
5. **Provable safety rule.** "No refund without a destination VOID (unless no fill was ever requested); no fill after a VOID." Enforced by contracts and tested with adversarial message delivery (reordering, duplication, drops).
6. **Measured, reproducible latency.** n ≥ 100 per direction, chain-clock and observer-clock, per leg, plus a head-to-head with CCTP v2 Fast on the same route.

### 6.4 Messaging guardrails (binding for README, UI, video)

- **Allowed:** "no off-chain infrastructure operated by Tandem"; "settled by a Reactive contract"; "measured p50 X s / p95 Y s (n = N)" (only from `results/summary.json`); "faster than CCTP v2 Fast on this route in our measurements" (only if measured); "trust: Reactive Network validators, callback signer, and proxy owner; Tandem owner can pause".
- **Banned:** "trustless", "relayer-free" (use "no relayer to run"), "first", "fastest bridge", "faster than Across" (unmeasured on mainnet), any number not produced by our bench, calling tUSDC "USDC" (say "test stablecoin tUSDC").
- Always credit prior art: GoBridge, Reactive's `react-bridge`, Across/Stargate models.

### 6.5 Success metrics (definition of "winning-quality")

| Metric | Target |
|---|---|
| Completed live loops (all types) | ≥ 250 on testnet before submission |
| Instant-tier full loop (chain clock), each direction | p50 ≤ 3.5 s, p95 ≤ 6 s (targets; report actuals honestly) |
| Verified-tier full loop | p50 ≤ 7 s |
| Queue settle latency (liquidity-arrival event → fill) | p50 ≤ 3.5 s |
| Loop success rate (bench) | ≥ 98 % filled or correctly refunded; 0 safety-invariant violations |
| Tests | ≥ 100 Foundry tests incl. invariant suite; CI green |
| Judge self-serve | On the hosted URL, a fresh wallet can claim tUSDC, bridge both directions, and see a completed timeline with three explorer links |
| Uptime | Hosted app reachable and hub/spokes funded (no debt) from submission until results are announced |
| Docs | Judge-first `README.md` (includes architecture, trust model, latency methodology) + one-page `OPERATIONS.md`; NatSpec in code; nothing else |

---

## 7. User journeys

### 7.0 J0 — Judge self-serve (the primary acceptance journey)

1. Judge opens the public URL (README first line). The "Try it in 3 steps" panel explains: connect a wallet with a little testnet ETH (faucet links shown), get test tUSDC, bridge.
2. Without a wallet, the judge can already open `/proof` (measured latency, recent loops with explorer links) and `/order/<id>` for any order.
3. With a wallet: "Get test tUSDC" calls `tUSDC.faucet()` on the selected chain (§11.7) and the balance updates.
4. Judge bridges in either direction (J1); a large amount demonstrates the Verified tier (J2). The timeline shows each leg with explorer links.
5. Judge can add liquidity on the Pool page and see shares credited by the hub.

### 7.1 J1 — Instant bridge (happy path)

1. User opens the web app, connects wallet, selects **Base Sepolia → Unichain Sepolia**, enters 5 tUSDC.
2. App reads `hub.quote(84532, 1301, 5e6)` from Lasna: fee bps, amountOut, tier (Instant), fillable now, queue length. App shows ETA from `summary.json` p50.
3. User approves tUSDC (first time) and calls `spoke.bridge(1301, recipient, 5e6, maxFeeBps, deadline)` on Base Sepolia. Stopwatch starts at wallet submission.
4. Base spoke escrows 5 tUSDC and emits `OrderOpened`.
5. Reactive delivers the log to `TandemHub.react` (~≤1 s). Hub validates, computes fee, reserves Unichain inventory, records the order, emits `OrderAccepted` + `FillRequested`, and requests a `fill` callback to the Unichain spoke.
6. Unichain spoke pays `amountOut` to the recipient and emits `OrderFilled`.
7. Hub observes `OrderFilled`, converts the source escrow into pool liquidity (fee accrues to LPs), stores the fill tx hash, emits `OrderFillObserved`.
8. UI timeline shows: source tx (ms), hub tx (Lasna), destination tx (ms), total elapsed.

### 7.2 J2 — Verified tier (amount > `instantCap`)

Same as J1, but at step 5 the hub sets status `AwaitingConfirm` and requests `confirmOrder(orderId)` on the **source** spoke. Because the order id binds the full order content (§11.3), the source spoke only checks that `sourceOrders[orderId]` is `Open` in its current canonical state, then emits `OrderConfirmed`; the hub then proceeds to fill. If the order is absent, the source spoke emits `OrderConfirmFailed` and the hub marks the order `Orphaned`: that exact order is not escrowed on the canonical source chain, so there is nothing to refund. This proves the order is **still canonical one Reactive round trip (~2–4 s) after it was first observed**; it does not prove L1 finality of the source chain.

### 7.3 J3 — Queued order settles the moment liquidity arrives

1. Destination available liquidity < amountOut → hub sets `Queued`, emits `OrderQueued(position)`. UI shows "queued — settles automatically when liquidity arrives".
2. Any event that increases destination availability (LP deposit on that chain, a completed opposite-direction order, a released reservation) triggers `_drainQueue(dst)` inside the same `react()`; the head order is filled if fillable and within `maxFeeBps`.
3. UI measures and displays "settled X s after liquidity arrived".

### 7.4 J4 — Refund after deadline

1. Order still not filled after `deadline` (e.g., queued too long). User (or anyone) calls `spoke.requestRefund(orderId)` on the source chain (P1: CRON sweep does this automatically).
2. Hub: if the order is `Queued` or `AwaitingConfirm` (no fill was ever requested) → requests `refund` on the source; if it is `FillPending` and stale → requests `voidOrder` on the destination. The destination either marks the order VOIDED (→ hub requests `refund` on the source) or reports it already FILLED, in which case the order completes as `Filled` (H7) and no refund is issued.
3. Source spoke returns the full deposit; hub marks `Refunded`.
4. If the hub never saw the order at all (e.g., it was unfunded when `OrderOpened` was emitted), `requestRefund` still works: the hub creates a refund stub (H12) and the spoke refunds from its own records.

### 7.5 J5 — Stuck order recovery (poke)

If an order sits in `FillPending`/`VoidPending`/`RefundPending`/`AwaitingConfirm` longer than `retryAfter` (default 30 s), anyone may call `spoke.poke(orderId)` on the source chain (allowed while the source order is `Open`, and also when it is `Refunded` so a dropped `OrderRefunded` can be recovered; at most `MAX_POKES` = 8 pokes + refund requests per order, 30 s apart). The hub re-sends the current stage's callback. All callbacks are idempotent; the destination answers duplicate fills/voids with `FillAck` carrying the final status, and the source answers a duplicate refund by re-emitting `OrderRefunded`.

### 7.6 J6 — LP deposit (P0) and withdrawal (P1)

- Deposit: LP calls `spoke.addLiquidity(amount)` on either chain → the spoke assigns a unique `depositId` → hub credits shares at the current share price (once per `depositId`) and drains that chain's queue. If the hub missed the event, anyone can call `spoke.reannounceDeposit(depositId)`.
- Withdrawal (P1): LP calls `spoke.requestWithdrawal(shares)` on chain c → hub checks shares and chain c availability → burns shares, reserves assets, requests `releaseWithdrawal` → spoke pays LP.

### 7.7 J7 — Judge verification

Judge opens README "For judges" table → clicks a full-loop triple (source tx → Lasna hub tx → destination tx) → optionally runs `pnpm bench verify-loop <orderId>` or opens `/order/<orderId>` in the app, which reads the hub's stored timeline from Lasna.

---

## 8. Scope: P0 / P1 / P2 and non-goals

### 8.1 P0 — must ship (submission is not credible without these)

| ID | Feature |
|---|---|
| P0-1 | `TandemSpoke` on Base Sepolia and Unichain Sepolia: `bridge`, `addLiquidity`, `requestRefund`, `poke`, callbacks `fill`, `voidOrder`, `confirmOrder`, `refund`; admin pause/bounds/supported destinations; public `coverDebt` |
| P0-2 | `TandemHub` on Lasna: event routing, order state machine, Instant + Verified tiers, unified ledger (pool/reserved/escrow per chain), unified LP shares (deposit only), inventory-aware fee + `quote` view, per-destination FIFO queue with bounded drain, refund/void logic with the safety invariant, poke handling, admin (register spokes, one-way `lockRegistry`, params, pause, route pause, resend), public `coverDebt` |
| P0-3 | Omni test harness (mock system at `0x8888…`, mock callback proxies, multi-chain simulator with adversarial delivery) + unit, integration, and invariant tests |
| P0-4 | Foundry deployment scripts + `deployments/testnet.json` writer + `OPERATIONS.md` (funding, health, top-up, pause) |
| P0-5 | `packages/sdk` (chains, ABIs, deployments, hub/spoke helpers, timestamps, stats) |
| P0-6 | `packages/bench`: `run` (n ≥ 100 per direction, Instant tier; ≥ 20 Verified; ≥ 10 queue-settle; ≥ 5 refund), `summarize`, `verify-loop`, `health` |
| P0-7 | `apps/web`, **hosted publicly on Vercel**: Bridge page with "Try it in 3 steps" panel, in-app tUSDC faucet button, testnet-ETH faucet links, quote + live timeline/stopwatch; Pool page (ledger, fee curve, LP deposit); Proof page (stats, histograms, recent loops, addresses); Order page `/order/[id]` |
| P0-8 | Judge-first `README.md` (live app link first; includes architecture, trust model, latency methodology); ≥ 5 documented full-loop tx triples; contract verification (Sourcify where supported); CI (forge + TS) |
| P0-9 | Demo video < 3 min (§18) |
| P0-10 | `TandemTestUSD` (tUSDC) token on Base Sepolia and Unichain Sepolia with public rate-limited faucet and EIP-2612 permit (§11.7) |
| P0-11 | Post-submission uptime: hub funded with ≥ 150 lREACT, deep tUSDC liquidity, scheduled GitHub Actions health check that opens an issue on low balance / debt / drift (ADR-022) |

### 8.2 P1 — should ship (high judging value, after P0 is green on testnet)

| ID | Feature |
|---|---|
| P1-1 | CRON100 sweep subscribed **only while active orders exist** (dynamic subscribe/unsubscribe from `react`) — auto-retry and auto-refund after deadline |
| P1-2 | LP withdrawals (`requestWithdrawal` → `releaseWithdrawal`) |
| P1-3 | `bench cctp`: head-to-head CCTP v2 Fast Transfer on the same route (n ≥ 20 per direction) |
| P1-4 | `bridgeWithPermit` (EIP-2612) — one transaction instead of approve + bridge (tUSDC implements permit, so Q8 is resolved by design) |
| P1-5 | "Why Omni" modeled comparison chart (measured legs vs legacy ~7 s block model) on Proof page |
| P1-6 | *(moved to P0-7: the hosted app is now P0)* |

### 8.3 P2 — stretch (only if all P0/P1 done by 2026-12-01)

| ID | Feature |
|---|---|
| P2-1 | CCTP-based LP inventory rebalancer (hub-triggered `depositForBurnWithHook` from surplus spoke; credit on mint observation). **Gated by spike SPK-2** (`BACKLOG.md`). Only meaningful for a Circle-USDC deployment, so effectively out of scope with tUSDC (ADR-020). |
| P2-2 | Guardian escape hatch with 24 h timelock for funds if Reactive halts |
| P2-3 | Third chain (Ethereum Sepolia) spoke — hub already supports N chains |
| P2-4 | ERC-7683-shaped order interface on the spoke **[U: current draft spec must be re-read]** |
| P2-5 | Rolling-window value caps |

### 8.4 Explicit non-goals

- No mainnet deployment (Track 1 requires Lasna; mainnet adds cost and risk).
- Only tUSDC is bridged in the submission (contracts are asset-agnostic; one asset per deployment). Real Circle USDC is used only by the P1 CCTP benchmark.
- No swaps/cross-asset intents (tUSDC → tUSDC only).
- No backend or server-held keys for the web app (browser → public RPCs; CORS verified for all three RPCs on 2026-11-16).
- No documentation beyond `README.md`, `OPERATIONS.md`, NatSpec, and the status lines in `BACKLOG.md` (ADR-023).
- No transferable LP token (shares are hub ledger entries).
- No upgradeable proxies for Tandem contracts (immutable; redeploy to change).
- No off-chain service in the critical path (bench, web, and health CLI are optional observers).
- No AI component (would be bolt-on; the AI track is not targeted).
- No `CallbackFailure` subscription (ADR-005).
- No reliance on `reactive-test-lib` (ADR-006).
- No protocol fee to the team; all fees accrue to LPs.

---

## 9. System architecture

### 9.1 Component diagram

```
 Base Sepolia (84532)                    Reactive Lasna (5318007)                   Unichain Sepolia (1301)
┌──────────────────────────────┐        ┌────────────────────────────────────┐     ┌──────────────────────────────┐
│ TandemSpoke (tUSDC)          │ events │ TandemHub (reactive contract)      │     │ TandemSpoke (tUSDC)          │
│  bridge / addLiquidity       │───────▶│  react(LogRecord) router           │◀────│  bridge / addLiquidity       │
│  requestRefund / poke        │        │  order state machine (9 states)    │     │  requestRefund / poke        │
│  ─ callbacks (via proxy) ─   │        │  ledger: pool/reserved/escrow/chain│     │  ─ callbacks (via proxy) ─   │
│  fill / voidOrder            │◀───────│  LP shares (unified)               │────▶│  fill / voidOrder            │
│  confirmOrder / refund       │  cb    │  fee curve + quote()               │ cb  │  confirmOrder / refund       │
│  releaseWithdrawal (P1)      │        │  FIFO queue per destination        │     │  releaseWithdrawal (P1)      │
│ uses BaseTime 0x4200…0030    │        │  CRON100 sweep (P1, dynamic)       │     │ ms clock = timestamp × 1000  │
└──────────────────────────────┘        └────────────────────────────────────┘     └──────────────────────────────┘
        ▲  callback proxy 0x476F…3585            ▲ SYSTEM 0x8888…8888                    ▲ callback proxy 0x775c…66C1
        │                                        │ CRON source 0x…fffFfF                   │
┌───────┴────────────────────────────────────────┴─────────────────────────────────────────┴───────┐
│ Off-chain (optional observers): apps/web (Next.js, hosted on Vercel) · packages/bench (latency + CCTP + health) · packages/sdk │
└──────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
 tUSDC (TandemTestUSD, §11.7) is deployed on both Base Sepolia and Unichain Sepolia; its public faucet is called directly from the web app.
```

### 9.2 Component responsibilities and boundaries

| Component | Owns | Never does |
|---|---|---|
| `TandemSpoke` | Physical token custody on its chain; source-order escrow records and order hash; destination fill/void status (final, idempotent); event emission with post-action balances; time in ms | Pricing, inventory decisions, cross-chain reasoning, share accounting |
| `TandemHub` | All cross-chain decisions; ledger; LP shares; fees; queue; order lifecycle; callback requests; CRON subscription (P1) | Hold user tokens; read other chains' state (impossible); trust any event not from a registered spoke |
| Reactive Network | Event delivery to hub; callback delivery to spokes; billing | — (external dependency) |
| `packages/sdk` | Single source of truth off-chain: chain configs, ABIs, deployment addresses, types, helpers, stats | Business logic that diverges from contracts |
| `packages/bench` | Latency measurement, CCTP comparison, loop verification, health checks | Being required for protocol operation |
| `apps/web` | UX: quote, submit, timeline, pool, proof | Being required for protocol operation; holding secrets |

### 9.3 Trust boundaries

1. Spokes trust only calls that pass **both** `onlyServiceProvider` (msg.sender is the chain's callback proxy) and `onlyCallbackSender(firstArg)` (injected requester is the hub).
2. Hub trusts only `react()` calls from `SYSTEM` (`onlySystem`) and only logs whose `(chainId, contractAddress)` match a registered active spoke (or the CRON source for CRON topics).
3. Users trust: Reactive Network (validators, callback signer, proxy owners), Tandem owner (pause/params only; **no function moves user or LP funds**; spoke registry locked after setup — ADR-013).

---

## 10. Reactive Network integration specification

### 10.1 Addresses and constants (testnet)

| Name | Value |
|---|---|
| Lasna chain id | `5318007` |
| Lasna RPC | `https://lasna-rpc.rnk.dev/` |
| Lasna explorer | `https://lasna.reactscan.net` |
| `SYSTEM` | `0x8888888888888888888888888888888888888888` |
| CRON source (legacy system) | `0x0000000000000000000000000000000000fffFfF` |
| `CRON100_TOPIC_0` | `0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70` |
| Base Sepolia callback proxy | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |
| Unichain Sepolia callback proxy | `0x775c9B990ADe401060B78D0e98684eEf8d2466C1` |
| `CallbackRequest` topic0 | `0xef94dbc611c4b95bf4b8ba34b413972180c2faf26fbb480befacedd83e07b133` |
| `CallbackPosted` topic0 (on `0x…fffFfF`) | `0xc10efa04ec3c0cf80c1776fbd473f14f41fd73580045dc415ce3abb7a478d817` |
| `reactive-lib-omni` | `github.com/Reactive-Network/reactive-lib-omni` pinned at `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8`, remapping `@reactive/=lib/reactive-lib-omni/` |

### 10.2 Subscriptions (all created by the hub)

| When | Call | Purpose |
|---|---|---|
| `registerSpoke(chainId, spoke, weightBps)` (owner tx on Lasna) | `SYSTEM.subscribe(chainId, spoke, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE)` | Receive every event from that spoke (contract-specific; topic-wildcard). Hub routes on `topic0`; unknown topics return early. |
| `deactivateSpoke(chainId)` | `SYSTEM.unsubscribe(` same six args `)` | Stop receiving events |
| P1: active order count goes 0 → 1 (inside `react`) | `SYSTEM.subscribe(block.chainid, CRON_SOURCE, CRON100_TOPIC_0, IGNORE, IGNORE, IGNORE)` | Periodic sweep (~100 s) |
| P1: active order count goes 1 → 0 | `SYSTEM.unsubscribe(` same `)` | Stop paying for ticks |

**Operational rule:** spokes must be registered on the hub **before** any spoke activity (events emitted before the subscription is active are never delivered). After `registerSpoke`, wait until `rnk_getFilters` shows the filter as active (or Reactscan shows the subscription) before seeding liquidity **[U: activation delay]**.

### 10.3 Callbacks (all requested by the hub)

All via `SYSTEM.requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0({chainId, recipient: spoke, gasLimit, payload}))`. First payload argument is always `address(0)` (overwritten with the hub address).

| Callback | Destination | Payload signature | Default gasLimit |
|---|---|---|---|
| Fill | destination spoke | `fill(address,bytes32,address,uint256,uint64)` — `(hub, orderId, recipient, amountOut, deadline)` | 350,000 |
| Void | destination spoke | `voidOrder(address,bytes32,uint8)` — `(hub, orderId, reason)` | 250,000 |
| Confirm | source spoke | `confirmOrder(address,bytes32)` — `(hub, orderId)` | 250,000 |
| Refund | source spoke | `refund(address,bytes32,uint8)` — `(hub, orderId, reason)` | 300,000 |
| Settle | source spoke | `settle(address,bytes32)` — `(hub, orderId)`; sent after every fill so the source order becomes inert (no pokes/refund requests) | 150,000 |
| Release withdrawal (P1) | LP's chosen spoke | `releaseWithdrawal(address,bytes32,address,uint256)` — `(hub, requestId, lp, amount)` | 300,000 |

Gas limits must leave room for proxy overhead (`_extraGas` 80k + `_maxChargeGas` 50k + failure-event gas) — task D-6 measures actual `gasUsed` on testnet and sets limits to ≥ 1.5× measured + overhead.

### 10.4 Funding model

| Contract | Pays for | Currency | How funded | Initial amount |
|---|---|---|---|---|
| `TandemHub` | Every `react()` (incl. ignored events, CRON ticks) | lREACT | `--value` at deploy (payable constructor) and/or `SYSTEM.depositTo(hub)` | **150 lREACT** (~1.5 SepETH via faucet) to cover the benchmark campaign plus ≈ 4 weeks of judge use and possible faucet-enabled spam (ADR-022) |
| `TandemSpoke` ×2 | Every callback delivered to it (incl. failed ones) | Native ETH of its chain | `proxy.depositTo(spoke)` | 0.05 ETH each (testnet callback gas is ~0.006 gwei; this lasts far beyond judging) |

Estimated hub cost per instant order: 2 reactions (OrderOpened, OrderFilled) × (~150–300k gas incl. 100k surcharge) × 100 gwei ≈ **0.03–0.06 lREACT** **[I]**; verified tier adds ~0.02. 150 lREACT ≈ 2,500+ orders. `bench health` and the scheduled health check alert below 20 lREACT (raised from 5 so a top-up can happen before judges are affected).

### 10.5 What the hub can and cannot know

- Can: every log field (`chainId`, `contractAddress`, topics, `data`, `blockNumber`, `opCode`, `blockHash`, `txHash`, `logIndex`), its own state, Lasna `block.timestamp`.
- Cannot: origin block timestamps (spokes put `openedAtMs`/`filledAtMs` in event data instead), any other chain's state, whether a callback succeeded except by observing the spoke's resulting event, its own tx hash.

---

## 11. Smart contract specification

### 11.1 Repository layout (contracts)

```
contracts/
  foundry.toml                 # solc 0.8.30, optimizer 200 runs, via_ir = false, evm_version = "cancun",
                               # fs_permissions = [{ access = "read-write", path = "./test/vectors" }, { access = "read", path = "../deployments" }]
  remappings.txt               # @reactive/=lib/reactive-lib-omni/ ; @openzeppelin/=lib/openzeppelin-contracts/ ; forge-std/=lib/forge-std/src/
  lib/                         # git submodules: forge-std, openzeppelin-contracts (v5.x), reactive-lib-omni@3ade0dcf
  src/
    types/TandemTypes.sol      # enums, structs, constants (shared by hub, spoke, tests)
    interfaces/ITandemSpoke.sol  # spoke events, errors, external functions
    interfaces/ITandemHub.sol    # hub events, errors, external views/admin
    interfaces/IMsClock.sol
    libraries/OrderLib.sol     # content-bound orderId
    libraries/FeeMath.sol      # fee computation (pure)
    libraries/ShareMath.sol    # LP share conversions (pure)
    config/TandemDefaults.sol  # default HubParams and spoke parameters (single source; ADR-018)
    spoke/TandemSpoke.sol
    hub/TandemHub.sol
    token/TandemTestUSD.sol    # tUSDC: deployed test stablecoin with public faucet + permit (§11.7)
  test/
    harness/OmniMockSystem.sol
    harness/MockCallbackProxy.sol
    harness/mocks/MockToken.sol    # test-only ERC20 with switchable transfer failure (X12 tests)
    harness/mocks/MockMsClock.sol
    harness/TandemHarness.sol  # base test: deploys everything, multi-chain simulator, delivery policies
    unit/FeeMath.t.sol, ShareMath.t.sol, OrderLib.t.sol, Spoke.t.sol, HubRouting.t.sol, HubAdmin.t.sol
    integration/InstantFlow.t.sol, VerifiedFlow.t.sol, QueueFlow.t.sol, RefundFlow.t.sol, PokeRecovery.t.sol, LpFlow.t.sol, Gas.t.sol
    invariant/TandemInvariant.t.sol, handlers/TandemHandler.sol
    vectors/orderlib.json, feemath.json   # golden vectors written by OrderLib.t.sol / FeeMath.t.sol, consumed by packages/sdk tests
  script/
    Config.s.sol               # reads env + defaults (§11.5, §16)
    DeployHub.s.sol            # Lasna
    DeploySpoke.s.sol          # Base Sepolia / Unichain Sepolia
    RegisterSpokes.s.sol       # Lasna
    ConfigureSpoke.s.sol       # supported destinations, bounds
    SeedLiquidity.s.sol        # approve + addLiquidity
    WriteDeployments.s.sol     # writes deployments/testnet.json (task D-4; a TS script is acceptable if it produces the §12.2 schema)
```

Pragma: `pragma solidity ^0.8.29;` (required by `reactive-lib-omni`). License headers: `// SPDX-License-Identifier: MIT`.

### 11.2 Shared types — `src/types/TandemTypes.sol`

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

library TandemTypes {
    uint256 internal constant LASNA_CHAIN_ID = 5318007;
    address internal constant CRON_SOURCE = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON100_TOPIC_0 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint16 internal constant BPS = 10_000;
    bytes32 internal constant ORDER_TYPEHASH_V1 = keccak256(
        "TandemOrderV1(uint256 srcChainId,address srcSpoke,address sender,uint256 senderNonce,address recipient,uint256 dstChainId,uint256 amount,uint16 maxFeeBps,uint64 deadline)"
    );
    uint8 internal constant MAX_POKES = 8;   // per source order: shared budget for poke() + requestRefund()
    uint8 internal constant MAX_CHAINS = 4;
}

enum OrderStatus {        // hub-side lifecycle
    None,                 // 0 unknown
    AwaitingConfirm,      // 1 verified tier: confirmOrder requested on source
    Queued,               // 2 waiting for destination liquidity
    FillPending,          // 3 fill requested on destination
    Filled,               // 4 terminal: destination paid
    VoidPending,          // 5 voidOrder requested on destination
    RefundPending,        // 6 refund requested on source
    Refunded,             // 7 terminal: source returned deposit
    Orphaned              // 8 terminal: verified-tier confirm failed (no canonical escrow)
}

enum Tier { Instant, Verified }

enum Reason {             // used in events and refund/void payloads
    None,                 // 0
    InvalidRoute,         // 1
    AmountOutOfBounds,    // 2
    DeadlineTooSoon,      // 3
    FeeTooHigh,           // 4
    Expired,              // 5
    HubPaused,            // 6
    UserRequested,        // 7 refund requested after deadline
    TransferFailed,       // 8
    ConfirmFailed,        // 9
    InsufficientLiquidity // 10
}

enum SourceStatus { None, Open, Refunded, Settled } // spoke-side, orders opened on this chain (Settled = filled on destination; set by hub `settle` callback)
enum DestStatus { None, Filled, Voided }         // spoke-side, orders delivered to this chain (final once set)
enum AckStatus { None, AlreadyFilled, AlreadyVoided }

struct HubParams {
    uint128 minOrder;            // default 1e6 (1 USDC)
    uint128 maxOrder;            // default 200e6
    uint128 instantCap;          // default 25e6; amount > instantCap => Verified tier
    uint128 flatFee;             // default 0 (token units)
    uint16 baseFeeBps;           // default 5
    uint16 imbalanceSlopeBps;    // default 95
    uint16 rebateBps;            // default 5
    uint16 minFeeBps;            // default 0
    uint16 maxFeeBpsCap;         // default 100
    uint32 minDeadlineBuffer;    // default 60 seconds (remaining time required when the hub accepts an order;
                                 // must be < the spoke's own minDeadlineBuffer, default 120, to absorb delivery delay)
    uint32 retryAfter;           // default 30 seconds
    uint8 maxDrainPerReact;      // default 1 (ADR-025)
    uint8 cronSweepBatch;        // default 5 (P1)
    uint64 gasFill;              // default 350_000
    uint64 gasVoid;              // default 250_000
    uint64 gasConfirm;           // default 250_000
    uint64 gasRefund;            // default 300_000
    uint64 gasRelease;           // default 300_000
    uint64 gasSettle;            // default 150_000
}

struct ChainLedger {
    address spoke;               // registered spoke on that chain
    bool active;                 // registered and subscribed
    bool paused;                 // route paused (no new fills TO this chain)
    uint16 weightBps;            // target share of totalAssets held on this chain (sum over active chains = 10_000)
    uint256 poolBalance;         // LP-owned tokens on this chain (includes reserved)
    uint256 reserved;            // part of poolBalance committed to in-flight fills / withdrawals
    uint256 escrow;              // user deposits of open orders whose source is this chain
    uint256 lastObservedBalance; // spoke token balance reported in the newest (blockNumber, logIndex) event from this chain
    uint64 lastObservedBlock;
    uint32 lastObservedLogIndex;
}

struct Order {
    uint64 srcChainId;
    uint64 dstChainId;
    OrderStatus status;
    Tier tier;
    uint8 attempts;              // number of fill requests sent; saturating increment (only `attempts == 0` carries meaning)
    Reason reason;               // last non-success reason
    bool reservationActive;      // true while `amountOut` is counted in ledger.reserved[dst]
    bool unescrowed;             // true for refund stubs created without an observed OrderOpened (H12)
    uint16 maxFeeBps;
    uint16 feeBps;               // locked at first fill reservation
    address sender;
    address recipient;
    uint128 amount;              // gross deposit (token units)
    uint128 amountOut;           // locked at first fill reservation
    uint64 deadline;             // unix seconds
    uint64 openedAtMs;           // from source spoke event
    uint64 filledAtMs;           // from destination spoke event
    uint64 acceptedAt;           // Lasna block.timestamp
    uint64 lastActionAt;         // Lasna block.timestamp of last callback request
    uint64 completedAt;          // Lasna block.timestamp when terminal
    uint256 openTxHash;          // LogRecord.txHash of OrderOpened
    uint256 fillTxHash;          // LogRecord.txHash of OrderFilled
    uint256 refundTxHash;        // LogRecord.txHash of OrderRefunded
}

struct Quote {
    uint16 feeBps;
    uint256 fee;                 // amount * feeBps / 10_000 + flatFee
    uint256 amountOut;
    Tier tier;
    bool fillableNow;            // destination available >= amountOut and queue empty and route open
    uint256 queueLength;         // current queue length for destination
    uint256 destinationAvailable;
}
```

### 11.3 Order identity — `src/libraries/OrderLib.sol`

```solidity
function orderId(uint256 srcChainId, address srcSpoke, address sender, uint256 senderNonce, address recipient,
                 uint256 dstChainId, uint256 amount, uint16 maxFeeBps, uint64 deadline) internal pure returns (bytes32)
    => keccak256(abi.encode(TandemTypes.ORDER_TYPEHASH_V1, srcChainId, srcSpoke, sender, senderNonce, recipient, dstChainId, amount, maxFeeBps, deadline));
```

The order id **binds the full order content**. A transaction re-included after an origin reorg with identical content yields the same id (deduplicated by the hub); a different transaction that takes the same sender nonce after a reorg yields a **different** id. Therefore the existence of `sourceOrders[id]` with status `Open` on the source chain proves that exact order is canonically escrowed — the Verified tier's `confirmOrder(hub, orderId)` only needs to check status. `OrderOpened` carries `senderNonce` so the hub and off-chain tools can recompute the id; the hub does not need to recompute it (it trusts registered spokes).

### 11.4 `TandemSpoke` — `src/spoke/TandemSpoke.sol`

`contract TandemSpoke is AbstractCallback, ReentrancyGuard, ITandemSpoke`

#### 11.4.1 Constructor and immutables

```solidity
constructor(
    IPayable callbackProxy_,   // chain's Reactive callback proxy (becomes _SERVICE_PROVIDER)
    address hub_,              // TandemHub on Lasna (becomes _CALLBACK_SENDER, immutable)
    IERC20 token_,             // tUSDC on this chain (any 6-decimal ERC-20 works)
    address msClock_,          // BaseTime 0x4200…0030 on Base Sepolia; address(0) on Unichain Sepolia
    uint256 minOrder_,
    uint256 maxOrder_,
    address owner_
) payable AbstractCallback(callbackProxy_, hub_)
```

Immutables: `TOKEN`, `MS_CLOCK`. Storage: `owner`, `paused`, `minOrder` (default `1e6`), `maxOrder` (default `200e6`), `uint32 minDeadlineBuffer` (default 120 s; must exceed the hub's `minDeadlineBuffer`), `uint32 pokeCooldown` (default 30 s), `mapping(uint256 => bool) supportedDst`, `mapping(address => uint256) senderNonce`, `mapping(bytes32 => SourceOrder) sourceOrders`, `mapping(bytes32 => DestFill) destFills`, `mapping(address => uint256) lpNonce` (**P0**: used for deposit ids and P1 withdrawal ids), `mapping(bytes32 => Deposit) deposits`, `mapping(bytes32 => WithdrawalRequest) withdrawalRequests` (P1), `mapping(bytes32 => uint8) withdrawalStatus` (P1: 0 none, 1 released, 2 failed — terminal), `mapping(bytes32 => uint64) withdrawalLastPokeAt` (P1).

```solidity
struct SourceOrder { address sender; uint128 amount; uint64 deadline; uint64 lastPokeAt; uint8 pokeCount; SourceStatus status; }
struct DestFill { DestStatus status; uint128 amountOut; }
struct Deposit { address lp; uint128 amount; }
struct WithdrawalRequest { address lp; uint256 shares; } // P1
```

`_nowMs()`: if `MS_CLOCK != address(0)` → `IMsClock(MS_CLOCK).timestampMs()` (wrapped in `try`; on failure fall back) else `uint64(block.timestamp) * 1000`.

#### 11.4.2 Events and errors — `ITandemSpoke`

```solidity
// hub-relevant events (the hub routes on these topic0 values via `ITandemSpoke.<Event>.selector`)
event OrderOpened(bytes32 indexed orderId, address indexed sender, uint256 indexed dstChainId,
                  address recipient, uint256 amount, uint16 maxFeeBps, uint64 deadline, uint256 senderNonce, uint64 openedAtMs, uint256 spokeBalance);
event OrderConfirmed(bytes32 indexed orderId);
event OrderConfirmFailed(bytes32 indexed orderId);
event RefundRequested(bytes32 indexed orderId, address indexed caller);
event OrderPoked(bytes32 indexed orderId, address indexed caller);
event OrderRefunded(bytes32 indexed orderId, address indexed sender, uint256 amount, uint256 spokeBalance);
event RefundFailed(bytes32 indexed orderId);
event OrderFilled(bytes32 indexed orderId, address indexed recipient, uint256 amountOut, uint64 filledAtMs, uint256 spokeBalance);
event FillRejected(bytes32 indexed orderId, uint8 reason, uint256 spokeBalance);
event OrderVoided(bytes32 indexed orderId, uint8 reason);
event FillAck(bytes32 indexed orderId, uint8 status, uint256 amountOut);
event LiquidityAdded(bytes32 indexed depositId, address indexed lp, uint256 amount, uint256 spokeBalance); // also re-emitted by reannounceDeposit
event WithdrawalRequested(bytes32 indexed requestId, address indexed lp, uint256 shares);           // P1 (also re-emitted by pokeWithdrawal)
event WithdrawalReleased(bytes32 indexed requestId, address indexed lp, uint256 amount, uint256 spokeBalance); // P1
event WithdrawalFailed(bytes32 indexed requestId, address indexed lp, uint256 amount);                       // P1
// admin events (hub ignores)
event PausedSet(bool paused);
event BoundsSet(uint256 minOrder, uint256 maxOrder);
event SupportedDstSet(uint256 indexed chainId, bool supported);
event OwnerSet(address indexed owner);

error NotOwner();
error SpokePaused();
error AmountOutOfBounds();
error UnsupportedDestination();
error DeadlineTooSoon();
error ZeroAddress();
error OrderNotFound();
error OrderNotOpen();
error DeadlineNotReached();
error PokeTooSoon();
error PokeBudgetExhausted();
error DepositNotFound();
```

`spokeBalance` is always `TOKEN.balanceOf(address(this))` **after** the action. The `settle` callback emits **no** event on purpose (the hub would otherwise pay a reaction for it).

#### 11.4.3 User functions

| Function | Preconditions (revert on violation) | Effects | Event |
|---|---|---|---|
| `bridge(uint256 dstChainId, address recipient, uint256 amount, uint16 maxFeeBps, uint64 deadline) returns (bytes32 orderId)` | `!paused`; `supportedDst[dstChainId]`; `dstChainId != block.chainid`; `minOrder ≤ amount ≤ maxOrder`; `recipient != 0`; `deadline ≥ block.timestamp + minDeadlineBuffer`; `maxFeeBps ≤ 10_000`; `nonReentrant` | `nonce = senderNonce[msg.sender]++`; `id = OrderLib.orderId(block.chainid, this, msg.sender, nonce, recipient, dstChainId, amount, maxFeeBps, deadline)`; store `SourceOrder{sender, amount, deadline, 0, 0, Open}`; `safeTransferFrom(msg.sender, this, amount)` | `OrderOpened` |
| `addLiquidity(uint256 amount) returns (bytes32 depositId)` | `!paused`; `amount > 0`; `nonReentrant` | `depositId = keccak256(abi.encode(block.chainid, this, msg.sender, lpNonce[msg.sender]++))`; store `deposits[depositId] = {msg.sender, amount}`; `safeTransferFrom` | `LiquidityAdded` |
| `reannounceDeposit(bytes32 depositId)` | deposit exists. Anyone. | none (hub dedupes by `depositId`) — recovery for a `LiquidityAdded` the hub missed | `LiquidityAdded` (same fields; `spokeBalance` = current) |
| `requestRefund(bytes32 orderId)` | order exists; `status == Open`; `block.timestamp > deadline`; `block.timestamp ≥ lastPokeAt + pokeCooldown`; `pokeCount < MAX_POKES`. **Callable by anyone** (refund always goes to `sender`). | `lastPokeAt = now; pokeCount++` | `RefundRequested` |
| `poke(bytes32 orderId)` | order exists; `status ∈ {Open, Refunded}` (Refunded allows recovering a dropped `OrderRefunded`); `block.timestamp ≥ lastPokeAt + pokeCooldown`; `pokeCount < MAX_POKES`. Anyone. | `lastPokeAt = now; pokeCount++` | `OrderPoked` |
| `requestWithdrawal(uint256 shares) returns (bytes32 requestId)` (P1) | `shares > 0` | `requestId = keccak256(abi.encode(block.chainid, this, msg.sender, lpNonce[msg.sender]++))`; store `withdrawalRequests[requestId] = {msg.sender, shares}` | `WithdrawalRequested` |
| `pokeWithdrawal(bytes32 requestId)` (P1) | request exists; `withdrawalStatus[requestId] == 0`; `block.timestamp ≥ withdrawalLastPokeAt[requestId] + pokeCooldown`. Anyone. | `withdrawalLastPokeAt = now`; re-emit with stored `{lp, shares}` | `WithdrawalRequested` (hub dedupes; re-sends the release if approved and stale ≥ `retryAfter`) |
| `coverDebt()` | — | `_coverDebt()` (public, permissionless) | — |

Settled source orders (filled on the destination) cannot be poked or refund-requested — this, plus the per-order `MAX_POKES` budget and cooldown, bounds how many hub reactions any third party can trigger per order (X9).

#### 11.4.4 Callback functions

All callbacks: `external onlyServiceProvider onlyCallbackSender(hub_)`, where `hub_` is the first `address` parameter. **No callback reverts for business reasons**; only the two auth modifiers may revert. Token transfers use an internal `_tryTransfer(to, amount) returns (bool)` implemented with a low-level `call` to `transfer` that returns `success && (ret.length == 0 || abi.decode(ret, (bool)))` (do not rely on a specific OpenZeppelin version's `trySafeTransfer`).

| Callback | Logic (in order) |
|---|---|
| `fill(address hub_, bytes32 orderId, address recipient, uint256 amountOut, uint64 deadline)` | 1) If `destFills[id].status == Filled` → emit `FillAck(id, AlreadyFilled, stored amountOut)`; return. 2) If `Voided` → emit `FillAck(id, AlreadyVoided, 0)`; return. 3) If `block.timestamp > deadline` → set `Voided`; emit `OrderVoided(id, Expired)`; return. 4) If `TOKEN.balanceOf(this) < amountOut` → **set `Voided`** (terminal — no later duplicate fill can pay); emit `FillRejected(id, InsufficientLiquidity, balance)`; return. 5) Set `Filled`, store `amountOut`; `_tryTransfer(recipient, amountOut)`; if it fails → set `Voided`, emit `OrderVoided(id, TransferFailed)`; return. 6) Emit `OrderFilled(id, recipient, amountOut, _nowMs(), balance)`. |
| `voidOrder(address hub_, bytes32 orderId, uint8 reason)` | If `Filled` → `FillAck(AlreadyFilled, amountOut)`; else if `Voided` → `FillAck(AlreadyVoided, 0)`; else set `Voided`, emit `OrderVoided(id, reason)`. |
| `confirmOrder(address hub_, bytes32 orderId)` | If `sourceOrders[id].status == Open` → `OrderConfirmed(id)`; else `OrderConfirmFailed(id)`. (Content is bound into `orderId`, §11.3.) |
| `settle(address hub_, bytes32 orderId)` | If `sourceOrders[id].status == Open` → set `Settled`. Emits nothing. Otherwise no-op. |
| `refund(address hub_, bytes32 orderId, uint8 reason)` | If status `None` or `Settled` → return (emit nothing). If already `Refunded` → re-emit `OrderRefunded(id, sender, amount, balance)` as an idempotent acknowledgement (the hub ignores duplicates; indexers must dedupe by `orderId`). Otherwise set `Refunded`; `_tryTransfer(sender, amount)`; on failure restore `Open` and emit `RefundFailed(id)`; else emit `OrderRefunded(id, sender, amount, balance)`. |
| `releaseWithdrawal(address hub_, bytes32 requestId, address lp, uint256 amount)` (P1) | If `withdrawalStatus[requestId] == 1` → re-emit `WithdrawalReleased` (ack); return. If `== 2` → re-emit `WithdrawalFailed` (ack); return. `_tryTransfer(lp, amount)`; success → status 1, emit `WithdrawalReleased`; failure → status 2 (terminal), emit `WithdrawalFailed(requestId, lp, amount)`. |

#### 11.4.5 Admin functions (owner only)

`setPaused(bool)`, `setBounds(uint256 min, uint256 max)`, `setSupportedDst(uint256 chainId, bool)`, `setPokeCooldown(uint32)`, `setMinDeadlineBuffer(uint32)`, `setOwner(address)`, `withdrawNative(address payable to, uint256 amount)` (native ETH only; never tokens). **There is no owner function that moves tokens.** Pausing blocks `bridge` and `addLiquidity` only; callbacks, refunds, and pokes keep working.

#### 11.4.6 Spoke invariants

- S-INV-1: `destFills[id].status` transitions only `None → Filled` or `None → Voided`; never changes afterwards. A `FillRejected` always leaves the order `Voided`.
- S-INV-2: A source order is refunded at most once (`Open → Refunded`, except restoring `Open` on a failed transfer). `Settled` and `Refunded` are mutually exclusive and final.
- S-INV-3: Tokens leave the spoke only via `fill`, `refund`, or `releaseWithdrawal`, each authorized by the hub through the proxy.
- S-INV-4: `orderId`s are unique per (chain, spoke, sender, nonce) and bind the order content.
- S-INV-5: `poke` + `requestRefund` together emit at most `MAX_POKES` events per source order.

### 11.5 `TandemHub` — `src/hub/TandemHub.sol`

`contract TandemHub is AbstractReactive, ITandemHub`

#### 11.5.1 Constructor and storage

```solidity
constructor(address owner_, HubParams memory params_) payable   // payable for lREACT funding at deploy
```

Storage:

```solidity
address public owner;
bool public paused;
bool public registryLocked;
HubParams internal _params;
uint256[] internal _chainIds;                         // registered chain ids (≤ MAX_CHAINS = 4), never duplicated
mapping(uint256 => ChainLedger) internal _ledger;     // by chain id
mapping(bytes32 => Order) internal _orders;
mapping(uint256 => mapping(uint256 => bytes32)) internal _queue; // dst => index => orderId
mapping(uint256 => uint256) internal _qHead;          // dst => head index
mapping(uint256 => uint256) internal _qTail;          // dst => next free index
mapping(address => uint256) public sharesOf;
uint256 public totalShares;
bytes32[] internal _active;                           // non-terminal orders (for CRON sweep)
mapping(bytes32 => uint256) internal _activeIndex;    // 1-based index into _active
uint256 internal _sweepCursor;                        // P1
bool public cronSubscribed;                           // P1
mapping(bytes32 => bool) public depositCredited;      // P0: dedupe LiquidityAdded by depositId
struct PendingWithdrawal { address lp; uint64 chainId; uint8 status; uint64 lastActionAt; uint256 shares; uint256 amount; } // status: 0 none, 1 approved, 2 released, 3 denied/failed (terminal)
mapping(bytes32 => PendingWithdrawal) public withdrawals; // P1, keyed by requestId
uint256 public pendingWithdrawalAssets;               // P1: approved-but-unreleased withdrawal assets (excluded from totalAssets)
```

#### 11.5.2 Hub events and errors — `ITandemHub`

```solidity
event OrderAccepted(bytes32 indexed orderId, uint256 indexed srcChainId, uint256 indexed dstChainId, uint8 tier, uint256 amount, uint256 openTxHash);
event ConfirmRequested(bytes32 indexed orderId);
event FillRequested(bytes32 indexed orderId, uint256 amountOut, uint16 feeBps, uint8 attempt);
event OrderQueued(bytes32 indexed orderId, uint256 indexed dstChainId, uint256 queueLength);
event OrderFillObserved(bytes32 indexed orderId, uint256 fillTxHash, uint64 filledAtMs);
event VoidRequested(bytes32 indexed orderId, uint8 reason);
event RefundIssued(bytes32 indexed orderId, uint8 reason);
event OrderRefundObserved(bytes32 indexed orderId, uint256 refundTxHash);
event OrderOrphaned(bytes32 indexed orderId);
event LiquidityCredited(address indexed lp, uint256 indexed chainId, uint256 amount, uint256 sharesMinted);
event WithdrawalApproved(bytes32 indexed requestId, address indexed lp, uint256 indexed chainId, uint256 shares, uint256 amount); // P1
event WithdrawalDenied(bytes32 indexed requestId, address indexed lp, uint8 reason);                                           // P1
event WithdrawalObserved(bytes32 indexed requestId, uint256 amount);                                                            // P1
event DriftObserved(uint256 indexed chainId, uint256 expected, uint256 observed);
event RoutePaused(uint256 indexed chainId, bool paused, uint8 reason);
event HubPausedSet(bool paused);
event CronSubscription(bool active);                                                                                            // P1
event InvariantAlarm(bytes32 indexed orderId, uint8 code);
event SpokeRegistered(uint256 indexed chainId, address spoke, uint16 weightBps);
event SpokeDeactivated(uint256 indexed chainId);
event RegistryLockedSet();
event ParamsSet();
event OwnerSet(address indexed owner);

error NotOwner();
error InvalidParams();
error UnknownChain();
error AlreadyRegistered();
error WeightsInvalid();
error RegistryLocked();
```

#### 11.5.3 `react()` routing

```text
react(LogRecord calldata log_) external onlySystem:
  if log_.chainId == block.chainid && log_.contractAddress == CRON_SOURCE && log_.topic0 == CRON100_TOPIC_0:
      _onCron(); return                                            // P1
  L = _ledger[log_.chainId]
  if !L.active || L.spoke != log_.contractAddress: return          // ignore foreign logs (never revert)
  switch log_.topic0:                                              // handler runs first; drift check runs after (see §11.5.5)
    OrderOpened.selector        -> _onOrderOpened(log_)
    OrderConfirmed.selector     -> _onConfirmed(orderId)
    OrderConfirmFailed.selector -> _onConfirmFailed(orderId)
    OrderFilled.selector        -> _onFilled(log_)
    FillRejected.selector       -> _onFillRejected(log_)
    OrderVoided.selector        -> _onVoided(orderId)
    FillAck.selector            -> _onAck(log_)
    OrderRefunded.selector      -> _onRefunded(log_)
    RefundFailed.selector       -> (no state change; emit nothing; poke/admin resend retries)
    RefundRequested.selector    -> _onRefundRequested(orderId, log_.chainId)
    OrderPoked.selector         -> _onPoked(orderId)
    LiquidityAdded.selector     -> _onLiquidityAdded(log_)           // depositId = topic1, lp = topic2
    WithdrawalRequested.selector-> _onWithdrawalRequested(log_)      // P1
    WithdrawalReleased.selector -> _onWithdrawalReleased(log_)       // P1
    WithdrawalFailed.selector   -> _onWithdrawalFailed(log_)         // P1
    default                     -> return
  if the event carries spokeBalance: _observeBalance(log_.chainId, spokeBalance, log_.blockNumber, log_.logIndex)
```

Decoding: `orderId = bytes32(log_.topic1)`; non-indexed fields via `abi.decode(log_.data, (...))` in declaration order of non-indexed parameters. `OrderOpened` must have `opCode == 4`. Events must be decoded with the exact layouts in §11.4.2.

#### 11.5.4 Order state machine (hub)

Let `src = order.srcChainId`, `dst = order.dstChainId`, `now = block.timestamp` (Lasna).

**Structural rules (enforced by construction, asserted by tests):**

- R-1: An order is filled only through `_tryFillOrQueue`, and `_tryFillOrQueue` is only ever invoked for orders with `attempts == 0`. Once a fill has been requested, the order can only end `Filled` or go to `RefundPending` via a **destination-final** non-fill observation (`OrderVoided`, `FillRejected`, `FillAck(AlreadyVoided)`). Therefore `Queued ⇒ attempts == 0 ∧ !reservationActive`.
- R-2: Every event handler is a no-op for (event, status) pairs not listed below (duplicates and late arrivals are ignored), except H4y.
- R-3: `attempts` increments saturate at 255.

| # | Trigger | From status | Guard | Actions | To status |
|---|---|---|---|---|---|
| H1 | `OrderOpened` | None | — | Store order fields (`srcChainId = log_.chainId`, `dstChainId`, `sender`, `recipient`, `amount`, `maxFeeBps`, `deadline`, `openTxHash = log_.txHash`, `openedAtMs`, `acceptedAt = now`, tier); `escrow[src] += amount`; add to active set; emit `OrderAccepted`. Then H1a/H1b/H1c. | — |
| H1′ | `OrderOpened` | any ≠ None | duplicate / late (incl. H12 stubs) | ignore | — |
| H1a | validation | — | any of: `paused`; `dst` not registered/active or `dst == src`; amount ∉ [minOrder, maxOrder]; `deadline < now + minDeadlineBuffer` | `_requestRefund(id, reason)` | RefundPending |
| H1b | valid, `amount > instantCap` | — | — | `_requestConfirm(id)` | AwaitingConfirm |
| H1c | valid, `amount ≤ instantCap` | — | — | `_tryFillOrQueue(id, false)` | FillPending / Queued / RefundPending |
| H2 | `OrderConfirmed` | AwaitingConfirm | — | `_tryFillOrQueue(id, false)` | FillPending / Queued / RefundPending |
| H3 | `OrderConfirmFailed` | AwaitingConfirm | — | `escrow[src] -= amount`; `completedAt = now`; remove active; emit `OrderOrphaned` (the content-bound id is not `Open` on the canonical source chain ⇒ no canonical escrow) | Orphaned |
| H4 | `OrderFilled` | FillPending, VoidPending | — | `_finalizeFilled(id, log_.txHash, filledAtMs)` | Filled |
| H4x | `OrderFilled` | Filled | duplicate | ignore | — |
| H4y | `OrderFilled` | any other | — | emit `InvariantAlarm(id, 1)`; `paused = true`; emit `HubPausedSet(true)` (should be impossible by R-1 + S-INV-1) | unchanged |
| H5 | `FillRejected` | FillPending, VoidPending | — | `ledger[dst].paused = true`; emit `RoutePaused(dst, true, InsufficientLiquidity)` (hub ledger disagrees with the chain); `_finalizeVoided(id, InsufficientLiquidity)` | RefundPending |
| H6 | `OrderVoided` | FillPending, VoidPending | — | `_finalizeVoided(id, reason from event)` | RefundPending |
| H7 | `FillAck(AlreadyFilled, amountOut)` | FillPending, VoidPending | — | `_finalizeFilled(id, 0, 0)` (fill tx unknown) | Filled |
| H7b | `FillAck(AlreadyVoided)` | FillPending, VoidPending | — | `_finalizeVoided(id, order.reason == None ? Expired : order.reason)` | RefundPending |
| H8 | `OrderRefunded` | RefundPending | — | if `!unescrowed`: `escrow[src] -= amount` (stubs: set `amount` from the event); `refundTxHash = log_.txHash`; `completedAt = now`; remove active; emit `OrderRefundObserved` | Refunded |
| H9 | `RefundRequested` | Queued | — | `_removeFromQueue(id)` (pop if head, else tombstone); `_requestRefund(id, UserRequested)` | RefundPending |
| H9b | `RefundRequested` | FillPending | `now ≥ lastActionAt + retryAfter` | `_requestVoid(id, Expired)` (reservation stays active until the destination answers) | VoidPending |
| H9c | `RefundRequested` | AwaitingConfirm | `now ≥ lastActionAt + retryAfter` | `_requestRefund(id, UserRequested)` (`attempts == 0`) | RefundPending |
| H9d | `RefundRequested` | VoidPending, RefundPending | `now ≥ lastActionAt + retryAfter` | same as H10 (re-send current stage) | unchanged |
| H10 | `OrderPoked` | AwaitingConfirm / FillPending / VoidPending / RefundPending | `now ≥ lastActionAt + retryAfter` | re-send the current stage's callback via `_requestConfirm` / `_requestFill` (no new reservation) / `_requestVoid` / `_requestRefund` | unchanged |
| H10b | `OrderPoked` | Queued | — | `_drainQueue(dst)` | — |
| H10c | `OrderPoked` | Filled | — | `_requestSettle(id)` (recovers a lost `settle`) | unchanged |
| H11 | CRON100 tick (P1) | — | — | `_sweep()`: examine up to `cronSweepBatch` active orders starting at `_sweepCursor` (wrap around): Queued past deadline → H9 with reason `Expired`; AwaitingConfirm/FillPending/VoidPending/RefundPending stale ≥ `retryAfter` → H10; FillPending past deadline + `retryAfter` → H9b | — |
| H12 | `RefundRequested` | None | — | Create stub `{srcChainId = log_.chainId, status = RefundPending, unescrowed = true, reason = UserRequested, acceptedAt = now}`; add active; `_requestRefund(id, UserRequested)`. Safe: the hub never requested a fill for an id it never saw. | RefundPending |

**Helper semantics (exact side effects):**

```text
available(c)            = poolBalance[c] - reserved[c]
weightsValid()          = Σ weightBps over active chains == 10_000
_reserve(id)            : if !reservationActive { reserved[dst] += amountOut; reservationActive = true }
_releaseReservation(id) : if  reservationActive { reserved[dst] -= amountOut; reservationActive = false }   // idempotent
_requestFill(id)        : if attempts < 255 { attempts++ }; lastActionAt = now; status = FillPending;
                          emit FillRequested(id, amountOut, feeBps, attempts);
                          callback(dst, spoke[dst], gasFill, fill(0, id, recipient, amountOut, deadline))
_requestVoid(id, r)     : reason = r; lastActionAt = now; status = VoidPending; emit VoidRequested(id, r);
                          callback(dst, spoke[dst], gasVoid, voidOrder(0, id, r))
_requestRefund(id, r)   : reason = r; lastActionAt = now; status = RefundPending; emit RefundIssued(id, r);
                          callback(src, spoke[src], gasRefund, refund(0, id, r))
_requestConfirm(id)     : lastActionAt = now; status = AwaitingConfirm; emit ConfirmRequested(id);
                          callback(src, spoke[src], gasConfirm, confirmOrder(0, id))
_requestSettle(id)      : callback(src, spoke[src], gasSettle, settle(0, id))                       // no status change
_finalizeFilled(id, txh, ms):
                          _releaseReservation(id); poolBalance[dst] -= amountOut;
                          escrow[src] -= amount; poolBalance[src] += amount;        // fee (amount - amountOut) accrues to LPs
                          fillTxHash = txh; filledAtMs = ms; completedAt = now; status = Filled;
                          remove active; emit OrderFillObserved(id, txh, ms); _requestSettle(id); _drainQueue(src)
_finalizeVoided(id, r)  : _releaseReservation(id); _requestRefund(id, r); _drainQueue(dst)
callback(chain, to, gas, payload) = SYSTEM.requestCallbackV_1_0({chainId: chain, recipient: to, gasLimit: gas, payload})
```

`_tryFillOrQueue(id, fromQueue)` (precondition: `attempts == 0`):

```text
blocked = paused || ledger[dst].paused || !weightsValid() || totalAssets() == 0
if blocked:
    if !fromQueue: _enqueue(id); status = Queued; emit OrderQueued(id, dst, queueLength(dst))
    return                                                    // stays/ becomes Queued
if !fromQueue && _liveHead(dst) != 0:                         // strict FIFO behind live queued orders
    _enqueue(id); status = Queued; emit OrderQueued(...); return
q = _quote(src, dst, amount)
if q.amountOut == 0 || q.feeBps > maxFeeBps:
    if fromQueue: _popHead(dst)
    _requestRefund(id, FeeTooHigh); return
if available(dst) < q.amountOut:
    if !fromQueue: _enqueue(id); status = Queued; emit OrderQueued(...)
    return
if fromQueue: _popHead(dst)
feeBps = q.feeBps; amountOut = q.amountOut; _reserve(id); _requestFill(id)
```

Queue helpers:

```text
_enqueue(id)        : _queue[dst][_qTail[dst]++] = id
_popHead(dst)       : delete _queue[dst][_qHead[dst]]; _qHead[dst]++
_liveHead(dst)      : pop up to 16 tombstones (entries whose order.status != Queued) from the head;
                      return the head id if it is Queued; return 0 if the queue is empty;
                      if 16 tombstones were popped and the next entry is still a tombstone, return SENTINEL
                      (constant bytes32(uint256(1)), meaning "non-empty, unknown") — _tryFillOrQueue treats it as a live head
                      (new orders enqueue); _drainQueue stops; the next drain continues cleaning
_removeFromQueue(id): if id == _queue[dst][_qHead[dst]] then _popHead(dst)   // otherwise it becomes a tombstone once its status changes
queueLength(dst)    : _qTail[dst] - _qHead[dst]   (includes tombstones; documented as an upper bound)
```

`_drainQueue(dst)`:

```text
served = 0
while served < maxDrainPerReact:
    head = _liveHead(dst); if head == 0 or head == SENTINEL: break
    if now > orders[head].deadline: _popHead(dst); _requestRefund(head, Expired); served++; continue
    _tryFillOrQueue(head, true)
    if orders[head].status == Queued: break                   // not fillable yet → strict FIFO stop
    served++
```

Tombstone pops do not count toward `maxDrainPerReact`; each `_liveHead` call pops at most 16, bounding gas.

#### 11.5.5 Ledger and share semantics

- `totalAssets() = Σ_{registered chains} poolBalance[c] − pendingWithdrawalAssets` (excludes escrow; fees accrue at `_finalizeFilled` because `poolBalance[src] += amount` while `poolBalance[dst] -= amountOut`).
- `_onLiquidityAdded(depositId, lp, amount, chain)`: if `depositCredited[depositId]` → return (duplicate or `reannounceDeposit`); else mark credited; `shares = ShareMath.toShares(amount, totalShares, totalAssets())`; `sharesOf[lp] += shares; totalShares += shares; poolBalance[chain] += amount`; emit `LiquidityCredited(lp, chain, amount, shares)`; `_drainQueue(chain)`.
- `_onWithdrawalRequested(requestId, lp, shares, chain)` (P1):
  - if `withdrawals[requestId].status == 1` and `now ≥ lastActionAt + retryAfter` → re-send `releaseWithdrawal`, update `lastActionAt`; return (recovery via `pokeWithdrawal`);
  - if `status != 0` → return (duplicate);
  - `assets = ShareMath.toAssets(shares, totalShares, totalAssets())`; if `paused`, `shares > sharesOf[lp]`, or `available(chain) < assets` → store status 3, emit `WithdrawalDenied`; return;
  - else burn shares (`sharesOf[lp] -= shares; totalShares -= shares`), `reserved[chain] += assets`, `pendingWithdrawalAssets += assets`, store `{lp, chain, 1, now, shares, assets}`, request `releaseWithdrawal(0, requestId, lp, assets)` with `gasRelease`, emit `WithdrawalApproved`.
- `_onWithdrawalReleased` (P1): only if status 1 → status 2; `reserved[chain] -= amount; poolBalance[chain] -= amount; pendingWithdrawalAssets -= amount`; emit `WithdrawalObserved`. Otherwise ignore.
- `_onWithdrawalFailed` (P1): only if status 1 → status 3; compute `shares = ShareMath.toShares(amount, totalShares, totalAssets())` **before** un-pending (price excludes the returning assets); then `reserved[chain] -= amount; pendingWithdrawalAssets -= amount; sharesOf[lp] += shares; totalShares += shares`; emit `WithdrawalDenied(requestId, lp, TransferFailed)`. Otherwise ignore.
- `_observeBalance(c, spokeBalance, blockNumber, logIndex)` — runs **after** the handler: if `(blockNumber, logIndex)` is not newer than `(lastObservedBlock, lastObservedLogIndex)` → return; store all three; `expected = poolBalance[c] + escrow[c]`; if `spokeBalance < expected` emit `DriftObserved(c, expected, spokeBalance)` (monitoring only; positive drift = donations or not-yet-delivered events, ignored). Because events are not guaranteed to arrive in order (Q3), `DriftObserved` is advisory; `bench health` re-checks after quiescence.

`ShareMath` (ERC-4626-style virtual offset to prevent inflation attacks):

```text
VIRTUAL_SHARES = 1e6, VIRTUAL_ASSETS = 1
toShares(assets, totalShares, totalAssets) = assets * (totalShares + VIRTUAL_SHARES) / (totalAssets + VIRTUAL_ASSETS)   // round down
toAssets(shares, totalShares, totalAssets) = shares * (totalAssets + VIRTUAL_ASSETS) / (totalShares + VIRTUAL_SHARES)   // round down
```

#### 11.5.6 Fee computation — `FeeMath`

Inputs: `amount`, `T = totalAssets`, `weight_s`, `weight_d`, `avail_s = available(src)`, `avail_d = available(dst)`, params.

```text
if T == 0: not fillable
t_d = T * weight_d / 10_000 ;  t_s = T * weight_s / 10_000
dstAfter = avail_d > amount ? avail_d - amount : 0                 // conservative: uses gross amount
rD = t_d == 0 ? 10_000 : min(10_000, (t_d > dstAfter ? (t_d - dstAfter) * 10_000 / t_d : 0))
rS = t_s == 0 ? 0      : min(10_000, (t_s > avail_s  ? (t_s - avail_s)  * 10_000 / t_s : 0))
surcharge = imbalanceSlopeBps * rD / 10_000
rebate    = rebateBps * rS / 10_000
feeBps    = clamp(int(baseFeeBps) + surcharge - rebate, minFeeBps, maxFeeBpsCap)
fee       = amount * feeBps / 10_000 + flatFee
amountOut = amount > fee ? amount - fee : 0                        // amountOut == 0 => treat as FeeTooHigh
```

Worked example (defaults, 50/50 weights): pools Base 500 / Uni 500 tUSDC (T = 1000). Bridge 100 tUSDC Base → Uni: `dstAfter = 400`, `rD = 2000`, surcharge = 19, rebate = 0 → **24 bps**, fee 0.24, amountOut 99.76. After fill: Base 600, Uni 400.24, T = 1000.24. Bridge 100 Uni → Base: `t_d = 500.12`, `dstAfter = 500 < t_d` → `rD ≈ 2` → surcharge 0; `rS ≈ 1997` → rebate 0 (floor of 5×0.1997) → **5 bps**. The tests must include these exact numbers (units of 1e6).

`quote(src, dst, amount)` is a public view returning `Quote` (§11.2) — the web app calls it before signing.

#### 11.5.7 Hub admin and views

| Function | Access | Notes |
|---|---|---|
| `registerSpoke(uint256 chainId, address spoke, uint16 weightBps)` | owner | Reverts `RegistryLocked` if locked; `UnknownChain` if `chainId == block.chainid` or `spoke == 0`; `AlreadyRegistered` if the chain is active, or if it was registered before and its `poolBalance`, `reserved`, or `escrow` is non-zero. Pushes `chainId` to `_chainIds` only if never registered (reverts `InvalidParams` if that would exceed `MAX_CHAINS`). Sets ledger spoke/active/weight, calls `SYSTEM.subscribe(chainId, spoke, IGNORE×4)`, emits `SpokeRegistered`. Weights must sum to 10,000 across active chains — `weightsValid()`; while invalid, `quote` reports not fillable and new orders queue. |
| `deactivateSpoke(uint256 chainId)` | owner | `SYSTEM.unsubscribe(...)` with identical args; `active = false`. Reverts `RegistryLocked` after lock. |
| `lockRegistry()` | owner | One-way. Afterwards `registerSpoke`/`deactivateSpoke` revert with `RegistryLocked`. Emits `RegistryLockedSet()`. |
| `setWeights(uint256[] chainIds, uint16[] weightsBps)` | owner | Sum must equal 10,000 → else `WeightsInvalid`. |
| `setParams(HubParams)` | owner | Validates: `minOrder ≤ instantCap ≤ maxOrder`, `minFeeBps ≤ maxFeeBpsCap ≤ 10_000`, all gas limits ≥ 100,000, `maxDrainPerReact ∈ [1,10]`. Emits `ParamsSet`. |
| `setPaused(bool)` | owner | Paused hub: new orders are refunded (H1a); confirmed/queued orders stay queued; refunds/voids/acks/fills already requested are still processed. `setPaused(false)` calls `_drainQueue(c)` for every active chain. |
| `setRoutePaused(uint256 chainId, bool)` | owner | Unpausing triggers `_drainQueue(chainId)` in the same tx. |
| `adminResend(bytes32 orderId)` | owner | Same as H10/H10c without the `retryAfter` guard. |
| `adminResendWithdrawal(bytes32 requestId)` (P1) | owner | Re-sends `releaseWithdrawal` for status 1 only. |
| `setCronEnabled(bool)` (P1) | owner | Manual override of CRON subscription (for demo/cost control). |
| `withdrawReact(address payable to, uint256 amount)` | owner | Must leave `address(this).balance ≥ 1 ether`. |
| `setOwner(address)` | owner | — |
| `coverDebt()` | anyone | `_coverDebt()` |
| Views | anyone | `getOrder(bytes32) → Order`, `quote(...) → Quote`, `chainLedger(uint256) → ChainLedger`, `chainIds() → uint256[]`, `params() → HubParams`, `totalAssets()`, `totalShares()`, `sharesOf(address)`, `previewDeposit(uint256)`, `previewRedeem(uint256)`, `queueLength(uint256 dst)`, `queueAt(uint256 dst, uint256 i)`, `activeOrderCount()`, `activeOrders(uint256 offset, uint256 limit)` |

#### 11.5.8 Hub invariants

- H-INV-1 (**safety**): For every order, the hub requests `refund` only if `attempts == 0` **or** it has observed a destination-final non-fill (`OrderVoided`, `FillRejected`, or `FillAck(AlreadyVoided)`). Combined with S-INV-1, an order can never be both paid on the destination and refunded on the source.
- H-INV-2: At most one reservation per order, ever. It is taken once in `_tryFillOrQueue` and released exactly once by `_finalizeFilled` or `_finalizeVoided` (`reservationActive` makes release idempotent). Retries re-send without reserving. `Queued ⇒ attempts == 0 ∧ !reservationActive` (R-1).
- H-INV-3: `reserved[c] ≤ poolBalance[c]` for all c.
- H-INV-4: After quiescence (all messages delivered), `poolBalance[c] + escrow[c] == spoke token balance on c` (excluding donations).
- H-INV-5: `react()` never reverts for any well-formed or foreign log (only `onlySystem` can revert).
- H-INV-6: Worst-case `react()` gas ≤ **600,000** (cap is 900,000 minus overhead).
- H-INV-7: Share price (`totalAssets/totalShares`) never decreases due to user orders (fees ≥ 0).
- H-INV-8: Each `depositId` is credited at most once; each withdrawal `requestId` moves shares at most once in each direction.

### 11.6 Gas and cost budgets (measured by `Gas.t.sol` in task B-7 and on testnet in task D-6)

| Operation | Budget (gas) |
|---|---|
| `react(OrderOpened)` instant, fillable | ≤ 600k (ADR-024; was 250k) |
| `react(OrderFilled)` + drain 3 queued fills | ≤ 600k |
| `fill` callback execution (spoke) | ≤ 120k |
| `bridge` (user) | ≤ 150k |

### 11.7 `TandemTestUSD` (tUSDC) — `src/token/TandemTestUSD.sol`

The judge-facing asset (ADR-020). Deployed once on Base Sepolia and once on Unichain Sepolia (independent tokens with the same name, symbol, and decimals; the bridge moves liquidity, it does not mint or burn).

| Item | Specification |
|---|---|
| Base | OpenZeppelin 5.x `ERC20` + `ERC20Permit` (EIP-2612; enables P1-4) + simple `owner` |
| Metadata | name `Tandem Test USD`, symbol `tUSDC`, `decimals() = 6` |
| `faucet()` | Public. Mints `FAUCET_AMOUNT` (immutable; default `100e6`) to `msg.sender`. Reverts `FaucetCooldown(uint256 availableAt)` if called again before `lastClaim[msg.sender] + FAUCET_COOLDOWN` (immutable; default 1 hour). Emits `FaucetClaimed(address indexed to, uint256 amount)`. |
| `mint(address to, uint256 amount)` | `owner` only; used to seed LP liquidity and bench wallets. |
| Other | No pause, no blacklist, no fee-on-transfer, no rebasing (so spoke accounting is exact). Owner powers cannot move anyone's balance. |
| Tests | Faucet amount and cooldown (time-warp), owner-only mint, permit signature flow, decimals. |

Test doubles are separate: `test/harness/mocks/MockToken.sol` adds switchable transfer failure (return-false and revert modes) for the X12 spoke tests and is **never deployed**.

---

## 12. Off-chain components specification

### 12.1 Monorepo layout

```
tandem/                          # repo root (pnpm workspaces)
  contracts/                     # §11
  packages/sdk/                  # @tandem/sdk
  packages/bench/                # @tandem/bench (CLI: `pnpm bench <cmd>`)
  apps/web/                      # Next.js app
  deployments/testnet.json       # written by deploy tooling, read by sdk
  results/                       # bench outputs committed for judges: runs.jsonl, summary.json, cctp-runs.jsonl
  .github/workflows/ci.yml       # CI
  .github/workflows/health.yml   # scheduled `bench health`; opens/updates a GitHub issue on failure (ADR-022)
  .env.example
  package.json, pnpm-workspace.yaml, tsconfig.base.json, Makefile, LICENSE (MIT)
  README.md                      # judge-first; includes architecture, trust model, latency methodology (ADR-023)
  OPERATIONS.md                  # one page: health, top-up, pause/unpause, poke, redeploy notes (ADR-023)
  docs/omni/                     # existing sponsor docs snapshot (read-only; not published unless licensed — see BACKLOG OPS-4)
```

Tooling: Node 22 (verified installed), pnpm, TypeScript strict, viem v2, Foundry ≥ 1.5 (verified installed `forge 1.5.1-stable`).

### 12.2 `deployments/testnet.json` schema (shared contract)

```json
{
  "version": 1,
  "network": "testnet",
  "asset": { "symbol": "tUSDC", "decimals": 6, "faucetAmount": "100000000", "faucetCooldownSec": 3600 },
  "hub": { "chainId": 5318007, "address": "0x…", "deployTx": "0x…", "deployBlock": 0, "owner": "0x…" },
  "spokes": {
    "84532": { "address": "0x…", "token": "0x… (tUSDC on Base Sepolia)", "callbackProxy": "0x476F44b11F5C942c58f4c8E3d0300E5710743585", "msClock": "0x4200000000000000000000000000000000000030", "deployTx": "0x…", "deployBlock": 0 },
    "1301":  { "address": "0x…", "token": "0x… (tUSDC on Unichain Sepolia)", "callbackProxy": "0x775c9B990ADe401060B78D0e98684eEf8d2466C1", "msClock": "0x0000000000000000000000000000000000000000", "deployTx": "0x…", "deployBlock": 0 }
  },
  "web": { "url": "https://<project>.vercel.app" },
  "hubParams": { "minOrder": "1000000", "maxOrder": "200000000", "instantCap": "25000000", "...": "all HubParams fields as decimal strings" },
  "deployedAt": "2026-11-20T00:00:00Z",
  "gitCommit": "…"
}
```

Token addresses are the `TandemTestUSD` deployments (§11.7). Circle USDC addresses (T4) are used only by `bench cctp` and live in `.env`, not in this file.

### 12.3 `packages/sdk` (`@tandem/sdk`)

| Module | Exports |
|---|---|
| `chains.ts` | `lasna` (viem `defineChain`: id 5318007, name "Reactive Lasna", native lREACT 18 decimals, rpc `https://lasna-rpc.rnk.dev/`, explorer `https://lasna.reactscan.net`), `baseSepolia`, `unichainSepolia` (from `viem/chains` **[U: verify `unichainSepolia` export]**), `CHAIN_BY_ID`, `explorerTx(chainId, hash)`, `explorerAddress(chainId, addr)`; Base Sepolia explorer `https://sepolia.basescan.org`, Unichain Sepolia `https://sepolia.uniscan.xyz` |
| `abi/` | `tandemHubAbi`, `tandemSpokeAbi`, `erc20Abi`, `msClockAbi` — **generated** from `contracts/out` by `pnpm abi:sync` (script copies the `abi` arrays into `as const` TS modules) |
| `deployments.ts` | `loadDeployments(): Deployments` (typed import of `deployments/testnet.json`) |
| `types.ts` | TS mirrors of `OrderStatus`, `Tier`, `Reason`, `SourceStatus`, `DestStatus`, `AckStatus` (numeric enums identical to Solidity), `Order`, `Quote`, `ChainLedger`, `HubParams`, `RunRecord`, `Summary` |
| `hub.ts` | `readOrder(client, orderId)`, `readQuote(client, src, dst, amount)`, `readLedger(client)`, `readLp(client, addr)`, `watchOrder(client, orderId, onChange, {intervalMs: 500})`, `findHubTxs(client, orderId, fromBlock)` (hub event logs filtered by `topic1 = orderId`) |
| `spoke.ts` | `encodeBridge(...)`, `parseOrderOpened(receipt) → {orderId, senderNonce, ...}`, `encodeAddLiquidity`, `parseLiquidityAdded(receipt) → {depositId, ...}`, `encodeReannounceDeposit`, `encodeRequestRefund`, `encodePoke` |
| `time.ts` | `blockTimestampMs(client, chainId, blockNumber)` — uses `timestampMs` field when present (Base Sepolia), else `timestamp × 1000`; all clients set header `User-Agent` |
| `stats.ts` | `percentile(values, p)`, `summarize(records) → Summary` (shared by bench and web) |
| `fee.ts` | Exact TypeScript port of `FeeMath` (bigint arithmetic, identical rounding) used by the Pool page fee curve; tested against `contracts/test/vectors/feemath.json` |
| `orderId.ts` | `computeOrderId(...)` identical to `OrderLib.orderId`; tested against `contracts/test/vectors/orderlib.json` |

### 12.4 `packages/bench` (`@tandem/bench`)

CLI commands (TypeScript, viem; config from `.env`):

| Command | Behavior |
|---|---|
| `bench run --direction 84532-1301\|1301-84532\|both --count N --amount A --tier instant\|verified --interval-ms 3000` | For each run: submit `bridge` from a bench wallet (pre-approved), record wall clock at submit; wait for source receipt; poll Lasna hub logs (`findHubTxs`) every 250 ms; watch destination `OrderFilled` via WebSocket (`wss://…publicnode.com`) with HTTP polling fallback; collect block timestamps; write one `RunRecord` per line to `results/runs.jsonl`. Alternates directions in `both` mode to keep inventory balanced. Aborts a run after 120 s (`outcome: "timeout"`) and pokes it. |
| `bench queue-demo` | Lowers destination availability below a target order size using one or more orders in the **same** direction (max fee 100 bps), submits an order that queues, then calls `addLiquidity` on the destination chain; records "liquidity-arrival tx → fill" latency (`mode: "queue-settle"`). |
| `bench refund-demo` | Opens an order larger than current destination availability with the minimum deadline (spoke `minDeadlineBuffer`, 120 s) so it queues, waits past the deadline, calls `requestRefund`, and records the refund loop (`mode: "refund"`; exercises the `attempts == 0` path). The void → refund path is covered by Foundry tests and, optionally, by `--with-void`: using the owner key it temporarily sets `HubParams.gasFill = 100_000` (below the testnet proxies' 130k overhead, so delivery reverts with `InsufficientGas` and the order stays `FillPending`), waits `retryAfter`, calls `requestRefund` (H9c → void → refund), then restores the original params. |
| `bench cctp --direction … --count N --amount A` (P1) | `approve` + `TokenMessengerV2.depositForBurn(amount, destDomain, mintRecipient, USDC, destinationCaller=0, maxFee, minFinalityThreshold=1000)`; poll Circle Iris **sandbox** attestation API until complete; call `MessageTransmitterV2.receiveMessage(message, attestation)` on destination; record `mode: "cctp-fast"`. **[U: exact Iris v2 endpoint paths, fee endpoint, rate limits — verify against Circle docs before implementing]** |
| `bench summarize` | Reads `runs.jsonl` (+ `cctp-runs.jsonl`) → writes `results/summary.json` and copies it to `apps/web/public/results/` |
| `bench verify-loop <orderId>` | Prints the order's source tx, every hub tx on Lasna, destination tx, timestamps, and per-leg latencies (for judges) |
| `bench health` | Prints hub lREACT balance, `SYSTEM.debt(hub)`, reserves; each spoke's `proxy.debt`, `proxy.reserves`, native balance, token balance vs hub ledger; checks that the hosted URL (`deployments/testnet.json` `web.url`) responds; non-zero exit code on any debt, hub balance < 20 lREACT, negative drift, or unreachable URL. Runs locally and in the scheduled `health.yml` workflow (ADR-022) |

`RunRecord` (JSONL; one per line):

```ts
type RunRecord = {
  runId: string;                       // uuid
  mode: "instant" | "verified" | "queue-settle" | "refund" | "cctp-fast";
  direction: "84532->1301" | "1301->84532";
  amount: string;                      // token units
  orderId?: `0x${string}`;
  submittedAtMs: number;               // observer wall clock at wallet submit
  src: { chainId: number; txHash: `0x${string}`; blockNumber: number; blockTimestampMs: number; observedAtMs: number };
  hub: { txHash: `0x${string}`; blockNumber: number; blockTimestampMs: number; observedAtMs: number; event: string }[];
  trigger?: { chainId: number; txHash: `0x${string}`; blockTimestampMs: number };  // queue-settle: the liquidity-arrival tx
  dst?: { chainId: number; txHash: `0x${string}`; blockNumber: number; blockTimestampMs: number; observedAtMs: number };
  legs: {
    chainClockTotalMs?: number;        // dst.blockTimestampMs - src.blockTimestampMs (or - trigger for queue-settle)
    srcToHubMs?: number;               // first hub blockTimestampMs - src.blockTimestampMs
    hubToDstMs?: number;               // dst.blockTimestampMs - last relevant hub blockTimestampMs
    observerTotalMs?: number;          // dst.observedAtMs - src.observedAtMs
    userPerceivedMs?: number;          // dst.observedAtMs - submittedAtMs
  };
  outcome: "filled" | "refunded" | "timeout" | "error";
  error?: string;
  benchVersion: string;
};
```

`Summary` (`results/summary.json`): `{ generatedAt, gitCommit, groups: [{ mode, direction, n, successRate, chainClockTotalMs: {p50,p90,p95,max,min,mean}, srcToHubMs: {...}, hubToDstMs: {...}, observerTotalMs: {...}, userPerceivedMs: {...} }], caveats: string[] }`.

### 12.5 `apps/web`

Stack: Next.js (current stable, App Router), TypeScript, wagmi (current stable major — 3.x on 2026-11-16; ADR-019) + viem 2.x (injected connector; WalletConnect is P2), TanStack Query, Tailwind CSS, Recharts. No backend; all reads go to public RPCs (browser CORS verified for Lasna, Base Sepolia, and Unichain Sepolia on 2026-11-16); no secrets. **Deployed publicly on Vercel (P0-7)**; the URL is the first line of the README and is recorded in `deployments/testnet.json` (`web.url`).

**Judge self-serve elements (P0):** a "Try it in 3 steps" panel on `/` (1. connect a wallet with a little testnet ETH — links to Base Sepolia and Unichain Sepolia ETH faucets; 2. "Get test tUSDC" button calling `tUSDC.faucet()` on the selected chain, showing cooldown remaining when applicable; 3. bridge), visible tUSDC balances on both chains, and a "no wallet? see the Proof page" link.

| Route | Content and behavior |
|---|---|
| `/` Bridge | Direction toggle, amount, recipient (default connected address), deadline (default 15 min), max fee (default quote + 20 bps, capped at 100 bps). Live quote from `hub.quote` (refresh every 3 s): fee bps, amountOut, tier badge (Instant/Verified), "fillable now" or "will queue (position N)", ETA from `summary.json` p50. Buttons: Connect → Switch network → Approve (if needed) → Bridge. After submit: **Timeline** with stopwatch (starts at submit) and steps — Source confirmed (block ms) → Reactive accepted (Lasna tx) → [Verified: source re-confirmed] → Fill requested → Destination paid (tx, ms) — each with explorer link and elapsed ms; queued state shows queue position and auto-updates; past deadline shows "Request refund"; stuck > 30 s shows "Poke". |
| `/pool` | Per-chain bars: poolBalance, reserved, escrow, target (weight × totalAssets); totalAssets, totalShares, share price; fee curve chart (fee bps vs amount for both directions, computed client-side with the same formula as `FeeMath`, verified against `quote` in a unit test); LP panel: shares, value, Add liquidity (choose chain), Withdraw (P1). |
| `/proof` | Summary table per mode × direction (n, p50, p95, max, success), histogram of chain-clock totals, per-leg stacked bars, CCTP comparison (P1), "why Omni" model (P1), table of latest 20 loops with three explorer links each, deployed addresses with explorer/verification links, caveats from `summary.json`. Reads `public/results/summary.json` and `public/results/runs.jsonl` (static). |
| `/order/[orderId]` | Shareable timeline read from `hub.getOrder` + `findHubTxs` + spoke receipts. |

States to handle on every page: wallet not connected, wrong network, RPC error (retry with backoff), hub paused, route paused, insufficient allowance/balance, order queued, order refunded, order orphaned.

---

## 13. Security model and threat analysis

### 13.1 Trust model (published as the README "Trust model and limitations" section)

| Party | What they can do | Mitigation / disclosure |
|---|---|---|
| Reactive validators / sequencer | Deliver or withhold events and callbacks; act on origin events at the unsafe head (origin finality) | Instant-tier cap; Verified tier; refund invariant; documented |
| Reactive callback signer EOA | Delivers all callbacks (single operator observed on testnet). `CallbackProxy.deliverCallback` is `onlyOperators` and does **not** verify that a payload matches a `CallbackRequest` on Reactive, so a compromised signer could forge any instruction, including a hub-authenticated `fill` **[V, `CallbackProxy.sol` L123–131]** | Core trust assumption of every Reactive app; documented; exposure per order bounded by `maxOrder` and by pool size |
| Callback proxy owner EOA | Upgrade proxy; blacklist recipients (would freeze spokes) | Documented platform risk; no app-level mitigation |
| Tandem owner | Pause, params, route pause, resend; register spokes **until `lockRegistry()` is called** | No function moves user or LP tokens. Before the registry is locked, the owner could register a malicious "spoke" that emits fake `OrderOpened` events and drain real liquidity — therefore `lockRegistry()` is called as deployment step 9b and its tx hash is published in the README. After locking, the owner cannot cause fills that are not backed by a registered spoke's event. |
| Users / anyone | Bridge, poke, requestRefund, addLiquidity | Bounds, cooldowns, minOrder, deadline buffer |

### 13.2 Threats

| ID | Threat | Impact | Control |
|---|---|---|---|
| X1 | Forged callback to spoke (direct call) | Theft | `onlyServiceProvider` + `onlyCallbackSender(hub)` on every callback |
| X2 | Another reactive contract requests callbacks to our spokes | Spoke ETH reserves drained via failing callbacks (billed to recipient) | Unavoidable at app level (R4/R9); small reserves; health alerts |
| X3 | Fake events delivered to hub | Wrong fills | Hub checks `(chainId, contractAddress)` against registered spokes; `onlySystem` |
| X4 | Origin reorg drops a deposit after Instant fill | LP loss ≤ `instantCap` per order | Instant cap 25 USDC; Verified tier above; documented |
| X5 | Duplicate delivery of events or callbacks | Double fill/refund/LP credit | Hub dedups orders by status, deposits by `depositId`, withdrawals by `requestId`; spoke S-INV-1/2 idempotency; content-bound order ids |
| X6 | Reordered delivery (e.g., `OrderFilled` before hub expects) | Ledger corruption | State-guarded transitions; H4y alarm + pause; invariant fuzzing with reordering |
| X7 | Hub in debt → events missed | Stuck orders | Funding + health alerts; public `coverDebt`; poke/CRON re-drive; destination idempotency makes re-sends safe |
| X8 | Spoke in debt → `InDebt` revert, callback lost silently | Stuck order | Same as X7 (poke) |
| X9 | Dust spam / poke spam | Hub REACT burn | `minOrder` 1 USDC; per-order `MAX_POKES` = 8 shared by `poke` and `requestRefund`, 30 s apart; filled orders are `Settled` on the source and cannot be poked; each order costs the attacker ≥ 1 USDC escrow + gas |
| X10 | LP share inflation attack | LP loss | Virtual shares offset (§11.5.5) |
| X11 | Fee manipulation by front-running quote | Worse fee for user | `maxFeeBps` enforced at fill time; refund if exceeded |
| X12 | Token transfer failure (blacklist) | Stuck callback | `_tryTransfer` + Voided/RefundFailed paths |
| X13 | Reentrancy | Theft | USDC has no hooks; `nonReentrant` on user functions; CEI ordering |
| X14 | Owner key compromise | Pause/grief; theft only if registry not yet locked | No token-moving owner functions; `lockRegistry()` after setup (ADR-013); documented |
| X15 | Free tUSDC faucet lets anyone open many cheap orders during judging | Hub lREACT burned (~0.03–0.06 per order); if it runs out, judges see a stalled app | 150 lREACT buffer; faucet cooldown (1 h per address); `MAX_POKES`; scheduled health check alerts below 20 lREACT; manual top-up via `SYSTEM.depositTo(hub)` (OPERATIONS.md) |
| X16 | One-directional judge/spam flow empties one side | Judges' orders queue | Deep seed (≥ 10,000 tUSDC per chain); owner can mint + `addLiquidity` at any time; fee curve discourages draining |

---

## 14. Error handling, edge cases, and recovery

| Scenario | Detection | Automatic behavior | Manual recovery |
|---|---|---|---|
| Destination short of liquidity | Hub `available(dst) < amountOut` | Queue; drain on inventory increase | LP deposit; operator opposite-direction transfer |
| Hub ledger says liquid but spoke rejects | `FillRejected` | Destination marks the order Voided; hub pauses the route and refunds the order; `RoutePaused` event | Investigate drift (`bench health`), fix, `setRoutePaused(false)` |
| Hub missed an `OrderOpened` (unfunded, subscription not yet active) | Order never appears in hub | — | After the deadline, anyone calls `requestRefund` → hub refund stub (H12) |
| Hub missed a `LiquidityAdded` | LP shares missing; positive drift | — | Anyone calls `spoke.reannounceDeposit(depositId)` |
| `settle` callback lost | Source order still `Open` after fill | — | `poke` → H10c re-sends `settle` |
| Order past deadline in queue | User `requestRefund` / CRON (P1) | Refund (attempts 0) or void → refund | `poke` |
| Fill callback lost (spoke debt, proxy revert, InsufficientGas) | Order stuck in FillPending ≥ 30 s | CRON re-send (P1) | `poke` / `adminResend`; fund spoke via `depositTo` |
| Hub out of lREACT | `bench health` | Events not delivered while in debt **[U: replay]** | `SYSTEM.depositTo(hub)`; then `poke` affected orders |
| Fee exceeds `maxFeeBps` | `_tryFillOrQueue` | Refund/void path with `FeeTooHigh` | User re-submits with higher max fee |
| Verified-tier confirm fails | `OrderConfirmFailed` | `Orphaned` (no canonical escrow) | None needed; investigate reorg |
| Refund transfer fails | `RefundFailed` | Order stays RefundPending | `poke` later / `adminResend` |
| Duplicate/out-of-order events | State guards | Ignored or alarmed (H4y pauses hub) | Owner investigates, unpauses |
| Subscription not active after `registerSpoke` | `rnk_getFilters`, no `OrderAccepted` events | — | Wait; re-register only after `deactivateSpoke` (unsubscribe args must match exactly) — possible only before `lockRegistry()` |
| Lasna RPC/explorer outage | bench/web errors | Retry with backoff | Use alternate RPC if published |
| Base Sepolia RPC `getLogs` > 200 blocks | 413 errors | sdk chunks requests ≤ 200 blocks; prefers WS | Optional paid RPC |

**`OPERATIONS.md` (one page) must contain:** funding/top-up commands (§16.4), health check, what to do when the scheduled health issue opens, poke, admin resend, pause/unpause, adding tUSDC liquidity, and the redeploy rule.

---

## 15. Testing and verification strategy

### 15.1 Omni test harness (P0, prerequisite for all contract tests)

Because `reactive-test-lib` is legacy-only (R18), we build our own:

- **`OmniMockSystem`** — compiled normally, then its runtime code is `vm.etch`ed to `0x8888…8888`. Implements `subscribe/unsubscribe` (stores `(subscriber, chainId, contract, t0..t3)`; unsubscribe requires exact match), `requestCallbackV_1_0` and `requestCallback` (append to `pending[]` with `requester = msg.sender`, emit `CallbackRequest` identically to the real contract), `debt() → 0`, `depositTo` no-op, `receive`. Helpers: `matches(log) → subscribers[]`, `takePending() → Callback[]`.
- **`MockCallbackProxy`** (one per logical chain) — `deliver(Callback cb)`: copies payload, overwrites bytes [4:36] with `abi.encode(cb.requester)`, calls `cb.recipient` with `cb.gasLimit` minus a configurable overhead, emits `CallbackFailure(recipient, payload)` on failure. Implements `debt() → 0`, `depositTo`, `receive`. Spokes are constructed with this proxy's address.
- **`TandemHarness`** (abstract test base) — deploys: `OmniMockSystem` at `0x8888`, MockToken ×2 (or `TandemTestUSD` ×2 for happy paths), MockMsClock, two proxies, hub (chain context 5318007), spokes (contexts 84532 and 1301), registers spokes, seeds liquidity. Provides:
  - `onChain(chainId)` modifier/helper that sets `vm.chainId` before calls.
  - `pump(policy)`: repeatedly (a) collects recorded logs from spoke calls tagged with the chain they ran on, (b) for each log matching a subscription, builds a `LogRecord` (chainId, contractAddress, topics, data, blockNumber, opCode = topics count, txHash = synthetic) and calls `hub.react` under `vm.prank(SYSTEM)` in Lasna context, (c) takes pending callbacks and delivers them through the destination chain's proxy in that chain's context, (d) loops until quiescent or `maxSteps`.
  - Delivery policies: `FIFO`, `LIFO`, `Shuffle(seed)`, `Duplicate(p)`, `Drop(predicate)`, `Delay(n)` — applied independently to event delivery and callback delivery.
  - Gas probe: wraps each `react` call with `gasleft()` deltas and asserts ≤ 600k.

### 15.2 Test suites and required cases

| Suite | Required cases (minimum) |
|---|---|
| `FeeMath.t.sol` | Worked example numbers (§11.5.6); clamps; `T == 0`; `amountOut == 0`; fuzz: fee monotonic non-decreasing in amount for fixed state; feeBps within [min, cap]; writes golden vectors to `contracts/test/vectors/feemath.json` |
| `ShareMath.t.sol` | First deposit; proportional deposits; rounding down; inflation-attack scenario fails to steal |
| `OrderLib.t.sol` | ID determinism; any content change ⇒ different id; writes golden vectors to `contracts/test/vectors/orderlib.json` (via `vm.writeJson`) consumed by sdk tests |
| `Spoke.t.sol` | Every precondition revert in `bridge`; event layouts (decode emitted logs and compare); callback auth (wrong caller, wrong injected sender); fill idempotency (Filled/Voided acks); expired fill → Voided; insufficient → FillRejected **and Voided**; transfer failure → Voided; refund once; duplicate refund re-emits `OrderRefunded`; refund on Settled is a no-op; refund failure restores Open; confirm Open/absent; settle Open→Settled only; poke allowed on Open/Refunded, rejected on Settled; `MAX_POKES` budget shared with `requestRefund`; poke cooldown; `depositId` uniqueness and `reannounceDeposit`; pause semantics; ms clock fallback |
| `HubRouting.t.sol` | Foreign chain/contract logs ignored without revert; unknown topic ignored; each topic routed; malformed data does not brick other orders |
| `HubAdmin.t.sol` | Access control; params validation; register/deactivate subscribe/unsubscribe args exactly equal; weights; withdrawReact floor; `lockRegistry` blocks register/deactivate |
| `InstantFlow.t.sol` | Both directions; ledger after fill; fee accrual to LPs; timeline fields stored |
| `VerifiedFlow.t.sol` | Confirm success → fill; confirm failure → Orphaned; amount exactly `instantCap` stays Instant |
| `QueueFlow.t.sol` | Queue on insufficient liquidity; drain on LP deposit, on opposite fill, on route unpause, on hub unpause; strict FIFO; `maxDrainPerReact` bound; expired head refunded; tombstones (refunded queued orders mid-queue) do not block fresh orders; > 16 contiguous tombstones handled across drains; `Queued ⇒ attempts == 0` asserted |
| `RefundFlow.t.sol` | Validation refunds (each reason); FeeTooHigh; user requestRefund in each state (H9–H9d); void → refund; `FillRejected` → route paused + refund; FillAck(AlreadyFilled) completes as Filled with no refund; H12 stub refund for a never-seen order; late `OrderOpened` after a stub is ignored |
| `PokeRecovery.t.sol` | Dropped fill callback → poke → filled; dropped OrderFilled event → poke → FillAck(AlreadyFilled) → Filled; dropped refund → poke (source `Refunded`) → re-emitted `OrderRefunded` → Refunded; dropped settle → poke → Settled; attempts saturation at 255 does not revert |
| `LpFlow.t.sol` | Deposits on both chains; duplicate `LiquidityAdded` credited once; `reannounceDeposit`; share price after fees; P1: withdrawal approve/deny/release/fail (shares re-minted at the correct price), duplicate request ignored, `pokeWithdrawal` re-send, `pendingWithdrawalAssets` excluded from `totalAssets` |
| `Gas.t.sol` | Budgets in §11.6 |
| `TandemInvariant.t.sol` | Handler actions: bridge (random amounts/directions/tiers), addLiquidity, reannounceDeposit, requestRefund, poke, warp time, pump with random policy (shuffle/duplicate/drop/delay), heal (re-deliver dropped items via pokes/reannounce/requestRefund after deadlines). Invariants: H-INV-1 (no order Filled on dst AND Refunded on src), S-INV-1/2, H-INV-2, H-INV-3, H-INV-4 after heal, H-INV-5 (no react revert), H-INV-7, H-INV-8, token conservation (Σ balances = Σ deposits − Σ paid out), every order terminal after heal + pokes + time warp past deadlines |

Target: ≥ 100 tests total, invariant runs ≥ 256 × depth 50 in CI (`[invariant] runs = 256, depth = 50`).

### 15.3 Off-chain tests

- `packages/sdk`: vitest — enum parity with Solidity (generated from ABI), orderId golden vectors (`contracts/test/vectors/orderlib.json`), `fee.ts` port equals Solidity golden vectors (`contracts/test/vectors/feemath.json`), percentile/summarize correctness, `blockTimestampMs` behavior with/without `timestampMs`.
- `packages/bench`: vitest — RunRecord leg computation from fixtures; JSONL parsing; summary generation.
- `apps/web`: typecheck + lint + `next build`; component tests for Timeline state rendering from fixture orders (P1).

### 15.4 Live testnet verification (acceptance gates)

| Gate | Pass condition |
|---|---|
| G1 first loop (by 2026-11-18) | Spike S-1: the minimal probe reactive/callback pair (R2) completes origin event → Lasna reaction → Base Sepolia callback on testnet |
| G2 full P0 deploy (by 2026-11-23) | All P0 flows executed live at least once: instant both directions, verified, queue-settle, refund (`attempts == 0` path), void → refund (`bench refund-demo --with-void`), poke recovery |
| G3 bench | `results/summary.json` with Instant n ≥ 100 per direction, Verified n ≥ 20, queue-settle n ≥ 10, refund n ≥ 5; success ≥ 98 %; `bench health` clean |
| G4 judge path | On the **hosted URL**, a fresh wallet completes J0 (faucet → bridge both directions → completed timelines); README tx triples resolve on explorers; `/order/<id>` renders for each; scheduled health check is green |

### 15.5 CI (`.github/workflows/ci.yml`)

Jobs: `contracts` (checkout with submodules, `foundryup`, `forge fmt --check`, `forge build --sizes`, `forge test -vvv`), `ts` (pnpm install, `pnpm -r lint`, `pnpm -r typecheck`, `pnpm -r test`, `pnpm --filter web build`). Required green before merge to `main`.

---

## 16. Environment, infrastructure, and deployment

### 16.1 Environment variables (`.env.example`)

```bash
# Keys (never commit real values)
DEPLOYER_PRIVATE_KEY=0x...            # same EOA on Lasna, Base Sepolia, Unichain Sepolia; owner of hub and spokes; also required by `bench refund-demo --with-void`
HUB_FUNDING_WEI=150000000000000000000 # 150 lREACT sent to the payable hub constructor by DeployHub.s.sol (`new TandemHub{value: HUB_FUNDING_WEI}(...)`)
SPOKE_CALLBACK_RESERVE_WEI=50000000000000000 # 0.05 native ETH deposited per spoke via proxy.depositTo (deployment step 5)
TUSD_SEED_PER_CHAIN=10000000000       # 10,000 tUSDC minted by the owner and added as LP liquidity on each chain
BENCH_PRIVATE_KEYS=0x...,0x...        # comma-separated funded user wallets for bench (USDC + ETH on both chains)

# RPC
LASNA_RPC_URL=https://lasna-rpc.rnk.dev/
BASE_SEPOLIA_RPC_URL=https://sepolia.base.org
UNICHAIN_SEPOLIA_RPC_URL=https://sepolia.unichain.org
BASE_SEPOLIA_WS_URL=wss://base-sepolia-rpc.publicnode.com
UNICHAIN_SEPOLIA_WS_URL=wss://unichain-sepolia-rpc.publicnode.com

# Addresses (defaults from §10.1/§3.2). tUSDC addresses come from deployments/testnet.json, not env.
BASE_SEPOLIA_CALLBACK_PROXY=0x476F44b11F5C942c58f4c8E3d0300E5710743585
UNICHAIN_SEPOLIA_CALLBACK_PROXY=0x775c9B990ADe401060B78D0e98684eEf8d2466C1
BASE_SEPOLIA_MS_CLOCK=0x4200000000000000000000000000000000000030

# CCTP benchmark (P1) — real Circle USDC is used only here
CIRCLE_USDC_BASE_SEPOLIA=0x036CbD53842c5426634e7929541eC2318f3dCF7e
CIRCLE_USDC_UNICHAIN_SEPOLIA=0x31d0220469e10c4E71834a79b1f276d740d3768F
CCTP_TOKEN_MESSENGER_V2=0x8FE6B999Dc680CcFDD5Bf7EB0974218be2542DAA
CCTP_MESSAGE_TRANSMITTER_V2=0xE737e5cEBEEBa77EFE34D4aa090756590b1CE275
CCTP_IRIS_API_URL=                    # Circle sandbox attestation API base URL [U: confirm from Circle docs]

# Web (public, no secrets)
NEXT_PUBLIC_LASNA_RPC_URL=https://lasna-rpc.rnk.dev/
NEXT_PUBLIC_BASE_SEPOLIA_RPC_URL=https://sepolia.base.org
NEXT_PUBLIC_UNICHAIN_SEPOLIA_RPC_URL=https://sepolia.unichain.org
```

### 16.2 Accounts and funding plan

| Need | Amount | Source |
|---|---|---|
| lREACT for hub (+ deploy gas on Lasna) | ≥ 160 lREACT (150 hub + 10 gas/probes) | ~1.6 SepETH to faucet `0x2afa…5967` (Base Sepolia) or `0x9b9B…f434` (Sepolia); max 5 ETH per tx |
| Base Sepolia ETH (deployer + bench wallets + spoke reserve) | ~0.3 ETH | CDP faucet (0.1/24 h), other faucets |
| Unichain Sepolia ETH (deployer + bench wallets + spoke reserve) | ~0.2 ETH | Superchain faucet (0.05/24 h), Superbridge from Sepolia |
| tUSDC (LP seed + bench) | unlimited | Owner `mint` on our own token (§11.7) — no faucet collection needed |
| Circle USDC (P1 CCTP benchmark only) | ≥ 40 per chain | Circle faucet 20 USDC / 2 h / address / chain |

### 16.3 Deployment procedure (strict order)

1. Build and test: `forge build && forge test`.
1b. **Deploy tUSDC** (`TandemTestUSD`) on Base Sepolia and Unichain Sepolia → `TUSD_BASE`, `TUSD_UNI`.
2. **Deploy hub on Lasna** (payable; the script deploys with `{value: HUB_FUNDING_WEI}`, default 150 lREACT): `forge script script/DeployHub.s.sol --rpc-url $LASNA_RPC_URL --broadcast` → `HUB`.
3. **Deploy spokes**: Base Sepolia `(proxy 0x476F…, HUB, TUSD_BASE, 0x4200…0030, min, max, owner)`; Unichain Sepolia `(proxy 0x775c…, HUB, TUSD_UNI, address(0), min, max, owner)`.
4. **Configure spokes**: `setSupportedDst(1301, true)` on Base spoke; `setSupportedDst(84532, true)` on Unichain spoke.
5. **Fund spoke callback reserves**: `cast send <proxy> "depositTo(address)" <spoke> --value 0.05ether` on each chain.
6. **Register spokes on hub** (subscriptions): `RegisterSpokes.s.sol` → `registerSpoke(84532, BASE_SPOKE, 5000)`, `registerSpoke(1301, UNI_SPOKE, 5000)`.
7. **Wait for subscriptions** to be active (`rnk_getFilters` lists both spokes; Reactscan shows subscriptions).
8. **Seed liquidity** on both spokes (`SeedLiquidity.s.sol`: owner mints `TUSD_SEED_PER_CHAIN` and calls `addLiquidity`); confirm `hub.chainLedger` shows poolBalance on both chains.
9. **Smoke**: bridge 1 tUSDC each way; `bench verify-loop` both.
9b. **Lock the registry**: `lockRegistry()` on the hub — only after step 9 passes, because a locked registry cannot fix a bad registration (record the tx hash for the README trust-model section).
10. **Write `deployments/testnet.json`**, run `pnpm abi:sync`, commit.
11. **Verify contracts**: Lasna via `forge verify-contract --verifier sourcify --chain-id 5318007 …`; spokes via Sourcify (fallback: explorer verification) **[U: Sourcify support for 84532/1301 — check]**.
12. Run bench (§17), `bench summarize`, commit `results/`.

Redeploy rule: the hub address is immutable inside spokes (`_CALLBACK_SENDER`); **redeploying the hub requires redeploying both spokes** (and re-seeding). Before `lockRegistry()`, a spoke can be replaced alone via `deactivateSpoke` + `registerSpoke`; after locking, any change requires a full redeploy (hub + both spokes) and a new `deployments/testnet.json` version.

### 16.4 Operational commands (copied into `OPERATIONS.md`)

```bash
# hub debt / reserves / balance
cast call 0x8888888888888888888888888888888888888888 "debt(address)" $HUB --rpc-url $LASNA_RPC_URL | cast to-dec
cast call 0x8888888888888888888888888888888888888888 "reserves(address)" $HUB --rpc-url $LASNA_RPC_URL | cast to-dec
cast balance $HUB --rpc-url $LASNA_RPC_URL
# top up hub reserves
cast send 0x8888888888888888888888888888888888888888 "depositTo(address)" $HUB --value 10ether --rpc-url $LASNA_RPC_URL --private-key $DEPLOYER_PRIVATE_KEY
# spoke debt on Base Sepolia
cast call 0x476F44b11F5C942c58f4c8E3d0300E5710743585 "debt(address)" $BASE_SPOKE --rpc-url $BASE_SEPOLIA_RPC_URL | cast to-dec
# active filters
curl -s -X POST $LASNA_RPC_URL -H 'Content-Type: application/json' --data '{"jsonrpc":"2.0","method":"rnk_getFilters","params":[],"id":1}'
# callback delivery records (live location is 0x…fffFfF, see R14)
cast call 0x0000000000000000000000000000000000fffFfF "getCallbacks(uint256)((uint256,address,uint256,uint256,uint256,bytes)[])" $(cast to-dec $REACTIVE_TX_HASH) --rpc-url $LASNA_RPC_URL
```

### 16.5 Hosting

- Web: Vercel project from `apps/web` (**P0**); env from §16.1 `NEXT_PUBLIC_*` only. Production deploys from `main`.
- Scheduled health check: `.github/workflows/health.yml` runs `pnpm bench health` against public RPCs every 6 hours (no secrets needed) and opens or updates a GitHub issue labelled `health` when it fails (low hub balance < 20 lREACT, any debt, negative drift, unreachable hosted URL). The repo owner receives GitHub notifications and tops up manually per `OPERATIONS.md`.
- Uptime window: from submission until results are announced (budget ≈ 4 weeks; C6, ADR-022). Do not redeploy contracts during this window unless an S1 safety issue forces it.
- No servers; bench runs from a developer machine.

---

## 17. Latency measurement methodology

Publish in the README "How we measure latency" section (condensed is fine; keep every rule below).

1. **Primary metric — chain-clock full loop:** `dst.blockTimestampMs − src.blockTimestampMs`. Base Sepolia contributes 200 ms resolution (`timestampMs`); Unichain Sepolia 1 s resolution; therefore Base→Uni has up to −0/+1000 ms quantization on the destination and Uni→Base up to 1000 ms on the source. Always report the direction separately.
2. **Leg metrics:** `srcToHubMs` (first hub Lasna block timestamp − source block ms) and `hubToDstMs` (destination block ms − last hub block timestamp). Lasna timestamps have 1 s resolution and cross-chain clocks can skew (we observed −1 s origin→Lasna deltas, R15) — legs are indicative; totals are authoritative.
3. **Observer metrics:** wall-clock times when our bench first observed each event via WebSocket/polling, single machine, NTP-synced. Includes RPC propagation (Unichain public `latest` lag 2–3 s observed, T2) — prefer WS `newHeads`/`logs` endpoints.
4. **User-perceived:** submit → destination fill observed.
5. **Sample sizes:** Instant n ≥ 100 per direction; Verified n ≥ 20; queue-settle n ≥ 10; CCTP n ≥ 20 per direction (P1). Report n, success rate, p50/p90/p95/min/max/mean.
6. **Why Omni (P1, modeled, clearly labeled):** the Reactive leg is bounded below by Lasna block time (measured mean 1.07 s, R13); on legacy ~7 s blocks the same leg would add up to ~6 s more per Reactive hop (organizers' figure). Instant loops have 1 Reactive hop before the fill; Verified loops have 2.
7. **Comparison (P1):** CCTP v2 Fast measured with the same wallets, amounts, and clocks (CCTP moves real Circle USDC while Tandem moves tUSDC; the comparison is of route latency, and the README says so); Across testnet cited from docs ("around 1 minute"), not measured unless its testnet relayer is observed active.
8. **Honesty rules:** never drop failed runs from n; include timeouts in success rate; publish raw `runs.jsonl`.

---

## 18. Demo and submission strategy

### 18.1 Video (< 3:00) — script

| Time | Shot | Message |
|---|---|---|
| 0:00–0:15 | Title + one-liner | "Cross-chain intents, filled by Reactive in about two seconds — nothing for us to run." |
| 0:15–0:35 | Architecture animation | Spokes hold USDC; one Reactive contract on Lasna decides everything |
| 0:35–1:10 | Live on the hosted URL: "Get test tUSDC", then bridge 5 tUSDC Base → Unichain | Stopwatch + timeline; click 3 explorer links — "you can do this yourself at <URL>" |
| 1:10–1:35 | Pool page | Fee curve: draining direction expensive, rebalancing direction cheap — "liquidity moves to where it's needed" |
| 1:35–2:00 | Queue demo | Order queued → LP deposit → filled ~2 s after liquidity lands |
| 2:00–2:20 | Verified tier + refund | Large order re-checked on source; expired order voided and refunded — the safety rule |
| 2:20–2:45 | Proof page | p50/p95 per direction (n ≥ 100), legs, CCTP comparison |
| 2:45–3:00 | Trust model + links | Honest assumptions; live URL, repo, addresses, tx hashes |

### 18.2 README structure (judge-first; the only product document besides `OPERATIONS.md`)

1. Hero: one-liner, **live app URL (first link)**, video link, badges (CI, tests count, testnet).
2. **Try it yourself in 3 steps** (mirrors the in-app panel): testnet ETH faucet links → "Get test tUSDC" → bridge; plus "no wallet? open /proof".
3. **"For judges" table** — Execution → hosted app + tx triples + `bench verify-loop`; Integration → "what the reactive contract decides" list; Usefulness → problem + measured comparison; Craft → tests, CI, reproducibility.
4. Full-loop transactions table (≥ 5 flows: instant ×2 directions, verified, queue-settle, refund) with source / Lasna / destination links.
5. Measured latency (from `summary.json`) and **How we measure latency** (§17 rules, condensed).
6. How it works (diagram, state machine summary, finality tiers).
7. Trust model and limitations (§13.1, honest; includes the registry-lock tx hash).
8. Deployed addresses (verified) for hub, both spokes, and both tUSDC tokens.
9. Run it yourself (bench + web locally) and reproduce the numbers.
10. Prior art and credits (GoBridge, react-bridge, Across, CCTP).

### 18.3 DoraHacks submission checklist

- [ ] Live hosted app URL (works for a fresh wallet: faucet → bridge both directions)
- [ ] Public repo URL (MIT license)
- [ ] Deployed addresses: hub (Lasna), spokes and tUSDC (Base Sepolia, Unichain Sepolia)
- [ ] ≥ 5 tx-hash triples (origin event → Lasna reaction → destination callback)
- [ ] Video < 3 min (YouTube unlisted or similar)
- [ ] Track: **Every Second Counts**
- [ ] Submitted by 2026-12-05 12:00 UTC

---

## 19. Implementation plan, team, and milestones

The task-level plan (IDs, dependencies, success/failure criteria, verification, live status) is **`BACKLOG.md`**. This section only fixes the team model and milestone dates so the two documents cannot drift.

### 19.1 Team model (ADR-021)

- **One owner agent** orchestrates the project: freezes shared interfaces, dispatches sub-agents, re-verifies each finished task, makes one commit per task, signs off checkpoints, writes `README.md` and `OPERATIONS.md`, and keeps PRD §21/§22 current.
- **Six sub-agent roles**: Contracts (spoke, hub, math, tUSDC), QA (Omni harness, spec-first hub tests, invariants, gas), Ops (spikes, deployment, funding scripts, scheduled health check), App (SDK and bench), Web (hosted app), Reviewer (a fresh instance each time; never reviews its own work). A role may run as several instances on disjoint files. At most **4 sub-agents run at once**.
- **One shared workspace on `main`**; no per-task branches. Sub-agents edit only the paths their role owns plus their own task status lines in `BACKLOG.md`. Only the owner commits.
- **Progress is recorded in `BACKLOG.md` itself**: each task's status line is set to PASS or FAIL with a one-line reason and evidence (commands, test summary, tx hashes, URLs). No other process documents are written (ADR-023).
- **HUMAN** (project owner) does what agents cannot: faucets with captchas, wallet custody, Telegram questions, Vercel/GitHub account settings, video recording, DoraHacks submission, and top-ups during judging.

### 19.2 Milestones (dates UTC; checkpoint details in `BACKLOG.md` §7)

| Checkpoint | Date | Exit essence |
|---|---|---|
| CP1 Foundation | 2026-11-18 12:00 | Repo + CI + frozen interfaces; first live probe loop (G1) |
| CP2 Core components | 2026-11-21 23:59 | Spoke, hub, tUSDC, harness, all P0 tests and invariants green; P1 contract go/no-go |
| CP3 Integration | 2026-11-23 23:59 | Testnet deployment live, registry locked, core flows executed live, SDK reads it |
| CP4 MVP | 2026-11-27 23:59 | **Hosted app live on Vercel**; judge journey J0 works for a fresh wallet; bench tools working; G2 complete |
| CP5 Quality | 2026-12-01 23:59 | G3 campaign on the final deployment; security review clean; reproducibility; health monitor running |
| CP6 Demo-ready + submit | freeze 2026-12-04 18:00; submit 2026-12-05 12:00 | README + OPERATIONS.md + video; judge dry run on the hosted URL; submitted |
| Uptime | until results are announced | App reachable, hub/spokes funded, health alerts handled (C6) |

---

## 20. Risks and mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Lasna/Reactive testnet instability or behavior change (e.g., proxy upgrade) | Medium | High | Start live testing by Day 3; keep bench evidence from multiple days; health CLI; document dates |
| Callback gas limits wrong on old proxy implementation (R10) | Medium | Medium | D-6 calibration on testnet; params settable |
| Hosted app broken or unfunded while judges try it (after the deadline) | Medium | High | 150 lREACT buffer; scheduled health check every 6 h opening a GitHub issue; `OPERATIONS.md` top-up steps; no contract redeploys during judging (ADR-022) |
| Faucet-enabled spam burns hub lREACT (X15) | Low–Medium | Medium | Faucet cooldown; health alert at 20 lREACT; manual top-up |
| Strong competitor overlap revealed late (private repos) | Medium | Medium | Differentiators (§6.3) are structural; emphasize head-to-head and safety proof |
| Scope creep | High | High | P0/P1/P2 discipline; M2 gate before any P1 |
| Hub logic bug under reordering | Medium | High | Harness with adversarial delivery + invariant suite before deploy |
| Origin reorg causing loss on testnet | Low | Low (testnet) | Caps + Verified tier; documented |
| Prize paid in REACT (price risk) | — | — | Out of scope |
| Multi-track entry not allowed / allowed | — | EV | Ask organizers (Q1); product unchanged |

---

## 21. Open questions

| # | Question | Why it matters | Owner / how to resolve | Default if unresolved |
|---|---|---|---|---|
| Q1 | May one project be listed in multiple tracks, or may a team submit multiple projects? | EV maximization | Ask in Reactive dev Telegram (`t.me/reactivedevs`) | Submit Tandem to Every Second Counts only |
| Q2 | ~~Are events/callbacks that occur while a contract is in debt replayed after funding?~~ **Resolved 2026-11-21 (SPK-3):** no. Nonces 2–4 were emitted after the probe entered debt and are absent after `depositTo` `0xf5d0664fddb330f568de1e1fc60592607536c9179017abb7581c56b1e90fda52`. Nonce 1, the event that opened the debt, was delivered. | Recovery stays poke/CRON | Lasna probe `0x94E7F1324D87BA28D8Fc556BD5C9be9E598680c0` | Missed events are dropped |
| Q3 | ~~Does Reactive guarantee per-origin-chain ordering of delivered events?~~ **Observed 2026-11-21 (SPK-3):** nonces 100–109 from one origin transaction, then 200–209 across ten blocks, arrived in that order. One sample is not a guarantee. | Drift check, state guards | Keep state guards | Do not assume ordering |
| Q4 | Delay between `subscribe` and first delivery | Deployment step 7 | Measure during D-3 | Wait for `rnk_getFilters` + 60 s |
| Q5 | Will testnet callback proxies be upgraded (R10) during the event, changing fees/overhead? | Gas limits | Monitor `_extraGas` in `bench health` | Re-calibrate if changed |
| Q6 | Exact Circle Iris v2 sandbox endpoints, fee query, rate limits; CCTP Forwarding Service availability on testnet | F-4, S-2 | Read Circle docs during F-4/S-2 | Skip CCTP comparison if blocked; cite docs (~8 s) instead |
| Q7 | Sourcify support for Base Sepolia and Unichain Sepolia | D-5 | Try; fallback explorer verification | Explorer verification |
| Q8 | ~~Does Circle testnet USDC support EIP-2612 permit?~~ **Resolved by design:** tUSDC implements `ERC20Permit` (§11.7). | P1-4 | — | — |
| Q10 | How long does judging last after 2026-12-05? | Uptime funding (C6) | Watch DoraHacks / Reactive announcements | Budget ≈ 4 weeks |
| Q9 | `getCallbacks`/`CallbackPosted` location (`0x…fffFfF` vs `0x8888`) — will it change? | bench verify | Check during D-3 | bench supports both addresses |

---

## 22. Decision log (ADRs)

| ADR | Decision | Rationale |
|---|---|---|
| ADR-001 | Build Tandem (C1) in Every Second Counts | Highest EV in §4.2; zero direct competitors found; undeniable Integration; judge alignment |
| ADR-002 | Hub-and-spoke: one reactive hub on Lasna owns all decisions; spokes are dumb custodians | Single source of truth; spokes stay simple and auditable; Integration story |
| ADR-003 | Destination is authoritative for fill status; refund only after destination VOID unless no fill was ever requested | Provable no-double-spend under duplication/reordering/drops |
| ADR-004 | Two finality tiers (Instant ≤ 25 USDC; Verified above, with a source re-confirmation round trip) and content-bound order ids | Makes Reactive's origin-finality trade-off explicit; bounds Instant-tier reorg exposure by `instantCap`; Verified tier proves "still canonical ~2–4 s later", not L1 finality |
| ADR-005 | Do not subscribe to proxy `CallbackFailure`; recover via poke/CRON + idempotent callbacks | `CallbackFailure` is forgeable by any reactive contract (R4/R9) |
| ADR-006 | Build our own Omni test harness; do not use `reactive-test-lib` | Library is legacy-only (R18) |
| ADR-007 | ~~Primary asset: Circle testnet USDC; fallback MockUSDC~~ **Superseded by ADR-020** | — |
| ADR-008 | Immutable contracts, no proxies; hub redeploy ⇒ spoke redeploy | `_CALLBACK_SENDER` is immutable; simplicity |
| ADR-009 | CCTP rebalancer is P2 and gated by spike S-2 (decision by 2026-11-24) | High value but external dependency risk (attestation relay) |
| ADR-010 | One wildcard-topic subscription per spoke (contract-specific) | Simple; unknown topics are cheap to ignore |
| ADR-011 | Hub stores full per-order timeline (tx hashes, ms timestamps) | Judges and UI can verify any loop from Lasna alone |
| ADR-012 | No owner function can move tokens (P0) | Minimizes trust in team; escape hatch is P2 with timelock |
| ADR-013 | One-way `lockRegistry()` called at deployment step 9b (after subscriptions are active and the smoke test passes) | Prevents an owner from registering a fake spoke whose fabricated events would drain real liquidity |
| ADR-015 | Destination `FillRejected` is terminal (order Voided), so a filled-or-requested order never returns to the queue | Removes late-duplicate-fill races; keeps `Queued ⇒ attempts == 0` |
| ADR-016 | Source `settle` callback after every fill + per-order `MAX_POKES` budget | Bounds third-party-triggered hub reactions (lREACT griefing) |
| ADR-017 | Unique `depositId` per LP deposit + `reannounceDeposit`; hub refund stubs for never-seen orders (H12) | Idempotent accounting under duplicated delivery; user funds recoverable even if the hub missed an event |
| ADR-014 | Hub `minDeadlineBuffer` (60 s) < spoke `minDeadlineBuffer` (120 s) | Orders accepted by the spoke must not be refunded by the hub merely because of delivery delay |
| ADR-018 | Defaults live in `contracts/src/config/TandemDefaults.sol` (values exactly as §11.2 / §11.4.1) and are mirrored by the SDK | One source for tests, scripts, and SDK |
| ADR-019 | Web uses current stable majors (Next.js 16.x, wagmi 3.x, viem 2.x on 2026-11-16) rather than the "wagmi v2" first written here | Avoid building on a superseded major; no interface impact |
| ADR-020 | Bridged asset is **tUSDC** (`TandemTestUSD`, §11.7) with a built-in public faucet and permit; Circle USDC is used only by the P1 CCTP benchmark | Judges can self-serve without Circle's faucet; no draining risk; removes the USDC-collection bottleneck; deep liquidity possible |
| ADR-021 | Execution by one owner agent + six sub-agent roles (max 4 concurrent) in a shared workspace; only the owner commits | Single point of integration and verification; clean per-task commit history |
| ADR-022 | Hosted app is P0; deployment kept live and funded until results (≥ 150 lREACT, ≥ 10,000 tUSDC per chain), monitored by a scheduled GitHub Actions health check that opens an issue; HUMAN tops up manually | Judges must be able to use the product on their own after the deadline |
| ADR-023 | Documentation limited to `README.md` (judge-first, includes architecture, trust model, latency methodology), `OPERATIONS.md`, NatSpec, and PASS/FAIL status lines in `BACKLOG.md` | Agent effort goes into the product, not process paperwork |
| ADR-024 | The `react(OrderOpened)` target rises from 250,000 to the 600,000 hard cap (H-INV-6). The 250,000 figure is not feasible | Measured callee gas is 573,121. The mock callback is 253,649 and the hub's own cost is 319,472, of which the order record alone is about 131,644. Those stores and events are required. The cap still holds |
| ADR-025 | Default `maxDrainPerReact` is **1**, not 3 | Each `_requestFill` callback costs ~230k gas in the Omni mock (and a similar emit on the real system). Serving two queued fills in one `react` exceeds H-INV-6 (600k). The parameter range stays `[1,10]`; operators may raise it only if measured callback cost allows |

---

## 23. Glossary

| Term | Meaning |
|---|---|
| Hub | `TandemHub`, the reactive contract on Lasna |
| Spoke | `TandemSpoke`, the per-chain custody/callback contract |
| Reaction | One execution of `hub.react()` triggered by a delivered log |
| Callback | A transaction delivered by Reactive through a chain's callback proxy to a spoke |
| Loop | Origin event → hub reaction → destination callback |
| Instant tier | Orders ≤ `instantCap`, filled on first observation |
| Verified tier | Orders > `instantCap`, re-confirmed against source state before filling |
| Origin finality | Reactive's policy of treating observed origin events as canonical even if the origin chain later reorgs |
| Escrow | User deposits of open orders, tracked per source chain |
| Pool balance | LP-owned tokens per chain (includes reserved) |
| Available | `poolBalance − reserved` |
| Void | Destination's permanent "this order will never be filled here" mark |

---

## 24. References

**Hackathon:** [DoraHacks detail](https://dorahacks.io/hackathon/reactive-omni-buildathon/detail) · [tracks](https://dorahacks.io/hackathon/reactive-omni-buildathon/tracks) · [announcement](https://blog.reactive.network/reactive-omni-buildathon-thirty-days-to-find-out-what-one-second-buys/) · local `info.txt`

**Reactive docs (local snapshot, commit 0ac3064f):** `docs/omni/index.md`, `reactive-contracts.mdx`, `callback-contracts.mdx`, `economy.mdx`, `origins-and-destinations.mdx`, `components/origins-destinations-testnet-omni.js`, `components/cron-table.js`, `reactive-mainnet.mdx`, `rnk-rpc-methods.md`, `testing.md`, `debugging.md`, `lib/*.sol`; index `reactivity_docs.md`. Live: [dev.reactive.network](https://dev.reactive.network/)

**Reactive source:** [reactive-lib-omni](https://github.com/Reactive-Network/reactive-lib-omni) · [system-smart-contracts](https://github.com/Reactive-Network/system-smart-contracts) (`src/omni/SystemContract.sol`, `CallbackProxy.sol`, `base/AbstractProxiedPayableBridge.sol`) · [reactive-test-lib](https://github.com/Reactive-Network/reactive-test-lib) · [reactive-smart-contract-demos](https://github.com/Reactive-Network/reactive-smart-contract-demos) · [react-bridge](https://github.com/Reactive-Network/react-bridge)

**Reactive blog:** [Intents, Solvers, and Borrowed Certainty](https://blog.reactive.network/intents-solvers-and-borrowed-certainty/) · [Roadmap technical details](https://blog.reactive.network/reactive-network-roadmap-a-closer-look-at-the-technical-details/) · [Reactive Circuit](https://blog.reactive.network/reactive-circuit-incentive-program-for-working-integrations/) · [UHI9 first wave](https://blog.reactive.network/reactive-contracts-uniswap-hooks-the-first-wave-from-the-uhi9-hookathon/) · [BUIDL With REACT winners](https://blog.reactive.network/buidl-with-react-the-winners/) · [Hackathon 2024 winners](https://blog.reactive.network/the-best-of-reactive-hackathon-2024/) · [Bounty 3 winners](https://blog.reactive.network/third-reactive-bounty-winners-revealed/)

**Chains & assets:** [Base Denim 200 ms blocks](https://docs.base.org/upgrades/denim/200ms-blocks) · [Unichain Flashblocks](https://developers.uniswap.org/llms.mdx/docs/unichain/technical-information/flashblocks) · [Unichain faucets](https://developers.uniswap.org/docs/unichain/tools/faucets) · [Circle USDC addresses](https://developers.circle.com/stablecoins/usdc-contract-addresses) · [Circle faucet](https://faucet.circle.com) · [CCTP contract addresses](https://developers.circle.com/cctp/references/contract-addresses) · [CCTP confirmations](https://developers.circle.com/cctp/required-block-confirmations) · [CCTP fees](https://developers.circle.com/cctp/concepts/fees) · [CCTP Forwarding Service](https://developers.circle.com/cctp/concepts/forwarding-service) · [Across supported chains](https://docs.across.to/reference/supported-chains)

**Competitors referenced:** [Lien](https://github.com/KartikManral092006/Lien) · [ripcord](https://github.com/emmanuelist/ripcord) · [heirloom](https://github.com/edycutjong/heirloom) · [apeirs/tripwire](https://github.com/apeirs/tripwire) · [lp-guard](https://github.com/araxis33/lp-guard) · [GoBridge](https://github.com/gobridge-xyz/gobridge-core)

**Live-chain evidence scripts (research artifacts, not part of the repo):** `/tmp/reactive-research/probe.py`, `trace.py`, `latency.py`, scratch Foundry project `/tmp/reactive-research/scratch/omni`.
