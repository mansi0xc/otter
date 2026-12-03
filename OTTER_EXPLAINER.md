# Otter, Explained From Zero

A plain-language guide to this repository, written so someone with no DeFi
background can understand it *and* explain it to a judge, investor, or reviewer.

Read it in order. Each part builds on the last. The last two sections (pitch
script and Q&A) are the ones to rehearse.

---

## The 60-second pitch (memorize this)

> Otter is a research prototype that turns a Uniswap v4 pool into a **batch
> auction**. Instead of letting every trade hit the pool one at a time — where
> bots can front-run and back-run it ("sandwich" it) — traders submit signed
> orders into a short time window. An off-chain solver computes one fair outcome
> for the whole batch. The smart contract checks that the outcome is valid, sends
> only the **net imbalance** through the pool, and gives the leftover surplus to
> the liquidity providers instead of to MEV bots. It implements an academic paper
> on MEV-resistant market makers on top of Uniswap v4's hook system. The
> engineering (escrow, custody, refunds, execution quoting) is built and tested;
> the hard economics — proving the integer version keeps the paper's incentives —
> is still open research and is what a grant would fund.

---

## Part 0 — The vocabulary you actually need

Before any Uniswap detail, five ideas:

1. **Token.** A digital asset on a blockchain, e.g. USDC or ETH. ERC-20 is the
   standard interface for a fungible token.

2. **AMM (Automated Market Maker).** A smart contract holding two tokens that
   lets you trade against *the contract* instead of finding a human buyer. The
   price is set by a formula. Uniswap's classic formula is constant product:

   ```
   x · y = k
   ```

   `x` = amount of token X in the pool, `y` = amount of token Y, `k` = a
   constant. If you take X out, `x` drops, so `y` must rise — meaning X gets
   more expensive. That automatic price movement is **slippage**.

3. **LP (Liquidity Provider).** The person who deposits the two tokens into the
   pool. LPs earn a cut of every trade (a "fee"). They are the market makers.

4. **Swap.** One trade: you put token A in and get token B out.

5. **Smart contract.** A program on the blockchain. It runs exactly as written,
   cannot be changed after deployment, and anyone can call it. This is why
   "the contract verifies the math" is a meaningful claim.

That's enough to start. Everything else is defined when it appears, and there is
a glossary at the end.

---

## Part 1 — Uniswap v4 and hooks, from zero

### 1.1 What Uniswap v4 changed

Uniswap v4 is a rewrite of Uniswap's exchange. Four changes matter here:

- **One giant contract.** In v2/v3, every trading pair was its own contract. In
  v4 there is a single `PoolManager` contract that holds the state of *all*
  pools. A pool is identified by a small record:

  ```
  PoolKey = { currency0, currency1, fee, tickSpacing, hooks }
  ```

- **Flash accounting.** v4 does not move tokens on every step. It tracks "who
  owes what" internally and settles only the **net** at the end. Cheaper.

- **Hooks.** Custom contracts the `PoolManager` calls at defined moments. This
  is the feature Otter is built on.

- **Native ETH and ERC-6909 claims.** v4 can hold ETH directly (no wrapping) and
  represents internal balances as ERC-6909 tokens (explained in 1.4).

### 1.2 What a hook is

A hook is a contract with specific function names. The `PoolManager` calls them
before and after events in a pool's life:

```
beforeInitialize / afterInitialize         -- pool creation
beforeAddLiquidity / afterAddLiquidity     -- LP deposit
beforeRemoveLiquidity / afterRemove...     -- LP withdrawal
beforeSwap / afterSwap                     -- every trade
beforeDonate / afterDonate                 -- donations
```

Think of it as **middleware** in a web server. A request (a swap) comes in;
middleware (`beforeSwap`) runs; then the main handler (the swap math); then
middleware again (`afterSwap`).

Crucially, **a hook can revert**. If `beforeSwap` reverts, the swap reverts. That
is how a hook can say "you are not allowed to trade here."

### 1.3 The address-bit trick (the confusing part)

The `PoolManager` does not store a list of which callbacks a hook wants. Instead,
**the lowest 14 bits of the hook contract's address are on/off switches**. Bit 7
means "call `beforeSwap`". Bit 11 means "call `beforeAddLiquidity`". And so on.

