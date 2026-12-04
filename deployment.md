# Otter Sepolia Deployment

**Network:** Ethereum Sepolia (`chainId: 11155111`)
**Deployment date:** 4 December 2026
**Status:** current. Every address below was verified by reading `eth_getCode`
from the chain after broadcast.

This is the canonical record for the current deployment. It contains every
non-zero address used or created by the deployment. No private key or RPC
endpoint is recorded here.

## Complete address inventory

| Role | Address | Notes |
|---|---|---|
| Deployer / owner / solver | [`0x9Ba6F62229C4f1656e9586985eaC289bc4d98eA4`](https://sepolia.etherscan.io/address/0x9Ba6F62229C4f1656e9586985eaC289bc4d98eA4) | Deployed the stack; is Settlement owner and initial solver. |
| Uniswap v4 PoolManager | [`0xE03A1074c86CFeDd5C142C4F04F1a1536e203543`](https://sepolia.etherscan.io/address/0xE03A1074c86CFeDd5C142C4F04F1a1536e203543) | Existing official Sepolia v4 deployment; this deployment initialized Otter's pool in it. |
| CREATE2 deployer proxy | [`0x4e59b44847b379578588920cA78FbF26c0B4956C`](https://sepolia.etherscan.io/address/0x4e59b44847b379578588920cA78FbF26c0B4956C) | Existing deterministic deployer used to mine the hook-permission address. |
| `currency0` token (`OTA`) | [`0x2B5c574B56ffA7D70a479FBA1718301d980355A2`](https://sepolia.etherscan.io/address/0x2B5c574B56ffA7D70a479FBA1718301d980355A2) | Newly deployed mintable demo token, 18 decimals. |
| `currency1` token (`OTB`) | [`0xB4aA86548668a76127EBD46226e46f8F6cBe7460`](https://sepolia.etherscan.io/address/0xB4aA86548668a76127EBD46226e46f8F6cBe7460) | Newly deployed mintable demo token, 18 decimals. |
| OtterOrderBook | [`0x931eA3bfDFC2eA864d7254f6f9811b7BFA91851A`](https://sepolia.etherscan.io/address/0x931eA3bfDFC2eA864d7254f6f9811b7BFA91851A) | Verified source. Window: 60 seconds; execution window: 300 seconds. |
| OtterSettlement | [`0x622Dfc88DBCf2020C395d092aE5F5F6b340C7737`](https://sepolia.etherscan.io/address/0x622Dfc88DBCf2020C395d092aE5F5F6b340C7737) | Verified source. Exclusivity window: 60 seconds. Creates its own `OtterRewardLedger`. |
| OtterHook | [`0x946DFbBea29EC94e041ee0fF81eE8111e93AEAA0`](https://sepolia.etherscan.io/address/0x946DFbBea29EC94e041ee0fF81eE8111e93AEAA0) | Verified source. CREATE2 address encodes swap, add/remove liquidity, donate and initialize — low 14 bits `0x2AA0`. Creates its own `OtterLiquidityVault`. |
| OtterLiquidityVault | [`0x894cdDAaCcA32904374EaF9A56694171b5fc6a6B`](https://sepolia.etherscan.io/address/0x894cdDAaCcA32904374EaF9A56694171b5fc6a6B) | Verified source. Created inside the hook constructor; holds the pool's full-range position. |
| OtterSandwichDemo | [`0xdE44084C8Bc21462728bbDA860BA749645f4e79d`](https://sepolia.etherscan.io/address/0xdE44084C8Bc21462728bbDA860BA749645f4e79d) | Verified source. The panel's demo contract; moves only its own pre-funded float. |

## Libraries with no standalone address

`OtterMath` was intentionally **not** deployed as a separate contract. Every
function in [`contracts/src/OtterMath.sol`](contracts/src/OtterMath.sol) is
`internal`, so Solidity compiles its fixed-point math and settlement-verification
logic directly into the bytecode of
[`OtterSettlement`](https://sepolia.etherscan.io/address/0x622Dfc88DBCf2020C395d092aE5F5F6b340C7737#code).
There is therefore no `OtterMath` address to list or call independently.

`OtterPoolMath` follows the same pattern: it is an internal helper library
compiled into `OtterHook`, not an independently deployed contract.

## The September instance is superseded

The 13 September 2026 instance at
[`0xa4eb62f1A79856b030ce08B4A4E95fDd22C64a80`](https://sepolia.etherscan.io/address/0xa4eb62f1A79856b030ce08B4A4E95fDd22C64a80)
is **superseded**. Do not present it as the current build. Later work added a
`beforeInitialize` gate, a `beforeDonate` ceiling and a concentrated-custody
restriction that instance does not carry. Two consequences follow from its
address bits (`0x0A80`):

- It has no before-donate callback, so `MAX_UNCOLLECTED_DONATIONS` is inert there.
- It has no before-initialize callback, so its pool could have been initialized by
  any account before that deployment did so.

It cannot be retrofitted. The vault is constructor-created and tied to its hook,
and the pool key contains the hook address, so a fix requires a new hook, a new
vault and therefore a new pool. This deployment is that replacement.

## Pool configuration

| Setting | Value |
|---|---|
| Pool ID | `0x21077c6121d921db9a7b7c80d3a21df80e5ad557a2584a86bcaee7c84e43ee8e` |
| `currency0` | `0x2B5c574B56ffA7D70a479FBA1718301d980355A2` (OTA) |
| `currency1` | `0xB4aA86548668a76127EBD46226e46f8F6cBe7460` (OTB) |
| Hook | `0x946DFbBea29EC94e041ee0fF81eE8111e93AEAA0` |
| Fee | `0` |
| Tick spacing | `1` |
| Initial sqrt price | `79228162514264337593543950336` (1:1) |
| Initial liquidity | `1000000000000000000000` full-range liquidity, ticks `-887272` to `887272` |

Confirmed on-chain wiring: OrderBook → Settlement
`0x622Dfc88DBCf2020C395d092aE5F5F6b340C7737`; Settlement → OrderBook
`0x931eA3bfDFC2eA864d7254f6f9811b7BFA91851A`; Settlement → approved Hook
`0x946DFbBea29EC94e041ee0fF81eE8111e93AEAA0`; Hook → Vault
`0x894cdDAaCcA32904374EaF9A56694171b5fc6a6B`.

## Deployment transactions

All sent by `0x9Ba6F62229C4f1656e9586985eaC289bc4d98eA4`.

| Contract | Transaction |
|---|---|
| `OTA` | `0x4713094bf69740afe1e9527dbbb61b2126ac747bff6ba4befc84c27a55265aab` |
| `OTB` | `0x283b2a2ed4355cbe226b7f0567c6304b40f836147009db02c28baf9f4f183870` |
| OtterOrderBook | `0xf697bab7934934273dd4afbfa00015e7cf8fa8a0c6a881cafef6e9d1d01df7fd` |
| OtterSettlement | `0xc79ab899065ac1ad5d2dcb6a364425fee69b5b38e5a97e4b7dc65a8bb4cba5df` |
| OtterHook | `0xb6668ec39c4e1138c252c669cd825a38bd4fd76cd4607495e5003006e47da5b6` |

The broadcast record alone is not evidence of a deployment: Foundry writes
simulated receipts into `run-latest.json`, so a create that reverted on chain can
appear there with `status: 0x1`. Every address above was instead checked by
reading `eth_getCode` from the chain and comparing the runtime size to the
expected value: OrderBook 20,627 B, Settlement 12,802 B, Hook 3,505 B, Vault
15,108 B, demo 19,121 B.

## Demo run

The panel drives one two-order batch. Measured on chain:

| Step | Result |
|---|---|
| Plain pool, unattacked | `47.619` `currency1` per victim order |
| Plain pool, sandwiched | `30.7692` |
| Otter batch, settled | `48.4615` |
| Batch burn to LPs | `6` wei |
| Unfilled returned | `0` |
| Direct swap at the Otter pool | rejected, `BatchOnly(demo)` / `0x5be488c1` inside v4's `WrappedError` envelope |

`settleEligibleAt` is `closesAt + 60` because the demo is not the solver, so the
settlement step needs two real minutes of chain time. That wait is the batch
window plus the exclusivity window, not an artifact.

## Deploy gas on Sepolia

Sepolia charges substantially more per deployed byte than mainnet. Measured here
with real mined transactions: a 1-byte runtime costs 209,280 gas and a 5,000-byte
runtime costs 7,859,153, a marginal slope of about 1,530 gas per byte. Mainnet's
EIP-170 deposit cost is 200 per byte, and a non-fork local chain reproduces that
canonical figure — so this is a property of this chain, not of the bytecode.

Deployments here therefore need per-transaction gas well above what a local
simulation reports. Two notes for anyone repeating this:

- `--gas-limit` bounds the whole script simulation, not each transaction. It does
  not set a per-transaction cap.
- `--gas-estimate-multiplier` scales each transaction's `gas` field and is the
  lever that works. This deployment used `1000` with `--slow`.

Measured create costs: MockERC20 4,681,190; OtterOrderBook 32,332,644;
OtterSettlement 29,443,905; OtterHook 29,436,306.

## Verification

All contracts in this deployment are source-verified on Etherscan:

- [OtterOrderBook](https://sepolia.etherscan.io/address/0x931eA3bfDFC2eA864d7254f6f9811b7BFA91851A#code)
- [OtterSettlement](https://sepolia.etherscan.io/address/0x622Dfc88DBCf2020C395d092aE5F5F6b340C7737#code)
- [OtterHook](https://sepolia.etherscan.io/address/0x946DFbBea29EC94e041ee0fF81eE8111e93AEAA0#code)
- [OtterLiquidityVault](https://sepolia.etherscan.io/address/0x894cdDAaCcA32904374EaF9A56694171b5fc6a6B#code)
- [OtterSandwichDemo](https://sepolia.etherscan.io/address/0xdE44084C8Bc21462728bbDA860BA749645f4e79d#code)

The OTA/OTB tokens are hackathon-demo support contracts, not production assets.
