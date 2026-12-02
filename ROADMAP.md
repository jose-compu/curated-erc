# Curated Contracts — Roadmap

Foundry-native, Solidity-tested reference implementations of ERCs with strong community traction.

Latest release: **[v0.12.0](https://github.com/jose-compu/curated-erc/releases/tag/v0.12.0)** (23 standards, 501 tests). The next tag is planned, not shipped.

Status is refreshed against **Final** ERCs with 2026 on-chain / protocol traction. Draft and Review standards stay on the watchlist until they finalize. Existing issues are the source of truth for scope.

## Phase 1 — Tier 2 Core (ERCs with highest gap-to-traction ratio)

| ERC | Name | Status |
|-----|------|--------|
| 1363 | Payable Token | ✅ Done |
| 5192 | Minimal Soulbound NFT | ✅ Done |
| 4907 | Rental NFT | ✅ Done |
| 1271 | Signature Validation for Contracts | ✅ Done |
| 2771 | Meta Transactions (Trusted Forwarder) | ✅ Done |
| 3156 | Flash Loans | ✅ Done |
| 7201 | Namespaced Storage Layout | ✅ Done |
| 6492 | Signature Validation (Predeploy) | ✅ Done |

## Phase 2 — Tier 2 Advanced

| ERC | Name | Status |
|-----|------|--------|
| 2535 | Diamonds (Multi-Facet Proxy) | ✅ Done |
| 3525 | Semi-Fungible Token | ✅ Done |
| 3643 | T-REX (Regulated Tokens) | 🔲 [#23](https://github.com/jose-compu/curated-erc/issues/23) |
| 5564 | Stealth Addresses | 🔲 [#22](https://github.com/jose-compu/curated-erc/issues/22) |
| 6538 | Stealth Meta-Address Registry | 🔲 [#22](https://github.com/jose-compu/curated-erc/issues/22) |
| 4361 | Sign-In with Ethereum (SIWE Verifier) | ✅ Done |
| 7631 | Dual Nature Token Pair (DN404) | 🔲 [#21](https://github.com/jose-compu/curated-erc/issues/21) |
| 4337 | Account Abstraction (alt-mempool accounts) | 🔲 [#52](https://github.com/jose-compu/curated-erc/issues/52) |
| 7656 | Generalized Contract-Linked Services | 🔲 [#83](https://github.com/jose-compu/curated-erc/issues/83) |
| 7786 | Cross-Chain Messaging Gateway | 🔲 [#53](https://github.com/jose-compu/curated-erc/issues/53) |
| 7943 | uRWA Universal RWA Interface | ✅ Done (v0.11.0) |

## Phase 3 — Tier 3 (Niche, Growing)

| ERC | Name | Status |
|-----|------|--------|
| 4906 | Metadata Update Extension | ✅ Done |
| 2309 | Consecutive Transfer Extension | ✅ Done |
| 5484 | Consensual Soulbound Tokens | ✅ Done |
| 4626 | Tokenized Vaults | ✅ Done (v0.6.0) |
| 2981 | NFT Royalty Standard | 🔲 [#80](https://github.com/jose-compu/curated-erc/issues/80) |
| 5007 | Time NFT (ERC-721 Time Extension) | 🔲 [#82](https://github.com/jose-compu/curated-erc/issues/82) |
| 7540 | Async ERC-4626 Vaults | 🔲 [#25](https://github.com/jose-compu/curated-erc/issues/25) |
| 7575 | Multi-Asset ERC-4626 Vaults | 🔲 [#25](https://github.com/jose-compu/curated-erc/issues/25) |
| 7535 | Native Asset ERC-4626 Vaults | 🔲 [#81](https://github.com/jose-compu/curated-erc/issues/81) |
| 5006 | Rental NFT (ERC-1155) | ✅ Done (v0.12.0) |
| 3668 | CCIP Read (Offchain Data) | 🔲 Next, planned v0.13.0 ([#26](https://github.com/jose-compu/curated-erc/issues/26)) |
| 6909 | Minimal Multi-Token Interface | ✅ Done (v0.10.0) |
| 5267 | EIP-712 Domain Retrieval | ✅ Done (v0.8.0) |

## Phase 4 — AI Agents & Agentic Economy

| ERC | Name | Status |
|-----|------|--------|
| 8004 | Trustless Agents (Identity / Reputation / Validation) | ✅ Done |
| 7857 | AI Agents NFT with Private Metadata | 🔲 [#54](https://github.com/jose-compu/curated-erc/issues/54) |

## Phase 5 — Tier 4 (Emerging, Final)

| ERC | Name | Status |
|-----|------|--------|
| 7092 | Financial Bonds | 🔲 [#31](https://github.com/jose-compu/curated-erc/issues/31) |
| 3475 | Abstract Storage Bonds | 🔲 [#58](https://github.com/jose-compu/curated-erc/issues/58) |
| 7751 | Wrapping Bubbled Reverts | ✅ Done (v0.7.0) |
| 7818 | Expirable ERC-20 | ✅ Done |
| 8042 | Diamond Storage | ✅ Done (v0.9.0) |

## Phase 6 — Watchlist (high 2026 traction, not Final yet)

Do not implement as “canonical Final” until status flips. Track for the next roadmap pass.

| ERC | Name | Status (EIP) | Why watch |
|-----|------|--------------|-----------|
| 6551 | Token Bound Accounts | Review | NFT-owned smart accounts; agent wallets. Related factory work is Final as ERC-7656 ([#83](https://github.com/jose-compu/curated-erc/issues/83)). |
| 7579 | Minimal Modular Smart Accounts | Draft | De-facto module ABI (Safe, ZeroDev, Biconomy, Rhinestone) |
| 7702 | Set EOA code | Final *(core EIP, not an ERC library)* | Pectra; pairs with 4337 / 7821 delegations |
| 7821 | Minimal Batch Executor | Draft | 7702 approve+swap batches (Solady / OZ authors) |
| 7683 | Cross-Chain Intents | Draft | Across / Uniswap intent settlement |
| 7930 | Interoperable Addresses | Review | Required by Final ERC-7786; ship codec with #53 |
| 7677 | Paymaster Web Service Capability | Review | Wallet JSON-RPC (5792), not a Solidity primitive |
| 3009 | Transfer With Authorization | Draft | USDC / x402 gasless transfers (see also [#5](https://github.com/jose-compu/curated-erc/issues/5)) |
| 6372 | Contract clock | Review | Clock interface used by Governor-style contracts |
| 5805 | Voting with delegation | Review | Vote checkpoints; requires ERC-6372 |

## Next releases

Queued so the next tags do not require another brainstorm. Existing issues stay the source of truth. Order is by value and risk, not issue number.

**v0.6.0** — ERC-4626 tokenized vaults. Shipped.

**v0.7.0** — ERC-7751 bubbled reverts shipped ([#34](https://github.com/jose-compu/curated-erc/issues/34)).

**v0.8.0** — ERC-5267 EIP-712 domain shipped ([#56](https://github.com/jose-compu/curated-erc/issues/56)).

**v0.9.0** — ERC-8042 diamond storage shipped ([#30](https://github.com/jose-compu/curated-erc/issues/30)).

**v0.10.0** — ERC-6909 minimal multi-token interface shipped ([#55](https://github.com/jose-compu/curated-erc/issues/55)).

**v0.11.0** — ERC-7943 universal RWA interface shipped ([#40](https://github.com/jose-compu/curated-erc/issues/40)).

**v0.12.0** — ERC-5006 rental NFT for ERC-1155 shipped ([#32](https://github.com/jose-compu/curated-erc/issues/32)).

**Next (planned v0.13.0, not shipped)** — ERC-3668 CCIP Read ([#26](https://github.com/jose-compu/curated-erc/issues/26)).

### Release queue

1. ERC-3668 CCIP Read ([#26](https://github.com/jose-compu/curated-erc/issues/26)): planned v0.13.0. ENS usage, contained utils surface.
2. ERC-7540 async ERC-4626 vaults, then ERC-7575 multi-asset vaults ([#25](https://github.com/jose-compu/curated-erc/issues/25)): builds on shipped ERC-4626.
3. ERC-2981 NFT royalties ([#80](https://github.com/jose-compu/curated-erc/issues/80)): complements the shipped NFT extensions; small mixin surface.
4. ERC-7535 native-asset ERC-4626 vaults ([#81](https://github.com/jose-compu/curated-erc/issues/81)): builds on shipped ERC-4626; ETH transfer and accounting risk.
5. ERC-5007 time NFT ([#82](https://github.com/jose-compu/curated-erc/issues/82)): complements ERC-4907 and ERC-5006.
6. ERC-7786 gateway plus ERC-7930 codec ([#53](https://github.com/jose-compu/curated-erc/issues/53)): Final gateway; ERC-7930 is still Review.
7. ERC-4337 account and paymaster interfaces ([#52](https://github.com/jose-compu/curated-erc/issues/52)): do not redeploy EntryPoint.
8. ERC-3643 T-REX ([#23](https://github.com/jose-compu/curated-erc/issues/23)): large compliance surface.
9. ERC-5564 and ERC-6538 stealth primitives ([#22](https://github.com/jose-compu/curated-erc/issues/22)).
10. ERC-7631 DN404 ([#21](https://github.com/jose-compu/curated-erc/issues/21)).
11. ERC-7857 AI agent NFT ([#54](https://github.com/jose-compu/curated-erc/issues/54)): complements shipped ERC-8004.
12. ERC-7656 contract-linked services ([#83](https://github.com/jose-compu/curated-erc/issues/83)): pairs with #52; ERC-6551 stays on the watchlist.
13. ERC-7092 financial bonds ([#31](https://github.com/jose-compu/curated-erc/issues/31)), then ERC-3475 abstract storage bonds ([#58](https://github.com/jose-compu/curated-erc/issues/58)).

**v1.0.0** — SECURITY.md ([#12](https://github.com/jose-compu/curated-erc/issues/12)), token invariants ([#8](https://github.com/jose-compu/curated-erc/issues/8)), upgrade lifecycle tests ([#15](https://github.com/jose-compu/curated-erc/issues/15)).

Related, not a release target: [#5](https://github.com/jose-compu/curated-erc/issues/5) describes an x402 ERC-20 that would combine ERC-2612 and ERC-3009. ERC-3009 remains Draft (see the watchlist).

Hygiene already addressed on main (confirm and close when convenient; do not block a release): [#6](https://github.com/jose-compu/curated-erc/issues/6) `[profile.ci]`, [#13](https://github.com/jose-compu/curated-erc/issues/13) diamond npm path, [#14](https://github.com/jose-compu/curated-erc/issues/14) README/CHANGELOG version.

## Per-ERC Workflow

1. Interface definition (IERC*.sol)
2. Non-upgradeable implementation
3. Upgradeable implementation (ERC7201 namespaced storage + Initializable)
4. Full test suite (unit + fuzz)
5. Internal security audit
6. Documentation (NatSpec)
