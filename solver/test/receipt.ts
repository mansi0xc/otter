import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";

/// The receipt's whole value is that it is reproducible: same fixture, same
/// bytes, same digest, on any machine. These tests drive the real CLI rather
/// than importing it, because the published command is the interface.

const CLI = new URL("../src/receipt-cli.ts", import.meta.url).pathname;
const FIXTURE = new URL("../../fixtures/demo-batch.json", import.meta.url).pathname;
const COMMITTED = new URL("../../fixtures/receipt.json", import.meta.url).pathname;

function run(fixture: string, out: string) {
  const r = spawnSync(process.execPath, ["--experimental-strip-types", CLI, fixture, out], { encoding: "utf8" });
  assert.equal(r.status, 0, r.stderr);
  return r.stdout;
}

test("the committed receipt regenerates byte-identically", () => {
  const dir = mkdtempSync(join(tmpdir(), "otter-receipt-"));
  const out = join(dir, "r.json");
  run(FIXTURE, out);
  assert.equal(readFileSync(out, "utf8"), readFileSync(COMMITTED, "utf8"),
    "regenerate with: npm run receipt -- ../fixtures/demo-batch.json");
});

test("running twice produces the same digest", () => {
  const dir = mkdtempSync(join(tmpdir(), "otter-receipt-"));
  const a = join(dir, "a.json"), b = join(dir, "b.json");
  run(FIXTURE, a); run(FIXTURE, b);
  assert.equal(readFileSync(a, "utf8"), readFileSync(b, "utf8"));
});

test("the digest recomputes from the file with the digest key removed", () => {
  const receipt = JSON.parse(readFileSync(COMMITTED, "utf8"));
  const claimed = receipt.digest;
  assert.match(claimed, /^0x[0-9a-f]{64}$/);
  assert.equal(receipt.digestAlgorithm, "sha256", "the algorithm is named, not implied");

  const { digest, ...rest } = receipt;
  const body = JSON.stringify(rest, (_, v) => (typeof v === "bigint" ? v.toString(10) : v), 2) + "\n";
  assert.equal("0x" + createHash("sha256").update(body, "utf8").digest("hex"), claimed);
});

test("the receipt reports feasibility, not canonicality", () => {
  const r = JSON.parse(readFileSync(COMMITTED, "utf8"));
  assert.match(r.note, /solver-chosen outcome/);
  assert.match(r.note, /FEASIBLE, not canonical/);
  assert.equal(r.verification.accepted, true);
  assert.equal(r.verification.error, "accept");
  // A rejected batch must not report a surplus; there isn't one.
  assert.notEqual(r.batch.surplus, null);
});

test("the discretion band brackets the submitted outcome and is per-order", () => {
  const { solverDiscretion: d, batch } = JSON.parse(readFileSync(COMMITTED, "utf8"));
  assert.equal(d.label, "verifier-accepted range, not maximum extractable");
  assert.equal(d.submittedWithinBand, true);
  assert.ok(BigInt(d.totalLow) <= BigInt(batch.submittedPaid));
  assert.ok(BigInt(batch.submittedPaid) <= BigInt(d.totalHigh));
  assert.equal(BigInt(d.band), BigInt(d.totalHigh) - BigInt(d.totalLow));

  // Every dominant order reports its own interval, and unfilled orders are zero.
  assert.equal(d.perOrder.length, batch.dominantOrders);
  for (const o of d.perOrder) {
    if (o.filled === "0") {
      assert.equal(o.acceptedLow, "0");
      assert.equal(o.acceptedHigh, "0");
      continue;
    }
    assert.ok(BigInt(o.acceptedLow) <= BigInt(o.acceptedHigh), "low must not exceed high");
    assert.equal(BigInt(o.width), BigInt(o.acceptedHigh) - BigInt(o.acceptedLow));
    // The submitted payment must itself be inside the verifier's interval.
    assert.ok(BigInt(o.acceptedLow) <= BigInt(o.submitted));
    assert.ok(BigInt(o.submitted) <= BigInt(o.acceptedHigh));
  }
});

test("a tampered payment is rejected, and no surplus is reported", () => {
  const raw = JSON.parse(readFileSync(FIXTURE, "utf8"));
  // Pay one dominant order more than the spot bound: the verifier must refuse.
  const i = raw.y.findIndex((y: string) => BigInt(y) > 0n);
  raw.x[i] = (BigInt(raw.x[i]) * 4n).toString();
  const dir = mkdtempSync(join(tmpdir(), "otter-receipt-"));
  const bad = join(dir, "bad.json"), out = join(dir, "out.json");
  writeFileSync(bad, JSON.stringify(raw));
  run(bad, out);
  const r = JSON.parse(readFileSync(out, "utf8"));
  assert.equal(r.verification.accepted, false);
  assert.notEqual(r.verification.error, "accept");
  assert.equal(r.batch.surplus, null, "an infeasible outcome has no surplus");
  assert.equal(r.solverDiscretion.band, null);
});
