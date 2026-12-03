/**
 * Deterministic batch receipt.
 *
 *   npm run receipt -- ../fixtures/demo-batch.json
 *
 * Reads a solved batch fixture and emits a receipt describing what the on-chain
 * verifier would accept for it: the submitted outcome, the per-order bounds, the
 * surplus, and the range of payouts the contract permits.
 *
 * What this is: a reproducible record of ONE settlement, computed from the same
 * exact-integer mirror of `OtterMath.sol` that the Foundry cross-check tests use
 * (`src/fixed.ts`). Anyone can rerun the command and get the same bytes.
 *
 * What this is NOT:
 *   - Not canonical. The outcome shown is the one the solver chose. The verifier
 *     proves it is FEASIBLE, not that it is the welfare-optimal or uniquely
 *     correct allocation. This is why the receipt prints a discretion band.
 *   - Not audited, and not a claim about incentives. See docs/SURPLUS_RECEIPT.md.
 *
 * The band is the interval of payouts the contract would accept for this batch,
 * not the maximum a solver could extract from a real pool. It is the verifier's
 * tolerance, which is the honest quantity to publish: a broad band is a wide
 * discretion, and hiding that would be the dishonest alternative.
 */

import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { createHash } from "node:crypto";
import { basename, dirname, resolve } from "node:path";
import {
  WAD, OK, ERR_BUDGET, ERR_SPOT, ERR_IR, ERR_DOMINANCE, ERR_MARGINAL, ERR_BURN,
  type Curve, type Fill, verify, fTildeSettleable, fTildeUp, spotDown, mulDivUp,
} from "../src/fixed.ts";

const ERRORS: Record<number, string> = {
  0: "accept", [ERR_BUDGET]: "BudgetExceeded", [ERR_SPOT]: "PaymentExceedsSpot",
  [ERR_IR]: "IndividualRationality", [ERR_DOMINANCE]: "DominanceViolated",
  [ERR_MARGINAL]: "PaymentExceedsMarginal", [ERR_BURN]: "NegativeBurn",
};

interface RawBatch {
  generatedBy: string;
  liquidity: string;
  r0: string;
  r1: string;
  orderCount: number;
  sellingCurrency0: string[];
  ask: string[];
  budget: string[];
  dominantSellsCurrency0: string;
  y: string[];
  x: string[];
  burn: string;
  M: string;
  totalIn: string;
  totalPaid: string;
}

const hex = (s: string): bigint => BigInt(s);

/// Fills for the DOMINANT side only. Minority orders settle at spot in full and
/// are not part of the verifier's `Fill[]`; mixing them in would double-count.
function dominantFills(raw: RawBatch): { fills: Fill[]; indices: number[] } {
  const dominantSells0 = hex(raw.dominantSellsCurrency0) === 1n;
  const fills: Fill[] = [];
  const indices: number[] = [];
  for (let i = 0; i < raw.orderCount; i++) {
    const sells0 = hex(raw.sellingCurrency0[i]) === 1n;
    if (sells0 !== dominantSells0) continue;
    fills.push({ ask: hex(raw.ask[i]), budget: hex(raw.budget[i]), y: hex(raw.y[i]), x: hex(raw.x[i]) });
    indices.push(i);
  }
  return { fills, indices };
}