```
if (hookAddress & 0x80 != 0)  ->  call beforeSwap
```

Consequences:

- You cannot deploy a hook at a random address. You must **mine** a deploy salt
  until the resulting address has the right low bits. That is what `HookMiner`
  does (`contracts/test/utils/HookMiner.sol` in this repo).
- It is cheap (one bitwise check instead of a storage read) and immutable (you
  cannot turn a callback on later by mistake).

**Otter's switches:** `beforeSwap` (0x80) + `beforeAddLiquidity` (0x800) +
`beforeRemoveLiquidity` (0x200) + `beforeDonate` (0x20) = **0x0AA0**. The current
deploy script also mines `beforeInitialize` (0x2000), for a total of **0x2AA0**.
That is a great detail to drop in a pitch — it proves you understand the
mechanism, not just the buzzword.

**Historical note worth knowing before you quote an address.** The September
2026 Sepolia hook is at `0xa4eb62f1A79856b030ce08B4A4E95fDd22C64a80`, whose low
14 bits are `0x0A80` — swap, add and remove liquidity, **no** before-donate. That
instance predates the donation ceiling, so `MAX_UNCOLLECTED_DONATIONS` was never
enforced there. An earlier revision of this file printed the sum as `0x0A20`,
which is neither the four-flag total nor the deployed value.

### 1.4 ERC-6909 in plain English

"ERC" is just a numbered Ethereum standard, like an RFC number for email.

- **ERC-20** = one contract, one fungible token.
- **ERC-721** = one contract, many unique NFTs.
- **ERC-1155** = one contract, many token *types* (games use this).
- **ERC-6909** = a stripped-down ERC-1155: one contract, many ids, balances per
  id, with the expensive optional features removed. It is the "minimal
  multi-token" standard.

**Why Uniswap needs it — the casino analogy.** The `PoolManager` holds everyone's
tokens. Instead of handing real tokens back and forth on every step, it gives you
**chips** — an internal IOU like "the manager owes you 500 USDC". Those chips are
ERC-6909 claims. Only when you leave do you exchange chips for real tokens
(`poolManager.take(...)`), and you can destroy chips with
`poolManager.burn(...)`.

**Why Otter cares.** Otter wraps LPs in a **vault**:

```
LP deposits tokens  ->  OtterLiquidityVault  ->  PoolManager holds the tokens,
                                                 the vault holds the ERC-6909 claim,
                                                 the vault records "alice owns 40%"
```

On exit, the vault burns its chip and takes real tokens to the LP
(`OtterLiquidityVault.claim`, around line 378). The vault exists because Otter
needs to know *who beneficially owns liquidity* in order to pay them the batch
surplus. Raw PoolManager positions do not carry that identity.

### 1.5 The actual Otter hook, decoded

From `contracts/src/OtterHook.sol`:

```solidity
function beforeSwap(address sender, PoolKey calldata key, ..., bytes calldata)
    external view onlyPoolManager
    returns (bytes4, BeforeSwapDelta, uint24)
{
    if (sender != settlement) revert BatchOnly(sender);
    liquidityVault.assertBatchSupported(PoolId.unwrap(key.toId()));
    return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
}
```

- `onlyPoolManager` — nobody can fake a hook call.
- `if (sender != settlement) revert` — **only Otter's settlement contract may
  trade on this pool**. Normal users cannot swap directly.
- `assertBatchSupported` — reject the pool if it has unsupported (concentrated)
  liquidity.
- The return values mean "I approve, do not change the amounts, do not change the
  fee." This hook is a **gate**, not a brain.

The LP functions do the same:

```solidity
if (sender != address(liquidityVault)) revert VaultOnly(sender);
if (orderBook.isBatchActive(poolId)) revert ActiveBatch(...);
```

Only the vault may add or remove liquidity, and nothing may change while a batch
is running. That is the whole hook.

### 1.6 How a swap flows through v4

