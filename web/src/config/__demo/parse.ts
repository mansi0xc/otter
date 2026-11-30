import { address, bytes32, type Asset } from '../../protocol/deployment.ts'
import { zeroAddress, type Address, type Hash } from 'viem'

/// The sandwich demo is deliberately NOT part of `Deployment`. That manifest
/// gates wallet writes and is `null` until a reviewed deployment exists; the demo
/// performs no user fund movement beyond the demo contract's own pre-funded
/// float, so tying it to the wallet manifest would keep the most presentable
/// thing in the repo switched off for the same reason as the riskiest.
///
/// It still fails closed: an absent or malformed entry yields `null` and the
/// panel explains why rather than guessing addresses.
export interface SandwichDemoConfig {
  chainId: 11155111
  /** the demo contract that runs the four steps */
  address: Address
  /** existing Otter stack the demo settles against, shown for verification */
  poolManager: Address
  orderBook: Address
  settlement: Address
  hook: Address
  /** owner of the demo contract. Only this account can advance its phases. */
  owner: Address
  assets: readonly [Asset, Asset]
  /** the Otter pool being protected */
  poolId: Hash
}

const SEPOLIA = 11155111 as const
const fail = (message: string): never => { throw new Error(message) }

function parseAsset(input: unknown, index: 0 | 1): Asset {
  if (typeof input !== 'object' || input === null) return fail(`Missing demo asset ${index}.`)
  const a = input as Record<string, unknown>
  if (typeof a.symbol !== 'string' || !/^[A-Za-z0-9 ._-]{1,16}$/.test(a.symbol)) return fail('Invalid demo asset symbol.')
  if (!Number.isInteger(a.decimals) || (a.decimals as number) < 0 || (a.decimals as number) > 36) {
    return fail('Demo asset decimals must be between 0 and 36.')
  }
  const result = { address: address(a.address, true), symbol: a.symbol, decimals: a.decimals as number }
  if (result.address === zeroAddress && result.decimals !== 18) return fail('Native ETH uses 18 decimals.')
  return result
}

export function parseSandwichDemo(input: unknown): SandwichDemoConfig | null {
  if (input == null) return null
  if (typeof input !== 'object') return fail('Invalid sandwich demo manifest.')
  const d = input as Record<string, unknown>
  if (d.chainId !== SEPOLIA) return fail('The sandwich demo targets Ethereum Sepolia only.')
  if (!Array.isArray(d.assets) || d.assets.length !== 2) return fail('Expected two demo pool assets.')
  const assets = [parseAsset(d.assets[0], 0), parseAsset(d.assets[1], 1)] as [Asset, Asset]
  if (BigInt(assets[0].address) >= BigInt(assets[1].address)) return fail('Demo assets must be in currency0/currency1 order.')
  const contracts = {
    poolManager: address(d.poolManager), orderBook: address(d.orderBook),
    settlement: address(d.settlement), hook: address(d.hook),
  }
  const demo = address(d.address), owner = address(d.owner)
  const seen = [demo, owner, ...Object.values(contracts)]
  if (new Set(seen.map(a => a.toLowerCase())).size !== seen.length) return fail('Demo addresses must be distinct.')
  return { chainId: SEPOLIA, address: demo, owner, assets, ...contracts, poolId: bytes32(d.poolId) }
}