async function main(): Promise<void> {
  const input = process.argv[2] ?? "../fixtures/demo-batch.json";
  const out = process.argv[3] ?? "../fixtures/receipt.json";
  const raw = JSON.parse(readFileSync(input, "utf8")) as RawBatch;

  // The fixture is pinned to 1:1 so r0 === r1 === liquidity. The curve the
  // contract builds depends on which side is dominant.
  const dominantSells0 = hex(raw.dominantSellsCurrency0) === 1n;
  const r0 = hex(raw.r0), r1 = hex(raw.r1), M = hex(raw.M);
  const curve: Curve = dominantSells0 ? { x0: r1, y0: r0, M } : { x0: r0, y0: r1, M };

  const { fills, indices } = dominantFills(raw);
  const verdict = verify(curve, fills);
  const accepted = verdict.code === OK;
  const totalIn = verdict.totalIn;
  const available = accepted ? fTildeSettleable(curve, totalIn) : 0n;

  // ── the solver discretion band ──────────────────────────────────────────
  // For each dominant order, what would the verifier accept?
  //   lower: the signed minimum (individual rationality), rounded up
  //   upper: min(spot bound, marginal bound) — both are hard caps
  const perOrder = fills.map((f, i) => {
    const irFloor = mulDivUp(f.ask, f.y, WAD);
    const spotCap = spotDown(curve, f.y);
    const sub = fTildeUp(curve, totalIn - f.y);
    const marginalCap = sub >= available ? 0n : available - sub;
    const cap = spotCap < marginalCap ? spotCap : marginalCap;
    return {
      index: indices[i],
      filled: f.y, submitted: f.x, irFloor,
      spotCap, marginalCap,
      acceptedLow: irFloor,
      // A cap below the floor is an empty interval: the verifier rejects every
      // payment here. Report it rather than clamping to zero and looking fine.
      acceptedHigh: cap < irFloor ? null : cap,
      width: cap < irFloor ? null : cap - irFloor,
    };
  });

  const totalLow = perOrder.reduce((s, o) => s + o.acceptedLow, 0n);
  const totalHigh = perOrder.reduce((s, o) => s + (o.acceptedHigh ?? o.acceptedLow), 0n);

  const receipt = {
    schema: "OtterBatchReceipt/v1",
    note: "solver-chosen outcome; the verifier accepts this as FEASIBLE, not canonical",
    digestAlgorithm: "sha256",
    generatedBy: "solver/src/receipt-cli.ts",
    // Basename only: an absolute path would make the digest machine-dependent,
    // which would break the "anyone can recompute this" property.
    sourceFixture: basename(input),
    sourceGeneratedBy: raw.generatedBy,
    batch: {
      orderCount: raw.orderCount,
      dominantSellsCurrency0: dominantSells0,
      dominantOrders: fills.length,
      totalIn, available,
      submittedPaid: verdict.totalPaid,
      surplus: accepted ? verdict.burn : null,
    },
    verification: {
      accepted,
      code: verdict.code,
      error: ERRORS[verdict.code] ?? `unknown(${verdict.code})`,
      failedIndex: accepted ? null : verdict.index,
    },
    solverDiscretion: {
      label: "verifier-accepted range, not maximum extractable",
      totalLow, totalHigh,
      // How much room the verifier leaves the solver across the whole batch.
      band: accepted ? totalHigh - totalLow : null,
      submittedWithinBand: accepted ? verdict.totalPaid >= totalLow && verdict.totalPaid <= totalHigh : null,
      perOrder,
    },
    // Deliberately absent rather than null. A null field invites the reader to
    // assume it will be filled later, and neither of these is measurable from a
    // solved fixture: the roster needs a captured opening snapshot, and gas needs
    // a transaction. `openingLpAttribution` shows up in the web pane only, where
    // the roster's synthetic nature is stated.
    absent: {
      openingLpAttribution: "requires a captured opening snapshot; the web pane uses a labelled fixture roster",
      gas: "requires a real transaction; not derivable from a solved batch",
    },
  };

  mkdirSync(dirname(resolve(out)), { recursive: true });
  // The digest covers the receipt WITHOUT the digest field, so it can be
  // recomputed from the file by clearing that one key.
  const serialize = (v: unknown) => JSON.stringify(v, (_, x) => (typeof x === "bigint" ? x.toString(10) : x), 2) + "\n";
  const hashable = serialize(receipt);
  const digest = "0x" + createHash("sha256").update(hashable, "utf8").digest("hex");
  const body = serialize({ ...receipt, digest });
  writeFileSync(out, body);

  // SHA-256, not keccak: the solver package has no crypto dependency, and Node's
  // `sha3-256` is NIST SHA-3, a different function from Ethereum's keccak256.
  // Labelling a SHA-3 digest "keccak" would be false precision, so the algorithm
  // is named in the output and in the schema.
  console.log(`wrote ${out}`);
  console.log(`  accepted: ${accepted}${accepted ? "" : ` (${ERRORS[verdict.code]})`}`);
  console.log(`  submitted: ${verdict.totalPaid}`);
  console.log(`  band:      [${totalLow}, ${totalHigh}] width ${totalHigh - totalLow}`);
  console.log(`  surplus:   ${accepted ? verdict.burn : "n/a"}`);
  console.log(`  sha256:    ${digest}`);
}

main().catch(e => { console.error(e); process.exit(1); });
