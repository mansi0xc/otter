import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, writeFileSync, mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { spawn } from 'node:child_process'
import { createServer } from 'node:http'
import { keccak256, toHex } from 'viem'

/// The manifest generator is the step between "the contracts deployed" and "the
/// wallet works", and its failure mode is a manifest that fails closed with a
/// message that looks like a wrong address. These tests drive the real script
/// against a fake RPC, so the wiring is checked rather than assumed.

const SCRIPT = new URL('../scripts/manifest.mjs', import.meta.url).pathname
const addr = n => `0x${n.toString(16).padStart(40, '0')}`
const word = n => `0x${n.toString(16).padStart(64, '0')}`
const ledger = addr(0x11), vault = addr(0x12)
const book = addr(0x21), settlement = addr(0x22), hook = addr(0x23)
const tokenA = addr(0xa0), tokenB = addr(0xb0)
const POOL = `0x${'cd'.repeat(32)}`

/// Deployed runtime bytecode is opaque; any distinct non-empty value works here.
const CODE = { [book]: '0x60016001', [settlement]: '0x60026002', [ledger]: '0x60036003', [vault]: '0x60046004' }

const selectors = {
  [keccak256(toHex('rewardLedger()')).slice(0, 10)]: ledger,
  [keccak256(toHex('liquidityVault()')).slice(0, 10)]: vault,
}

function runFile(overrides = {}) {
  return {
    chain: 11155111,
    transactions: [
      { transactionType: 'CREATE', contractName: 'MockERC20', contractAddress: tokenB },
      { transactionType: 'CREATE', contractName: 'OtterOrderBook', contractAddress: book },
      { transactionType: 'CREATE', contractName: 'OtterSettlement', contractAddress: settlement },
      { transactionType: 'CREATE', contractName: 'OtterHook', contractAddress: hook },
      { transactionType: 'CREATE', contractName: 'MockERC20', contractAddress: tokenA },
      { transactionType: 'CALL', contractName: 'OtterOrderBook', contractAddress: book },
    ],
    ...overrides,
  }
}

async function withRpc(handler, fn) {
  const server = createServer((req, res) => {
    let body = ''
    req.on('data', c => { body += c })
    req.on('end', () => {
      const { id, method, params } = JSON.parse(body)
      const reply = handler(method, params)
      res.setHeader('content-type', 'application/json')
      res.end(JSON.stringify(reply instanceof Error
        ? { jsonrpc: '2.0', id, error: { message: reply.message } }
        : { jsonrpc: '2.0', id, result: reply }))
    })
  })
  await new Promise(r => server.listen(0, '127.0.0.1', r))
  try { return await fn(`http://127.0.0.1:${server.address().port}`) }
  finally { server.close() }
}

const defaultHandler = (method, params) => {
  if (method === 'eth_getCode') return CODE[params[0]] ?? '0x'
  if (method === 'eth_call') {
    const { to, data } = params[0]
    if (to === settlement && selectors[data.slice(0, 10)] === ledger) return word(BigInt(ledger))
    if (to === hook && selectors[data.slice(0, 10)] === vault) return word(BigInt(vault))
    if (to === book && data.slice(0, 10) === keccak256(toHex('rewardPolicyHashOf(bytes32)')).slice(0, 10)) {
      return word(0xfeed)
    }
  }
  return new Error(`unexpected ${method}`)
}

function dir() {
  const d = mkdtempSync(join(tmpdir(), 'otter-manifest-'))
  const run = join(d, 'run.json')
  writeFileSync(run, JSON.stringify(runFile()))
  return { d, run, out: join(d, 'deployment.json') }
}

/// The script must be spawned ASYNCHRONOUSLY. `spawnSync` blocks this process's
/// event loop, and the fake RPC server runs in it — so a synchronous child would
/// wait forever for a reply only this process can serve.
function runScript(args) {
  return new Promise(resolve => {
    const child = spawn(process.execPath, [SCRIPT, ...args], { stdio: ['ignore', 'pipe', 'pipe'] })
    let stdout = '', stderr = ''
    child.stdout.on('data', c => { stdout += c })
    child.stderr.on('data', c => { stderr += c })
    child.on('close', status => resolve({ status, stdout, stderr }))
  })
}

