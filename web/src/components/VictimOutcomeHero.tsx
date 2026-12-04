import React, { useEffect, useRef, useState } from 'react'
import { SANDWICH } from '@/data/sandwich'
import { DatasetLabel } from './DatasetLabel'
import styles from './VictimOutcomeHero.module.css'

/// The front door. A visitor's first ten seconds should be the claim being tested,
/// not five disclaimers — so this puts the measured comparison above the fold and
/// defers the caveats to a disclosure underneath.
///
/// Both numbers come from `harness/results/sandwich.json`, produced by
/// `SandwichHarness.t.sol` against real v4 pools. This is a historical fixture:
/// it replays a recorded measurement, it does not transact. The on-chain version
/// that does transact is the sandwich demo panel.

const BAR_MAX = Math.max(SANDWICH.fairOutEther, SANDWICH.otterOutEther)

const ROWS = [
  { key: 'fair', label: 'Nobody attacks', sub: 'what a lone swap pays', value: SANDWICH.fairOutEther, tone: 'neutral' },
  { key: 'sandwiched', label: 'Sandwiched', sub: `searcher takes ${SANDWICH.victimLossPct.toFixed(0)}% of the trade`, value: SANDWICH.sandwichedOutEther, tone: 'alarm' },
  { key: 'otter', label: 'In an Otter batch', sub: 'same order, cleared against the batch', value: SANDWICH.otterOutEther, tone: 'flow' },
] as const

export function VictimOutcomeHero({ onEnterSepolia }: { onEnterSepolia: () => void }) {
  const [revealed, setRevealed] = useState(false)
  const [showCaveats, setShowCaveats] = useState(false)
  const ref = useRef<HTMLDivElement>(null)

  // Bars grow once the block scrolls into view. Reduced-motion users get the
  // final state immediately: the numbers are the content, the motion is not.
  useEffect(() => {
    const el = ref.current
    if (!el) return
    if (window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) { setRevealed(true); return }
    const io = new IntersectionObserver(entries => {
      if (entries.some(e => e.isIntersecting)) { setRevealed(true); io.disconnect() }
    }, { threshold: 0.25 })
    io.observe(el)
    return () => io.disconnect()
  }, [])

  return (
    <section className={styles.hero} aria-labelledby="outcome-hero-title">
      <div className={styles.inner} ref={ref}>
        <div className={styles.head}>
          <span className={styles.eyebrow}>Measured, not modelled</span>
          <DatasetLabel kind="ceiling" />
          <h1 id="outcome-hero-title" className={styles.title}>
            One order. Three prices.
          </h1>
          <p className={styles.sub}>
            A 50 OTA sale against identical Uniswap v4 liquidity, priced three ways.
            The sandwiched victim and the Otter trader are the same wallet, the same
            size, the same moment.
          </p>
        </div>

        <div className={styles.grid}>
          <div className={styles.rows}>
            {ROWS.map((row, i) => (
              <div key={row.key} className={`${styles.row} ${styles[`row_${row.tone}`]}`}
                style={{ animationDelay: `${i * 110}ms` }}>
                <div className={styles.rowHead}>
                  <span className={styles.rowLabel}>{row.label}</span>
                  <span className={styles.rowSub}>{row.sub}</span>
                </div>
                <div className={styles.rowBarTrack}>
                  <div className={styles.rowBar}
                    style={{ width: revealed ? `${(row.value / BAR_MAX) * 100}%` : 0,
                      transitionDelay: `${i * 130}ms` }} />
                </div>
                <span className={styles.rowValue}>{row.value.toFixed(2)}</span>
              </div>
            ))}
          </div>

          <aside className={styles.side}>
            <div className={styles.sideStat}>
              <span className={styles.sideN}>{SANDWICH.victimLossPct.toFixed(0)}%</span>
              <span className={styles.sideL}>
            of the trade a searcher extracts on a plain pool — <strong>ceiling case</strong>, not the demo
          </span>
            </div>
            <div className={styles.sideStat}>
              <span className={`${styles.sideN} ${styles.sideNGood}`}>0</span>
              <span className={styles.sideL}>of it extractable inside a batch — there is no sequence to buy</span>
            </div>
            <button className="btn btn-primary" onClick={onEnterSepolia}>
              Run it against a real pool →
            </button>
            <span className={styles.sideNote}>Sepolia · testnet demo, owner-driven</span>
          </aside>
        </div>

        {/* The realistic case, which is the one that actually matters. */}
        <div className={styles.realistic}>
          <h2 className={styles.realisticTitle}>
            …and against a wallet that enforces a slippage tolerance
          </h2>
          <p className={styles.realisticBody}>
            The {SANDWICH.victimLossPct.toFixed(0)}% figure above is the <strong>ceiling</strong>: it
            requires a victim who would accept literally any price — a strawman, and the honest upper
            bound rather than the expected loss. The on-chain demo uses a 5× attacker and reports a
            different, smaller number. Push past a real wallet's tolerance
            and its transaction reverts, so there is nothing to back-run. At the tolerances wallets
            actually use, the attack is bounded by roughly that same tolerance:
          </p>
          <table className={styles.table}>
            <thead>
              <tr>
                <th scope="col">Tolerance</th>
                <th scope="col">Victim receives</th>
                <th scope="col">Loss vs unattacked</th>
                <th scope="col">Searcher profit</th>
              </tr>
            </thead>
            <tbody>
              {SANDWICH.slippageProtected.map(c => (
                <tr key={c.bps}>
                  <td>{(c.bps / 100).toFixed(1)}%</td>
                  <td>{c.victimOutEther.toFixed(2)}</td>
                  <td className={styles.cellBad}>−{c.victimLossPct.toFixed(2)}%</td>
                  <td>{c.searcherProfitEther.toFixed(4)}</td>
                </tr>
              ))}
              <tr className={styles.otterRow}>
                <td>Otter batch</td>
                <td>{SANDWICH.otterOutEther.toFixed(2)}</td>
                <td className={styles.cellGood}>+{SANDWICH.otterVersusFairPct.toFixed(1)}%</td>
                <td>0</td>
              </tr>
            </tbody>
          </table>
          {SANDWICH.otterBeatsEveryProtectedPrice && (
            <p className={styles.realisticNote}>
              Otter clears this order above the unattacked swap, and above every protected price.
              That is the mechanism working as designed for whatever fraction of a trade a batch's
              opposite side can absorb at spot — not an artefact of the comparison.
            </p>
          )}
        </div>

        <div className={styles.caveats}>
          <button className={styles.caveatToggle} onClick={() => setShowCaveats(v => !v)}
            aria-expanded={showCaveats}>
            <span className={styles.caveatChevron} aria-hidden="true">{showCaveats ? '▾' : '▸'}</span>
            What this does not show
          </button>
          {showCaveats && (
            <ul className={styles.caveatList}>
              <li>
                <strong>These numbers are a recorded fixture.</strong> They come from a Foundry
                harness against real local v4 pools, not from a live network transaction. The
                on-chain version is on the Sepolia pane.
              </li>
              <li>
                <strong>The plain pool is zero-fee</strong>, because Otter requires zero fees and the
                comparison holds that constant. Zero fee flatters the attacker — on a 0.30% pool the
                searcher pays fees on both legs and nets less. Both figures are upper bounds.
              </li>
              <li>
                <strong>This shows the structural gate, not the economic proof.</strong> Canonical
                on-chain allocation and the paper's integer incentive guarantees remain open
                research. The surplus shown is real, and its distribution is not yet proven fair.
              </li>
            </ul>
          )}
        </div>
      </div>
    </section>
  )
}
