# Otter: The Full Course

Going from "basic Solidity + Uniswap v1" to "can explain Otter to anyone and
answer any question without hesitating."

Each part is self-contained but builds on the previous one. Don't skip.

## Syllabus

| Part | Topic | Why it comes here |
|---|---|---|
| 1 | **Callbacks** | The single primitive that all of v4 and Otter is built on. Nothing else makes sense until this is solid. |
| 2 | Uniswap v1 → v4 in one arc | You know v1. This fills the gap: v2 factory, v3 concentrated liquidity, v4 singleton + hooks. |
| 3 | Concentrated liquidity and flash accounting | The two v4 concepts Otter's math and settlement depend on. |
| 4 | Hooks in depth | Address bits, `PoolKey`, what `beforeSwap` can and cannot do. |
| 5 | ERC-6909 and Otter's custody model | How v4 stores value internally, and why Otter wraps LPs in a vault. |
| 6 | The Otter idea: MEV, batches, the curve | The economic problem and the shape of the answer. |
| 7 | Otter math: F̃, dominant/minority, Theorem 12 | The actual mechanism, in plain English and then in code. |
| 8 | The order book: signed escrow, epochs, refunds | Where traders' money lives before and after settlement. |
| 9 | Settlement: the full batch lifecycle | The end-to-end walkthrough of one batch. |
| 10 | Vault, reward ledger, execution oracle | LP custody, surplus distribution, and execution quoting. |
| 11 | The solver: VCG pivots and the layer cake | What runs off-chain and why it is fast. |
| 12 | Research status and pitch drilling | What is open, what the counterexamples mean, and Q&A rehearsal. |

---

# Part 1 — Callbacks

## 1.1 The call direction that confuses everyone

In Solidity every function call has a caller, and `msg.sender` is that caller's
address — **not** the wallet that signed the transaction, but the *immediate*
previous caller.

```solidity
contract Vault {
    function deposit() external payable {}
}

contract Router {
    Vault vault;

    function depositIntoVault() external payable {
        vault.deposit{value: msg.value}();
    }
}
```

Alice calls `Router.depositIntoVault()`. The Router then calls `Vault.deposit()`.

Inside `Vault.deposit`:

- `msg.sender` is **the Router**
- `tx.origin` is **Alice**

This trips up everyone once. It is also the entire reason every Uniswap v4 hook
function starts with a check that the caller is the `PoolManager` — because the
hook is called by the PoolManager, never by the user directly.

**Rule to memorise:** `msg.sender` is the previous frame on the call stack.

## 1.2 What a callback actually is

A callback is a function on contract A that contract B calls **during B's own
execution**, because A asked B to do something for it.

Trace the control flow:

```
1. Alice calls A.start()
2. A.start() calls B.doWork()
3. B.doWork() calls A.onDone()      <-- THIS is the callback
4. A.onDone() returns to B
5. B.doWork() returns to A
6. A.start() returns to Alice
```

In code:

```solidity
interface ICallback {
    function onDone(uint256 result) external;
}

contract B {
    function doWork(ICallback target) external {
        uint256 result = 42;
        target.onDone(result);          // the callback
    }
}

contract A is ICallback {
    B b;

    function start() external {
        b.doWork(this);                 // "here is who to call back"
    }

    function onDone(uint256 result) external {
        require(msg.sender == address(b), "not b");
        // ... continue with result
    }
}
```

The analogy: you phone a restaurant and order food. They say they'll call you
back when it's ready. The callback is that return call. And — this matters — when
someone phones you claiming to be the restaurant, you check it actually is them.

## 1.3 Three things every callback must handle

**1. Authentication.** `onDone` is `external`. Literally anyone can call it. If
`A` does not check `msg.sender == address(b)`, an attacker calls `onDone(1e18)`
directly and `A` believes `B` said it.

**2. Reentrancy.** While `B` is inside `doWork`, its state may be half-updated.
The callback hands control to `A`, which can call back into `B`. That window is
where the classic reentrancy bugs live. Otter's answer: `nonReentrant` on every
state-changing external function, plus explicit state machine states
(`Collecting`, `Executing`, …).

**3. Atomicity.** If `onDone` reverts, then `doWork` reverts, then `start`
reverts. One transaction. All or nothing. Callbacks do not create partial
success.

## 1.4 Why would you ever want a callback?

Because `B` needs to hand control back to `A` **while `B` is still in the middle
of its own operation.** `B` cannot just return a value, because `A` needs to act
*before* `B` finalises.

Two reasons this happens in practice:

- `B`'s internal state is temporarily open, and `A` must do several things inside
  that window.
- `B` has no idea what `A` wants to do. Only `A` knows, so `B` must ask.

## 1.5 Uniswap v4 uses two different callbacks

### Type 1 — hook callbacks (pool → your hook)

The `PoolManager` calls your hook around lifecycle events:

```
PoolManager.swap()
   -> hook.beforeSwap(...)   // you may revert to block it, or return modified values
   ...core AMM math...
   -> hook.afterSwap(...)
```

This is a callback in the purest sense: the pool knows nothing about your logic,
so it gives you a turn.

### Type 2 — `unlockCallback` (pool → your contract, mid-operation)

This is the one nobody explains properly.

**Flash accounting in one sentence:** v4 does not move tokens on every step. It
records how much each participant owes or is owed, and settles only the net at
the end.

But the manager cannot record your balance until it knows what you did, and it
will not let you do several operations across separate transactions. So it hands
you control in the middle:

