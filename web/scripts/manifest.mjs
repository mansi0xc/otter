#!/usr/bin/env node
/**
 * Generates web/src/config/deployment.json from a Foundry broadcast run.
 *
 *   node web/scripts/manifest.mjs --rpc-url $RPC_URL --pool-id 0x...
 *
 * Why this exists: the wallet's `runtimeHash` is keccak256 of DEPLOYED RUNTIME
 * BYTECODE, not the creation code in contracts/out. Those differ for every
 * contract with immutables set in its constructor — which is most of this stack.
 * Pasting the artifact hash produces a manifest that fails closed at the first
 * code check, with a message that reads like a wrong address.
 *
 * Lives under web/ because it imports viem from web/node_modules rather than
 * reimplementing Keccak, which is exactly the kind of hand-rolled crypto that
 * fails silently.
 *
 * A generated manifest is a TRUST ANCHOR. Nothing here makes a deployment safe
 * or reviewed; it records the exact bytecode the wallet will accept. Review the
 * deployment, then commit the result.
 */
import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { keccak256, toHex } from 'viem'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const args = process.argv.slice(2)
const opt = (name, fallback) => {
  const i = args.indexOf(name)
  return i >= 0 && args[i + 1] ? args[i + 1] : fallback
}

const runPath = opt('--run', resolve(ROOT, 'contracts/broadcast/Deploy.s.sol/11155111/run-latest.json'))
const rpcUrl = opt('--rpc-url', process.env.RPC_URL ?? '')
const outPath = opt('--out', resolve(ROOT, 'web/src/config/deployment.json'))
const poolId = opt('--pool-id', '')
const configVersion = opt('--config-version', '1')

const die = message => { console.error(message); process.exit(1) }

if (!existsSync(runPath)) die(`No broadcast run at ${runPath}\nRun \`forge script script/Deploy.s.sol --broadcast\` first, or pass --run <path>.`)
if (!rpcUrl) die('An RPC URL is required to read deployed runtime bytecode: pass --rpc-url or set RPC_URL.\nA manifest built from local artifacts would carry the wrong runtimeHash and fail closed.')
if (!/^0x[0-9a-fA-F]{64}$/.test(poolId) || /^0x0{64}$/.test(poolId)) {
  die('A nonzero --pool-id is required: it is not recoverable from the broadcast run alone.')
}
if (!/^[1-9][0-9]*$/.test(configVersion)) die('--config-version must be a positive decimal string.')

const run = JSON.parse(readFileSync(runPath, 'utf8'))
const chainId = Number(run.chain ?? 0)
if (chainId !== 11155111) die(`Broadcast run targets chain ${chainId}; the wallet supports Ethereum Sepolia only.`)

const created = run.transactions.filter(t => t.transactionType === 'CREATE' && t.contractAddress)
if (created.length === 0) die('The broadcast run contains no contract creations.')

/// Resolve a role by contract name. Creation order is not stable across edits,
/// so never index into the array positionally.
function contract(name) {
  const found = created.filter(t => t.contractName === name)
  if (found.length !== 1) die(`Expected exactly one ${name} creation, found ${found.length}.`)
  return found[0].contractAddress
}

async function rpc(method, params) {
  const response = await fetch(rpcUrl, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
  })
  if (!response.ok) throw new Error(`${method}: HTTP ${response.status}`)
  const body = await response.json()
  if (body.error) throw new Error(`${method}: ${body.error.message}`)
  return body.result
}

const addressOf = result => {
  if (!result || result.length < 66) throw new Error(`Malformed eth_call reply: ${result}`)
  const word = result.slice(2, 66)
  if (/^0+$/.test(word)) throw new Error('eth_call returned zero; wrong target address or selector?')
  return `0x${word.slice(24)}`
}

async function readAddress(to, signature) {
  const selector = keccak256(toHex(signature)).slice(0, 10)
  return addressOf(await rpc('eth_call', [{ to, data: selector }, 'latest']))
}

async function main() {
  const orderBook = contract('OtterOrderBook')
  const settlement = contract('OtterSettlement')
  const hook = contract('OtterHook')

  // rewardLedger and the vault are deployed by constructors, so they are not
  // CREATE transactions of the script. Read them back from the contracts that
  // own them rather than guessing.
  const roles = {
    orderBook,
    settlement,
    rewardLedger: await readAddress(settlement, 'rewardLedger()'),
    liquidityGuard: await readAddress(hook, 'liquidityVault()'),
  }

  const tokens = created.filter(t => t.contractName === 'MockERC20').map(t => t.contractAddress)
  if (tokens.length !== 2) die(`Expected two demo ERC20s, found ${tokens.length}. Supply assets explicitly if this is not the demo deployment.`)
  // v4 requires currency0 < currency1 by address.
  const assets = [...tokens].sort((a, b) => (BigInt(a) < BigInt(b) ? -1 : 1))

  const contracts = {}
  for (const [role, address] of Object.entries(roles)) {
    const code = await rpc('eth_getCode', [address, 'latest'])
    if (!code || code === '0x') throw new Error(`No deployed code at ${role} ${address}.`)
    contracts[role] = { address, runtimeHash: keccak256(code) }
  }
  if (new Set(Object.values(contracts).map(c => c.address.toLowerCase())).size !== 4) {
    die('Resolved contract addresses are not distinct.')
  }

  const policySelector = keccak256(toHex('rewardPolicyHashOf(bytes32)')).slice(0, 10)
  const rewardPolicyHash = await rpc('eth_call', [{
    to: orderBook, data: policySelector + poolId.slice(2),
  }, 'latest'])
  if (!rewardPolicyHash || /^0x0{64}$/.test(rewardPolicyHash)) {
    die('rewardPolicyHashOf(poolId) is zero: is the pool registered, and is this the right pool id?')
  }

  const manifest = {
    deployment: {
      chainId,
      poolId,
      configVersion,
      rewardPolicyHash,
      contracts,
      assets: [
        { address: assets[0], symbol: opt('--symbol0', 'OTA'), decimals: 18 },
        { address: assets[1], symbol: opt('--symbol1', 'OTB'), decimals: 18 },
      ],
    },
  }
  writeFileSync(outPath, JSON.stringify(manifest, null, 2) + '\n')
  console.log(`Wrote ${outPath}`)
  for (const [role, c] of Object.entries(contracts)) console.log(`  ${role.padEnd(15)} ${c.address}  ${c.runtimeHash}`)
  console.log(`  poolId          ${poolId}`)
  console.log(`  policyHash      ${rewardPolicyHash}`)
  console.log('\nThis manifest is a trust anchor. Review the deployment before the wallet uses it.')
}

await main()
