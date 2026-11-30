// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {ERC20} from "solmate/src/tokens/ERC20.sol";
import {SafeTransferLib} from "solmate/src/utils/SafeTransferLib.sol";

import {OtterHook, OtterPoolMath} from "./OtterHook.sol";
import {OtterMath} from "./OtterMath.sol";
import {OtterOrderBook} from "./OtterOrderBook.sol";
import {OtterSettlement} from "./OtterSettlement.sol";

interface IOtterDemoToken {
    function balanceOf(address) external view returns (uint256);
}

/// @title OtterSandwichDemo
/// @notice The headline claim of the mechanism, performed on-chain rather than
///         asserted in a README: the same victim order, the same liquidity, the
///         same price, twice.
///
///         1. `seedPlainPools` stands up TWO hookless v4 pools over the Otter
///            pool's two currencies, at the Otter pool's own price and
///            full-range liquidity. Two, not one, because the fair-quote pool
///            must never be touched: reusing one pool and reversing the probe
///            trade would leave v4's rounding in the pool, so the attacked pool
///            would not start from the state it is supposed to start from.
///         2. `runVanillaAttack` plays the sandwich against the first pool —
///            front-run, victim, back-run — and records what the victim
///            actually received. `fairOut` is measured on the untouched second
///            pool, so the two numbers come from identical starting states.
///         3. `attemptOtterSwap` sends the identical victim order straight at the
///            Otter pool and records that it reverted. The hook, not an app-level
///            check, is what refuses it: `OtterHook.beforeSwap` requires
///            `sender == settlement`, and this contract is not the settlement.
///         4. `joinBatch` submits the victim and the searcher as EIP-1271 orders
///            in one Otter epoch; `settleBatch` settles it once the window closes
///            and records what the victim received instead.
///
/// The demo is deliberately multi-step. A v4 batch window cannot be skipped —
/// `OtterOrderBook.consume` requires `block.timestamp >= closesAt` — so a
/// single-transaction version would have to lie about the clock. Watching the
/// window open, close and settle IS the demo: it is precisely the interval in
/// which the searcher has nothing to front-run.
///
/// SCOPE: ERC20/ERC20 pairs only, and every number recorded here is measured
/// from token balances rather than computed from the model. A broken model
/// therefore surfaces as a failed assertion, not as a flattering report.
///
/// `runVanillaAttack` models a victim with NO slippage protection, matching the
/// "ceiling" case in `SandwichHarness`. That is the honest upper bound on
/// extraction, and it is not what a sandwich nets against a wallet enforcing a
/// tolerance: push price past the victim's limit and the victim transaction
/// reverts, leaving nothing to back-run. A tolerance-aware variant is a
/// straightforward extension (bound the front-run by the victim's minimum
/// output); it is reported separately there rather than conflated here.
contract OtterSandwichDemo is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;

    bytes4 private constant ERC1271_MAGIC = 0x1626ba7e;
    int24 private constant TICK_LOWER = -887272;
    int24 private constant TICK_UPPER = 887272;
    /// @dev Two hookless pools over the same currencies at the same price would
    ///      hash to the same `PoolId` — the pool key IS the identity. A distinct
    ///      tick spacing is what makes them separate pools; it does not change
    ///      the constant-product math either one executes at full range. Both
    ///      spacings divide MIN_TICK and MAX_TICK exactly, so the full range
    ///      needs no realignment.
    int24 private constant ATTACK_TICK_SPACING = 1;
    int24 private constant FAIR_TICK_SPACING = 8;

    IPoolManager public immutable poolManager;
    OtterOrderBook public immutable orderBook;
    OtterSettlement public immutable settlement;
    address public immutable owner;
    PoolKey public otterKey;
    PoolId public immutable otterId;

    /// @notice The victim trade being attacked, in currency0 raw units.
    uint256 public immutable victimSize;
    /// @notice What the searcher offers on the opposite side by joining the batch.
    ///         Deliberately smaller than `victimSize`: matching it exactly would
    ///         let `M` cover the whole order, the pool would never be touched, and
    ///         the demo would exhibit coincidence of wants rather than the
    ///         mechanism.
    uint256 public immutable botSize;
    /// @notice Full-range liquidity seeded into each plain pool.
    uint128 public immutable seedLiquidity;

    /// @notice Principal each plain pool consumed at `seedSqrtPriceX96`.
    uint256 public seededAmount0;
    uint256 public seededAmount1;
    uint160 public seedSqrtPriceX96;

    PoolKey public attackKey;
    PoolId public attackId;
    PoolKey public fairKey;
    PoolId public fairId;

    enum Phase {
        Empty,
        Seeded,
        Attacked,
        Joined,
        Settled
    }

    struct SandwichReport {
        uint256 fairOut;
        uint256 sandwichedOut;
        uint256 searcherCapital;
        int256 searcherProfit;
        uint256 victimLoss;
    }

    struct BatchReport {
        uint256 batchId;
        /// @dev what the victim received in the output token it was buying
        uint256 victimOut;
        /// @dev the part of its budget the batch did not consume
        uint256 unfilledReturned;
        uint256 botSpotValue;
        uint256 burn;
    }

    Phase public phase;
    SandwichReport public sandwich;
    BatchReport public batch;
    bool public otterSwapBlocked;
    bytes public otterSwapRevert;
    uint256 public victimBatchId;

    bool private _callbackPending;
    bytes32 private _callbackHash;
    uint256 private _received;

    /// @dev A contract trader is authorized per digest, not by blanket approval.
    ///      `isValidSignature` is a staticcall from the order book, so the demo
    ///      records the exact orders it is about to submit and answers the magic
    ///      value for those digests only. A real trader signs with a key; this is
    ///      a demo affordance and is not a claim about wallet security.
    mapping(bytes32 => bool) public selfAuthorized;

    error NotOwner();
    error InvalidWiring();
    error WrongPhase(Phase have, Phase want);
    error NotPoolManager();
    error InvalidCallback();
    error UnsupportedCurrency(address currency);
    error PoolAlreadyInitialized(PoolId poolId);
    error InsufficientFloat(address currency, uint256 have, uint256 want);
    error SandwichNotProfitable(int256 profit);
    error HookDidNotGateSwap();
    error UnexpectedOrders(uint256 count);
    error InexactTransfer(address currency, uint256 expected);

    event PlainPoolsSeeded(PoolId attackPool, PoolId fairPool, uint128 liquidity, uint160 sqrtPriceX96);
    event VanillaAttackMeasured(uint256 fairOut, uint256 sandwichedOut, uint256 searcherCapital, int256 searcherProfit);
    event OtterSwapRejected(bytes reason);
    event BatchJoined(PoolId indexed poolId, uint256 indexed batchId);
    event BatchSettled(uint256 indexed batchId, uint256 victimOut, uint256 burn);

    modifier nonReentrant() {
        if (_callbackPending) revert InvalidCallback();
        _;
    }

    constructor(
        IPoolManager poolManager_,
        OtterOrderBook orderBook_,
        OtterSettlement settlement_,
        PoolKey memory otterKey_,
        uint256 victimSize_,
        uint256 botSize_,
        uint128 seedLiquidity_
    ) {
        if (
            address(poolManager_) == address(0) || address(orderBook_) == address(0)
                || address(settlement_) == address(0)
        ) revert InvalidWiring();
        if (address(otterKey_.hooks) == address(0)) revert InvalidWiring();
        if (address(settlement_.poolManager()) != address(poolManager_)) revert InvalidWiring();
        if (address(settlement_.orderBook()) != address(orderBook_)) revert InvalidWiring();
        if (Currency.unwrap(otterKey_.currency0) == address(0) || Currency.unwrap(otterKey_.currency1) == address(0)) {
            revert UnsupportedCurrency(address(0));
        }
        if (victimSize_ == 0 || botSize_ == 0 || seedLiquidity_ == 0) revert InvalidWiring();

        PoolKey memory key = PoolKey({
            currency0: otterKey_.currency0,
            currency1: otterKey_.currency1,
            fee: otterKey_.fee,
            tickSpacing: otterKey_.tickSpacing,
            hooks: otterKey_.hooks
        });
        poolManager = poolManager_;
        orderBook = orderBook_;
        settlement = settlement_;
        owner = msg.sender;
        otterKey = key;
        otterId = key.toId();
        victimSize = victimSize_;
        botSize = botSize_;
        seedLiquidity = seedLiquidity_;
    }

    // ------------------------------------------------------------------
    // 1. two plain pools at the Otter pool's own opening state
    // ------------------------------------------------------------------

    /// @notice Initialize and seed two hookless pools over the Otter pool's
    ///         currencies at its current price and full-range liquidity.
    /// @dev The caller must have already funded this contract with at least
    ///      `2 * seededAmount0 + victimSize` and `2 * seededAmount1 + botSize`.
    ///      Deliberately no pull: pre-funding keeps the demo a fixed, inspectable
    ///      float rather than a contract that can move an arbitrary amount.
    function seedPlainPools() external nonReentrant {
        if (msg.sender != owner) revert NotOwner();
        if (phase != Phase.Empty) revert WrongPhase(phase, Phase.Empty);

        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(otterId);
        if (sqrtPriceX96 == 0) revert InvalidWiring();
        if (sqrtPriceX96 < uint160(1) << 64 || sqrtPriceX96 >= uint160(1) << 128) revert InvalidWiring();

        seedSqrtPriceX96 = sqrtPriceX96;
        seededAmount0 = SqrtPriceMath.getAmount0Delta(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(TICK_UPPER), seedLiquidity, true
        );
        seededAmount1 = SqrtPriceMath.getAmount1Delta(
            TickMath.getSqrtPriceAtTick(TICK_LOWER), sqrtPriceX96, seedLiquidity, true
        );

        // Two pools plus the victim and the searcher must be fundable.
        uint256 need0 = seededAmount0 * 2 + victimSize;
        uint256 need1 = seededAmount1 * 2 + botSize;
        uint256 have0 = _balance(Currency.unwrap(otterKey.currency0), address(this));
        uint256 have1 = _balance(Currency.unwrap(otterKey.currency1), address(this));
        if (have0 < need0) revert InsufficientFloat(Currency.unwrap(otterKey.currency0), have0, need0);
        if (have1 < need1) revert InsufficientFloat(Currency.unwrap(otterKey.currency1), have1, need1);

        attackKey = _plainKey(ATTACK_TICK_SPACING);
        fairKey = _plainKey(FAIR_TICK_SPACING);
        attackId = attackKey.toId();
        fairId = fairKey.toId();
        if (_initialized(attackId)) revert PoolAlreadyInitialized(attackId);
        if (_initialized(fairId)) revert PoolAlreadyInitialized(fairId);
        poolManager.initialize(attackKey, sqrtPriceX96);
        _modifyLiquidity(attackKey, TICK_LOWER, TICK_UPPER);
        poolManager.initialize(fairKey, sqrtPriceX96);
        _modifyLiquidity(fairKey, TICK_LOWER, TICK_UPPER);
        phase = Phase.Seeded;
        emit PlainPoolsSeeded(attackId, fairId, seedLiquidity, sqrtPriceX96);
    }

    function _plainKey(int24 tickSpacing) private view returns (PoolKey memory) {
        return PoolKey({
            currency0: otterKey.currency0,
            currency1: otterKey.currency1,
            fee: 0,
            tickSpacing: tickSpacing,
            hooks: IHooks(address(0))
        });
    }

    function _initialized(PoolId poolId) private view returns (bool) {
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(poolId);
        return sqrtPriceX96 != 0;
    }

    function _modifyLiquidity(PoolKey memory key, int24 tickLower, int24 tickUpper) private {
        _unlock(
            abi.encode(
                CallbackKind.ModifyLiquidity,
                LiquidityArgs({
                    key: key,
                    tickLower: tickLower,
                    tickUpper: tickUpper,
                    liquidityDelta: int256(uint256(seedLiquidity)),
                    salt: bytes32(0)
                })
            )
        );
    }

    // ------------------------------------------------------------------
    // 2. the sandwich, measured
    // ------------------------------------------------------------------

    /// @notice Front-run the victim, let it through, back-run what was acquired.
    /// @dev Attacked and fair-quote swaps target different pools seeded from the
    ///      same state, so neither measurement is contaminated by the other.
    function runVanillaAttack() external nonReentrant returns (SandwichReport memory) {
        if (msg.sender != owner) revert NotOwner();
        if (phase != Phase.Seeded) revert WrongPhase(phase, Phase.Seeded);

        // What the victim receives with nobody in front of it.
        uint256 fairOut = _swap(fairKey, true, victimSize);

        // The attack. The searcher's capital is bounded by what this demo holds,
        // not by an optimum: on a zero-fee pool extraction rises monotonically
        // with capital, so any interior size would be an arbitrary choice.
        uint256 searcherCapital = victimSize * 5;
        uint256 float0 = _balance(Currency.unwrap(attackKey.currency0), address(this));
        if (searcherCapital + victimSize > float0) searcherCapital = float0 > victimSize ? float0 - victimSize : 0;
        if (searcherCapital == 0) revert InsufficientFloat(Currency.unwrap(attackKey.currency0), float0, victimSize + 1);

        uint256 acquired = _swap(attackKey, true, searcherCapital);
        uint256 sandwichedOut = _swap(attackKey, true, victimSize);
        uint256 returned = _swap(attackKey, false, acquired);
        int256 profit = int256(returned) - int256(searcherCapital);
        if (profit <= 0) revert SandwichNotProfitable(profit);

        sandwich = SandwichReport({
            fairOut: fairOut,
            sandwichedOut: sandwichedOut,
            searcherCapital: searcherCapital,
            searcherProfit: profit,
            victimLoss: fairOut - sandwichedOut
        });
        phase = Phase.Attacked;

        emit VanillaAttackMeasured(fairOut, sandwichedOut, searcherCapital, profit);
        return sandwich;
    }

    /// @notice The identical victim order, sent straight at the Otter pool.
    /// @dev Must revert. `OtterHook.beforeSwap` requires `sender == settlement`,
    ///      so the pool refuses it at the hook — not in this contract, not in a
    ///      router, not in the UI. The revert is caught so the demo can display
    ///      the actual reason rather than a claim that it happened.
    function attemptOtterSwap() external nonReentrant returns (bool blocked) {
        if (msg.sender != owner) revert NotOwner();
        if (phase != Phase.Attacked) revert WrongPhase(phase, Phase.Attacked);

        try this._otterSwap() {
            blocked = false;
            otterSwapBlocked = false;
        } catch (bytes memory reason) {
            blocked = true;
            otterSwapBlocked = true;
            otterSwapRevert = reason;
            emit OtterSwapRejected(reason);
        }
        if (!blocked) revert HookDidNotGateSwap();
    }

    function _otterSwap() external {
        if (msg.sender != address(this)) revert NotOwner();
        _swap(otterKey, true, victimSize);
    }

    // ------------------------------------------------------------------
    // 3. the same orders, as a batch
    // ------------------------------------------------------------------

    /// @notice Submit the victim and the searcher into the open Otter epoch.
    function joinBatch() external nonReentrant returns (uint256 batchId) {
        if (msg.sender != owner) revert NotOwner();
        if (phase != Phase.Attacked) revert WrongPhase(phase, Phase.Attacked);

        (uint256 epochId,, uint64 executeUntil, uint256 configVersion) = orderBook.previewEpoch(PoolId.unwrap(otterId));
        batchId = epochId;

        OtterOrderBook.Order[] memory orders = new OtterOrderBook.Order[](2);
        bytes[] memory signatures = new bytes[](2);
        orders[0] = _mkOrder(true, victimSize, epochId, configVersion, executeUntil, 0);
        orders[1] = _mkOrder(false, botSize, epochId, configVersion, executeUntil, 1);
        for (uint256 i; i < orders.length; ++i) {
            bytes32 digest = orderBook.digestOf(orders[i]);
            selfAuthorized[digest] = true;
            signatures[i] = hex"00";
        }

        _approveBook(Currency.unwrap(otterKey.currency0), victimSize);
        _approveBook(Currency.unwrap(otterKey.currency1), botSize);

        orderBook.submit(orders, signatures);

        victimBatchId = batchId;
        phase = Phase.Joined;
        emit BatchJoined(otterId, batchId);
    }

    /// @notice Settle the batch once its window has closed, then measure what the
    ///         victim actually received.
    /// @dev The outcome is the one `SandwichHarness` computes: the victim is the
    ///      only dominant-side seller, so its payment is its full marginal
    ///      contribution `F~(victimSize)` on the augmented curve, and the
    ///      searcher's counter-order clears at the pre-batch spot price.
    function settleBatch() external nonReentrant returns (BatchReport memory) {
        if (msg.sender != owner) revert NotOwner();
        if (phase != Phase.Joined) revert WrongPhase(phase, Phase.Joined);

        uint256 epoch = victimBatchId;
        OtterOrderBook.Order[] memory orders = orderBook.getOrders(PoolId.unwrap(otterId), epoch);
        if (orders.length != 2) revert UnexpectedOrders(orders.length);

        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(otterId);
        uint128 liquidity = poolManager.getLiquidity(otterId);
        (uint256 r0, uint256 r1) = OtterPoolMath.virtualReserves(sqrtPriceX96, liquidity);
        OtterMath.Curve memory curve = OtterMath.Curve({x0: r1, y0: r0, M: 0});
        curve.M = (curve.y0 * botSize) / curve.x0;

        uint256[] memory y = new uint256[](2);
        uint256[] memory x = new uint256[](2);
        y[0] = victimSize;
        x[0] = OtterMath.fTildeSettleable(curve, victimSize);
        y[1] = botSize;
        x[1] = (curve.y0 * botSize) / curve.x0;

        settlement.settle(
            otterKey, epoch, orders, OtterSettlement.Outcome({dominantSellsCurrency0: true, y: y, x: x})
        );

        uint256 before0 = _balance(Currency.unwrap(otterKey.currency0), address(this));
        uint256 before1 = _balance(Currency.unwrap(otterKey.currency1), address(this));
        _claimTrader(address(this));

        // The victim's full proceeds are both legs: it sells currency0 for
        // currency1, and the unfilled part of its budget returns as currency0.
        // Reporting only the currency1 leg would understate what it received.
        batch = BatchReport({
            batchId: epoch,
            victimOut: _balance(Currency.unwrap(otterKey.currency1), address(this)) - before1,
            unfilledReturned: _balance(Currency.unwrap(otterKey.currency0), address(this)) - before0,
            botSpotValue: x[1],
            burn: settlement.rewardLedger().epochSurplus(
                PoolId.unwrap(otterId), epoch, Currency.unwrap(otterKey.currency1)
            )
        });
        phase = Phase.Settled;

        emit BatchSettled(epoch, batch.victimOut, batch.burn);
        return batch;
    }

    /// @notice The earliest timestamp at which this contract may call `settle`.
    ///         Within `exclusivityWindow` of the close only the configured solver
    ///         may settle; afterwards settlement is permissionless, so the demo
    ///         must not appear stuck when it is not the solver.
    function settleEligibleAt() external view returns (uint64 at, bool isSolver) {
        (uint64 closesAt,,) = orderBook.batches(PoolId.unwrap(otterId), victimBatchId);
        uint64 exclusiveUntil = closesAt + settlement.exclusivityWindow();
        isSolver = address(this) == settlement.solver();
        at = isSolver ? closesAt : exclusiveUntil;
    }

    /// @dev Same shape as the harness's, with `deadline` as admission validity and
    ///      `maxExecutionTime` as the absolute execution boundary the book checks.
    ///      `nonce` must be distinct per order: the book's bitmap rejects reuse.
    function _mkOrder(
        bool sellsCurrency0,
        uint256 budget,
        uint256 epochId,
        uint256 configVersion,
        uint64 executeUntil,
        uint256 nonce
    ) private view returns (OtterOrderBook.Order memory) {
        return OtterOrderBook.Order({
            trader: address(this),
            poolId: PoolId.unwrap(otterId),
            sellingCurrency0: sellsCurrency0,
            ask: 0,
            budget: budget,
            deadline: block.timestamp + 1 days,
            nonce: nonce,
            configVersion: configVersion,
            epoch: epochId,
            maxExecutionTime: uint256(executeUntil) + 1 days
        });
    }

    // ------------------------------------------------------------------
    // ERC-1271
    // ------------------------------------------------------------------

    /// @notice Answer the order book's staticcall only for digests this contract
    ///         authorized itself in `joinBatch`.
    function isValidSignature(bytes32 digest, bytes calldata) external view returns (bytes4) {
        return selfAuthorized[digest] ? ERC1271_MAGIC : bytes4(0xffffffff);
    }

    // ------------------------------------------------------------------
    // v4 plumbing
    // ------------------------------------------------------------------

    enum CallbackKind {
        Swap,
        ModifyLiquidity
    }

    /// @dev Flat, self-describing payloads. An earlier version nested a `bytes`
    ///      field and decoded it twice; keeping each kind's members inline makes
    ///      the tuple the single source of truth for both encoder and decoder.
    struct SwapArgs {
        PoolKey key;
        bool zeroForOne;
        uint256 amountIn;
        uint160 sqrtPriceLimitX96;
    }

    struct LiquidityArgs {
        PoolKey key;
        int24 tickLower;
        int24 tickUpper;
        int256 liquidityDelta;
        bytes32 salt;
    }

    function _swap(PoolKey memory key, bool zeroForOne, uint256 amountIn) private returns (uint256 out) {
        Currency outCurrency = zeroForOne ? key.currency1 : key.currency0;
        uint256 before = _balance(Currency.unwrap(outCurrency), address(this));
        _unlock(
            abi.encode(
                CallbackKind.Swap,
                SwapArgs({
                    key: key,
                    zeroForOne: zeroForOne,
                    amountIn: amountIn,
                    sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                })
            )
        );
        out = _balance(Currency.unwrap(outCurrency), address(this)) - before;
        if (out != _received) revert InexactTransfer(Currency.unwrap(outCurrency), _received);
    }

    function _unlock(bytes memory data) private {
        _callbackHash = keccak256(data);
        _callbackPending = true;
        poolManager.unlock(data);
        if (_callbackPending) revert InvalidCallback();
        delete _callbackHash;
    }

    /// @dev The unlock entry point. `swap` is only reachable from this contract;
    ///      every v4 delta is settled before returning, which is what the
    ///      manager's post-unlock check requires.
    function unlockCallback(bytes calldata rawData) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        if (!_callbackPending || keccak256(rawData) != _callbackHash) revert InvalidCallback();
        _callbackPending = false;

        CallbackKind kind = abi.decode(rawData, (CallbackKind));
        if (kind == CallbackKind.Swap) {
            SwapArgs memory a = abi.decode(_slice(rawData), (SwapArgs));
            BalanceDelta delta = poolManager.swap(
                a.key,
                IPoolManager.SwapParams({
                    zeroForOne: a.zeroForOne,
                    amountSpecified: -int256(a.amountIn),
                    sqrtPriceLimitX96: a.sqrtPriceLimitX96
                }),
                ""
            );
            int128 outDelta = a.zeroForOne ? delta.amount1() : delta.amount0();
            if (outDelta < 0) revert InvalidCallback();
            _received = uint256(uint128(outDelta));
            _settleNet(a.key.currency0);
            _settleNet(a.key.currency1);
        } else {
            LiquidityArgs memory a = abi.decode(_slice(rawData), (LiquidityArgs));
            poolManager.modifyLiquidity(
                a.key,
                IPoolManager.ModifyLiquidityParams({
                    tickLower: a.tickLower,
                    tickUpper: a.tickUpper,
                    liquidityDelta: a.liquidityDelta,
                    salt: a.salt
                }),
                ""
            );
            _settleNet(a.key.currency0);
            _settleNet(a.key.currency1);
        }

        return "";
    }

    /// @dev The payload after the 32-byte kind selector.
    function _slice(bytes calldata data) private pure returns (bytes memory rest) {
        rest = data[32:];
    }

    /// @dev Pay this contract's debt in `currency`, or take its credit. One
    ///      currency's net position with the manager: pay the difference if we
    ///      owe, take it if we are owed, do nothing if they cancel. Settling both
    ///      currencies is what lets the manager's end-of-unlock check pass.
    function _settleNet(Currency currency) private {
        int256 delta = poolManager.currencyDelta(address(this), currency);
        if (delta < 0) {
            uint256 amount = uint256(-delta);
            poolManager.sync(currency);
            uint256 paid;
            if (currency.isAddressZero()) {
                paid = poolManager.settle{value: amount}();
            } else {
                SafeTransferLib.safeTransfer(ERC20(Currency.unwrap(currency)), address(poolManager), amount);
                paid = poolManager.settle();
            }
            if (paid != amount) revert InexactTransfer(Currency.unwrap(currency), amount);
        } else if (delta > 0) {
            uint256 amount = uint256(delta);
            uint256 before = _balance(Currency.unwrap(currency), address(this));
            poolManager.take(currency, address(this), amount);
            if (_balance(Currency.unwrap(currency), address(this)) != before + amount) {
                revert InexactTransfer(Currency.unwrap(currency), amount);
            }
        }
    }

    // ------------------------------------------------------------------
    // measurement helpers
    // ------------------------------------------------------------------

    function _claimTrader(address trader) private {
        address[2] memory currencies = [Currency.unwrap(otterKey.currency0), Currency.unwrap(otterKey.currency1)];
        for (uint256 i; i < 2; ++i) {
            uint256 amount = orderBook.claimable(trader, currencies[i]);
            if (amount == 0) continue;
            orderBook.claim(currencies[i], amount, trader);
        }
    }

    function _approveBook(address token, uint256 amount) private {
        if (ERC20(token).allowance(address(this), address(orderBook)) < amount) {
            SafeTransferLib.safeApprove(ERC20(token), address(orderBook), type(uint256).max);
        }
    }

    function _balance(address token, address account) private view returns (uint256) {
        return IOtterDemoToken(token).balanceOf(account);
    }

    receive() external payable {
        revert UnsupportedCurrency(address(0));
    }
}
