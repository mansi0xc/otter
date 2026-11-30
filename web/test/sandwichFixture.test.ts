import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { SANDWICH, parseSandwich } from '../src/data/sandwich.ts'

/// `src/data/sandwich.ts` inlines `harness/results/sandwich.json` by hand. That is
/// the kind of copy that silently drifts from the measurement it claims to show,
/// so every number the hero displays is re-derived from the artifact here.
const artifact = JSON.parse(readFileSync(
  new URL('../../harness/results/sandwich.json', import.meta.url), 'utf8')) as Record<string, string> & {
    realistic: { bps: number; victimOut: string; searcherProfit: string; searcherCapital: string }[]
  }

const WAD = 10n ** 18n
const toEther = (wei: bigint) => Number((wei * 10_000n) / WAD) / 10_000
const ether = (s: string) => toEther(BigInt(s))

test('the inlined fixture matches the harness artifact', () => {
  assert.equal(SANDWICH.fairOutEther, ether(artifact.fairOut))
  assert.equal(SANDWICH.sandwichedOutEther, ether(artifact.sandwichedOut))
  assert.equal(SANDWICH.otterOutEther, ether(artifact.otterOut))
  assert.equal(SANDWICH.victimSizeEther, ether(artifact.victimSize))
  assert.equal(SANDWICH.searcherProfitEther, ether(artifact.searcherProfit))
})

test('the slippage-protected cases match the artifact row for row', () => {
  assert.equal(SANDWICH.slippageProtected.length, artifact.realistic.length)
  for (const [i, row] of artifact.realistic.entries()) {
    const parsed = SANDWICH.slippageProtected[i]
    assert.equal(parsed.bps, row.bps)
    assert.equal(parsed.victimOutEther, ether(row.victimOut))
    assert.equal(parsed.searcherProfitEther, ether(row.searcherProfit))
    assert.equal(parsed.searcherCapitalEther, ether(row.searcherCapital))
  }
})

test('the headline claim is true of the fixture, not merely asserted', () => {
  assert.equal(SANDWICH.otterBeatsEveryProtectedPrice, true)
  for (const c of SANDWICH.slippageProtected) {
    assert.ok(SANDWICH.otterOutEther > c.victimOutEther,
      `Otter must beat the ${c.bps}bps protected price`)
    assert.ok(c.victimLossPct > 0, 'a protected sandwich still costs the victim something')
  }
  assert.ok(SANDWICH.otterOutEther > SANDWICH.fairOutEther,
    'Otter must beat a lone unattacked swap for this batch')
})

test('the caveat numbers are the ones rendered', () => {
  // The hero prints victimLossPct as "the share a searcher extracts", and the
  // Otter delta as "versus an unattacked swap". Both must match the artifact.
  const lossPct = Number((BigInt(artifact.victimLoss) * 1000n) / BigInt(artifact.victimSize)) / 10
  assert.equal(SANDWICH.victimLossPct, lossPct)
  const deltaPct = Number(((BigInt(artifact.otterOut) - BigInt(artifact.fairOut)) * 1000n) / BigInt(artifact.fairOut)) / 10
  assert.equal(SANDWICH.otterVersusFairPct, deltaPct)
})

test('protected losses shrink as the tolerance tightens', () => {
  // A wider tolerance lets the searcher push further, so extraction cannot fall.
  const rows = [...SANDWICH.slippageProtected].sort((a, b) => a.bps - b.bps)
  for (let i = 1; i < rows.length; i++) {
    assert.ok(rows[i].victimLossPct >= rows[i - 1].victimLossPct,
      `a wider tolerance must not reduce extraction (${rows[i - 1].bps} -> ${rows[i].bps})`)
  }
})

test('parsing is pure and repeatable', () => {
  assert.deepEqual(parseSandwich(), parseSandwich())
})
