import React from 'react'
import { useSandwichDemo } from '@/hooks/useSandwichDemo'
import { explorer } from '@/protocol/sandwichDemo'
import styles from './SandwichDemoPanel.module.css'

const WAD = 10n ** 18n
/// Readable decimals, not a claim of precision: these are measured token
/// balances, and every one of them is linked to its transaction on Etherscan.
const toUnits = (v: bigint) => Number((v * 10_000n) / WAD) / 10_000
const pct = (part: bigint, whole: bigint) => whole === 0n ? '0.0' : (Number((part * 10_000n) / whole) / 100).toFixed(1)

export function SandwichDemoPanel() {
  const demo = useSandwichDemo()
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
            The same victim order, the same liquidity, the same price — twice. One plain Uniswap v4 pool,
            one Otter pool. Every number below is read from token balances and links to its transaction.
          </p>
        </div>
        <span className={styles.phase}>{demo.phaseLabel ?? 'Reading…'}</span>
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
          {state.phase >= 4 && (
            <div className={`${styles.row} ${styles.rowGood}`}>
              <span className={styles.rowLabel}>Otter batch · settled</span>
              <span className={styles.rowValue}>{toUnits(state.batch.victimOut)}</span>
            </div>
          )}
          <p className={styles.caption}>
            Victim received {pct(state.sandwich.victimLoss, state.sandwich.fairOut)}% less on the plain pool when
            sandwiched. Output is in the pool's currency1.
          </p>
        </div>
      )}

      {state && state.phase >= 3 && (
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
            incentives remain open; the batch's {toUnits(state.batch.burn)} currency1 residual to LPs is
            one seller's rounding and allowance residue, not the pivot surplus a competitive batch produces.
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