```
Your contract                      PoolManager
     |-- unlock(callbackData) ------->|   (flash accounting on)
     |<-- unlockCallback(data) -------|
     |-- swap(poolKey, params) ------>|-- beforeSwap hook --> OtterHook
     |                                |-- core AMM math
     |                                |-- afterSwap hook
     |<-- BalanceDelta ---------------|
     |-- settle() / take() ---------->|   (pay net / collect net)
```

Otter's `OtterSettlement` uses exactly this: `poolManager.unlock(...)`, and
inside the callback performs **one zero-fee swap of the batch's net residual**.

---

## Part 2 — The problem: MEV and sandwich attacks

### 2.1 What MEV is

**MEV** = Maximal Extractable Value. It is money that can be made by choosing
*which transactions go into a block and in what order*. On a public blockchain,
a "block builder" (or a bot paying them) can reorder your trade.

### 2.2 The sandwich attack

You want to buy token X. You submit a swap. A bot sees it before it executes and:

1. **Front-runs you:** buys X first, pushing the price up.
2. **You execute:** you buy X at the now-higher price.
3. **Back-runs you:** sells the X it just bought at the new higher price.

The bot profits. You pay more. The pool's LPs do not capture that profit — the
bot does. This is the most common MEV attack and the reason "MEV-resistant AMM"
is a real research goal.

### 2.3 Why a batch auction changes this

In a batch auction, traders do not execute one at a time:

- All orders in a window are collected together.
- They are matched/cleared as **one outcome**.
- Only the **net imbalance** touches the pool.

Now a bot cannot sandwich *one* trade: there is no individual trade to surround.
If a bot submits an order, it just joins the batch and is cleared with everyone
else. The extracted value that would have gone to the bot instead shows up as
**surplus**, which the mechanism routes to LPs.

This is the core idea of the Otter paper.

**Caveat you must say out loud (it is in the repo):** the paper's guarantees
assume censorship resistance at the consensus layer (Theorem 23). A testnet, or
any chain where a builder can drop your transaction entirely, does not provide
that. The README states this explicitly. Saying it makes you credible.

---

## Part 3 — Otter's mechanism in plain English

### 3.1 The curve

The paper models the pool as a constant-product curve written differently:

```
F(y) = x0 - k / (y0 + y),    k = x0 · y0
```

Read it as: if the dominant side sells `y` units of Y into a pool with reserves
`(x0, y0)`, it receives `F(y)` units of X. It is the same constant product, just
expressed as "output as a function of input."

A real Uniswap v4 pool is *concentrated liquidity*, not plain constant product.
But inside a range where liquidity `L` is constant, v4 math **is** constant
product on "virtual reserves":

```
r0 = L / sqrt(P)      r1 = L · sqrt(P)      r0 · r1 = L²
```

That is how Otter recovers the paper's `(x0, y0)` from a live v4 pool. It is exact
only while `L` does not change during the swap — which is why the legacy auction
is **gated to full-range liquidity** (see `OtterPoolMath` in `OtterHook.sol`).

### 3.2 What a batch looks like

Each order is a signed message saying:

- which pool,
- which token I am selling,
- **ask** — the minimum price per unit I will accept,
- **budget** — the maximum amount I am willing to sell,
- deadline, nonce, epoch, config version, max execution time.

Traders never send tokens to the pool directly. They **escrow** their budget in
the order book contract when the order is submitted.

When the window closes, the batch is split into two sides:

- **Dominant side** — the side with more total volume.
- **Minority side** — the smaller side.

The rule (from the paper):

1. Every eligible **minority** order fills **in full at the current spot price**
   (no auction, no slippage).
2. The majority of the dominant side's input is used to serve them.
3. The **remaining net imbalance** is swapped through the v4 pool, priced by the
   curve.
4. The difference between what the pool produced and what traders are paid is the
   **burn** — the surplus — which goes to the LPs.

### 3.3 A one-sided numeric example (simplified, illustrative)

Pool: 1000 X and 1000 Y. Only Y-sellers exist in this batch, total 70 Y.

- The net imbalance is 70 Y.
- Swap 70 Y into the pool: new Y = 1070, so X = 1,000,000 / 1070 = 934.58.
- The pool returns `1000 − 934.58 = 65.42 X`.
- The solver may pay the Y-sellers **at most 65.42 X in total** (feasibility).
- Whatever it does not pay is the burn, sent to LPs.

