import { useEffect, useMemo, useState } from 'react'
import { Link, NavLink, useParams, Navigate } from 'react-router-dom'
import styles from './Docs.module.css'

/// The field guide renders the repository's own markdown rather than restating it,
/// so a claim can only be wrong in one place.
import uniqueSrc from '../../../docs/UNIQUE.md?raw'
import receiptSrc from '../../../docs/SURPLUS_RECEIPT.md?raw'
import oneSidedSrc from '../../../docs/ONE_SIDED_CANONICAL.md?raw'
import impossibilitySrc from '../../../docs/IMPOSSIBILITY.md?raw'
import roadmapSrc from '../../../docs/ROADMAP.md?raw'
import deploymentSrc from '../../../deployment.md?raw'

const OVERVIEW = `# Overview

Otter is a research prototype: a batch auction implemented as a Uniswap v4 hook,
with an off-chain solver and an on-chain verifier. It is a reading of one paper,
built far enough to measure what the paper's claims depend on.

## The mechanism in four sentences

Orders for the same pool are collected during a fixed window instead of being
executed one at a time. When the window closes, the solver chooses an allocation
and a set of payments, and the verifier accepts or rejects the whole batch. The
surplus, the difference between what traders paid and what the curve requires, is
credited to the liquidity that was present when the epoch opened. Liquidity that
arrives later has no claim on it.

## What this build enforces

- **Structural gate.** An ordinary caller cannot swap in a registered Otter pool.
  The hook reverts with \`BatchOnly\`. This is measured on chain.
- **Feasibility.** A submitted allocation is checked against the curve and the
  orders' reservation values. Acceptance means feasible, not canonical.
- **Bounded discretion.** For a given allocation the verifier accepts a range of
  pro-rata payments. The width of that range is the solver's discretion, and it is
  recorded in the receipt.
- **Opening attribution.** Reward weights are captured at epoch open, so an LP that
  arrives after the batch cannot claim its surplus.

## What it does not enforce

Canonical payments, the paper's joint trader and LP incentive guarantees, and the
integer-arithmetic questions raised by discrete orders all remain open. A
one-sided canonical verifier was attempted and stopped at a documented mismatch.

## How to read this

The three datasets are not interchangeable. The receipt is the measurement, not a
certificate. The scoped impossibility argument says exactly what it covers.
`

const MECHANISM = `# Mechanism

## The batch window

Each pool has a current epoch. \`submit\` escrows an order and admits it to the
open batch. The batch has a \`closesAt\` (the window) and an \`executeUntil\` (the
execution deadline). A new epoch cannot open until the previous one is terminal,
so two batches cannot interleave.

## Why a batch removes the sandwich

A sandwich needs a transaction it can order against: buy ahead of the victim, let
the victim move the price, sell behind it. A batch has no individual order to
front-run, so the attack has no purchase. This is not detection. The primitive the
attack requires is absent.

## The two-sided case

With orders on both sides the batch clears at a single price, and the difference
between collected input and required output is surplus. The solver decides how
much of that surplus each trader pays back; the verifier bounds the choice.

## The one-sided case

With orders on one side only the batch trades against the pool's own liquidity.
The marginal order sets the price, and the surplus is the difference between the
curve's requirement and what was charged. This is where the solver's discretion is
widest, and where the one-sided verifier attempt stopped.

## Discreteness

Orders are integer amounts, and a dust fill can make a payment interval empty.
That is one of the three classes where an integer reproduction of the float
solver disagreed.
`

const SETTLEMENT = `# Settlement

## Who may settle

Settlement is permissioned for a short exclusivity window after the batch closes,
and permissionless afterwards. The window lets a designated solver act first; it
does not make settlement depend on that solver, because anyone can settle once the
window elapses. If nobody settles, the epoch expires and every order becomes
refundable through the stored-order path.

## What accepted means

The verifier checks that the proposed allocation and payments are consistent with
the curve, the orders' reservation values, and the opening snapshot. That is a
feasibility statement. It does not assert the solver picked the canonical outcome.

## Payments

For a fixed allocation the accepted payment per order is an interval, bounded
below by the order's reservation value and above by the curve's marginal
requirement. The verifier accepts any set of payments inside it, pro rata to the
allocation. The receipt records both bounds per order.

## Recovery

Every submitted order is stored, so a trader can recover it independently of the
solver. After the execution deadline the order can be refunded without the batch
being settled at all.
`

const PAGES = [
  { slug: '', title: 'Field guide', group: 'Start', source: OVERVIEW },
  { slug: 'overview', title: 'Overview', group: 'Start', source: OVERVIEW },
  { slug: 'mechanism', title: 'Mechanism', group: 'How it works', source: MECHANISM },
  { slug: 'settlement', title: 'Settlement', group: 'How it works', source: SETTLEMENT },
  { slug: 'receipt', title: 'Surplus receipt', group: 'How it works', source: receiptSrc },
  { slug: 'unique', title: 'Datasets', group: 'Evidence', source: uniqueSrc },
  { slug: 'one-sided', title: 'One-sided canonical', group: 'Evidence', source: oneSidedSrc },
  { slug: 'impossibility', title: 'Impossibility', group: 'Evidence', source: impossibilitySrc },
  { slug: 'roadmap', title: 'Roadmap', group: 'Project', source: roadmapSrc },
  { slug: 'deployment', title: 'Deployment', group: 'Project', source: deploymentSrc },
] as const

