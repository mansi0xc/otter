import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

/// The ledger compares a submitted fill to the exact one-sided optimum. Its value
/// is that the comparison is reproducible and its scope is stated, so these tests
/// pin determinism and the honesty labels rather than the numeric answer.

const CLI = new URL("../src/ledger-cli.ts", import.meta.url).pathname;
const COMMITTED = new URL("../../fixtures/canonicality-ledger.json", import.meta.url).pathname;

function run(out: string) {
  const r = spawnSync(process.execPath, ["--experimental-strip-types", CLI, out], { encoding: "utf8" });
  assert.equal(r.status, 0, r.stderr);
  return r.stdout;
}

test("the committed ledger regenerates byte-identically", () => {
  const out = join(mkdtempSync(join(tmpdir(), "otter-ledger-")), "l.json");
  run(out);
  assert.equal(readFileSync(out, "utf8"), readFileSync(COMMITTED, "utf8"),
    "regenerate with: npm run ledger");
});

test("the ledger is scoped to one-sided and does not claim canonical payments", () => {
  const r = JSON.parse(readFileSync(COMMITTED, "utf8"));
  assert.match(r.scope, /one-sided/i);
  assert.match(r.scope, /NOT two-sided/i);
  assert.match(r.scope, /NOT canonical payments/i);
  for (const e of r.entries) assert.match(e.note, /64-lot domain/);
});

test("the domain bound is respected and disclosed", () => {
  const e = JSON.parse(readFileSync(COMMITTED, "utf8")).entries[0];
  assert.ok(Number(e.lots) <= 64, "research domain caps at 64 lots");
  assert.ok(BigInt(e.lotSize) > 0n, "a lot size is reported so the scaling is inspectable");
  // If lot conversion dropped value, the entry says so instead of hiding it.
  assert.equal(typeof e.delta.substituted, "boolean");
});

test("submitted and canonical fills are comparable lot counts", () => {
  const e = JSON.parse(readFileSync(COMMITTED, "utf8")).entries[0];
  assert.equal(e.submitted.fill.length, e.canonical.fill.length);
  assert.equal(e.delta.perOrderFill.length, e.submitted.fill.length);
  for (const v of e.delta.perOrderFill) assert.ok(BigInt(v) >= 0n, "the optimum cannot fill less than submitted");
  assert.ok(BigInt(e.delta.welfareLost) >= 0n);
});