In a two-sided batch, the minority side supplies fresh tokens at spot, which is
why dominant traders can do better than swapping the whole amount directly
through the pool. The exact two-sided formula is the paper's `F~`; do not try to
derive it in a pitch — describe the shape as above.

### 3.4 What the contract checks ("Theorem 12 invariants")

`OtterMath.verify` checks that a proposed outcome is *legal*. In plain terms:

- **Budget:** nobody sells more than they escrowed.
- **Spot bound:** nobody receives better than spot in a way that breaks the curve.
- **IR (individual rationality):** every trader receives at least their signed
  ask per unit. If not, the order would not have been worth submitting.
- **Dominance:** the dominant side is large enough to make the split valid.
- **Marginal bounds:** no single trader gets more than their marginal
  contribution to the batch.
- **Non-negative burn:** the surplus cannot be negative.

If all pass, the batch is feasible. (Important nuance: *feasible* is not the
same as *the uniquely correct* outcome — see Part 6.)

### 3.5 Why this is supposed to resist MEV

- Individual orders are never exposed to the pool one at a time.
- Only the net residual is swapped, so there is nothing to sandwich.
- The batch contents are committed with a digest, so the solver cannot silently
  drop or reorder orders.

---

## Part 4 — The contracts and the end-to-end workflow

### 4.1 The pieces

| Contract | Job | Analogy |
|---|---|---|
| `OtterHook.sol` | Gatekeeper on the v4 pool | Bouncer |
| `OtterOrderBook.sol` | Holds escrowed orders, epochs, refunds, claims | Safety-deposit box + ledger |
| `OtterSettlement.sol` | Validates the batch outcome, does the net swap, distributes | Judge + cashier |
| `OtterMath.sol` | The feasibility checks | Rulebook |
| `OtterLiquidityVault.sol` | Owns LP positions, tracks who owns what | Custodian |
| `OtterRewardLedger.sol` | Pays surplus to opening LPs | Dividend payer |
| `OtterRewardMath.sol` | Computes LP reward weights | Share calculator |
| `OtterExecutionOracle.sol` | Read-only quote of what a swap would do | Simulator |

### 4.2 The lifecycle, step by step

**Step 0 — Setup.** Deploy the order book, the hook (which creates the vault),
the settlement contract (which creates the reward ledger). The owner registers a
pool. Registration enforces: the one approved hook, **zero fees**, and the vault
is the only liquidity manager.

**Step 1 — LPs deposit.** LPs go through the vault. The vault holds the position
and records each owner's share. When the epoch opens, the order book takes an
**opening snapshot**: pool price, liquidity, and up to 32 LP positions with their
capital weights. This snapshot is what rewards will be paid from.

**Step 2 — Traders submit orders.** A trader signs an order (EIP-712 signature —
the standard "sign structured data" format) and submits it, or a relayer submits
it for them. The order book:

- checks the signature (EOA via `ecrecover`, or a smart wallet via EIP-1271),
- checks the nonce has not been used,
- checks the epoch and config match,
- **pulls the trader's budget into escrow immediately**,
- appends the order to a rolling digest.

The digest is the commitment: settlement must later supply exactly these orders,
in this order.

**Step 3 — The window closes.** The batch moves from `Collecting` to `Closed`.
No new orders.

**Step 4 — The solver computes an outcome.** Off-chain, the solver:

- classifies dominant vs minority,
- fills the minority at spot,
- computes the dominant allocation using the curve,
- produces two arrays: `y[]` (amount sold per order) and `x[]` (amount received
  per order),
- checks the invariants.

**Step 5 — Settlement on-chain.** `OtterSettlement.settle` runs:

1. **Exclusivity check.** For a short window after close, only the configured
   solver may settle. After that, *anyone* can settle, so a batch can never be
   stuck if the solver goes offline.
2. **`consume`.** Replays the supplied orders and compares the digest. If an order
   was omitted, reordered, or inserted, this reverts.
