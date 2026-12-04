import React from 'react'
import styles from './DatasetLabel.module.css'

/// Which measurement is on screen.
///
/// The repository contains three different datasets and they are not
/// interchangeable. Quoting a number without saying which one it came from is how
/// this kind of work goes wrong, so every surface that shows a price carries one of
/// these. The three definitions live in `docs/UNIQUE.md`.
///
/// The link is absolute because `docs/` is not served by the built app: a relative
/// `/docs/UNIQUE.md` would 404. The base comes from the repository's origin remote
/// (`github.com/mansi0xc/otter`), so it stays correct for the public repo.
export type DatasetKind = 'ceiling' | 'onchain' | 'fixture'

const LABELS: Record<DatasetKind, { title: string; detail: string; tone: 'alarm' | 'flow' | 'neutral' }> = {
  ceiling: {
    title: 'Ceiling harness',
    detail: 'unlimited-slippage victim, 100× attacker — an upper bound, not the expected loss',
    tone: 'alarm',
  },
  onchain: {
    title: 'On-chain two-order demo',
    detail: '5× attacker, one dominant seller — the batch a judge actually runs',
    tone: 'flow',
  },
  fixture: {
    title: 'Six-order solver fixture',
    detail: 'real reservation values — 5.7% payment band',
    tone: 'neutral',
  },
}

export function DatasetLabel({ kind, className }: { kind: DatasetKind; className?: string }) {
  const label = LABELS[kind]
  return (
    <div className={`${styles.wrap} ${styles[label.tone]} ${className ?? ''}`}>
      <span className={styles.badge}>{label.title}</span>
      <span className={styles.detail}>{label.detail}</span>
      <a className={styles.link} href="https://github.com/mansi0xc/otter/blob/main/docs/UNIQUE.md" target="_blank" rel="noopener noreferrer">
        which dataset? ↗
      </a>
    </div>
  )
}
