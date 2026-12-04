# What the finite-integer evidence rules out

A scoped note. It records what this repository's own witnesses establish about
**whole-unit payments**, and — just as importantly — what they do not.

Nothing here is a claim about the paper. The paper's results are for a continuous
model. Whole-token arithmetic introduces rounding, and these are findings about
that arithmetic, not about the theorem.

## The claim, precisely

> For a specific deterministic model — one-sided, single identity, other reports
> and true budget fixed, whole raw-unit output payments, the original WAD-valued
> signed asks — there exist reports and a fill menu for which **no payment vector
> is simultaneously individual-rational, budget-feasible and truthful.**

Note the quantifiers. This is an *existence* result over a scoped domain. It is not
"Otter cannot work", not "the paper is wrong", and not a two-sided result.

## The argument

Fix the other reports and the true input budget `C`. Let `x(a)` be deterministic
net input expenditure for a reported ask `a`, and `p(a)` the whole net output paid.
Exact truthfulness at two types `a < b` requires

```text
a * (x(a) - x(b))  <=  WAD * (p(a) - p(b))  <=  b * (x(a) - x(b)).
```

If `b * C < WAD`, any strictly positive fill difference would need a strictly
positive payment difference smaller than one output raw unit. Payments are whole
units, so the difference must be zero — hence the fills must be equal too.

The argument does not assume Groves payments, does not require zero payments to
losers, does not impose IR, and does not rely on a funding deficit. It is a
consequence of the two truthful-report inequalities plus integrality.

## The concrete witness

`contracts/test/OtterTransferResearch.t.sol` and
`fixtures/research/transfer-research.json`, recorded in
[checkpoint 4H](../reviews/CHECKPOINT_4H.md).

At sqrt price `3*Q96/2`, full-range liquidity 1,000, and a report-independent
four-input price limit, real v4 outputs for inputs `0..4` are `0, 2, 4, 6, 8`.

With a rival ask of `1/8`, both budgets 4, and target asks `1/16, 1/8, 3/16`, all
**125 possible fill responses** are enumerated. Only **five** admit whole truthful
payments, and all five are constant. The best loses at least `1/8` of an output raw
unit of the one-sided allocation objective in one profile.

That `1/8` is an accounting fraction in a finite welfare objective. It is not a
fractional payout the protocol makes.

## What else is scoped, and how

| Finding | What it shows | What it does not |
| --- | --- | --- |
| **E1** whole-payment conflict | no integral payment satisfies IR + truthfulness for the menu above | not a two-sided result; not all redesigned assets |
| **E2** LP-trader ask deviation | an opening LP that also trades gains by misreporting its ask, with the same swap and end state | not a proof about arbitrary ranges or multi-epoch play |
| **E5** v4 rounding gap | the pool pays slightly less than the continuous curve predicts (~1 wei per 1.2% impact) | not an incentive result; a measured execution discrepancy |

Sources: [4H](../reviews/CHECKPOINT_4H.md), [6B](../reviews/CHECKPOINT_6B.md),
`CORRECTIONS.md` C10, and the fixtures under `fixtures/research/`.

## What follows for the implementation

`OtterSettlement` verifies **feasibility**: budgets, the spot bound, individual
rationality against the signed minimum, dominance, marginal bounds and
non-negative surplus. It does **not** enforce a canonical allocation or canonical
payments. That is deliberate — the evidence above says a whole-unit canonical rule
is not available in the scoped model, so claiming to enforce one would be false.

The consequence is stated everywhere it matters: a solver has discretion. The
receipt measures it (`docs/SURPLUS_RECEIPT.md`) rather than hiding it.

An attempt to enforce the canonical rule on-chain for the one-sided case is
recorded in `docs/ONE_SIDED_CANONICAL.md`. It stopped at a mismatch, and the
section above is one reason: a per-order check cannot see a rule whose stopping
condition is a prefix of the sorted queue. Nothing is enforced today.

## What would change this note

- A different payment representation (fractional claims, a cost grid, larger lots)
  escapes the premises, and each needs its own analysis. Checkpoints 4E–4G record
  why the obvious candidates do not simply work.
- A proof over the continuous model does not transfer: the counterexample is
  integer output.

If someone produces a whole-unit rule that is IR, feasible and truthful on this
menu, this note is wrong and should be replaced. That is the point of writing the
premises down.
