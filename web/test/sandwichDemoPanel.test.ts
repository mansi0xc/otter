import { test } from 'node:test'
import assert from 'node:assert/strict'

/// Node strips TypeScript but not JSX, so the panel is rendered by the Vite build
/// (`npm run build`) and its unconfigured copy is asserted here on the source.
/// This keeps the offline suite dependency-free while still checking that the
/// branch a visitor actually sees explains itself rather than rendering empty.
const source = await import('node:fs').then(fs => fs.readFileSync(
  new URL('../src/components/SandwichDemoPanel.tsx', import.meta.url), 'utf8'))

test('the unconfigured panel explains what to deploy and what to fill in', () => {
  assert.match(source, /Not configured yet/, 'must say so plainly')
  // The reason itself is owned by the parser and rendered from configError, so
  // this asserts the panel renders it rather than duplicating the string.
  assert.match(source, /\{demo\.configError\}/, 'must render the parser\'s reason')
  assert.match(source, /OtterSandwichDemo\.sol/, 'must name the contract to deploy')
  assert.match(source, /DeploySandwichDemo\.s\.sol/, 'must name the deploy script')
  assert.match(source, /web\/src\/config\/sandwichDemo\.json/, 'must name the file to fill in')
  assert.match(source, /configured separately from the wallet\s+manifest/i,
    'must explain why it is not behind the wallet gate')
  // Adjacent JSX elements collapse their whitespace; a missing separator reads as
  // a typo ("andcontracts/..."). The explicit {' '} is what prevents that.
  assert.match(source, /<\/code>\{' '\}and\{' '\}/, 'inline code must be space-separated')
  assert.match(source, /<\/code>\. Deploy it with\{' '\}/, 'inline code must be space-separated')
})

test('the unconfigured branch offers no actions', () => {
  // Guard: the early return must not fall through to the stepper, which would
  // otherwise render disabled buttons as if a demo existed.
  const unconfigured = source.slice(source.indexOf('if (!demo.configured)'), source.indexOf('return (\n    <div className={styles.wrap}>'))
  assert.ok(unconfigured.length > 0, 'unconfigured branch must exist')
  assert.doesNotMatch(unconfigured, /<Step|onClick=|demo\.run\(/, 'no actions before configuration')
})

test('reporting never claims more than the demo measured', () => {
  // The two claims that would be dishonest to drop are stated in the panel and
  // must not be edited away: the attack is the unlimited-slippage case, and the
  // batch residual is not competitive pivot surplus.
  assert.match(source, /unlimited-slippage/i)
  // Whitespace- and JSX-tolerant: the sentences wrap across lines and may carry
  // interpolations, so match the claim rather than its exact formatting.
  assert.match(source, /not the pivot\s+surplus a competitive batch produces/i)
  assert.match(source, /Canonical on-chain allocation and integer[\s\S]{0,40}incentives remain open/i)
})