3. **Build the curve.** Read the opening snapshot and recover virtual reserves.
4. **Classify.** Minority orders must fill exactly as the rule says and receive
   at least their signed minimum. Dominant orders are checked by `OtterMath`.
5. **`releaseFilled`.** Move the filled escrow to settlement. Unfilled budgets
   become the trader's claim in the order book.
6. **Swap the residual.** Inside `poolManager.unlock` / `unlockCallback`, swap
   the net input through v4. Measure what v4 actually paid.
7. **Conservation check.** `available = minority input + swap output` must be at
   least `totalPaid`. The difference is the realized burn.
8. **Fund payouts.** Credit each trader's output in the order book.
9. **Fund rewards.** Send the burn to the reward ledger, which splits it among
   the **opening** LP owners by weight. Later LPs get nothing from a past epoch.
10. **`completeExecution`.** Mark the batch `Settled`.

**Step 6 — Claims.** Traders withdraw their proceeds. LPs withdraw their surplus
rewards. Each claim is isolated: a failing transfer only breaks that one claim.

**Step 7 — Expiry path.** If no settlement happens before the execution deadline,
anyone can call `expire`. The batch becomes `Refundable`, and **each stored order
can be refunded independently** — no need to replay the whole array. This is real
engineering depth: a batch cannot get stuck, and one bad order cannot block
everyone else's refund.

### 4.3 The state machine

```
None -> Collecting -> Closed -> Executing -> Settled
                 \-> (deadline passes) -> Refundable
```

### 4.4 Safety details worth mentioning

These make you sound like the project is serious:

- **Exact-transfer accounting.** Every token transfer is checked to actually move
  exactly the intended amount (no fee-on-transfer surprises).
- **Solvency invariant.** `balance >= totalEscrow + totalClaimable`, checked
  around every asset call.
- **Reentrancy locks** on all state-changing external functions.
- **Nonce bitmap** — unordered nonces, one storage slot per 256 orders.
- **Signature hardening** — rejects malleable signatures, caps signature length
  and metering for smart wallets.
- **LP freeze during batches** — enforced by the hook, not just the app.

---

## Part 5 — The off-chain solver

The solver is a TypeScript program in `solver/`. It is not a service in the
traditional sense; it is a reference implementation and research lab.

- `curve.ts` — the paper's curve `F~`, its derivative, inverse, and the
  closed-form pivot computation.
- `onesided.ts` — the allocation rule and VCG pivot payments. Pivots are how you
  compute "what would this trader have gotten if they weren't here?" That is the
  standard way to make truthful bidding the best strategy (VCG mechanism).
- `fixed.ts` — an exact BigInt mirror of `OtterMath.sol`. It must match the
  Solidity operation-for-operation, and tests cross-check it.
- `execution.ts` — an independent BigInt model of a v4 swap, used to verify the
  on-chain oracle.
- `discrete-research.ts`, `transfer-research.ts`, `reward-composition-research.ts`
  etc. — research programs that search for counterexamples to candidate integer
  mechanisms.

The famous optimization: the pivot cost for all `n` orders can be computed in one
pass using a "layer-cake" closed form taken from the paper's Lemma 16. It is
25–57× faster than naive leave-one-out at large `n`, verified to 3.8e-10 relative
error over 4,000 random batches. **Do not claim to have invented it** — it is in
the paper's proof. The repo is explicit about this.

---

## Part 6 — Business model and value proposition (be honest)

### 6.1 There is no revenue in the code today

This is a **research prototype**, not a live business. There is no fee switch, no
token, no subscription, and the wallet is disabled by default. The repo is
explicitly targeting a **Uniswap Foundation research grant**, not a product
launch. If a judge asks "how does this make money?", the correct answer is:
*"It doesn't yet — it's research. Here is the value it creates and the plausible
paths to capture some of it."*

### 6.2 The value proposition

Three groups benefit, in theory:

1. **Traders** get MEV protection: no sandwiching, no front-running, one fair
   clearing price per batch.
2. **LPs** get the surplus that would otherwise be extracted by MEV bots. Today
   that value leaks out of the pool entirely; Otter routes it back.
3. **The ecosystem** gets a publicly verifiable, on-chain mechanism rather than a
   trusted off-chain operator.

