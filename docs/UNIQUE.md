# What is unique, and what is not claimed

Short version, then the detail.

**Tagline:** Batch auctions report a price. Otter reports the surplus.

**One-liner:** Otter is a batch AMM that makes the surplus attributable — every
epoch, every LP, with the solver's discretion measured and a receipt anyone can
recompute.

## Three datasets, three different claims

The repository contains three distinct measurements. They are **not**
interchangeable, and quoting a number without saying which one it came from is how
this kind of work goes wrong. Nothing below is "the demo batch" without a label.

| Dataset | What it is | Surplus | Searcher / band |
| --- | --- | --- | --- |
| **On-chain two-order demo** | `OtterSandwichDemo` — one dominant seller, one opposite-side order. What a judge actually runs. | **6 wei** | `sandwichedOut` 30.77e18 at 5× searcher capital |
| **Six-order solver fixture** | `fixtures/demo-batch.json` → `fixtures/receipt.json`. Real reservation values, solved exactly. | **1.255e18** | discretion band 2.659e18, ≈5.7% of payout |
| **Ceiling harness** | `SandwichHarness` / `harness/results/sandwich.json`. Unlimited-slippage victim, 100× attacker. | — | `sandwichedOut` 1.37e18 |

Two consequences worth stating plainly:

- **The demo's 6 wei is structural, not a bug.** A single dominant seller has no
  VCG competition, so its Clarke pivot is its whole marginal contribution and the
  residual is rounding plus unused allowance. The six-order fixture is where a
  meaningful surplus appears, because it has competing sellers.
- **The demo's discretion band is not 5.7%.** With one seller at `ask = 0`, the
  verifier's accepted interval is close to the whole payment. The narrow band in
  the receipt belongs to the six-order fixture.

## What is unique here

### 1. The surplus receipt

A batch auction tells you what you paid. It does not tell you what the batch
created or who received it. Otter keeps that value — the difference between what
the pool produced and what traders were paid — and routes it to the liquidity
providers who were present when the epoch opened.

Every settlement publishes a summary per currency: input, `paid0`, `paid1`,
realised surplus, the model's prediction, the caller, and the opening-position
count. Per-LP shares stay in the ledger's own `RewardAllocated` events.

[`docs/SURPLUS_RECEIPT.md`](./SURPLUS_RECEIPT.md) ·
[`contracts/src/interfaces/ISurplusReceipt.sol`](../contracts/src/interfaces/ISurplusReceipt.sol)

Reproduce the offline receipt — six-order fixture, no RPC, no wallet:

```sh
cd solver && npm run receipt
```

### 2. The solver discretion band

The verifier accepts any *feasible* outcome, not a canonical one. Rather than
assert otherwise, the receipt publishes the interval of payments the contract would
accept for that batch — per order, lower bound, upper bound, width.

**On the six-order fixture** that band is ≈5.7% of the payout. That is a real
measurement of discretion for that batch. It is not a claim about any other batch,
and the on-chain two-order demo has a much wider one.

### 3. The canonicality ledger

`solver/src/ledger-cli.ts` compares a submitted fill against the exact one-sided
optimum on a finite table, and reports the welfare left on the table. Scoped and
labelled: one-sided, rescaled into a 64-lot domain, "canonical" meaning
welfare-maximising on that table rather than the paper's canonical payments.

### 4. Opening-LP attribution

Surplus goes to the LPs present at epoch open, by capital weight. LPs who arrive
after settlement get nothing from a past pot, and an LP who exits keeps its claim.

**The mechanism is implemented and tested. The web page is a fixture.** The
`Surplus` pane renders the committed receipt's surplus against an illustrative
three-position roster; the demo epoch did not capture a live LP snapshot, and the
page says so. Treat the arithmetic as real and the roster as a diagram.

### 5. The scoped impossibility note

[`docs/IMPOSSIBILITY.md`](./IMPOSSIBILITY.md) records the conditions under which no
deterministic whole-unit payment rule is simultaneously individual-rational,
budget-feasible and truthful — premises written down, so it can be falsified.

### 6. The adversarial suite

The repository attacks its own contracts and keeps the tests. The concentrated-
liquidity freeze, demo griefing, Otter-pool liquidity drift and demo recovery all
exist as executable regressions rather than prose.

## What is not claimed

| Not claimed | Why |
| --- | --- |
| **Not canonical** | The verifier checks feasibility, not the welfare-optimal or uniquely-correct outcome — on either side. The discretion band measures the gap; it does not close it. One-sided enforcement is a design target that was attempted and stopped at a documented mismatch, see `docs/ONE_SIDED_CANONICAL.md`. |
| **Not "MEV-resilient"** | The structural gate is real: no ordinary caller can swap in an Otter pool, so there is no individual order to front-run. The economic guarantees over integer rounding, concentrated liquidity and combined trader/LP roles remain **open**. |
| **Not audited** | No independent security or mechanism review has been performed. |
| **Not production** | Research prototype. No revenue, no token, no live solver. |
| **Full-range only** | Batch pools admit full-range liquidity. Concentrated positions can be custodied elsewhere but are refused on a registered batch pool. |
| **No consensus guarantee** | The paper's inclusion argument assumes censorship resistance at the consensus layer. A testnet does not provide it. |
| **The summary is recomputable, the band is not** | The event carries input, per-currency payouts, surplus and caller. The band needs the per-order outcome arrays, which are settlement calldata — so it lives in the offline receipt, not the event. |

## The open gates

- **G1** — the complete discrete allocation/payment rule.
- **G2** — how finite capacity, tick gaps and post-swap prices change the premises.
- **G3** — proving the whole outcome within a transaction budget.
- **G4** — preserving incentives across combined trader/LP roles.

See `reviews/MECHANISM_REVIEW_BRIEF.md` and `reviews/CLAIMS_AND_ACCEPTANCE.md`.

## Where to look

| Question | Answer |
| --- | --- |
| What is next? | `docs/ROADMAP.md` — live, draft and future, labelled. |
| What did the six-order fixture do? | `npm run receipt` → `fixtures/receipt.json` |
| How much discretion is there on it? | the `solverDiscretion` block in that file |
| Did the solver leave welfare on the table? | `npm run ledger` |
| What does the on-chain demo actually show? | `test_fullDemo` in `OtterSandwichDemo.t.sol` |
| Why can't you claim canonical? | `docs/IMPOSSIBILITY.md` |
| Who got the surplus? | `ISurplusReceipt.SurplusReceipt` → `RewardAllocated` events |
