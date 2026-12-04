import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildAttribution, scientific, type Receipt } from "../src/protocol/attribution.ts";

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

test("the band comes from the receipt, not a literal in the component", () => {
  const a = buildAttribution(receipt);
  const expected = receipt.solverDiscretion!.band!;
  assert.ok(a.band, "the receipt carries a band");
  assert.equal(a.band!.band, expected, "band is read from fixtures/receipt.json");
  assert.equal(a.band!.low, receipt.solverDiscretion!.totalLow);
  assert.equal(a.band!.high, receipt.solverDiscretion!.totalHigh);
  assert.equal(a.band!.label, "verifier-accepted range, not maximum extractable");

  // The component must not restate the digits.
  const component = readFileSync(
    new URL("../src/components/OpeningAttribution.tsx", import.meta.url), "utf8");
  assert.ok(!component.includes(expected), "the band must not be hardcoded in the page");
});

test("the band renders in the same shorthand the narration uses", () => {
  const a = buildAttribution(receipt);
  assert.equal(a.band!.scientific, "2.659e18");
  // And the formatter is not special-cased to this value.
  assert.equal(scientific("2659340522427123956"), "2.659e18");
  assert.equal(scientific("1255049884276304330"), "1.255e18");
  assert.equal(scientific("6"), "6");
  assert.equal(scientific("0"), "0");
});