### 6.3 Plausible ways value could be captured (future, not implemented)

- **Solver competition / order-flow auction.** Solvers compete to settle batches;
  a protocol fee on settlement or on surplus is a natural revenue line.
- **A small protocol fee on redistributed surplus.** Today the burn goes 100% to
  LPs; a cut could fund the protocol. (This changes incentives and would need
  re-proving — say so.)
- **Grants and research funding.** The realistic near-term model. The repo has a
  grant scope draft and a readiness checklist.
- **Integration/DAO licensing** is *not* a good story for an open-source hook.

### 6.4 How it compares to existing systems

Batch/order-flow systems already exist. Their
common pattern is an off-chain auction with a trusted solver and on-chain
settlement. Otter's distinction is that the **batch mechanism is defined and
verified inside the AMM on v4**, and the surplus is **redistributed to the LPs
who were present**, rather than captured by an external auction winner.

The repo is careful here: `README.md` says comparative economic evidence and
novelty claims are still part of the research work. Do not overclaim novelty.

### 6.5 The honest one-liner for investors/judges

> "Otter is a mechanism design research project with a working v4 prototype. The
> engineering is real and tested; the open question is whether the paper's
> incentive guarantees survive integer arithmetic and concentrated liquidity.
> Funding this buys a rigorous answer — either a deployable mechanism or a
> precise impossibility result."

---

## Part 7 — Current status: what is real, what is open

This section matters more than any other. Judges and reviewers *test* whether you
know your own limits. The repo documents them in `README.md`,
`CORRECTIONS.md`, and `reviews/COMPLETION_STATUS.md`.

### 7.1 Built and tested locally

- Authenticated LP custody and queued exits.
- Native ETH and ERC-20 escrow with exact-transfer checks.
- Bounded epochs (max 32 orders), signed orders, nonce bitmaps.
- Independent stored-order recovery and public expiry.
- Read-only execution oracle plus an independent BigInt execution model.
- Historical LP rewards for full-range pools (later LPs cannot capture past
  surplus).
- A Sepolia deployment from September 2026 (historical prototype, not the
  hardened build).
- A React dashboard and a hardened wallet (writes disabled by default).

### 7.2 Explicitly **not** solved

1. **The on-chain verifier accepts feasible but not canonical outcomes.** A
   solver can choose a valid-but-not-optimal allocation, and can pay traders less
   than the mechanism intends, diverting the residual. The README says this
   plainly. This is the single most important caveat.

2. **Integer incentive guarantees are unproven.** The paper's results are for a
   continuous model. Whole-token arithmetic introduces rounding, and the repo has
   reproducible counterexamples:
   - **E1:** whole-payment truthfulness conflicts. At certain prices, no
     whole-unit payment can be both individually rational and truthful.
   - **E2:** an existing LP who is also a trader can profit by misreporting their
     ask, because the reward they receive as an LP changes too. This is a
     combined-role failure.
   - Fractional redemption, cost-grid, and post-swap lot-limit limitations.

3. **Concentrated liquidity execution is gated.** Range positions can be
   *custodied*, but batch admission and swaps are blocked for pools with funded
   concentrated positions. The legacy auction only works on full-range liquidity.
   Why: the virtual-reserve identity `r0·r1 = L²` only holds while `L` is
   constant across the swap.

4. **v4's rounding differs from the paper's curve.** v4 rounds twice in the
   pool's favour, so it pays slightly less than `F` predicts. The fix is a
   measured "discretisation allowance" (~1 wei per 1.2% of price impact). This is
   the repo's most substantive original finding (CORRECTIONS.md C10).

5. **Mechanism gates G1–G4 remain open.** From `MECHANISM_REVIEW_BRIEF.md`:
   - **G1**: what is the complete discrete allocation/payment rule?
   - **G2**: how do finite capacity, tick gaps and post-swap prices change the
     assumptions?
   - **G3**: how does a caller prove the whole outcome within a gas budget?
   - **G4**: can combined trader/LP/builder roles preserve incentives?

6. **No independent review, no public solver, no live hardened deployment.** The
   repo says no reviewer has been contacted, the wallet manifest is null, and no
   public solver is running.

