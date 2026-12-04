# Roadmap

What is live, what is designed, and what is speculative. Each item says which of
the three it is, because a roadmap that mixes them is a wish list.

Nothing here is a commitment or a date. The open mechanism gates (G1–G4, see
`reviews/MECHANISM_REVIEW_BRIEF.md`) block most of the interesting items, and no
item below claims to close them.

## Live now

- **Batch settlement** on full-range pools: signed EIP-712 orders, escrowed
  budgets, a committed digest, feasible-outcome verification, net residual through
  the v4 pool. Two-sided batches accept any feasible outcome by design.
- **Surplus receipt**: per-epoch summary event with per-currency payouts, plus the
  offline reproducible receipt and the solver-discretion band.
- **Opening-LP attribution**: capital-weighted rewards to the LPs present at epoch
  open; later LPs get nothing from a past pot.
- **Authenticated LP custody** with queued exits and a concentrated-custody
  restriction on registered batch pools.
- **Adversarial suites**: the concentrated freeze, demo griefing, liquidity drift
  and recovery paths are executable regressions.

## Draft — designed, not implemented

### Return-delta accounting hook

Today the settlement contract is the swapper: it opens `unlock`, swaps, and settles
the deltas itself. A **return-delta hook** would let the pool do the accounting and
hand the caller a delta instead. That removes a class of callback-authentication
code from `OtterSettlement` and makes the batch swap composable with other v4
hooks.

Why it is Draft and not Live: it needs a new hook at a new mined address (the
return-delta bits change the permission mask), which means a new vault, a new pool
key and a fresh deployment. It is a migration, not a patch. The proposed mask has
been sketched but not mined or tested.

### Solver bond with a challenge window

`OtterSettlement` currently trusts the caller to propose a *feasible* outcome, and
after the exclusivity window anyone may settle. A bond plus a challenge period
would let a watcher dispute a non-canonical outcome and take the bond.

Why it is Draft: a bond without an objective verifier is theatre. The challenge
needs something to prove the outcome was wrong, and for **two-sided** batches that
verifier does not exist yet — `docs/ONE_SIDED_CANONICAL.md` records why even the
one-sided check is not ready. This item is blocked on that, not on the bond code.

### Sealed-bid commit and reveal

Orders are signed and public in the mempool. A commit-reveal scheme
(`keccak(order, salt)` at admission, reveal at settlement) would hide contents
until the batch closes.

Why it is Draft: it changes order admission, refunds and the digest, and needs an
explicit abort rule for a missing reveal. It does not replace the hook's
batch-only gate and does not address solver discretion.

## Future — direction, no design

- **One-sided canonical enforcement.** Targeted, then stopped at a documented
  mismatch; see `docs/ONE_SIDED_CANONICAL.md`. Restarting it begins with a parity
  fixture, not with Solidity.
- **One-click order module.** EIP-7702 delegation plus EIP-5792 batched calls, so a
  trader can approve and submit in one prompt. Caveats are real: the order book
  checks `code.length` to choose ECDSA vs EIP-1271, so a delegated EOA would take
  the 1271 path, and the signature gas limit is 100k.
- **Fast-batch L2 deployment.** A chain with short block times would shrink the
  collection window materially. The mechanism's inclusion argument still assumes
  consensus-layer censorship resistance, which no L2 rollup provides on its own.
- **Frame-native order flow.** An EIP-8141/8250 specification for submitting batch
  orders from a frame. Spec only; the standards are not settled.
- **Proof-carrying settlement.** A succinct proof that a submitted outcome is the
  canonical one, so verification does not need the full recomputation. This is the
  natural answer to G3 (proving the outcome within a transaction budget), and it
  needs a canonical rule to prove first.

### Hook directory listing

The public hook directory and its atlas only index **mainnet** deployments, so a
Sepolia entry is not available and no submission is attempted here. Revisit only
if a mainnet deployment ever becomes appropriate, which this repository does not
plan.

## Explicitly not planned

- A fee switch, token, or revenue model. This is a research prototype.
- Concentrated-liquidity batch execution while the curve is constant-product. The
  gate is deliberate.
- Any claim of canonical payments for two-sided batches, of incentive
  compatibility, or of censorship resistance beyond the stated assumption.
