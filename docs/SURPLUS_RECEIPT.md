# The surplus receipt

A batch auction reports a clearing price. That answers "what did I pay?" and says
nothing about "what value did this batch create, and who got it?"

Otter keeps that value. The surplus is the difference between what the pool
actually produced and what the outcome paid traders. It is routed to the liquidity
providers who were present when the epoch opened. This document describes how that
attribution is published, and how to reproduce it without trusting anyone.

## What is claimed, precisely

- A settlement publishes a **summary** of one epoch: input, payout, realised
  surplus, the model's prediction, the caller, and how many opening positions
  shared it.
- Each opening LP's share is already published as `RewardAllocated` from
  `OtterRewardLedger`. The summary points at that record rather than duplicating
  it, because duplicating it would cost gas for information already on chain.
- The **summary** is recomputable from calldata, the opening snapshot and the
  event. The **band is not**: it needs the per-order outcome arrays, which are
  calldata and not repeated in the event. The band therefore lives in the offline
  receipt, and the docs say so wherever it is quoted.

## What is not claimed

- **Not canonical.** The verifier accepts any *feasible* outcome, not the
  welfare-optimal or uniquely-correct one. A solver has discretion; the receipt
  measures the size of that discretion instead of asserting it away. One-sided
  canonical enforcement was attempted and stopped at a documented mismatch —
  `docs/ONE_SIDED_CANONICAL.md`.
- **Not audited.** No independent review has been performed.
- **Not "MEV-resilient".** The structural gate (no individual order can be
  sandwiched) is real and demonstrated. The economic guarantees over rounding,
  concentrated liquidity and combined trader/LP roles remain open.
- **Full-range only.** Concentrated positions can be custodied on pools that are
  not used for batching, but they are refused on a registered batch pool, because
  a range position would make the curve the auction verifies against invalid.

## The standard

`contracts/src/interfaces/ISurplusReceipt.sol`:

```solidity
event SurplusReceipt(
    bytes32 indexed poolId,
    uint256 indexed epoch,
    bytes32 indexed snapshotHash,   // binds the receipt to price, liquidity, roster
    uint256 totalIn,                // dominant input the verifier accepted
    uint256 paid0,                  // paid to traders in currency0
    uint256 paid1,                  // paid to traders in currency1
    uint256 surplus,                // realised residual routed to opening LPs
    uint256 modelledSurplus,        // OtterMath prediction
    address solver,                 // who submitted the outcome
    uint256 lpCount                 // opening positions with weight
);
```

**Payouts are per currency, not summed.** The dominant side is paid in the token it
receives; the minority side is paid in the token it receives, which is the opposite
one. A single `totalPaid` field would add two different assets and produce a number
in no unit at all — the first version of this interface did exactly that, and
`OtterSurplusReceipt.t.sol` now settles a two-sided batch to keep it from coming
back.

`solver` is the account that called `settle`. Within the exclusivity window that is
the configured solver; afterwards settlement is permissionless, so it may be any
account. The field records who acted, not who was authorised.

`modelledSurplus` differs from `surplus` by the part of the discretisation
allowance v4 did not consume — see `CORRECTIONS.md` C10. Publishing both turns
every settlement into a live re-measurement of that gap.

Emitted even when the pot is zero, so "settled with nothing for LPs" is
distinguishable from "not settled".

## Reproducing a receipt

Offline, from the committed fixture, with no RPC and no wallet:

```sh
cd solver
npm run receipt
```

That writes `fixtures/receipt.json` and prints its SHA-256. The digest is over the
file with the `digest` key removed, so anyone can recompute it:

```sh
node -e '
const r = require("./fixtures/receipt.json");
const { digest, ...rest } = r;
const body = JSON.stringify(rest, (_, v) => typeof v === "bigint" ? v.toString(10) : v, 2) + "\n";
console.log("0x" + require("node:crypto").createHash("sha256").update(body).digest("hex") === digest
  ? "matches" : "MISMATCH");
'
```

The algorithm is SHA-256, named in the file as `digestAlgorithm`. It is **not**
keccak256: the solver package carries no crypto dependency, and Node's `sha3-256`
is NIST SHA-3, a different function. Labelling it keccak would be false precision.

## The solver discretion band

The receipt reports, per dominant order, the interval of payments the verifier
would accept:

| Bound | Source |
| --- | --- |
| `irFloor` | the signed minimum, rounded up (`ceil(ask * y / WAD)`) |
| `spotCap` | `x <= sigma0 * y` |
| `marginalCap` | `x <= settledTotal - F~(totalIn - y)` |

`acceptedLow = irFloor`, `acceptedHigh = min(spotCap, marginalCap)`. A cap below
the floor is an **empty interval** — the verifier rejects every payment there — and
is reported as `null` rather than clamped to zero.

This is the **verifier's tolerance**, not the maximum a solver could extract from a
real pool. It is the honest quantity to publish: a wide band means wide discretion,
and concealing that would defeat the point.

## The canonicality ledger

`solver/src/ledger-cli.ts` (`npm run ledger`) compares a submitted fill against the
exact one-sided optimum on a finite table.

Read its scope before quoting a number:

- **One-sided.** Minority orders settle at spot and are excluded; mixing them into
  a dominant-side welfare objective would double-count.
- **Rescaled.** `discrete-research.ts` is bounded to 64 lots, so quantities are
  divided by a lot size that fits and the lot size is reported. The comparison is
  exact within that domain, **not at the original magnitudes**.
- **"Canonical" means welfare-maximising on this exact table**, not the paper's
  canonical allocation or payments.

## Which batch is which

The receipt describes **`fixtures/demo-batch.json`**, a six-order solved fixture. It
is not the on-chain `OtterSandwichDemo`, which is a two-order batch whose single
dominant seller leaves ~6 wei of structural dust rather than a 1.255e18 surplus.
See `docs/UNIQUE.md` for the three datasets side by side.

## Files

| Path | What |
| --- | --- |
| `contracts/src/interfaces/ISurplusReceipt.sol` | the event definitions |
| `contracts/test/OtterSurplusReceipt.t.sol` | event fires; agrees with the ledger |
| `solver/src/receipt-cli.ts` | deterministic receipt + discretion band |
| `solver/src/ledger-cli.ts` | canonicality ledger |
| `fixtures/receipt.json` | committed receipt for the demo batch |
| `fixtures/canonicality-ledger.json` | committed ledger |
| `docs/IMPOSSIBILITY.md` | what the finite-integer evidence rules out |
