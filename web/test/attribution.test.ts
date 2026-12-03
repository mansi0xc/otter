import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildAttribution, type Receipt } from "../src/protocol/attribution.ts";

/// The attribution page renders what a reader needs to answer "who got this
/// epoch's surplus?". These tests pin the arithmetic and — more importantly —
/// the honesty properties: weights sum to the denominator, later LPs get nothing,
/// and an exited owner keeps its claim.

const receipt = JSON.parse(readFileSync(
  new URL("../../fixtures/receipt.json", import.meta.url), "utf8")) as Receipt;

test("the roster is the opening roster, not the current one", () => {
  const a = buildAttribution(receipt);
  assert.ok(a.positions.length > 0);
  for (const p of a.positions) {
    assert.ok(p.opening, "every weighted position is an opening position");
  }
  // The roster is a fixture, and the module says so rather than implying a capture.
  assert.match(a.rosterQualification, /documented fixture/);
});

test("weights sum to the denominator used for the split", () => {
  const a = buildAttribution(receipt);
  const sum = a.positions.reduce((s, p) => s + BigInt(p.weight), 0n);
  assert.equal(sum.toString(), a.totalWeight, "the denominator is the sum, so shares are exact");
});

test("the split accounts for the whole surplus, dust included", () => {
  const a = buildAttribution(receipt);
  const allocated = a.positions.reduce((s, p) => s + BigInt(p.amount), 0n);
  const total = BigInt(a.surplus);
  assert.ok(allocated <= total, "cannot pay out more than the pot");
  // Per-position rounding is credited to a fixed community recipient, so the
  // remainder must be reported, not silently dropped.
  assert.equal((allocated + BigInt(a.dust)).toString(), total.toString(), "allocated + dust = surplus");
});

test("an LP that arrived after the epoch gets no claim", () => {
  const a = buildAttribution(receipt);
  assert.equal(a.laterLp.amount, "0");
  assert.equal(a.laterLp.weight, "0");
  assert.match(a.laterLp.note, /no claim/i);
});

test("an exited owner keeps its historical claim", () => {
  const a = buildAttribution(receipt);
  assert.ok(a.positions.some(p => p.exited), "the fixture includes an exited owner");
  for (const p of a.positions.filter(x => x.exited)) {
    assert.notEqual(p.amount, "0", "an owner who exited after the epoch keeps what it earned");
  }
});

test("attribution is labelled as measured, not canonical", () => {
  const a = buildAttribution(receipt);
  assert.match(a.note, /feasible/i);
  assert.match(a.note, /not canonical/i);
});
