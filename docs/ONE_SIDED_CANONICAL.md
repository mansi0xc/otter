# One-sided canonical verifier — stopped, with the mismatch recorded

**Status: not shipped.** `contracts/src/libraries/OtterPivot.sol` is removed and
`OtterSettlement` is unchanged. This note records why, so the next attempt starts
from the evidence instead of repeating it.

The one-sided canonical rule is a reasonable target. The blocker is that a *pure
on-chain check* of it does not yet agree with `solver/src/onesided.ts` across the
domain, and shipping a verifier that disagrees with the reference would be worse
than shipping none: it would reject canonical settlements, or accept
non-canonical ones, while claiming to do the opposite.

## What the verifier has to reproduce

From `solver/src/onesided.ts` (`allocate` + `runOneSided`):

1. Sort bids by `ask`, stable on submission index.
2. Walk in that order. **Break at the first ineligible ask.** `K` is
   nonincreasing in `ask`, so if this ask is unreachable every later one is too.
3. For each eligible order, fill `min(budget, K(ask) - cum)`.
4. **Break when `room <= 0`.** No later order has room either.
5. Payment is `ask * alloc_i + pivot_i`, with `pivot_i` the Clarke pivot
   `W(S) - W(S \ {i})`.

Step 2 and step 4 are *breaks*, not `continue`s. That distinction is the whole
difficulty: the rule is not "fill every order up to its own limit". It is a single
prefix of the sorted list, and the prefix stops for two different reasons.

## Where a stateless check disagrees

`OtterPivot` was written to check steps 1–4 and 5 without a square root, using the
squared marginal condition `ask * d^2 <= k * WAD` for `d = y0 + y - M`. Three
classes of disagreement appeared, and each needed a semantic decision that the
library could not make from its inputs alone:

**A. An ineligible order mid-queue.** If order *j* has `ask_j > sigma0`, the solver
breaks and never fills `j` or anything after it. A per-order check that only asks
"was this order's fill within `K(ask_i)`" cannot see the break: an order *k > j*
with a small fill looks locally fine. Rejecting it requires knowing that *some
earlier* order was the break point, which means the verifier must replay the sort
and the break — not check each order in isolation.

**B. Dust fills.** An order whose budget is a handful of raw units has a pivot that
rounds to zero while `ceil(ask * y / WAD)` is at least one. The interval is empty
and the settlement is not payable, yet the solver's float model returns a small
positive number. The integer rule and the float reference genuinely differ here;
`docs/IMPOSSIBILITY.md` (E1) already documents the whole-payment conflict this
belongs to.

**C. Saturation.** A budget far beyond the reserves drives the marginal
contribution to zero while the signed ask still demands payment. Also an empty
interval, also absent from the float model.

A and C are answerable (replay the break; reject empty intervals). B is not a
verifier bug at all — it is the E1 conflict, and no amount of integer checking
makes a float rule and an integer rule agree where the paper says they cannot.

## What a correct attempt needs

1. **Replay the sort on chain.** The verifier must reproduce steps 1–4 exactly,
   including both breaks, rather than validating each order independently. That is
   `O(n log n)` plus the walk, and it needs the submitted order array to be in
   canonical order or re-sorted — a design choice with gas and calldata cost.
2. **Decide the empty-interval policy explicitly.** Rejecting is safe but reduces
   liveness (a batch can be unpayable). Paying a rounded number violates the rule.
   `docs/IMPOSSIBILITY.md` records why neither is free.
3. **Pin the reference with vectors.** Before writing Solidity, emit the solver's
   `(asks, budgets) -> (alloc, pay)` for the edge cases above —
   `solver/test/onesided-parity.ts` — and require the Solidity check to agree on
   every one. The fixture is the contract; without it the two implementations drift.

## What was tried and rejected

- **Per-order marginal check** (this attempt). Passes simple cases, fails A because
  locality cannot see a break.
- **Skipping zero-fill orders.** Hides the dust case (B) instead of deciding it.
- **Clamping the payment into the bracket.** Pays a number the rule never
  authorises; exactly the "solver discretion" the receipt exists to expose.

## Consequence for the current tree

- `OtterSettlement` still verifies **feasibility** on both one-sided and two-sided
  batches, unchanged. The discretion band in `fixtures/receipt.json` still measures
  what that admits.
- The canonicality ledger remains a measurement, not an enforcement.
- One-sided canonical enforcement is a **design target**, not a claim. Nothing in
  the docs says otherwise.

## Reopening this

The work restarts at step 3 above: the parity fixture. If `solver/test/onesided.ts`
and a Solidity replay disagree on a vector, that vector decides the design, and
class B may force the answer to be "the integer rule cannot enforce the float
canonical payments on dust", which is a result rather than a failure.
