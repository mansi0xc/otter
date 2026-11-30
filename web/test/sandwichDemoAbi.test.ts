import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { SANDWICH_DEMO_ABI } from '../src/protocol/sandwichDemoAbi.ts'

/// The demo ABI is a hand-kept subset so the panel does not ship the whole
/// artifact. That is exactly the kind of file that silently drifts from the
/// contract, so a missing/mistyped entry is caught here rather than as a failed
/// wallet call. Compares against the compiler's own output.
test('the demo ABI subset matches the compiled contract', () => {
  const artifact = JSON.parse(readFileSync(
    new URL('../../contracts/out/OtterSandwichDemo.sol/OtterSandwichDemo.json', import.meta.url), 'utf8')) as {
      abi: { type: string; name: string }[]
    }
  const compiled = new Map(artifact.abi
    .filter(x => ['function', 'event'].includes(x.type))
    .map(x => [`${x.type}:${x.name}`, JSON.stringify(x)]))

  for (const entry of SANDWICH_DEMO_ABI) {
    const key = `${entry.type}:${entry.name}`
    assert.ok(compiled.has(key), `${key} is not in the compiled artifact`)
    assert.equal(JSON.stringify(entry), compiled.get(key), `${key} differs from the compiled artifact`)
  }

  // Every function the panel calls must be present; the reverse is not required.
  const required = ['phase', 'sandwich', 'batch', 'otterSwapBlocked', 'otterSwapRevert', 'victimBatchId',
    'victimSize', 'botSize', 'seedLiquidity', 'owner', 'settleEligibleAt', 'seedPlainPools', 'runVanillaAttack',
    'attemptOtterSwap', 'joinBatch', 'settleBatch']
  const names = new Set(SANDWICH_DEMO_ABI.filter(x => x.type === 'function').map(x => x.name))
  for (const name of required) assert.ok(names.has(name), `missing ${name}`)

  const events = new Set(SANDWICH_DEMO_ABI.filter(x => x.type === 'event').map(x => x.name))
  for (const name of ['PlainPoolsSeeded', 'VanillaAttackMeasured', 'OtterSwapRejected', 'BatchJoined', 'BatchSettled']) {
    assert.ok(events.has(name), `missing event ${name}`)
  }
})