/// Small markdown renderer. The repo's docs use headings, prose, lists, code
/// fences and tables; rendering that subset keeps the output faithful without a
/// full pipeline.
function renderMarkdown(src: string): string {
  const escape = (s: string) =>
    s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')

  const inline = (s: string) =>
    escape(s)
      .replace(/`([^`]+)`/g, '<code>$1</code>')
      .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
      .replace(/\[([^\]]+)\]\(([^)]+)\)/g, (_m, text, href) => {
        const external = /^https?:/.test(href)
        const attrs = external ? ' target="_blank" rel="noopener noreferrer"' : ''
        return `<a href="${href}"${attrs}>${text}</a>`
      })

  const lines = src.split('\n')
  const out: string[] = []
  let i = 0
  let inList = false

  const closeList = () => { if (inList) { out.push('</ul>'); inList = false } }

  while (i < lines.length) {
    const line = lines[i]

    if (line.startsWith('```')) {
      closeList()
      const body: string[] = []
      i++
      while (i < lines.length && !lines[i].startsWith('```')) { body.push(lines[i]); i++ }
      out.push(`<pre><code>${escape(body.join('\n'))}</code></pre>`)
      i++
      continue
    }

    if (/^\s*$/.test(line)) { closeList(); i++; continue }

    const h = line.match(/^(#{1,4})\s+(.*)$/)
    if (h) {
      closeList()
      const level = h[1].length
      const id = h[2].toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '')
      out.push(`<h${level} id="${id}">${inline(h[2])}</h${level}>`)
      i++
      continue
    }

    if (/^\|/.test(line)) {
      closeList()
      const head = line.split('|').slice(1, -1).map(c => c.trim())
      const rows: string[][] = []
      i += 2
      while (i < lines.length && /^\|/.test(lines[i])) {
        rows.push(lines[i].split('|').slice(1, -1).map(c => c.trim()))
        i++
      }
      out.push('<table><thead><tr>' + head.map(c => `<th>${inline(c)}</th>`).join('') + '</tr></thead><tbody>')
      for (const r of rows) out.push('<tr>' + r.map(c => `<td>${inline(c)}</td>`).join('') + '</tr>')
      out.push('</tbody></table>')
      continue
    }

    if (/^[-*]\s+/.test(line) || /^\d+\.\s+/.test(line)) {
      if (!inList) { out.push('<ul>'); inList = true }
      out.push(`<li>${inline(line.replace(/^([-*]|\d+\.)\s+/, ''))}</li>`)
      i++
      continue
    }

    closeList()
    const para: string[] = []
    while (
      i < lines.length &&
      !/^\s*$/.test(lines[i]) &&
      !/^[#>`|]/.test(lines[i]) &&
      !/^[-*]\s/.test(lines[i]) &&
      !/^\d+\.\s/.test(lines[i])
    ) { para.push(lines[i]); i++ }
    if (para.length) out.push(`<p>${inline(para.join(' '))}</p>`)
    else i++
  }

  closeList()
  return out.join('\n')
}

export function Docs() {
  const { slug } = useParams<{ slug?: string }>()
  const page = PAGES.find(p => p.slug === (slug ?? ''))
  const html = useMemo(() => (page ? renderMarkdown(page.source) : ''), [page])
  const [filter, setFilter] = useState('')

  useEffect(() => { window.scrollTo(0, 0) }, [slug])

  if (!page) return <Navigate to="/docs" replace />

  const groups = Array.from(new Set(PAGES.map(p => p.group)))
  const idx = PAGES.findIndex(p => p.slug === page.slug)
  const prev = PAGES[idx - 1]
  const next = PAGES[idx + 1]

  return (
    <div className={styles.shell}>
      <aside className={styles.side} aria-label="Guide contents">
        <input
          className={styles.search}
          value={filter}
          onChange={e => setFilter(e.target.value)}
          placeholder="Filter pages"
          aria-label="Filter pages"
        />
        <nav className={styles.nav}>
          {groups.map(g => {
            const items = PAGES.filter(
              p => p.group === g &&
                (!filter.trim() || p.title.toLowerCase().includes(filter.toLowerCase())),
            )
            if (items.length === 0) return null
            return (
              <div key={g} className={styles.group}>
                <span className={styles.groupName}>{g}</span>
                {items.map(p => (
                  <NavLink
                    key={p.slug || 'index'}
                    to={p.slug ? `/docs/${p.slug}` : '/docs'}
                    end={p.slug === ''}
                    className={({ isActive }) => `${styles.link} ${isActive ? styles.linkActive : ''}`}
                  >
                    {p.title}
                  </NavLink>
                ))}
              </div>
            )
          })}
        </nav>
      </aside>

      <article className={styles.doc}>
        <div className={styles.body} dangerouslySetInnerHTML={{ __html: html }} />
        <nav className={styles.pager} aria-label="Pagination">
          {prev ? (
            <Link to={prev.slug ? `/docs/${prev.slug}` : '/docs'} className={styles.pagerLink}>
              <span className={styles.pagerDir}>Previous</span>
              {prev.title}
            </Link>
          ) : <span />}
          {next && (
            <Link
              to={next.slug ? `/docs/${next.slug}` : '/docs'}
              className={`${styles.pagerLink} ${styles.pagerNext}`}
            >
              <span className={styles.pagerDir}>Next</span>
              {next.title}
            </Link>
          )}
        </nav>
      </article>
    </div>
  )
}
