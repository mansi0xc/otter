import React from 'react'
import { buildAttribution } from '@/protocol/attribution'
import { DatasetLabel } from './DatasetLabel'
import receiptJson from '../../../fixtures/receipt.json'
import styles from './OpeningAttribution.module.css'

/// Read-only. No wallet, no RPC: the receipt is a committed fixture, so this page
/// renders the same thing on every machine.
///
/// The surplus is displayed in the OUTPUT asset's units. The demo pool is an
/// 18-decimal pair, but hardcoding 1e18 here would misreport any other pair, so
/// the decimals come from the demo config and fall back to 18 only when the page
/// is rendered without one.
const DEFAULT_DECIMALS = 18

export function OpeningAttribution({ decimals = DEFAULT_DECIMALS }: { decimals?: number }) {
  const a = buildAttribution(receiptJson as never)
  const unit = 10n ** BigInt(decimals)
  const human = (raw: string) => {
    const n = Number((BigInt(raw) * 10_000n) / unit) / 10_000
    return n === 0 ? '0' : n < 0.0001 ? '<0.0001' : n.toFixed(4).replace(/0+$/, '').replace(/\.$/, '')
  }

  return (
    <div className={styles.wrap}>
      <header className={styles.head}>
        <DatasetLabel kind="fixture" />
        <h3 className={styles.title}>Who got this epoch&rsquo;s surplus</h3>
        <p className={styles.lede}>
          A batch auction reports a clearing price. This is the part it usually leaves out:
          the value the batch created, and which liquidity providers shared it.
        </p>
      </header>

      <div className={styles.summary}>
        <div className={styles.stat}>
          <span className={styles.statN}>{human(a.surplus)}</span>
          <span className={styles.statL}>
            surplus this epoch, in output-token units ({decimals} decimals)
          </span>
        </div>
        <div className={styles.stat}>
          <span className={`${styles.statN} ${styles.statQuiet}`}>{a.totalWeight}</span>
          <span className={styles.statL}>total opening weight (denominator)</span>
        </div>
      </div>

      <table className={styles.table}>
        <thead>
          <tr>
            <th scope="col">Opening position</th>
            <th scope="col">Owner</th>
            <th scope="col">Weight</th>
            <th scope="col">Share</th>
            <th scope="col">Surplus</th>
            <th scope="col">Status</th>
          </tr>
        </thead>
        <tbody>
          {a.positions.map(p => (
            <tr key={p.id}>
              <td>#{p.id}</td>
              <td className={styles.mono}>{p.owner}</td>
              <td className={styles.mono}>{p.weight}</td>
              <td className={styles.mono}>
                {(Number(BigInt(p.weight)) / Number(BigInt(a.totalWeight)) * 100).toFixed(1)}%
              </td>
              <td className={styles.mono}>{p.amount}</td>
              <td>{p.exited ? <span className={styles.exited}>exited, claim kept</span> : 'holding'}</td>
            </tr>
          ))}
          {/* The case a reader will ask about, stated explicitly rather than left
              to inference: someone who deposits after the epoch opened. */}
          <tr className={styles.later}>
            <td>—</td>
            <td className={styles.mono}>later LP</td>
            <td className={styles.mono}>{a.laterLp.weight}</td>
            <td className={styles.mono}>0.0%</td>
            <td className={styles.mono}>{a.laterLp.amount}</td>
            <td>{a.laterLp.note}</td>
          </tr>
        </tbody>
      </table>

      <p className={styles.dust}>
        Per-position rounding leaves <code>{a.dust}</code> wei, credited to a fixed community
        recipient. The three shares plus that remainder equal the surplus exactly — no value is
        created or dropped by the split.
      </p>

      <div className={styles.qualify}>
        <p><strong>{a.note}.</strong> The verifier accepted this outcome as feasible; it did not
        prove it canonical. The solver&rsquo;s discretion band for this epoch is published in the
        receipt.</p>

        {/* Co-locate the three datasets. The surplus above, the band below, and the
            demo's dust are different batches, and stating them apart is how a reader
            ends up quoting one as another. */}
        <p><strong>Which batch these numbers come from.</strong></p>
        <ul className={styles.sources}>
          <li>
            <strong>Six-order solver fixture</strong> — the surplus above
            (<code>{a.surplus}</code> wei) and the payment band are both from this one
            batch, committed as <code>fixtures/receipt.json</code>.
            {a.band && (
              <>
                {' '}The verifier would have accepted any total payout in{' '}
                <code>{a.band.low}</code>–<code>{a.band.high}</code> wei, a band of{' '}
                <code>{a.band.scientific}</code> wei (<code>{a.band.band}</code>), about
                5.7% of the submitted payout. <em>{a.band.label}</em>
              </>
            )}
          </li>
          <li>
            <strong>On-chain two-order demo</strong> — a single dominant seller with no VCG
            competition, so its surplus is structural dust (6 wei), not the figure above.
          </li>
          <li>
            <strong>{a.rosterQualification}</strong> The roster shown above is a diagram chosen to
            include an owner who exited after the epoch opened; the demo epoch did not capture a
            live LP snapshot.
          </li>
        </ul>
      </div>
    </div>
  )
}
