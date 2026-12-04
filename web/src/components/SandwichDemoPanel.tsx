import React from 'react'
import { useSandwichDemo } from '@/hooks/useSandwichDemo'
import { explorer } from '@/protocol/sandwichDemo'
import { DatasetLabel } from './DatasetLabel'
import styles from './SandwichDemoPanel.module.css'

/// Readable decimals, not a claim of precision: these are measured token
/// balances, and every one of them is linked to its transaction on Etherscan.
const pct = (part: bigint, whole: bigint) => whole === 0n ? '0.0' : (Number((part * 10_000n) / whole) / 100).toFixed(1)

/// Scale a raw amount by the asset's own decimals.
/// @dev The demo manifest accepts assets with 0–36 decimals, so a hardcoded 1e18
/// would misreport a 6-decimal pair by twelve orders of magnitude. Every displayed
/// number goes through this with `assets[1].decimals`, the output currency.
function scale(raw: bigint, decimals: number): number {
  const unit = 10n ** BigInt(decimals)
  return Number((raw * 10_000n) / unit) / 10_000
}

export function SandwichDemoPanel() {
  const demo = useSandwichDemo()
  // The output currency is assets[1]; all reported amounts are in its raw units.
  const outDecimals = demo.config?.assets[1].decimals ?? 18
  const toUnits = (v: bigint) => scale(v, outDecimals)
  const { state } = demo

  if (!demo.configured) {
    return (
      <div className={styles.wrap}>
        <div className={styles.unconfigured}>
          <strong>Not configured yet</strong>
          <p>{demo.configError}</p>
          <p>
            The contract and its tests live in <code>contracts/src/OtterSandwichDemo.sol</code>{' '}and{' '}
            <code>contracts/test/OtterSandwichDemo.t.sol</code>. Deploy it with{' '}
            <code>script/DeploySandwichDemo.s.sol</code>, then fill in{' '}
            <code>web/src/config/sandwichDemo.json</code>. It is configured separately from the wallet
            manifest on purpose: the demo only moves its own pre-funded float, so it does not need the
            reviewed-deployment gate that protects user funds.
          </p>
        </div>
      </div>
    )
  }

  return (
    <div className={styles.wrap}>
      <header className={styles.head}>
        <div>
          <h3 className={styles.title}>The sandwich, measured on-chain</h3>
          <p className={styles.lede}>
            The same victim order at the Otter pool's own price, against matching full-range liquidity.
            One plain Uniswap v4 pool, one Otter pool. The seeded liquidity is configured, not read back
            from the Otter pool — see the note below. Every displayed number is a measured token balance
            and links to its transaction.
          </p>
        </div>
        <div className={styles.headRight}>
          <span className={styles.phase}>{demo.phaseLabel ?? 'Reading…'}</span>
          <DatasetLabel kind="onchain" />
        </div>
      </header>

      {/* ── steps ── */}
      <ol className={styles.steps}>
        <Step n={1} active={state?.phase === 0} done={(state?.phase ?? 0) > 0}
          label="Seed two plain pools" onClick={() => demo.run('seed')}
          disabled={demo.busy || state?.phase !== 0} />
        <Step n={2} active={state?.phase === 1} done={(state?.phase ?? 0) > 1}
          label="Run the sandwich" onClick={() => demo.run('attack')}
          disabled={demo.busy || state?.phase !== 1} />
        <Step n={3} active={state?.phase === 2} done={(state?.phase ?? 0) > 2}
          label="Send it straight to Otter" onClick={() => demo.run('refuse')}
          disabled={demo.busy || state?.phase !== 2} />
        <Step n={4} active={state?.phase === 2} done={(state?.phase ?? 0) > 2}
          label="Join the batch" onClick={() => demo.run('join')}
          disabled={demo.busy || state?.phase !== 2} />
        <Step n={5} active={state?.phase === 3} done={(state?.phase ?? 0) > 3}
          label="Settle the batch" onClick={() => demo.run('settle')}
          disabled={demo.busy || state?.phase !== 3 || (state?.timestamp ?? 0n) < (state?.settleAt ?? 0n)} />
        {/* Recovery is always available while joined. A third party can legitimately
            settle or expire this public epoch, and without this the demo would be
            stuck with no way forward. */}
        <Step n={6} active={false} done={(state?.phase ?? 0) > 3}
          label="Adopt external outcome" onClick={() => demo.run('recover')}
          disabled={demo.busy || state?.phase !== 3} />
      </ol>

      {/* ── results ── */}
      {state && state.phase >= 2 && (
        <div className={styles.results}>
          <div className={styles.row}>
            <span className={styles.rowLabel}>Plain pool · unattacked</span>
            <span className={styles.rowValue}>{toUnits(state.sandwich.fairOut)}</span>
          </div>
          <div className={`${styles.row} ${styles.rowBad}`}>
            <span className={styles.rowLabel}>Plain pool · sandwiched</span>
            <span className={styles.rowValue}>{toUnits(state.sandwich.sandwichedOut)}</span>
          </div>
          {state.phase >= 4 && !state.batch.expired && (
            <div className={`${styles.row} ${styles.rowGood}`}>
              <span className={styles.rowLabel}>Otter batch · settled</span>
              <span className={styles.rowValue}>{toUnits(state.batch.victimOut)}</span>
            </div>
          )}
          {state.phase >= 4 && state.batch.expired && (
            <div className={`${styles.row} ${styles.rowBad}`}>
              <span className={styles.rowLabel}>Epoch expired · budgets refunded</span>
              <span className={styles.rowValue}>no settlement price</span>
            </div>
          )}
          <p className={styles.caption}>
            Victim received {pct(state.sandwich.victimLoss, state.sandwich.fairOut)}% less on the plain pool when
            sandwiched. Output is in the pool's currency1.
          </p>
        </div>
      )}

      {/* Evidence, not decoration. Gated on the flag the contract sets only after
          verifying the revert was `OtterHook.BatchOnly`, never on the phase — a
          joined batch without the refusal step must not claim it happened. */}
      {state && state.otterSwapBlocked && (
        <div className={styles.blocked}>
          <span className={styles.badge}>Hook rejected</span>
          <p>
            The identical victim order sent straight at the Otter pool reverted, recorded on-chain:
            the hook required <code>sender == settlement</code>. This was the hook's check, not an
            app-level guard.
          </p>
        </div>
      )}

      {state && state.phase >= 4 && (
        <div className={styles.footnote}>
          <p>
            <strong>What this does and does not show.</strong> The structural claim is demonstrated: no ordinary
            caller can swap in an Otter pool, so there is no individual order to front-run or back-run.
            The batch then clears this trade at the pre-batch spot inside the augmented curve.
          </p>
          <p>
            The economic claim is not established here. The plain-pool attack is the <em>unlimited-slippage</em>
            case — a victim who would accept any price — so this is the upper bound on extraction, not what a
            sandwich nets against a wallet enforcing a tolerance. Canonical on-chain allocation and integer
            incentives remain open; the batch&rsquo;s residual to LPs is{' '}
            {/* The raw value, not a rounded one: 6 wei rounds to 0.0000 in token
                units, and a reader is owed the actual number. */}
            <strong>{state.batch.burn.toString()} wei</strong>{' '}
            (structural dust) — one seller&rsquo;s rounding and allowance residue, not the pivot
            surplus a competitive batch produces.
          </p>
        </div>
      )}

      {/* ── status ── */}
      {demo.readError && <p role="status" className={styles.error}>{demo.readError}</p>}
      {demo.error && <p role="alert" className={styles.error}>{demo.error}</p>}
      {demo.stage && <p role="status" className={styles.status}>{demo.stage}</p>}
      {demo.hash && (
        <a className={styles.tx} href={explorer('tx', demo.hash)} target="_blank" rel="noopener noreferrer">
          Inspect transaction ↗
        </a>
      )}
      {!demo.isOwner && demo.connected && state && (
        <p className={styles.status}>Only the demo owner ({state.owner}) can advance the flow. The results are readable by anyone.</p>
      )}
      {!demo.connected && <p className={styles.status}>Connect the demo owner's wallet on Ethereum Sepolia to run it.</p>}
      <p className={styles.address}>
        Demo contract <a href={explorer('address', demo.config!.address)} target="_blank" rel="noopener noreferrer">{demo.config!.address} ↗</a>
      </p>
    </div>
  )
}

function Step({ n, label, active, done, disabled, onClick }: {
  n: number; label: string; active: boolean; done: boolean; disabled: boolean; onClick: () => void
}) {
  return (
    <li className={`${styles.step} ${active ? styles.stepActive : ''} ${done ? styles.stepDone : ''}`}>
      <span className={styles.stepN}>{done ? '✓' : n}</span>
      <button className="btn btn-sm" onClick={onClick} disabled={disabled}>{label}</button>
    </li>
  )
}
