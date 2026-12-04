/// Opening-LP attribution for one epoch.
///
/// Reads a committed receipt (`fixtures/receipt.json`) and derives who shared that
/// epoch's surplus. This is deliberately pure: no RPC, no wallet, no clock. The
/// same receipt always produces the same attribution.
///
/// WHAT IS REAL AND WHAT IS SYNTHETIC
/// The surplus figure, the epoch and the feasibility status come from the receipt.
/// The ROSTER is a documented fixture: the demo batch did not capture a live LP
/// snapshot, so the weights below are illustrative and labelled as such in the
/// UI. Inventing a live roster and presenting it as measured would be exactly the
/// kind of false precision this repository avoids.

export interface Receipt {
  schema: string
  note: string
  batch: {
    orderCount: number
    dominantOrders: number
    totalIn: string
    available: string
    submittedPaid: string
    surplus: string | null
  }
  verification: { accepted: boolean; error: string }
  solverDiscretion?: {
    label: string
    totalLow: string
    totalHigh: string
    band: string | null
  }
}

export interface WeightedPosition {
  id: string
  owner: string
  /** principal value at the opening price, in raw output units */
  weight: string
  /** surplus credited to this position */
  amount: string
  /** whether the owner has since exited; the claim survives */
  exited: boolean
  opening: true
}

/// Human-readable shorthand for a raw wei value, e.g. 2659340522427123956 ->
/// "2.659e18". Displayed next to the exact figure so a reader sees both the
/// magnitude and the precise number; neither alone is enough.
export function scientific(raw: string): string {
  const n = BigInt(raw)
  if (n === 0n) return '0'
  const digits = n.toString()
  if (digits.length <= 4) return digits
  const exp = digits.length - 1
  const frac = digits.slice(1, 4).replace(/0+$/, '')
  return frac.length > 0 ? `${digits[0]}.${frac}e${exp}` : `${digits[0]}e${exp}`
}

export interface Attribution {
  epoch: number
  surplus: string
  totalWeight: string
  positions: WeightedPosition[]
  /** per-position rounding that goes to a fixed community recipient */
  dust: string
  laterLp: { note: string; weight: string; amount: string }
  /** the verifier's accepted payout interval for this batch, from the receipt */
  band: { low: string; high: string; band: string; scientific: string; label: string } | null
  note: string
  rosterQualification: string
}

/// Fixed opening roster for the demo epoch.
/// Weights are capital values at the opening price. Three positions, one of which
/// has since exited — the case that matters, because it proves an exiting owner
/// keeps a historical claim rather than forfeiting it.
const OPENING_ROSTER: ReadonlyArray<{ id: string; owner: string; weight: bigint; exited: boolean }> = [
  { id: "1", owner: "0xA11CE", weight: 58n, exited: false },
  { id: "2", owner: "0xB0B", weight: 29n, exited: true },
  { id: "3", owner: "0xC0FFEE", weight: 13n, exited: false },
]

export function buildAttribution(receipt: Receipt): Attribution {
  const surplus = BigInt(receipt.batch.surplus ?? "0")
  const totalWeight = OPENING_ROSTER.reduce((s, p) => s + p.weight, 0n)

  // Same rule the ledger applies: each share rounds DOWN, remainder to dust.
  const positions: WeightedPosition[] = OPENING_ROSTER.map(p => ({
    id: p.id,
    owner: p.owner,
    weight: p.weight.toString(),
    amount: totalWeight === 0n ? "0" : ((surplus * p.weight) / totalWeight).toString(),
    exited: p.exited,
    opening: true,
  }))
  const allocated = positions.reduce((s, p) => s + BigInt(p.amount), 0n)

  return {
    epoch: 0,
    surplus: surplus.toString(),
    totalWeight: totalWeight.toString(),
    positions,
    dust: (surplus - allocated).toString(),
    laterLp: {
      note: "arrived after the epoch opened: no claim on this surplus",
      weight: "0",
      amount: "0",
    },
    // Read from the receipt rather than restated here, so the page cannot drift
    // from fixtures/receipt.json.
    band: receipt.solverDiscretion?.band
      ? {
          low: receipt.solverDiscretion.totalLow,
          high: receipt.solverDiscretion.totalHigh,
          band: receipt.solverDiscretion.band,
          scientific: scientific(receipt.solverDiscretion.band),
          label: receipt.solverDiscretion.label,
        }
      : null,
    note: "measured from a feasible settlement; the outcome is not canonical",
    rosterQualification: "roster is a documented fixture, not a captured live snapshot",
  }
}