### 7.3 Why this honesty is a strength

The repo's own thesis is: *the next deliverable should be a complete mechanism
proposal or a precisely scoped impossibility result — not more tests.* If you
pitch it as "a finished MEV-proof exchange," you will be destroyed on the first
technical question. If you pitch it as "a serious prototype with a clearly
identified open research problem," you are credible and fundable.

---

## Part 8 — Pitch script and the questions you will get

### 8.1 The 3-minute walkthrough (say it in this order)

1. **Problem.** MEV bots sandwich trades and extract value that should belong to
   traders and LPs.
2. **Idea.** Batch trades into epochs, clear them together, send only the net
   through the pool, give the surplus to LPs.
3. **Why v4.** Hooks let us force "batch-only swaps" and "vault-only liquidity"
   directly at the pool level — no fork.
4. **What is built.** Escrow, signed orders, epochs, refunds, custody, a
   settlement verifier, an execution oracle, a solver, and a Sepolia deployment.
5. **What is open.** The integer mechanism: making the on-chain verifier enforce
   the canonical (not just feasible) outcome, and proving the incentives survive
   rounding and concentrated liquidity. That is the research ask.

### 8.2 Likely questions and short, safe answers

**Q: What is Otter in one sentence?**
A batch-auction AMM on Uniswap v4 that redistributes MEV surplus to liquidity
providers, built as a research prototype of an academic paper.

**Q: Why not just use an existing batch/order-flow system?**
Those are off-chain auctions with a trusted solver. Otter defines the batch
mechanism inside the AMM and verifies it on-chain, and routes surplus to the LPs
who were present. Comparative economic evidence is still pending — that is part
of the research.

**Q: How do you stop sandwiching?**
Trades never hit the pool individually. They are collected into a batch and only
the net residual is swapped, so there is no individual trade to front-run or
back-run.

**Q: What stops the solver from cheating?**
On-chain it checks that the batch contents match a committed digest, that every
trader receives at least their signed minimum, and that the outcome satisfies the
curve's feasibility invariants. **Honest caveat:** today it verifies
*feasibility*, not the canonical optimal outcome; a solver has some discretion.
Closing that is open research (gate G3).

**Q: What happens if the solver goes offline?**
After the exclusivity window, anyone can settle. If nobody does before the
deadline, anyone can expire the batch and each order is refunded independently.

**Q: How do LPs earn?**
From the surplus: the difference between what the pool produces and what traders
are paid. It is allocated to the LPs who were present at epoch open, by capital
weight. Later LPs cannot capture it.

**Q: Is it deployed?**
A historical prototype is on Sepolia with verified contracts and a transaction
record. The hardened build is not deployed; the wallet is disabled by default.

**Q: Do the paper's guarantees hold in your code?**
Not yet — and the repo says so. The continuous-model guarantees are the target.
Integer rounding and concentrated liquidity create real gaps, with documented
counterexamples. That gap is exactly what funding would address.

**Q: What is the biggest technical risk?**
That the integer version cannot preserve both truthfulness and individual
rationality with whole payments under concentrated liquidity — in which case the
research output is a precise impossibility result and a recommendation, not a
deployable product.

**Q: What is novel here?**
The implementation and the measurement work: exact cross-language math parity,
the v4 rounding-gap finding, the layer-cake pivot implementation, and the
counterexample suite. The mechanism itself is the paper's.

**Q: What would a grant buy?**
An independent mechanism review, a complete integer rule or a scoped
incompatibility result, concentrated-liquidity support, and independent security
review.

**Q: Does it work with any token?**
Escrow requires exact-transfer tokens (no fee-on-transfer). Native ETH and
standard ERC-20s are supported. Concentrated positions are custody-only right
now.

**Q: Can traders be censored?**
The paper's guarantee assumes consensus-layer censorship resistance. A single
sequencer or builder can still drop transactions. We state this as an assumption,
not a claim.

**Q: Why full-range only?**
The virtual-reserve identity `r0·r1 = L²` holds only while liquidity is constant
across the swap. Concentrated ranges need tick-aware settlement, which is
unfinished.

