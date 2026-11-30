# Otter claims, assumptions and acceptance decision

Prepared 9 October 2026 at committed source baseline
`c01ec7d37016d55f8346e5b2c769ec513503ee79` (user-created 4S commit).
This consolidates existing evidence; it introduces no mechanism, runtime change,
new experiment, external review or permission to deploy. Native ETH/concentrated
support and preserving the intended paper guarantees remain the user's target.

## Decision now

**Continue as a research prototype. Canonical production integration remains
blocked by G1–G4.** A defensible funding proposal can seek a complete compatible
specification, independent review and reusable exact-execution/research tools.
It cannot describe the current hook as implementing all advertised guarantees.
This is a technical acceptance decision, not a grant eligibility determination.

The joint obligations are unresolved, and several natural adaptations have
specific counterexamples. Those counterexamples rule out their stated premises,
not every possible redesign. More passing regressions do not select a rule.

## Model contract to preserve

[Paper v1](https://arxiv.org/html/2609.03474v1), sections 2.1–2.3, analyzes real
valuations/budgets and controlled identities using aggregate net flows; both
trade directions are admissible strategies. Its pricing assumptions include a
continuous increasing concave curve and unbounded nonnegative directional input
domains. Inclusion assumptions are external to the hook. The implementation's
integer amounts and finite supported traces therefore need a separate extension
argument. This paragraph describes the paper, not a proof for this code.

For fidelity, use the paper's sell-Y net-flow utility gate:

```text
U = -infinity if -deltaY > q or (-deltaY < 0 and deltaX < 0);
otherwise U = deltaX + v*deltaY.
```

The opposite side is symmetric. An auxiliary asset, reward or fee needs its own
explicit valuation and utility treatment. Gross one-record amounts are not a
substitute for net controlled-identity flows. See [the review brief](./MECHANISM_REVIEW_BRIEF.md)
and [corrections](../CORRECTIONS.md) for provenance. A one-record linear utility
in a fixed-direction diagnostic is only that diagnostic's hypothesis.

Current admitted representation uses raw integer token amounts, WAD asks,
uint96 input bounds and uint128 asks. Original per-record delivery requires
`payment >= ceil(ask*spent/WAD)` whenever spent is positive. The production
zero-fee and full-range auction gates remain in force. Concentrated custody and
quotes do not expand the admitted auction domain. Hypothetical small-domain
research bounds are not new on-chain trade-size or report restrictions.

## Claim register

Status vocabulary: **LOCAL** = implemented/tested within named local assumptions;
**SCOPED CONFLICT** = an internally checked counterexample or analytical conflict
for a specified hypothesis; **CONDITIONAL** = a restricted internal argument,
not an adopted rule; **OPEN** = required property not established. None means
external audit, all-state proof or current live deployment.

| ID and property | Quantifier, model and evidence | Status and permissible statement | Acceptance still required |
| --- | --- | --- | --- |
| C01: LP custody | Owned vault positions, bounded roster and specified native/ERC20 semantics; [2A](./CHECKPOINT_2A.md), [vault tests](../contracts/test/OtterLiquidityVault.t.sol) | LOCAL: owner authorization and core-backed position credits tested | Independent security review and current deployment; disclose token/range limits |
| C02: exact escrow and isolated claims | Each admitted original order and shared-currency liabilities; [2B](./CHECKPOINT_2B.md), [asset tests](../contracts/test/OtterAssets.t.sol) | LOCAL: exact credited amounts and independent claims tested; unsupported transfer behavior fails | Review backing across supported assets/states and live failure paths; no arbitrary-token guarantee |
| C03: recovery and exit priority | Bounded epochs; expiry/refund state and queued LP exits precede new admission; [3A](./CHECKPOINT_3A.md), [3B](./CHECKPOINT_3B.md) | LOCAL: recovery/exit state transitions tested | Inclusion, processing transactions and keeper availability remain external; no unconditional wall-clock exit |
| C04: exact execution | Supported zero-fee bounded traces through ticks/limits/gaps; [4B](./CHECKPOINT_4B.md), [oracle tests](../contracts/test/OtterExecutionOracle.t.sol) | LOCAL: reference/oracle/core comparisons agree in tested supported domain | No extrapolation to all core inputs/fees or unbounded concavity; full selected execution/domain obligations under G2 |
| C05: original signed minima | Every accepted filled original on both sides under current settlement arithmetic; [4I](./CHECKPOINT_4I.md), [math](../contracts/src/OtterMath.sol) | LOCAL: the accepted minority underpayment path is rejected | Rejection does not prove execution liveness or canonical payments; G1/G3 remain |
| C06: historical rewards | Admitted opening full-range owner roster and funded historical pot; [6A](./CHECKPOINT_6A.md), [historical tests](../contracts/test/OtterHistoricalRewards.t.sol) | LOCAL: later LP entry cannot capture recorded past rewards | Joint utility, capital/range/entry choices and concentrated weights still require G4/G2 |
| C07: canonical settlement | Every feasible submitted direction/fill/payment/refund vector from a complete selected rule; [settlement](../contracts/src/OtterSettlement.sol), [math](../contracts/src/OtterMath.sol), R2 in [brief](./MECHANISM_REVIEW_BRIEF.md) | OPEN: current verifier permits noncanonical feasible outcomes | Unique versioned rule and accepted complete recomputation/witness; reject incorrect feasible/zero outcomes and counterfactual omissions |
| C08: original-domain coverage | Same opening, every integer input through each original/retained side budget; [4P](./CHECKPOINT_4P.md), [4Q](./CHECKPOINT_4Q.md), [requirements](./ORIGINAL_DOMAIN_REQUIREMENTS.md) | LOCAL: complete small one-sided prefixes required before experiments; full original fields retained | Large/two-sided original computation and affordable accepted witness; a missing/partial prefix cannot be treated as complete |
| C09: minimum delivery existence | Fixed one-sided single-swap fill backed only by represented output before extra obligations; [4R](./CHECKPOINT_4R.md), [inspector](../web/src/protocol/minimumFeasibility.ts) | LOCAL analytical criterion: integer payments meeting all original minima exist iff their sum <= output; some positive-ask batches have no positive-output feasible fill | A useful allocation/delivery policy with incentive proof; a minimum frontier is not a new welfare rule or final token delivery guarantee |
| C10: integer ask-response truthfulness | Fixed direction/opening/others/true budget, single record with linear raw-unit utility, efficient fills and deterministic whole payments; [4S](./CHECKPOINT_4S.md), [menus](../web/src/protocol/reportMenu.ts) | SCOPED CONFLICT: complete native liquidity-2 domain F(0..4)=0,0,1,1,1 has deliverable/funded efficient target inputs 2 and 0; truthful payment difference must be in [1/8,3/8], containing no integer | A proposal must state which premise changes and prove retained guarantees. Funding alone, alternate rounding or loser payments cannot preserve these endpoint responses |
| C11: pivot funding/grouped delivery | Complete original one-sided raw linear-welfare hypothesis, record and address removals; [4Q](./CHECKPOINT_4Q.md) | SCOPED CONFLICT: original-record pivots can be unfunded; an address-funded aggregate can still miss the sum of signed record minima | No adoption of address grouping, changed delivery or payment distribution without a full rule and proof |
| C12: full user/builder incentives | Both directions, budget/value deviations, controlled aliases, ties/grinding and specified surplus/fee treatment; [G1–G4 brief](./MECHANISM_REVIEW_BRIEF.md) | OPEN: finite single-trader necessary certificates do not establish the complete strategy space | Complete utility and rule; proof and independent falsification covering all declared strategies; no inference from signing/nonce integrity |
| C13: integer cost-grid candidate | Fixed one-sided certified integer-concave lot table and exact integer per-lot costs; [4G](./CHECKPOINT_4G.md) | CONDITIONAL internal argument: funding and feasible same-direction incentives under its stated assumptions | No automatic rounding of original values; whole two-sided domain, repeated-price support and joint-role guarantees remain unproved; candidate is not selected |
| C14: fractional/exact-lot repairs | Original valuation/delivery, exact spot matching and actual residual execution; [4F](./CHECKPOINT_4F.md), [4G](./CHECKPOINT_4G.md) | SCOPED CONFLICT: fixed credits can retain fractions without delivering signed whole output; generic spot/exact residual/next-price lots can exceed admitted asset bounds | Full backing, redemption, input feasibility, valuation and future supported-price argument for any representation proposal |
| C15: combined trader/LP rewards | Fixed actual core opening/trade, exact candidate trader pivots and actual reward cash; [6B](./CHECKPOINT_6B.md), [composition test](../contracts/test/OtterRewardComposition.t.sol) | SCOPED CONFLICT: an existing LP trader can improve trade-plus-LP cash by altering another trader's pivot; candidate book is stubbed | G4 proof for controlled roles, LP principal, entry/range timing and repeated epochs; historical ownership is not sufficient |
| C16: expanded auctions and wallet | Native/ERC20 flows, concentrated auction support and current hardened deployment; [status](./COMPLETION_STATUS.md), [wallet](../web/README.md) | OPEN end to end: concentrated auctions gated; wallet deployment value null; old addresses/build are historical | Supported mechanism/domain, reviewed configuration and authorized current testnet/solver/wallet/recovery/LP demonstration |
| C17: inclusion/MEV resilience | Named ordering/inclusion and congestion environment, compatible rule and builder strategy space; [paper section 8](https://arxiv.org/html/2609.03474v1#S8), [brief](./MECHANISM_REVIEW_BRIEF.md) | OPEN for this implementation: censorship resilience is not delivered by a contract digest, permissionless fallback or bounded epoch | State external assumptions and failure semantics; no unconditional MEV-proof/always-included claim |
| C18: economic/security/impact claims | Complete actual costs and fair supported workloads; [grant scope](./GRANT_RESEARCH_SCOPE.md) | OPEN: no independent audit, current adoption metric or validated universal execution/profit advantage | Independent reports; complete verifier/solver/calldata/latency/claim costs; truthful observed impact and comparable workloads |

## Minimal compatibility obligations for any next proposal

All are required together for production claims. They are not independent boxes
that can be closed by unrelated passing tests.

1. **Preserve types and delivery deliberately (G1).** State actual sold/payment
   assets, valuation precision, budget/net-flow gate, original record minima,
   transfer bounds and treatment of unspent escrow. A new field/grid/lot/credit
   asset/fee is a product change with consequences, not harmless rounding.
2. **Define complete useful outcomes (G1/G2).** Specify both-side eligibility,
   common units if any, dominance/direction/ties, allocation, residual execution,
   trader payments, refunds, surplus and every same-rule counterfactual. Define
   behavior at zero output, unsupported capacity and next opening prices.
3. **Prove compatible incentives (G1/G4).** Account for C10's endpoint conflict,
   C11's original-record minima and C15's joint cash gain. Cover value/budget,
   identities, directions, economic LP/builder roles and the declared horizon.
   Sampling only convenient asks or treating every address as a real user cannot
   prove the original target. Randomization needs expected-utility/delivery and
   backing definitions; it is neither adopted nor certified here.
4. **Match actual supported v4 execution (G2).** Establish both directional and
   sequential residual/next-price domain, finite capacity, staircase/gap behavior,
   full original requests and concentrated capital treatment. A successful quote
   is not evidence of the mechanism's concavity or full-domain assumptions.
5. **Enforce and measure everything (G3).** Bind original batch, code/config,
   opening state/ownership/policy and the complete computation; reject omission,
   wrong tie/direction/fill/transfer and feasible noncanonical outcomes. Measure
   worst supported verification, not the current feasibility test's gas.
6. **Keep recovery and independent review.** Preserve custody/recovery/minimum
   protections and explicitly disclose rejected/unexecutable cases. Obtain scoped
   mechanism and security review, respond to findings and demonstrate the stable
   supported stack before advertising implementation guarantees.

## Decision tree and stopping rule

- A concrete proposal satisfying these obligations proceeds to reference and
  adversarial checks, independent mechanism review, and measured enforcement.
- A proposal requiring altered assets/values/minima/budgets/participant rules or
  weaker guarantees is documented with consequences for the user's decision;
  it is not quietly integrated under the original claims.
- If the fixed target is incompatible under specified premises, the deliverable
  is a qualified argument/counterexample and explicit alternatives. This can be
  useful research while production gates remain closed.

Do not add another variant merely to grow test coverage. Name the unresolved
claim, proposed escape from an existing conflict, expected acceptance evidence
and scope before implementing an experiment. The next mechanism artifact should
be a complete proposal or a precisely scoped incompatibility result; no ready
compatible rule has been produced by this documentation checkpoint.

## Evidence and language for an application

Use “research prototype,” “local supported-domain execution/recovery evidence,”
“internally checked counterexample” and “independent review proposed.” Do not use
“paper guarantees implemented,” “audited,” “production ready,” “sybil proof,”
“best profit,” or “complete concentrated hook.” The paper's source attribution
is retained; the work proposed is extension analysis and reusable v4 evidence.

The [4S manifest](./EVIDENCE_MANIFEST_4S.json) identifies 297 selected runtime/test/
fixture/evidence bytes; current content verification is separate from the
historical passing test record. The [4T snapshot](./EVIDENCE_MANIFEST_4T.json) adds
this claim register. Neither is a signature, audit or proof certification.
See [grant readiness](./GRANT_READINESS.md) for the separate submission-packet
checklist and [the application draft](./GRANT_APPLICATION_DRAFT.md) for reusable
local wording with undecided business facts kept pending.
