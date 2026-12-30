# Changelog

## Unreleased

### Added

- **npm** — Trusted Publishing via `.github/workflows/publish.yml`: tag push `v*.*.*`; `workflow_dispatch` with `tag` input; merge-to-`main` trigger when [`.github/npm-publish-tag`](.github/npm-publish-tag) changes (legacy tags: checkout tag + overlay tooling from `main`).

## [0.19.0] — 2026-12-29

### Added

- **ERC-7786** — Cross-Chain Messaging Gateway (Final) interfaces and recipient bases: `IERC7786GatewaySource`, `IERC7786Recipient`, `ERC7786Recipient`, and `ERC7786RecipientUpgradeable` (ERC-7201 namespaced storage) with gateway authentication and per-gateway `receiveId` replay protection. Test-only mock gateway and recipients (no live bridge wrapper) (closes [#53](https://github.com/jose-compu/curated-erc/issues/53))
- **ERC-7930** *(EIP status: Review, not yet Final; required by Final ERC-7786)* — `ERC7930` Version 1 binary Interoperable Address codec in `src/utils/ERC7930.sol` with generic v1 and canonical CAIP-350 EVM (`eip155`) encode/decode helpers

### Security

- **ERC-7786 & ERC-7930** — `receiveMessage` authenticates `(msg.sender, sender)` via abstract `_isAuthorizedGateway` and marks `(gateway, receiveId)` processed before invoking abstract `_processMessage` (Checks-Effects-Interactions), rejecting `bytes32(0)` and duplicate/reentrant deliveries. `ERC7930` strictly rejects wrong versions, truncated/trailing bytes, empty components, non-canonical EVM leading-zero or >32-byte chain references, and invalid EVM address lengths. Upgradeable constructor calls `_disableInitializers()` ([audit](docs/audits/2026-12-29-erc7786.md))

## [0.18.0] — 2026-12-28

### Added

- **ERC-4337** — Account Abstraction v0.8 interfaces and base contracts: `PackedUserOperation`, `IAccount`, `IAccountExecute`, `IPaymaster`, `IAggregator`, `IStakeManager`, `INonceManager`, `ISenderCreator`, `IEntryPoint`, `ERC4337Utils`, `ERC4337Account`, `ERC4337AccountUpgradeable`, `ERC4337Paymaster`, and `ERC4337PaymasterUpgradeable`. Targets the canonical EntryPoint singleton (v0.7/v0.8/v0.9 constants in `ERC4337Utils`) without redeploying EntryPoint. ERC-7201 namespaced storage on upgradeable variants (closes [#52](https://github.com/jose-compu/curated-erc/issues/52))

### Security

- **ERC-4337** — `validateUserOp`, `executeUserOp`, `validatePaymasterUserOp`, and `postOp` are restricted to `entryPoint()`; `execute` and `executeBatch` allow only `entryPoint()` or self. `_validateSignature` and `_validatePaymasterUserOp` are abstract so bare subclasses cannot validate or sponsor by accident. `_executeUserOp` reverts `ERC4337MustOverride` by default. `postOp` rejects `PostOpMode.postOpReverted`. Paymaster treasury withdrawals and stake operations are owner-gated and reject `address(0)`. Upgradeable constructors call `_disableInitializers()` ([#audit](docs/audits/2026-12-28-erc4337.md))

## [0.17.0] — 2026-12-14

### Added

- **ERC-5007** — Time NFT on ERC-721: `IERC5007`, `ERC5007`, and `ERC5007Upgradeable`, plus `IERC5007Composable`, `ERC5007Composable`, and `ERC5007ComposableUpgradeable`. Windows are `uint64`. ERC-165 `0x7a0cdf92` and `0x75cf3842`. ERC-7201 on the upgradeable variants (closes [#82](https://github.com/jose-compu/curated-erc/issues/82))

### Security

- **ERC-5007** — Mint reverts when `startTime > endTime` and takes `uint64` arguments, so a wider timestamp is not downcast. Views revert for a missing token. Split and merge require the owner or an approved operator, burn the source token before either mint, and keep a closed partition with no shared second and no gap. The EIP comment `0xf140be0d` is not the selector XOR. This release advertises `0x7a0cdf92` ([#audit](docs/audits/2026-12-14-erc5007.md))

## [0.16.0] — 2026-12-14

### Added

- **ERC-7535** — Native-asset ERC-4626 vault: `IERC7535`, `ERC7535`, and `ERC7535Upgradeable`. `asset()` returns the ERC-7528 sentinel `0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE`. `deposit` and `mint` are payable. ERC-165 `0x87dfe5a0`. ERC-7201 on the upgradeable variant (closes [#81](https://github.com/jose-compu/curated-erc/issues/81))

### Security

- **ERC-7535** — `deposit` reverts unless `msg.value == assets`. `mint` takes `previewMint` (rounded up) and refunds the surplus with `call`, reverting if that refund fails. Share math uses `totalAssets()`, whose default is `address(this).balance - msg.value`, so in-flight ether is not priced in and a `totalAssets` override cannot diverge from the share price. An override that includes the contract balance must still exclude in-flight `msg.value`. Forced ether (selfdestruct or a raw balance increase) mints no shares. `withdraw` and `redeem` reject the zero receiver, burn shares, then `call`, revert if the call fails, and sit behind a reentrancy guard. The virtual offset matches ERC-4626 ([#audit](docs/audits/2026-12-14-erc7535.md))

## [0.15.0] — 2026-12-13

### Added

- **ERC-2981** — NFT royalty lookup: `IERC2981`, `ERC2981`, and `ERC2981Upgradeable`. Default royalty and per-token override, fee denominator 10_000, ERC-165 `0x2a55205a`, ERC-7201 on the upgradeable variant (closes [#80](https://github.com/jose-compu/curated-erc/issues/80))

### Security

- **ERC-2981** — `royaltyInfo` uses checked multiplication and rounds down. The returned amount stays within the sale price. Setting a royalty rejects the zero address. An unset, deleted, or reset royalty returns a zero amount. The mixin has no payment path ([#audit](docs/audits/2026-12-13-erc2981.md))

## [0.14.3] — 2026-12-10

### Changed

- **README** — CI/license/Solidity/Foundry/PR badges; clearer Foundry and Hardhat install headings; indented code blocks in numbered steps ([#37](https://github.com/jose-compu/curated-erc/pull/37), thanks @Odomushi for [#33](https://github.com/jose-compu/curated-erc/issues/33))

## [0.14.2] — 2026-12-10

### Added

- **ERC-1363 tests** — Follow-up `transferAndCall` on remaining balance, stateful invariant handler for callback transfer sequences, and callback data / supply conservation checks ([#79](https://github.com/jose-compu/curated-erc/pull/79), thanks @dreddxyz)

## [0.14.1] — 2026-12-10

### Changed

- **CI** — Affected-test selection via `scripts/affected-tests.sh` (reverse import graph) on pull requests and `main` pushes; parallel `Format` job; single required `CI OK` gate; merge queue and `workflow_dispatch` run the full suite; daily scheduled full run when `main` changed since the last successful schedule; docs-only PRs skip Forge; GitHub Actions and Foundry pinned; improved cache keys
- **Developer** — Optional `npm run hooks:install` pre-commit hook (format + affected tests)

## [0.14.0] — 2026-12-10

### Added

- **ERC-7540** — Asynchronous ERC-4626 vault: `requestDeposit` / `requestRedeem` at request id 0, manager `fulfillDeposit` / `fulfillRedeem`, controller claim via `deposit` / `mint` / `withdraw` / `redeem`, operators, and ERC-165 (`ERC7540`, `ERC7540Upgradeable`) ([#25](https://github.com/jose-compu/curated-erc/issues/25))
- **ERC-7575** — External share token and single-asset vault: `share()`, `vault(asset)`, `VaultUpdate`. `setVault` rejects a second asset (`ERC7575Share`, `ERC7575Vault`, upgradeable) ([#25](https://github.com/jose-compu/curated-erc/issues/25))

### Security

- **ERC-7540** — pending deposit assets are excluded from `totalAssets`; claim shares are locked at fulfill time and tracked in `unclaimedShares` until mint; redeem fulfillment burns escrowed shares and reserves assets together so a queued deposit cannot fund a redeem. Partial claims use full-precision multiplication so a large claimable position can be split
- **ERC-7575** — one asset per share token; conversion uses that vault's `issuedShares` and asset balance. `maxMint` stays uncapped when `maxDeposit` is uncapped, including when `_decimalsOffset` is raised ([#audit](docs/audits/2026-12-10-erc7540.md))

## [0.13.0] — 2026-12-09

### Added

- **ERC-3668** — CCIP Read: `IERC3668` `OffchainLookup`, `ERC3668` and `ERC3668Upgradeable` with a signed `ccipReadCallback` and nested sender checks (closes [#26](https://github.com/jose-compu/curated-erc/issues/26))

### Security

- **ERC-3668** — nested `_callInnerCallback` rejects an inner `OffchainLookup` whose `sender` is not the staticcall target, and re-emits a compliant lookup for this contract ([#audit](docs/audits/2026-12-09-erc3668.md))

## [0.12.0] — 2026-11-25

### Added

- **ERC-5006** — Rental NFT for ERC-1155: `IERC5006`, `ERC5006`, and `ERC5006Upgradeable` with escrowed user records, `usableBalanceOf` / `frozenBalanceOf`, and ERC-7201 storage (closes [#32](https://github.com/jose-compu/curated-erc/issues/32))

## [0.11.1] — 2026-11-21

### Security

- **ERC-7943** — NFT seizure (`forcedTransfer`) authorization; ERC-1155 batch duplicate-id freeze aggregation; mint receiver checks; permissionless burn `canTransfer` enforcement; NFT `transferFrom` owner error precedence; reject zero-address enforcer ([#audit](docs/audits/2026-11-21-recent-additions.md))
- **ERC-6909** — checked arithmetic on mint and transfer credits to prevent balance wrap

## [0.11.0] — 2026-11-21

### Added

- **ERC-7943** — Universal RWA Interface: fungible, non-fungible, and multi-token variants (`IERC7943*`, `ERC7943*`, upgradeable) with freeze, compliance views, and enforcer seizure (closes [#40](https://github.com/jose-compu/curated-erc/issues/40))

## [0.10.0] — 2026-11-18

### Added

- **ERC-6909** — Minimal Multi-Token Interface: `IERC6909`, `ERC6909`, and `ERC6909Upgradeable` with per-id balances, allowances, and operators ([#55](https://github.com/jose-compu/curated-erc/issues/55))

## [0.9.0] — 2026-11-17

### Added

- **ERC-8042** — Diamond storage: `ERC8042.erc8042Slot`, `keccak256(id)` for printable ASCII identifiers (`0x20`–`0x7E`) ([#30](https://github.com/jose-compu/curated-erc/issues/30))

## [0.8.0] — 2026-11-16

### Added

- **ERC-5267** — EIP-712 domain retrieval: `IERC5267`, `ERC5267`, and `ERC5267Upgradeable` with `eip712Domain()` and `EIP712DomainChanged` on name or version updates ([#56](https://github.com/jose-compu/curated-erc/issues/56))

## [0.7.0] — 2026-11-15

### Added

- **ERC-7751** — Wrapping of bubbled up reverts: `ERC7751` library with `WrappedError` (selector `0x90bfb865`), `bubbleRevert`, and nested revert tests ([#64](https://github.com/jose-compu/curated-erc/pull/64), closes [#34](https://github.com/jose-compu/curated-erc/issues/34))

## [0.6.1] — 2026-10-10

### Security

- **ERC-4626** — internal audit: reject zero asset; revert on zero-share / zero-asset dust; revert if asset pull shortfalls (fee-on-transfer); `maxWithdraw` follows `maxRedeem` ([#61](https://github.com/jose-compu/curated-erc/pull/61))

## [0.6.0] — 2026-10-10

### Added

- **ERC-4626** — Tokenized vaults: abstract ERC-20 share token, deposit/mint/withdraw/redeem, preview helpers, virtual offset against first-depositor inflation, upgradeable ERC-7201 variant ([#59](https://github.com/jose-compu/curated-erc/pull/59), closes [#41](https://github.com/jose-compu/curated-erc/issues/41))
- LinkedIn release banner template at `img/linkedin-release-banner.jpg` (official logo, placeholder `vX.Y.Z`)

## [0.5.1] — 2026-08-27

### Fixed

- **ERC-2535 Diamond tests** — drop unused `vm.prank` before `new Diamond`; Foundry `stable` does not consume a prank on contract creation, which failed CI after merge ([#49](https://github.com/jose-compu/curated-erc/pull/49))

### Changed

- Standards gallery now uses a surrealist oil painting per ERC instead of procedural canvas fills ([#48](https://github.com/jose-compu/curated-erc/pull/48))

## [0.5.0] — 2026-08-27

### Added

- **ERC-7818** — Expirable ERC-20: epoch-based balances, FIFO spend across valid epochs, expired epochs excluded from `balanceOf`, time-based or block-based epochs, lazy expiry. Non-upgradeable + upgradeable ([#38](https://github.com/jose-compu/curated-erc/pull/38), closes [#29](https://github.com/jose-compu/curated-erc/issues/29))
- **ERC-4361 SIWE parser** — `SIWE.parse` returns structured message fields; `SIWEParser` exposes parse on-chain without verifying signatures ([#36](https://github.com/jose-compu/curated-erc/pull/36))

### Changed

- CI runs Foundry `fmt` / `build` / `test` automatically on pull requests
- **ERC-4907** — NatSpec `@notice` for rental / user-role semantics ([#46](https://github.com/jose-compu/curated-erc/pull/46), closes [#45](https://github.com/jose-compu/curated-erc/issues/45))

## [0.4.1] — 2026-07-21

### Fixed

- **npm publish** — `scripts/copy-src-to-root.js` now copies `auth/`, `agent/`, and `diamond/` so ERC-4361 (SIWE), ERC-8004, and ERC-2535 resolve for Hardhat/npm consumers (`curated-erc/auth/...`, etc.)
- **package metadata** — repository URL updated to `jose-compu/curated-erc`

### Notes

- Closes [#24](https://github.com/jose-compu/curated-erc/issues/24): ERC-4361 SIWE verifier shipped in 0.4.0; this patch ensures the `auth` tree is included in the published npm package.

## [0.4.0] — 2026-05-19

### Added

- **ERC-4361** — Sign-In with Ethereum: `SIWE` library, `SIWEVerifier` contract (ERC-191 signature + domain/chain/nonce/expiry checks)
- **ERC-8004** — Trustless Agents: Identity Registry (ERC-721 + metadata + EIP-712 agent wallet), Reputation Registry, Validation Registry (non-upgradeable + upgradeable)

### Changed

- Enabled `via_ir` in Foundry profile to compile stack-heavy registry contracts

## [0.2.1] — 2026-02-23

### Fixed

- **ERC-2535 Diamond** — Security audit: reject zero owner; require facet and init contracts have code; reject empty selector arrays; reject removal of immutable selectors in constructor initial cut.

## [0.2.0] — 2026-02-23

### Added

- **ERC-2535** — Diamonds (multi-facet proxy): IDiamond, IDiamondCut, IDiamondLoupe, LibDiamond, Diamond.sol; loupe + cut immutable on proxy; full test suite and AGENT.md (forge fmt check).

## [0.1.0] — 2026-02-23

Initial release. 11 ERCs implemented with non-upgradeable and upgradeable variants.

### Token Extensions

- **ERC-1363** — Payable Token (ERC-20 extension with transfer/approve callbacks)
- **ERC-5192** — Minimal Soulbound NFT (non-transferable ERC-721)
- **ERC-4907** — Rental NFT (time-limited user role for ERC-721)
- **ERC-4906** — Metadata Update Extension (ERC-721 metadata change events)
- **ERC-5484** — Consensual Soulbound Tokens (per-token burn authorization)
- **ERC-2309** — Consecutive Transfer (batch minting via Checkpoints + BitMaps)

### Cryptography

- **ERC-1271** — Signature Validation for Contracts
- **ERC-6492** — Predeploy Signature Validation (universal validator library)

### Meta-Transactions

- **ERC-2771** — Trusted Forwarder Context (gasless meta-transactions)

### DeFi / Finance

- **ERC-3156** — Flash Loans (generic ERC-20 flash lender)

### Utils / Upgrades

- **ERC-7201** — Namespaced Storage Layout (on-chain slot computation utility)

### Testing

- 174 tests across 11 suites (unit + fuzz), 0 failures
- 3 internal security audits with all findings resolved

### Dependencies

- Solidity ^0.8.20, compiled with 0.8.24
- OpenZeppelin Contracts v5.5.0
- OpenZeppelin Contracts Upgradeable v5.5.0
- Forge Std v1.15.0
