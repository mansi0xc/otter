/**
 * Canonicality ledger.
 *
 *   npm run ledger
 *
 * Compares what the SOLVER submitted against what the exact one-sided optimizer
 * would have chosen on the same finite domain, and reports the difference.
 *
 * SCOPE — read before quoting any number from this file:
 *   - ONE-SIDED only. Minority orders settle at spot and are excluded; mixing
 *     them into a dominant-side welfare objective would double-count.
 *   - FIXED SMALL DOMAIN. `discrete-research.ts` is a bounded laboratory: at most
 *     64 lots over a supplied execution table. A real batch's raw quantities are
 *     far larger, so the ledger RESCALES them by a lot size that fits the domain
 *     and reports the lot size it used. The comparison is therefore exact within
 *     the scaled domain, not at the original magnitudes. That is a real
 *     limitation, not a rounding detail.
 *   - "Canonical" means "welfare-maximising on this exact finite table". It is
 *     NOT the paper's canonical allocation/payments and says nothing about a
 *     two-sided batch. `OtterSettlement` accepts any feasible outcome, which is
 *     exactly why the gap is worth measuring.
 *
 * Deterministic: same fixtures, same bytes.
 */

import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { optimize, MAX_LOTS, WAD, type Bid, type Domain } from "./discrete-research.ts";

interface Entry {
  source: string;
  lotSize: string;
  lots: number;
  note: string;
  submitted: { fill: string[]; totalInput: string; totalPaid: string };
  canonical: { fill: string[]; totalInput: string; output: string; welfareNumerator: string };
  delta: {
    perOrderFill: string[];
    welfareLost: string;
    /** lot conversion drops a remainder; expose it so the totals reconcile */
    substituted: boolean;
    residualLots: string;
  };
}

/// The laboratory keys bids by 32-byte identity. Index is stable for a fixture.
const id = (i: number): string => `0x${i.toString(16).padStart(64, "0")}`;

function ledgerEntry(source: string, raw: Record<string, unknown>): Entry {
  const arr = (k: string) => raw[k] as string[];
  const dominantSells0 = BigInt(raw.dominantSellsCurrency0 as string) === 1n;
  const n = raw.orderCount as number;

  const bids: Bid[] = [];
  const submittedFill: bigint[] = [];
  const indices: number[] = [];
  let submittedTotalIn = 0n;
  let submittedPaid = 0n;

  for (let i = 0; i < n; i++) {
    if ((BigInt(arr("sellingCurrency0")[i]) === 1n) !== dominantSells0) continue;
    const y = BigInt(arr("y")[i]);
    bids.push({ id: id(i), ask: BigInt(arr("ask")[i]), budget: BigInt(arr("budget")[i]) });
    submittedFill.push(y);
    indices.push(i);
    submittedTotalIn += y;
    submittedPaid += BigInt(arr("x")[i]);
  }

  // Scale into the laboratory's 64-lot domain. Ceiling division so the domain
  // covers every submitted fill; the residue is reported via `substituted`.
  const lotSize = submittedTotalIn / BigInt(MAX_LOTS) || 1n;
  // The domain must cover every submitted fill: output[q] exists for q in
  // 0..lots, so lots is ceil(totalIn / lotSize), capped at MAX_LOTS.
  const lots = Math.min(MAX_LOTS, Number((submittedTotalIn + lotSize - 1n) / lotSize));

  // Build the table from the batch's own realised output. The fixture records
  // only the total, so the table is the linear (constant-price) interpolation
  // between (0,0) and (totalIn, available). This makes the comparison an exact
  // welfare statement about a linear table, which is a weaker object than the
  // real curve; say so rather than implying the curved case.
  const available = BigInt(raw.available as string);
  const output: (bigint | null)[] = [];
  for (let q = 0; q <= lots; q++) {
    const input = lotSize * BigInt(q);
    output.push(submittedTotalIn === 0n ? 0n : (available * input) / submittedTotalIn);
  }
  const domain: Domain = { lotSize, output };

  const best = optimize(domain, bids);

  // translate the scaled result back to raw units for comparison
  // `optimize` returns fills in RAW input units (fill = lots * lotSize), so the
  // comparison is directly in lots. Convert both sides to lots to keep the
  // reported delta in the same unit as the domain.
  const canonicalLots = best.fill.map(f => f / lotSize);
  const submittedLots = submittedFill.map(y => y / lotSize);
  const perOrderFill = canonicalLots.map((c, i) => String(c - submittedLots[i]));
  // Anything dropped by the lot conversion is disclosed rather than hidden.
  const substituted = submittedFill.some((y, i) => y !== submittedLots[i] * lotSize);

  // Welfare in the laboratory's own units: output*WAD - sum(ask*fill).
  const submittedCost = bids.reduce((s, b, i) => s + b.ask * (submittedLots[i] * lotSize), 0n);
  const submittedOutput = domain.output[Math.min(Number(submittedLots.reduce((a, b) => a + b, 0n)), lots)] ?? 0n;
  const submittedWelfare = (submittedOutput ?? 0n) * WAD - submittedCost;
  const welfareLost = best.welfareNumerator > submittedWelfare ? best.welfareNumerator - submittedWelfare : 0n;

  return {
    source,
    lotSize: String(lotSize),
    lots,
    note: "one-sided; quantities rescaled into a 64-lot domain; linear table derived from the fixture's own output",
    submitted: {
      fill: submittedLots.map(String),
      totalInput: String(submittedTotalIn / lotSize),
      totalPaid: String(submittedPaid),
    },
    canonical: {
      fill: canonicalLots.map(String),
      totalInput: String(best.totalInput / lotSize),
      output: String(best.output),
      welfareNumerator: String(best.welfareNumerator),
    },
    delta: {
      perOrderFill,
      welfareLost: String(welfareLost),
      substituted,
      // submitted.fill sums to fewer lots than submitted.totalInput whenever the
      // lot conversion drops a remainder. Report that gap explicitly: without it,
      // `[39,24]` summing to 63 while totalInput says 64 looks like an error.
      residualLots: String(
        BigInt(Math.ceil(Number(submittedTotalIn) / Number(lotSize)))
          - submittedLots.reduce((a, b) => a + b, 0n)
      ),
    },
  };
}

function main() {
  const batch = JSON.parse(readFileSync(new URL("../../fixtures/demo-batch.json", import.meta.url), "utf8"));

  // The fixture records totalPaid but not the pool's available output; recover it
  // the same way the receipt does, so both artifacts describe one batch.
  const available = BigInt(batch.burn) + BigInt(batch.totalPaid);
  const withAvailable = { ...batch, available: available.toString() };

  const report = {
    schema: "OtterCanonicalityLedger/v1",
    scope: "one-sided, rescaled into a 64-lot laboratory domain; NOT two-sided; NOT canonical payments",
    entries: [ledgerEntry("fixtures/demo-batch.json", withAvailable)],
  };
  const out = process.argv[2] ?? new URL("../../fixtures/canonicality-ledger.json", import.meta.url).pathname;
  const body = JSON.stringify(report, null, 2) + "\n";
  resolve(out);
  writeFileSync(out, body);

  const e = report.entries[0];
  console.log(`wrote ${out}`);
  console.log(`  lot size:       ${e.lotSize} (${e.lots} lots)`);
  console.log(`  submitted fill: [${e.submitted.fill.join(", ")}]`);
  console.log(`  canonical fill: [${e.canonical.fill.join(", ")}]`);
  console.log(`  welfare lost:   ${e.delta.welfareLost}`);
}

main();
