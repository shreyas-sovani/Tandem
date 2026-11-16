# Reactive Network Documentation Index

> A machine-readable starting point for an agent retrieving Reactive Network documentation.
>
> Documentation site: <https://dev.reactive.network/>  
> Documentation source repository: <https://github.com/Reactive-Network/documentation>
>
> Inventory checked: **11 November 2026** against the live documentation site, its Docusaurus configuration, and the repository's recursive `main`-branch file tree.

## Retrieval rules for agents

1. **For new development, start with [Current / Omni documentation](#1-current-omni-documentation).** The homepage describes the transition from legacy Reactive Network to Omni. New contracts use the current system-contract model, not the old ReactVM/RVM model.
2. **Do not mix generations of documentation.** The [Legacy documentation](#2-legacy-documentation) describes the previous RVM architecture and is intended for understanding or maintaining legacy deployments. Its assumptions about `vm`/`vmOnly`, callback events, system addresses, and legacy RPC extensions must not be applied blindly to new Omni contracts.
3. **Use the GitHub source link when a page is difficult to crawl.** Each current and legacy page below includes both its published page and its source Markdown/MDX file. The `raw.githubusercontent.com` URL is useful when an agent needs the source text directly.
4. **Treat the education material as archived source.** The site's current `docusaurus.config.js` redirects the former `/education/...` routes to `/`. These files remain in the GitHub repository, so use the source links in [Archived education material](#4-archived-education-material), not the old website routes.
5. **Prefer the docs plus the corresponding code repository for implementation details.** The code repositories are listed in [Developer repositories](#5-developer-repositories).

## 1. Current / Omni documentation

These are the current documentation pages under the site's `Docs` navigation. The published pages were checked on the live site. Source files are provided as fallbacks.

| Topic | Published documentation | Raw source |
|---|---|---|
| Getting Started / network overview / Legacy-to-Omni differences | [Getting Started](https://dev.reactive.network/) | [index.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/index.md) |
| Origin and destination chains, supported networks, callback proxy addresses | [Origins & Destinations](https://dev.reactive.network/origins-and-destinations) | [origins-and-destinations.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/origins-and-destinations.mdx) |
| Reactive contract inheritance, subscriptions, `react()`, event logs, callbacks, CRON | [Reactive Contracts](https://dev.reactive.network/reactive-contracts) | [reactive-contracts.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/reactive-contracts.mdx) |
| Destination-side callback receiver contracts, authorization, funding | [Callback Contracts](https://dev.reactive.network/callback-contracts) | [callback-contracts.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/callback-contracts.mdx) |
| Payments, funding, debt, callback economics, system interactions | [Economy & System Interactions](https://dev.reactive.network/economy) | [economy.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/economy.mdx) |
| Mainnet and Lasna Testnet network parameters, RPCs, faucet information | [Reactive Mainnet / Lasna Testnet](https://dev.reactive.network/reactive-mainnet) | [reactive-mainnet.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/reactive-mainnet.mdx) |
| Reactive Network-specific JSON-RPC methods | [RNK RPC Methods](https://dev.reactive.network/rnk-rpc-methods) | [rnk-rpc-methods.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/rnk-rpc-methods.md) |
| Troubleshooting and operational debugging | [Debugging](https://dev.reactive.network/debugging) | [debugging.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/debugging.md) |
| Example implementations and demos | [Demos](https://dev.reactive.network/demos) | [demos.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/demos.md) |
| Explorer usage and Reactscan links | [Reactscan](https://dev.reactive.network/reactscan) | [reactscan.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/reactscan.md) |
| Local Foundry testing with Reactive Test Lib | [Testing with Foundry](https://dev.reactive.network/testing) | [testing.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/testing.md) |
| Contact channels and developer support | [Contact Us](https://dev.reactive.network/contacts) | [contacts/index.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/contacts/index.md) |

### Unlisted current reference

| Topic | Direct URL from source metadata | Source | Access note |
|---|---|---|---|
| Official Reactive Network contract/token addresses | <https://dev.reactive.network/addresses> | [official-addresses.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/docs/official-addresses.md) | Marked `unlisted: true` with slug `/addresses` in the source. The direct URL was not independently retrievable during this check; use the raw source link as the reliable fallback. |

`Testing with Foundry` is also marked `unlisted: true` in source metadata, but its published `/testing` route was retrievable during verification.

## 2. Legacy documentation

These pages are still published under `/legacy/`. They document the earlier Reactive Network architecture and should be used when working with legacy deployments or interpreting older contracts and transactions, not as the default design guide for new Omni contracts.

| Topic | Published documentation | Raw source |
|---|---|---|
| Legacy Getting Started / overview | [Legacy Getting Started](https://dev.reactive.network/legacy/) | [index.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/index.md) |
| Origin and destination chains | [Origins & Destinations](https://dev.reactive.network/legacy/origins-and-destinations) | [origins-and-destinations.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/origins-and-destinations.mdx) |
| Legacy Reactive Contract architecture and deployment | [Reactive Contracts](https://dev.reactive.network/legacy/reactive-contracts) | [reactive-contracts.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/reactive-contracts.md) |
| ReactVM / RVM execution environment | [ReactVM](https://dev.reactive.network/legacy/reactvm) | [reactvm.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/reactvm.md) |
| Legacy payment and callback economics | [Economy](https://dev.reactive.network/legacy/economy) | [economy.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/economy.md) |
| Legacy mainnet and Lasna testnet configuration | [Reactive Mainnet / Lasna Testnet](https://dev.reactive.network/legacy/reactive-mainnet) | [reactive-mainnet.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/reactive-mainnet.mdx) |
| Legacy abstract contracts and interfaces | [Reactive Library](https://dev.reactive.network/legacy/reactive-library) | [reactive-lib.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/reactive-lib.mdx) |
| Legacy event processing and callback event flow | [Events & Callbacks](https://dev.reactive.network/legacy/events-%26-callbacks) | [events-and-callbacks.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/events-and-callbacks.md) |
| Legacy subscription criteria and management | [Subscriptions](https://dev.reactive.network/legacy/subscriptions) | [subscriptions.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/subscriptions.md) |
| Legacy RNK-specific RPC methods | [RNK RPC Methods](https://dev.reactive.network/legacy/rnk-rpc-methods) | [rnk-rpc-methods.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/rnk-rpc-methods.md) |
| Legacy example implementations | [Demos](https://dev.reactive.network/legacy/demos) | [demos.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/demos.md) |
| Legacy Foundry test workflow | [Testing with Foundry](https://dev.reactive.network/legacy/testing) | [testing.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/testing.md) |
| Legacy troubleshooting | [Debugging](https://dev.reactive.network/legacy/debugging) | [debugging.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docs/legacy/debugging.md) |

**Legacy-specific warning:** the legacy documentation describes ReactVM/RVM and older callback handling. Current Omni docs explicitly describe the removal of the RVM execution model and the move to system-contract-mediated reactive transactions and callbacks. Confirm which generation a deployed contract belongs to before reusing an example or address.

## 3. Key implementation references

These are source repositories referenced by the current documentation and useful when the agent needs exact Solidity interfaces or working code.

| Resource | Link | Use |
|---|---|---|
| Omni Reactive Library | [reactive-lib-omni](https://github.com/Reactive-Network/reactive-lib-omni) | Current abstract contracts and interfaces used by Omni examples. |
| Reactive Test Library | [reactive-test-lib](https://github.com/Reactive-Network/reactive-test-lib) | Foundry test harness and mocks for simulating subscriptions, reactive execution, and callbacks. |
| Reactive Contract Demos | [reactive-smart-contract-demos](https://github.com/Reactive-Network/reactive-smart-contract-demos) | Working Solidity examples and deployment instructions. |
| Legacy Reactive Library | [reactive-lib](https://github.com/Reactive-Network/reactive-lib) | Previous-generation library; use only for legacy code compatibility. |
| System Smart Contracts | [system-smart-contracts](https://github.com/Reactive-Network/system-smart-contracts) | Subscription service and system contract implementation. |
| Testnet Faucet | [testnet-faucet](https://github.com/Reactive-Network/testnet-faucet) | Faucet implementation and related testnet tooling. |
| Documentation source | [documentation](https://github.com/Reactive-Network/documentation) | Full docs source, Docusaurus configuration, redirects, and sidebar definitions. |
| Reactive Network GitHub organization | [Reactive-Network](https://github.com/Reactive-Network) | Discover additional official repositories. |

## 4. Archived education material

The following 18 Markdown/MDX files exist under `archive/education/` in the documentation repository. They are **source-only archive references**: the current site configuration redirects the old `/education/...` routes to the homepage. Retrieve the raw GitHub files below if this material is relevant, and treat their technical content as historical unless corroborated by the current docs.

### Glossary and introduction

| Document | Raw source |
|---|---|
| Glossary | [glossary.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/glossary.md) |
| Introduction / course overview | [introduction/index.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/introduction/index.md) |
| Technical and knowledge prerequisites | [introduction/prerequisites.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/introduction/prerequisites.md) |
| What Are Reactive Contracts and Why Do They Matter | [introduction/reactive-contracts.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/introduction/reactive-contracts.md) |

### Module 1: foundations

| Document | Raw source |
|---|---|
| Module 1 overview | [module-1/index.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-1/index.md) |
| Lesson 1: Reactive Contracts | [module-1/reactive-contracts.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-1/reactive-contracts.md) |
| Lesson 2: How Events and Callbacks Work | [module-1/how-events-work.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-1/how-events-work.md) |
| Lesson 3: ReactVM and the Dual-State Environment | [module-1/react-vm.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-1/react-vm.md) |
| Lesson 4: How Subscriptions Work | [module-1/subscriptions.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-1/subscriptions.md) |
| Lesson 5: How Oracles Work | [module-1/how-oracles-work.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-1/how-oracles-work.md) |

### Module 2: intermediate concepts

| Document | Raw source |
|---|---|
| Module 2 overview | [module-2/index.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-2/index.md) |
| Lesson 6: How Uniswap V2 Works | [module-2/how-uniswap-works.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-2/how-uniswap-works.md) |
| Lesson 7: Basic Reactive Functions | [module-2/basic-reactive-functions.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/module-2/basic-reactive-functions.md) |

### Use cases and deployment walkthroughs

| Document | Raw source |
|---|---|
| Use Cases overview | [use-cases/index.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/use-cases/index.md) |
| Use Case: Reactive Network Demo | [use-cases/use-case-1.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/use-cases/use-case-1.md) |
| Use Case: Approval Magic Demo | [use-cases/use-case-2.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/use-cases/use-case-2.md) |
| Use Case: Uniswap V2 Stop Order Demo | [use-cases/use-case-3.md](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/use-cases/use-case-3.md) |
| Deploying Reactive Contracts with Remix | [use-cases/remix-ide-demo.mdx](https://raw.githubusercontent.com/Reactive-Network/documentation/main/archive/education/use-cases/remix-ide-demo.mdx) |

## 5. Developer repositories

- [Reactive Contract Demos](https://github.com/Reactive-Network/reactive-smart-contract-demos)
- [Omni Reactive Library](https://github.com/Reactive-Network/reactive-lib-omni)
- [Reactive Test Library](https://github.com/Reactive-Network/reactive-test-lib)
- [Legacy Reactive Library](https://github.com/Reactive-Network/reactive-lib)
- [System Smart Contracts](https://github.com/Reactive-Network/system-smart-contracts)
- [Testnet Faucet](https://github.com/Reactive-Network/testnet-faucet)
- [All Reactive Network repositories](https://github.com/Reactive-Network)

## 6. Network, explorer, and support links

| Resource | URL | Notes |
|---|---|---|
| Reactive Mainnet RPC | <https://mainnet-rpc.rnk.dev/> | Mainnet RPC endpoint; see current network docs for chain parameters. |
| Reactive Lasna Testnet RPC | <https://lasna-rpc.rnk.dev/> | Lasna testnet RPC endpoint. |
| Reactive Mainnet explorer | <https://reactscan.net/> | Reactscan mainnet. |
| Lasna Testnet explorer | <https://lasna.reactscan.net/> | Reactscan testnet. |
| Official developer Telegram channel | <https://t.me/reactivedevs> | Announcements and community. |
| Technical questions Telegram chat | <https://t.me/reactivedevs/9> | Technical support channel linked from the contact page. |
| General questions Telegram chat | <https://t.me/reactivedevs/1> | General support channel linked from the contact page. |
| Support email | <mailto:info@reactive.network> | Email listed on the current contact page. |

## 7. Inventory and verification notes

- The documentation repository's recursive `main` tree contained **46 Markdown/MDX files** when checked. This index covers **44 documentation files**: 12 under `docs/docs/`, 13 under `docs/legacy/`, 1 under `docs/contacts/`, and 18 under `archive/education/`. The remaining two Markdown files are repository-level notes, linked below.
- The current Docusaurus config sets the docs route base to `/` and declares separate `docs`, `legacy`, and `contacts` sidebars.
- The current and legacy published page routes listed above were checked against the live site. The special `/addresses` page is marked unlisted in source metadata and could not be independently retrieved during this check; its raw source is included.
- The old `/education/...` routes are listed in the current redirect configuration and redirect to `/`. The archived source links are the reliable way to retrieve those lesson files.
- GitHub source links point to the mutable `main` branch. For reproducible research, an agent should record the commit SHA used when fetching a source file.


### Repository-level notes and navigation configuration

These are not Reactive Network developer guides, but they are included to make the repository's Markdown/configuration inventory complete and to let an agent check routing or deployment behavior.

- [Repository README](https://raw.githubusercontent.com/Reactive-Network/documentation/main/README.md)
- [Concourse migration inventory](https://raw.githubusercontent.com/Reactive-Network/documentation/main/concourse/MIGRATION.md)
- [Docusaurus configuration](https://raw.githubusercontent.com/Reactive-Network/documentation/main/docusaurus.config.js)
- [Documentation sidebars](https://raw.githubusercontent.com/Reactive-Network/documentation/main/sidebars.js)