test('a full run writes a manifest the wallet parser accepts', async () => {
  const { run, out } = dir()
  const r = await withRpc(defaultHandler, rpc => runScript([
    '--run', run, '--out', out, '--rpc-url', rpc, '--pool-id', POOL,
  ]))
  assert.equal(r.status, 0, r.stderr)
  const manifest = JSON.parse(readFileSync(out, 'utf8'))
  assert.equal(manifest.deployment.chainId, 11155111)
  assert.equal(manifest.deployment.poolId, POOL)
  assert.equal(manifest.deployment.contracts.rewardLedger.address, ledger)
  assert.equal(manifest.deployment.contracts.liquidityGuard.address, vault)
  // currency0 must sort below currency1 regardless of creation order.
  assert.ok(BigInt(manifest.deployment.assets[0].address) < BigInt(manifest.deployment.assets[1].address))
  // runtimeHash must be keccak of DEPLOYED code, not of a placeholder.
  assert.equal(manifest.deployment.contracts.orderBook.runtimeHash, keccak256(CODE[book]))
  assert.equal(manifest.deployment.rewardPolicyHash, word(0xfeed))
})

test('a run for another chain is refused rather than mislabelled', async () => {
  const d = mkdtempSync(join(tmpdir(), 'otter-manifest-'))
  const run = join(d, 'run.json')
  writeFileSync(run, JSON.stringify(runFile({ chain: 1 })))
  const r = await withRpc(defaultHandler, rpc => runScript([
    '--run', run, '--out', join(d, 'm.json'), '--rpc-url', rpc, '--pool-id', POOL,
  ]))
  assert.notEqual(r.status, 0)
  assert.match(r.stderr, /Sepolia only/)
})

test('missing bytecode fails instead of recording a zero hash', async () => {
  const { run, out } = dir()
  const r = await withRpc((m, p) => m === 'eth_getCode' ? '0x' : defaultHandler(m, p), rpc => runScript([
    '--run', run, '--out', out, '--rpc-url', rpc, '--pool-id', POOL,
  ]))
  assert.notEqual(r.status, 0)
  assert.match(r.stderr, /No deployed code/)
})

test('a zero reward policy hash fails: the pool is not registered', async () => {
  const { run, out } = dir()
  const r = await withRpc((m, p) => {
    if (m === 'eth_call' && p[0].data.slice(0, 10) === keccak256(toHex('rewardPolicyHashOf(bytes32)')).slice(0, 10)) return word(0)
    return defaultHandler(m, p)
  }, rpc => runScript(['--run', run, '--out', out, '--rpc-url', rpc, '--pool-id', POOL]))
  assert.notEqual(r.status, 0)
  assert.match(r.stderr, /rewardPolicyHashOf/)
})

test('no RPC is refused rather than falling back to local artifacts', async () => {
  const { run, out } = dir()
  const r = await runScript(['--run', run, '--out', out, '--pool-id', POOL])
  assert.notEqual(r.status, 0)
  assert.match(r.stderr, /RPC URL is required/)
})

test('a missing broadcast run is reported, not silently skipped', async () => {
  const r = await runScript(['--run', '/nonexistent/run.json', '--out', '/tmp/x.json',
    '--rpc-url', 'http://127.0.0.1:1', '--pool-id', POOL])
  assert.notEqual(r.status, 0)
  assert.match(r.stderr, /No broadcast run/)
})

test('an unregistered-looking zero runtime address fails', async () => {
  const { run, out } = dir()
  const r = await withRpc((m, p) => {
    if (m === 'eth_call') return word(0)
    return defaultHandler(m, p)
  }, rpc => runScript(['--run', run, '--out', out, '--rpc-url', rpc, '--pool-id', POOL]))
  assert.notEqual(r.status, 0)
  assert.match(r.stderr, /returned zero/)
})
