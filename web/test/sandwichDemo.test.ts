import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { parseSandwichDemo } from '../src/config/__demo/parse.ts'
import { nextStep, DEMO_PHASES, type DemoState } from '../src/protocol/sandwichDemo.ts'

const A = '0x1000000000000000000000000000000000000001'
const B = '0x2000000000000000000000000000000000000002'
const C = '0x3000000000000000000000000000000000000003'
const D = '0x4000000000000000000000000000000000000004'
const E = '0x5000000000000000000000000000000000000005'
const F = '0x6000000000000000000000000000000000000006'
const POOL = `0x${'ab'.repeat(32)}`

const raw = (over: Record<string, unknown> = {}) => ({
  chainId: 11155111, poolManager: A, orderBook: B, settlement: C, hook: D,
  address: E, owner: F, poolId: POOL,
  assets: [{ address: A, symbol: 'OTA', decimals: 18 }, { address: B, symbol: 'OTB', decimals: 18 }],
  ...over,
})

test('absent demo manifest disables the panel without throwing', () => {
  assert.equal(parseSandwichDemo(null), null, 'a null manifest must yield a null config')
})

test('a complete manifest is accepted and normalized', () => {
  const d = parseSandwichDemo(raw())!
  assert.equal(d.chainId, 11155111)
  assert.equal(d.address, E)
  assert.equal(d.owner, F)
  assert.equal(d.assets[0].symbol, 'OTA')
  assert.equal(d.poolId, POOL)
})

test('the demo rejects another chain rather than silently targeting it', () => {
  assert.throws(() => parseSandwichDemo(raw({ chainId: 1 })), /Sepolia only/)
})

test('duplicate addresses are rejected: a demo that collides with itself is not inspectable', () => {
  assert.throws(() => parseSandwichDemo(raw({ owner: E })), /must be distinct/)
  assert.throws(() => parseSandwichDemo(raw({ poolManager: E })), /must be distinct/)
})

test('assets must be in currency0/currency1 order', () => {
  assert.throws(() => parseSandwichDemo(raw({
    assets: [{ address: B, symbol: 'OTB', decimals: 18 }, { address: A, symbol: 'OTA', decimals: 18 }],
  })), /currency0\/currency1 order/)
})

test('asset decimals stay in the supported range', () => {
  assert.throws(() => parseSandwichDemo(raw({
    assets: [{ address: A, symbol: 'OTA', decimals: 37 }, { address: B, symbol: 'OTB', decimals: 18 }],
  })), /decimals/)
})

test('a malformed manifest throws rather than guessing addresses', () => {
  assert.throws(() => parseSandwichDemo(raw({ address: 'not-an-address' })), /Invalid address/)
  assert.throws(() => parseSandwichDemo(raw({ poolId: '0x00' })), /nonzero bytes32/)
  assert.throws(() => parseSandwichDemo(raw({ poolManager: '0x0000000000000000000000000000000000000000' })), /Zero address/)
})

function state(over: Partial<DemoState> = {}): DemoState {
  return {
    phase: 0,
    sandwich: { fairOut: 0n, sandwichedOut: 0n, searcherCapital: 0n, searcherProfit: 0n, victimLoss: 0n },
    batch: { batchId: 0n, victimOut: 0n, unfilledReturned: 0n, botSpotValue: 0n, burn: 0n },
    otterSwapBlocked: false, otterSwapRevert: '0x', victimBatchId: 0n,
    victimSize: 0n, botSize: 0n, seedLiquidity: 0n, owner: F, settleAt: 0n, isSolver: false, timestamp: 0n,
    ...over,
  }
}

test('the panel refuses to advance a demo the connected wallet does not own', () => {
  const r = nextStep(state({ phase: 1 }), E, false)
  assert.equal(r.enabled, false)
  assert.match(r.reason, /Only the demo owner/)
})

test('each phase enables exactly the step that is valid there', () => {
  assert.equal(nextStep(state({ phase: 0 }), F, true).step, 'seed')
  assert.equal(nextStep(state({ phase: 1 }), F, true).step, 'attack')
  assert.equal(nextStep(state({ phase: 2 }), F, true).step, 'join')
  assert.equal(nextStep(state({ phase: 3 }), F, true).step, 'settle')
  assert.equal(nextStep(state({ phase: 4 }), F, true).step, 'done')
})

test('settlement stays disabled until the window and exclusivity have elapsed', () => {
  const early = nextStep(state({ phase: 3, settleAt: 1_000n, timestamp: 999n }), F, true)
  assert.equal(early.enabled, false)
  assert.match(early.reason, /Waiting/)
  assert.equal(nextStep(state({ phase: 3, settleAt: 1_000n, timestamp: 1_000n }), F, true).enabled, true)
})

test('phase labels cover the contract enum exactly', () => {
  assert.deepEqual([...DEMO_PHASES], ['Empty', 'Pools seeded', 'Sandwiched', 'In batch window', 'Settled'])
})

/// The shipped manifest is either null (no demo deployed) or a complete, valid
/// config. What it must never be is half-filled: a partially-correct manifest
/// would render a panel that looks live and fails on the first click.
test('the shipped manifest is null or fully valid, never partial', () => {
  const shipped = JSON.parse(readFileSync(new URL('../src/config/sandwichDemo.json', import.meta.url), 'utf8'))
  if (shipped.demo === null) {
    assert.equal(parseSandwichDemo(shipped.demo), null)
    return
  }
  const parsed = parseSandwichDemo(shipped.demo)
  assert.ok(parsed, 'a configured manifest must parse')
  // And the wallet manifest stays null until a reviewed deployment exists.
  const wallet = JSON.parse(readFileSync(new URL('../src/config/deployment.json', import.meta.url), 'utf8'))
  assert.equal(wallet.deployment, null, 'the wallet manifest is independent of the demo')
})