**Q: What is the burn?**
The realized surplus from a batch: `(minority input + pool output) − total paid
to traders`. It is cash, sent to the reward ledger and split among opening LPs.

**Q: Is this audited?**
No. There is no independent mechanism review and no security audit. The repo
records that explicitly.

### 8.3 Things never to say

- "It's production-ready."
- "It's guaranteed MEV-proof."
- "We invented the pivot algorithm." (It is the paper's Lemma 16.)
- "The contract enforces the optimal outcome." (It enforces feasibility.)
- "There's a live product / revenue."

---

## Appendix A — Glossary

| Term | Meaning |
|---|---|
| **AMM** | Automated Market Maker: a contract that prices trades with a formula. |
| **LP** | Liquidity Provider: deposits tokens into the pool, earns fees/surplus. |
| **Slippage** | Price movement caused by your own trade. |
| **MEV** | Maximal Extractable Value: profit from ordering/censoring transactions. |
| **Sandwich** | Front-run + back-run a trade to profit from its price impact. |
| **Batch auction** | Collect orders over a window, clear them together. |
| **Epoch / batch** | One collection window and its settlement. |
| **Surplus / burn** | Leftover value after paying traders; redistributed to LPs. |
| **Dominant / minority side** | Larger vs smaller side of a batch, by volume. |
| **Ask** | The minimum price a trader will accept, per unit. |
| **Budget** | The maximum a trader will sell. |
| **Escrow** | Funds held by the contract until settlement or refund. |
| **EIP-712** | Standard for signing structured data with a wallet. |
| **EIP-1271** | Standard for a smart contract to validate a signature. |
| **Nonce** | A one-time number that prevents replaying an order. |
| **Digest** | A hash commitment to the exact batch contents. |
| **VCG** | A mechanism where each participant pays the externality they impose; makes truthful bidding optimal. |
| **IR** | Individual Rationality: a participant is no worse off for participating. |
| **Hook** | A contract the v4 PoolManager calls at lifecycle points. |
| **PoolManager** | The single v4 contract holding all pools' state. |
| **Flash accounting** | Track deltas and settle only the net at the end. |
| **PoolKey** | The struct identifying a v4 pool (currencies, fee, tick spacing, hook). |
| **sqrtPriceX96** | v4's price encoding: square root of price, Q64.96 fixed point. |
| **Tick** | Discrete price step in concentrated liquidity. |
| **Concentrated liquidity** | Liquidity provided within a price range rather than everywhere. |
| **ERC-6909** | Minimal multi-token standard; v4's internal claim tokens. |
| **WAD** | Fixed-point number scaled by 1e18. |
| **Wei** | The smallest unit of ETH (1e-18 ETH). |
| **Oracle** | A read-only contract that reports what a swap would do. |
| **Vault** | Otter's LP custody contract. |
| **Gate** | A check that blocks an operation (e.g. batch-only swaps). |

## Appendix B — Where to look in the code

| Question | File |
|---|---|
| What does the hook enforce? | `contracts/src/OtterHook.sol` |
| How are orders stored/refunded? | `contracts/src/OtterOrderBook.sol` |
| How does a batch settle? | `contracts/src/OtterSettlement.sol` |
| What math is verified? | `contracts/src/OtterMath.sol` |
| How are LPs custodied? | `contracts/src/OtterLiquidityVault.sol` |
| How are rewards split? | `contracts/src/OtterRewardLedger.sol` |
| How is execution quoted? | `contracts/src/OtterExecutionOracle.sol` |
| How does the solver work? | `solver/src/curve.ts`, `onesided.ts`, `fixed.ts` |
| What is known to be wrong? | `CORRECTIONS.md`, `reviews/COMPLETION_STATUS.md`, `reviews/MECHANISM_REVIEW_BRIEF.md` |
| Deployment record | `deployment.md` |
| Pitch/packet material | `reviews/GRANT_APPLICATION_DRAFT.md`, `reviews/CLAIMS_AND_ACCEPTANCE.md` |

---

*This document is a teaching aid derived from the repository. Where it simplifies
for clarity (for example, the two-sided curve intuition in Part 3), the code and
the paper are authoritative.*