```
You:          poolManager.unlock(data)
PoolManager:  marks itself locked, then calls YOUR unlockCallback(data)
   You:         poolManager.swap(...)      -> now you owe X, are owed Y
   You:         pay X, take Y
PoolManager:  your callback returns; checks you are net zero; unlocks
```

Analogy: you open a **tab at a bar**. Opening the tab is `unlock`. While the tab
is open you can order several drinks — several swaps — without paying after each
one. When you close the tab, the bar settles the net.

**The key sentence:** the unlock callback exists so one transaction can perform
several pool operations and settle them all at the end, atomically.

## 1.6 The callback in Otter's own code

`OtterSettlement` must push the batch's net residual through the v4 pool. It
cannot do that without `unlock`.

The sending side (`contracts/src/OtterSettlement.sol`):

```solidity
function _unlock(bytes memory data) private returns (bytes memory result) {
    if (_callbackPending) revert InvalidCallback();
    _callbackHash = keccak256(data);
    _callbackPending = true;
    result = poolManager.unlock(data);
    if (_callbackPending) revert InvalidCallback();
    delete _callbackHash;
}
```

Line by line:

1. Refuse if an unlock is already in flight — no nesting.
2. Remember a hash of the data we are about to send.
3. Set a flag: "I expect a callback."
4. Call `poolManager.unlock(data)`. The manager will call us back on
   `unlockCallback` *before this returns*.
5. After it returns, the flag must be false — the callback must have run and
   cleared it. If it is still true, no callback happened. Revert.
6. Clear the hash.

The receiving side:

```solidity
function unlockCallback(bytes calldata data) external returns (bytes memory) {
    if (msg.sender != address(poolManager)) revert NotPoolManager();
    if (_reentrancyLock != 2 || !_callbackPending || keccak256(data) != _callbackHash) {
        revert InvalidCallback();
    }
    _callbackPending = false;
    // ... decode, swap, settle ...
}
```

Four checks, each stopping a specific attack:

| Check | What it stops |
|---|---|
| `msg.sender == poolManager` | A stranger calling `unlockCallback` directly to make the settlement move funds |
| `_reentrancyLock == 2` | Being invoked outside of `settle()` |
| `_callbackPending` | A callback we never initiated |
| `keccak256(data) == _callbackHash` | A callback carrying *different parameters* — a different amount or direction than we committed to |

The hash check is the subtle one. The manager faithfully returns exactly the
bytes you passed into `unlock`. Hashing them proves those bytes are the ones
**you** chose, not ones an intermediary substituted.

## 1.7 The full call graph of one Otter settlement

This table is the single most useful thing in Part 1. If you can redraw it from
memory, you understand the architecture.

| # | Caller | Callee | Function | Purpose |
|---|---|---|---|---|
| 1 | Trader | `OtterOrderBook` | `submit` | Escrow budget + record order |
| 2 | Solver / anyone | `OtterSettlement` | `settle` | Start settlement |
| 3 | `OtterSettlement` | `OtterOrderBook` | `consume` | Verify digest, close window |
| 4 | `OtterSettlement` | `OtterOrderBook` | `releaseFilled` | Move filled escrow out |
| 5 | `OtterSettlement` | `PoolManager` | `unlock` | Open the flash session |
| 6 | `PoolManager` | `OtterSettlement` | `unlockCallback` | ← **the callback** |
| 7 | `OtterSettlement` | `PoolManager` | `swap` | Swap the net residual |
| 8 | `PoolManager` | `OtterHook` | `beforeSwap` | Gate: only settlement may swap |
| 9 | `OtterSettlement` | `PoolManager` | `sync` / `settle` / `take` | Pay and collect net |
| 10 | `OtterSettlement` | `OtterOrderBook` | `creditPayouts` | Credit trader outputs |
| 11 | `OtterSettlement` | `OtterRewardLedger` | `creditEpoch` | Send surplus to LPs |
| 12 | `OtterSettlement` | `OtterOrderBook` | `completeExecution` | Mark batch settled |

Two separate callbacks are visible here: step 6 (from the PoolManager back into
settlement) and step 8 (from the PoolManager into the hook). Same primitive,
different direction of intent.

## 1.8 Checkpoint

Answer these before moving on.

**Q1. Who is `msg.sender` inside `unlockCallback`?**
The `PoolManager`. Never the solver, never the trader.

**Q2. If `unlockCallback` already checks `msg.sender`, why also check the hash?**
Because authenticating the *caller* is not the same as authenticating the
*request*. The PoolManager will faithfully deliver whatever data whoever called
`unlock` supplied. The hash binds the callback to the exact operation we
initiated, so nobody can make our callback execute different parameters.

**Q3. What breaks if `_unlock` does not check `_callbackPending` after `unlock` returns?**
`unlock` would return without the callback ever running, and `_unlock` would hand
back empty bytes. That gets decoded as `uint256` zero, and the settlement would
silently treat the swap output as zero — a broken batch reported as success
instead of reverting.

**Q4. Why can't the PoolManager just return the swap result instead of calling back?**
Because the caller needs to act *inside* the locked session — pay what it owes and
take what it is owed, possibly across several operations. A return value only
becomes available after the session closes, which is too late.

**Q5. Why does reentrancy matter more in callback-based designs?**
The callback hands control back while the callee's state is mid-transition. Any
function reachable from the callback can observe or modify inconsistent state.
Hence `nonReentrant` and explicit state enums everywhere in Otter.
