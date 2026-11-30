# Otter research grant application — local draft

Prepared 9 October 2026 from committed source baseline
`c01ec7d37016d55f8346e5b2c769ec513503ee79`.
**For editing and review only. Not submitted or mapped to every live-form field.**
The applicant confirmed on 9 October that team, availability, budget/rates and
reviewer arrangements are undecided. Fields marked PENDING are not invented.
This proposes future research work; completed engineering is prior evidence.

## Project title and short description

**Exact settlement and incentive research for Otter on Uniswap v4**

Otter is an open-source research prototype for batch trading and surplus
redistribution on Uniswap v4. The project investigates how the source mechanism
can preserve its intended guarantees when assets settle in integer units and
liquidity has finite capacity and ranges. The proposed work will produce a
complete, independently reviewed mechanism specification or a precisely scoped
incompatibility result, together with reusable exact-execution references,
counterexamples and an implementation decision. It does not promise a production
hook before those requirements are shown compatible.

Repository reference: [mansi0xc/otter](https://github.com/mansi0xc/otter), taken
from the local Git remote. Public visibility, current published revision and
rights to share every packet item are PENDING verification by the applicant.
The local remediation baseline above is not a claim that it has been pushed.

## Problem and Uniswap ecosystem value

An exact v4 swap and a funded payout do not establish an incentive-correct
batch mechanism. Current local evidence separates custody/recovery correctness,
original signed delivery, whole-unit funding, canonical outcome verification
and economic incentives. A complete original native-pool example has efficient
fills that are funded and deliverable, yet no integer truthful transfers for
those ask responses. Another actual-core cash experiment shows how an existing
LP trader can gain from changing the current redistributed pot under an exact
candidate payment scheme.

The proposed public contribution is the extension analysis and reproducible
v4 evidence. Other hook builders can reuse supported-domain execution tools,
original-data/verification requirements and clearly qualified counterexamples.
The source paper and its algorithm are credited to their authors; extracting an
existing proof device into an implementation is not claimed as a new discovery.
See [the claim register](./CLAIMS_AND_ACCEPTANCE.md) and
[corrections](../CORRECTIONS.md) for attribution and precise limits.

## Existing work and what remains

Implemented and tested locally: owned LP custody including native/concentrated
positions, native/ERC20 escrow, independent claims/refunds, bounded epochs and
queued exits, supported zero-fee tick execution, opening ownership and historical
reward records, pinned source/batch readers, complete small original/removal
experiments, signed-minimum enforcement and guarded wallet flows.

Known boundaries: current settlement can accept feasible noncanonical outcomes;
integer/two-sided/joint-role guarantees are unresolved; concentrated auctions
are gated; the hardened wallet deployment value is null; published old addresses
and the tracked legacy build are historical. There is no independent audit,
current hardened live demonstration or demonstrated adoption/profit advantage.
The work is not described as a complete implementation of the paper's theorem.

At the user-created 4S checkpoint, historical local validation passed 159 web
checks, a TypeScript/production build, 12 transfer research groups and 45 targeted
contract tests with six 64-case fuzz groups. These include intentional negative
cases. The 297-file 4S content manifest verifies the recorded selected bytes;
it is unsigned identity evidence, not an audit or a fresh rerun of all tests.
Fresh 4T validation concerns documentation/identity only. The complete evidence
route is [the review brief](./MECHANISM_REVIEW_BRIEF.md).

## Proposed work and acceptance criteria

| Milestone | Future deliverables | Acceptance and stop condition |
| --- | --- | --- |
| M1: freeze the extension contract | Versioned types, representation, utility/strategies, actual curve/domain, claim-to-evidence map and independent reproduction plan | Every claimed property has assumptions and a proven/conditional/unresolved status; reviewer procurement/independence plan approved locally |
| M2: resolve mechanism compatibility | Complete useful two-sided rule with original delivery, backing, counterfactuals and changing-price support, or a scoped incompatibility argument with explicit alternatives | Address integer endpoint, split-record, residual/representation and repeated-price conflicts together; do not silently narrow values/budgets or weaken guarantees |
| M3: resolve redistribution and review | Combined trader/LP/builder utility and horizon; independent mechanism report, responses and corrected reproducible artifacts | Address the current-pot cash gain, principal/range/entry choices and controlled identities; identify what is proved, conditional and unresolved |
| M4: publish a reviewed implementation decision and tools | Final claim matrix, reference/counterexample library, exact v4 examples and measured-verification research plan/follow-on scope | Reproduce recorded pins and review outputs; implement canonical settlement only if G1–G4 have a compatible complete design and acceptance evidence |

Dates, accountable owners, hours and reviewer availability: **PENDING**.
The earlier scope's conditional eight-week research outline is not adopted as a
committed schedule here. Production implementation, external security audit and
live deployment are follow-on scopes contingent on a compatible reviewed rule.
A qualified negative result is a useful proposed research deliverable; whether
the chosen program will fund that outcome must be confirmed before submission.

## Evaluation and impact

Predefine supported opening states, both directions, complete original budgets,
range gaps, signed minima, strategic reports and repeated epochs. Compare
reference/counterfactual outputs with independently computed small cases and
actual core execution; track independently reproduced results and discrepancies.
A scoped impossibility argument must identify all premises and what it excludes.

If a compatible rule is selected, measure full canonical verification,
calldata/data availability, solver cost, settlement/claim/keeper costs, latency,
fills and trader/LP net outcomes against clearly matched baselines. Old gas and
sandwich fixtures are historical; their omission of redesigned costs prevents
using them to claim production advantage. No fabricated volume, users, profit,
integration commitments or reviewer endorsements are included.

Expected impact is documented reusable research/tools and a trustworthy
implementation decision. Adoption and quantitative economic superiority remain
future measured outcomes, not current evidence.

## Applicant, delivery capacity and permissions — PENDING

| Fact | Applicant to supply before submission |
| --- | --- |
| Applicant/contact | Name or entity, contact information and actual application authority |
| Team and relevant work | Real contributors, relevant experience and verifiable portfolio links; no invented institutional affiliation |
| Ownership and access | Rights to proposed work, intended publication/license permissions, repository/packet visibility and any reviewer restrictions |
| Delivery capacity | Milestone owner, contributor availability/hours, schedule and dependencies |
| Prior support | Grants or other support received/applied for; separate prior completed work from requested future work |

## Requested amount and budget — PENDING

Request total: **PENDING; no amount has been inferred from commit count.**

| Future cost line | Calculation and substantiation needed |
| --- | --- |
| Mechanism specification/proof research | Named contributor hours × actual rate, scope and assumptions |
| Reference/exhaustive/v4 engineering | Named engineer hours × rate; identify work not already complete |
| Independent mechanism review | Scoped quote or bounded procurement budget, review expertise/independence and report/publication terms |
| Evaluation/documentation | Defined workloads/artifacts, owner hours × rate and any necessary tooling cost |
| Contingency | Explicit amount and rationale tied to research uncertainty |
| Total | Sum the confirmed lines and explain milestone payment criteria |

A completed external audit is not treated as a universal application requirement.
For this project, an independent mechanism-review plan strengthens the proposed
acceptance evidence; a security audit of a stable implementation comes later.
No reviewer has been selected/contacted and no quote or agreement is represented
as existing. If review is to be procured after an award, say so and budget it.

## Funding route and final form reconciliation

Official [Uniswap builder funding guidance](https://developers.uniswap.org/docs/ecosystem/builder-support/get-funded),
checked 9 October 2026, links to the Foundation [application form](https://share.hsforms.com/1fxQjPQTgTYmPwlYxxKlSGQsdca9).
The retrieved form exposed no fields or terms to text extraction. This document
therefore does not claim complete live-form coverage, deadline, budget cap,
eligibility or acceptance. Reconcile actual fields, required attachments and
terms before sending anything. See [the readiness assessment](./GRANT_READINESS.md).

No form was filled or submitted, no reviewer contacted, no repository/packet
uploaded and no deployment made. The completed technical proposal can be reviewed
while the business facts above remain undecided.
