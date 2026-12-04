// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {OtterTestDeployers as Deployers} from "./utils/OtterTestDeployers.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";

import {OtterHook} from "../src/OtterHook.sol";
import {OtterLiquidityVault} from "../src/OtterLiquidityVault.sol";
import {OtterOrderBook} from "../src/OtterOrderBook.sol";
import {OtterSettlement} from "../src/OtterSettlement.sol";
import {OtterSandwichDemo} from "../src/OtterSandwichDemo.sol";
import {OtterPoolMath} from "../src/OtterHook.sol";
import {OtterMath} from "../src/OtterMath.sol";
import {HookMiner} from "./utils/HookMiner.sol";

interface IERC20A {
    function approve(address, uint256) external returns (bool);
}

/// @notice Adversarial suite for the sandwich demo.
///
/// Each test names what it asserts TODAY, not what it originally reproduced. Where
/// a finding was fixed, the assertion is inverted so the test guards the fix
/// rather than recording the old defect:
///
///   test_preInitializationIsAnAcceptedResidual  F2, ACCEPTED RESIDUAL, NOT FIXED.
///       A hookless pool over a fixed currency pair has a predictable key, so a
///       third party can initialize it first. Structurally unavoidable for an
///       unauthenticated pool; mitigated by seeding atomically with deployment,
///       not by a code change. This is the one test here that asserts a defect.
///   test_seedingSucceedsOnAFreshDeployment      the mitigation's precondition
///   test_seededLiquidityMustMatchOtterPool      F9: liquidity is pinned at seed
///   test_otterLiquidityChangeAfterSeedIsRefused F9: and re-checked at join
///   test_otterLiquidityChangeAfterSeedBlocksAttack  F9: and at attack
///   test_poolDriftBeforeAttackRefuses           F3, inverted: plain-pool drift refuses
///   test_thirdPartySettlementIsRecoverable      F4, inverted: recoverBatch adopts
///   test_expiredBatchIsRecoverable              F4 expiry path, inverted
///   test_thirdPartyOrderIsRecoverable           F4 extra-order path, inverted
contract DemoGriefingTest is Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    OtterOrderBook book;
    OtterSettlement settlement;
    OtterHook hook;
    OtterLiquidityVault vault;
    PoolKey otterKey;

    uint128 constant LIQUIDITY = 1e21;
    uint256 constant VICTIM = 5e19;
    uint256 constant BOT = 1e19;
    int24 constant LO = -887272;
    int24 constant HI = 887272;

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        book = new OtterOrderBook(60, 900);
        settlement = new OtterSettlement(manager, book, address(this), 300);
        book.setSettlement(address(settlement));

        (address predicted, bytes32 salt) = HookMiner.find(
            address(this),
            uint160(
                Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                    | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG | Hooks.BEFORE_DONATE_FLAG
            ),
            type(OtterHook).creationCode,
            abi.encode(manager, address(settlement))
        );
        hook = new OtterHook{salt: salt}(manager, address(settlement));
        assertEq(address(hook), predicted);
        settlement.setApprovedHook(address(hook));
        vault = hook.liquidityVault();

        (otterKey,) = initPool(currency0, currency1, IHooks(address(hook)), 0, 1, SQRT_PRICE_1_1);
        settlement.registerPool(otterKey);
        _modifyLiquidity(
            otterKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: LO, tickUpper: HI, liquidityDelta: int256(uint256(LIQUIDITY)), salt: 0
            }),
            ZERO_BYTES
        );
    }

    function _demo() internal returns (OtterSandwichDemo demo) {
        demo = new OtterSandwichDemo(manager, book, settlement, otterKey, VICTIM, BOT, LIQUIDITY);
        deal(Currency.unwrap(otterKey.currency0), address(demo), 100e21);
        deal(Currency.unwrap(otterKey.currency1), address(demo), 100e21);
    }

    /// @notice F2, RESIDUAL RISK — NOT FIXED. A hookless pool over a fixed
    ///         currency pair has only four usable tick spacings (1, 2, 4, 8, the
    ///         divisors of 887272), so its key is predictable and a third party
    ///         can initialize it first, making seeding revert. This is
    ///         structurally unavoidable for an unauthenticated pool and is
    ///         documented rather than papered over.
    ///
    ///         What IS fixed: the demo can be redeployed, and a deployer who
    ///         seeds in the same transaction as deployment cannot be front-run.
    ///         This test records the residual so a later change that removes the
    ///         window is visible.
    function test_preInitializationIsAnAcceptedResidual() public {
        OtterSandwichDemo demo = _demo();

        PoolKey memory attackKey = PoolKey({
            currency0: otterKey.currency0,
            currency1: otterKey.currency1,
            fee: 0,
            tickSpacing: 1,
            hooks: IHooks(address(0))
        });

        address attacker = makeAddr("attacker");
        vm.prank(attacker);
        manager.initialize(attackKey, SQRT_PRICE_1_1);

        vm.expectRevert(abi.encodeWithSelector(OtterSandwichDemo.PoolAlreadyInitialized.selector, attackKey.toId()));
        demo.seedPlainPools();
    }

    /// @notice F2 mitigation: seeding is idempotent per deployment, so a demo
    ///         deployed and seeded atomically (factory or deploy script) has no
    ///         window in which a third party can act.
    function test_seedingSucceedsOnAFreshDeployment() public {
        OtterSandwichDemo demo = _demo();
        demo.seedPlainPools();
        assertEq(uint8(demo.phase()), uint8(OtterSandwichDemo.Phase.Seeded));
    }

    /// @notice F9, INVERTED. The demo used to take `seedLiquidity` on trust, so a
    ///         deployment could compare against a differently sized pool and
    ///         attribute the price difference to the mechanism. `seedPlainPools`
    ///         now reads the Otter pool's live liquidity and refuses a mismatch, so
    ///         "same liquidity" is measured rather than asserted.
    function test_seededLiquidityMustMatchOtterPool() public {
        // A quarter of the Otter pool's liquidity: no longer seedable.
        OtterSandwichDemo wrong =
            new OtterSandwichDemo(manager, book, settlement, otterKey, VICTIM, BOT, LIQUIDITY / 4);
        deal(Currency.unwrap(otterKey.currency0), address(wrong), 100e21);
        deal(Currency.unwrap(otterKey.currency1), address(wrong), 100e21);

        vm.expectRevert(
            abi.encodeWithSelector(
                OtterSandwichDemo.LiquidityNotPinned.selector, LIQUIDITY / 4, manager.getLiquidity(otterKey.toId())
            )
        );
        wrong.seedPlainPools();

        // The exact liquidity seeds normally.
        OtterSandwichDemo right = _demo();
        right.seedPlainPools();
        assertEq(uint8(right.phase()), uint8(OtterSandwichDemo.Phase.Seeded));
        assertEq(right.seedLiquidity(), manager.getLiquidity(otterKey.toId()), "pinned to the pool");
    }

    /// @notice F3: the plain pools are ordinary unauthenticated v4 pools, so a
    ///         third party can move one between seeding and the attack. The attack
    ///         now refuses to measure rather than reporting a corrupted number.
    function test_poolDriftBeforeAttackRefuses() public {
        OtterSandwichDemo demo = _demo();
        demo.seedPlainPools();

        // An outsider swaps on the fair pool, moving its price.
        address outsider = makeAddr("outsider");
        deal(Currency.unwrap(otterKey.currency0), outsider, 10e18);
        vm.startPrank(outsider);
        IERC20A(Currency.unwrap(otterKey.currency0)).approve(address(swapRouter), type(uint256).max);
        (Currency f0, Currency f1, uint24 ffee, int24 fspacing, IHooks fhooks) = demo.fairKey();
        swapRouter.swap(
            PoolKey({currency0: f0, currency1: f1, fee: ffee, tickSpacing: fspacing, hooks: fhooks}),
            IPoolManager.SwapParams({
                zeroForOne: true, amountSpecified: -int256(1e18), sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
        vm.stopPrank();

        // A parameterized custom error cannot be matched on its bare selector.
        vm.expectPartialRevert(OtterSandwichDemo.PoolStateDrifted.selector);
        demo.runVanillaAttack();
    }

    /// @notice F4, INVERTED. The demo used to be stuck forever when a third party
    ///         settled its public epoch first. `recoverBatch` adopts the terminal
    ///         state and reports the measured outcome.
    function test_thirdPartySettlementIsRecoverable() public {
        OtterSandwichDemo demo = _demo();
        demo.seedPlainPools();
        demo.runVanillaAttack();
        demo.attemptOtterSwap();
        demo.joinBatch();

        // Past the window and the exclusivity period, settlement is permissionless.
        (uint64 eligibleAt,) = demo.settleEligibleAt();
        vm.warp(eligibleAt);

        // A third party settles the exact same orders. This is the demo's own
        // legitimate outcome, reached without the demo.
        OtterOrderBook.Order[] memory orders = book.getOrders(
            PoolId.unwrap(otterKey.toId()), demo.victimBatchId());
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(otterKey.toId());
        uint128 liquidity = manager.getLiquidity(otterKey.toId());
        (uint256 r0, uint256 r1) = OtterPoolMath.virtualReserves(sqrtPriceX96, liquidity);
        OtterMath.Curve memory curve = OtterMath.Curve({x0: r1, y0: r0, M: 0});
        curve.M = (curve.y0 * BOT) / curve.x0;
        uint256[] memory y = new uint256[](2);
        uint256[] memory x = new uint256[](2);
        y[0] = VICTIM;
        x[0] = OtterMath.fTildeSettleable(curve, VICTIM);
        y[1] = BOT;
        x[1] = (curve.y0 * BOT) / curve.x0;
        settlement.settle(otterKey, demo.victimBatchId(), orders,
            OtterSettlement.Outcome({dominantSellsCurrency0: true, y: y, x: x}));

        // INVERTED: the demo used to be stuck in Joined forever. `recoverBatch`
        // now adopts the externally-settled epoch and reports the measured outcome.
        assertEq(uint8(demo.phase()), uint8(OtterSandwichDemo.Phase.Joined), "still Joined before recovering");
        OtterSandwichDemo.BatchReport memory b = demo.recoverBatch();
        assertEq(uint8(demo.phase()), uint8(OtterSandwichDemo.Phase.Settled), "recovered, not stuck");
        assertEq(b.batchId, demo.victimBatchId(), "reports the settled epoch");
        assertGt(b.victimOut, 0, "measures the demo's own claim from the external settlement");
    }

    /// @notice F4 expiry vector. A lapsed window leaves the epoch reporting
    ///         `Closed`, not `Refundable`, so the demo has to expire it itself
    ///         once the execution deadline passes. This asserts that recovery
    ///         works with NO external caller doing the expiry first — the demo
    ///         must not depend on a keeper to become recoverable.
    function test_expiredBatchIsRecoverable() public {
        OtterSandwichDemo demo = _demo();
        demo.seedPlainPools();
        demo.runVanillaAttack();
        demo.attemptOtterSwap();
        demo.joinBatch();

        uint256 epoch = demo.victimBatchId();
        (uint64 closesAt,,) = book.batches(PoolId.unwrap(otterKey.toId()), epoch);
        // Past the execution window. Nobody calls `expire` here on purpose.
        vm.warp(closesAt + 901);

        // The epoch still reports Closed — that is the state the demo must handle.
        assertEq(
            uint8(book.batchState(PoolId.unwrap(otterKey.toId()), epoch)),
            uint8(OtterOrderBook.State.Closed),
            "lapsed window is Closed, not Refundable"
        );

        OtterSandwichDemo.BatchReport memory b = demo.recoverBatch();
        assertTrue(b.expired, "reported as expiry, not settlement");
        assertEq(uint8(demo.phase()), uint8(OtterSandwichDemo.Phase.Settled));
    }

    /// @notice F4, extra-order vector, INVERTED to prove recovery. The demo signs
    ///         only its own two orders, but `submit` is permissionless and each
    ///         signature is checked against `o.trader` — so a third party signs as
    ///         themselves and can add a 1-wei order to the demo's public epoch.
    ///
    ///         `settleBatch` still refuses a longer epoch (it would have to invent
    ///         a fill for the stranger). What changed is that the demo is no longer
    ///         stranded: once the epoch terminates, `recoverBatch` adopts it.
    function test_thirdPartyOrderIsRecoverable() public {
        OtterSandwichDemo demo = _demo();
        demo.seedPlainPools();
        demo.runVanillaAttack();
        demo.attemptOtterSwap();
        demo.joinBatch();

        uint256 pk = 0xA11CE;
        address attacker = vm.addr(pk);
        deal(Currency.unwrap(otterKey.currency1), attacker, 1);
        vm.prank(attacker);
        IERC20A(Currency.unwrap(otterKey.currency1)).approve(address(book), 1);

        bytes32 poolId = PoolId.unwrap(otterKey.toId());
        uint256 epoch = book.currentBatchId(poolId);
        OtterOrderBook.Order memory o = OtterOrderBook.Order({
            trader: attacker,
            poolId: poolId,
            sellingCurrency0: false,
            ask: 0,
            budget: 1,
            deadline: block.timestamp + 1,
            nonce: 0,
            configVersion: book.configVersionOf(poolId),
            epoch: epoch,
            maxExecutionTime: book.executionDeadline(poolId, epoch)
        });
        (uint8 v, bytes32 r, bytes32 sig_s) = vm.sign(pk, book.digestOf(o));
        bytes[] memory sigs = new bytes[](1);
        sigs[0] = abi.encodePacked(r, sig_s, v);
        OtterOrderBook.Order[] memory os = new OtterOrderBook.Order[](1);
        os[0] = o;
        book.submit(os, sigs);

        assertEq(book.getOrders(poolId, epoch).length, 3, "third party added an order");

        // The demo will not guess a fill for a stranger, so it declines to settle.
        vm.expectRevert(abi.encodeWithSelector(OtterSandwichDemo.UnexpectedOrders.selector, uint256(3)));
        demo.settleBatch();

        // Once the epoch expires, the demo recovers its own records and is no
        // longer stuck. This is the property the old test asserted the absence of.
        (uint64 closesAt,,) = book.batches(poolId, epoch);
        vm.warp(closesAt + 901);
        book.expire(poolId, epoch);

        OtterSandwichDemo.BatchReport memory b = demo.recoverBatch();
        assertTrue(b.expired, "adopted as an expiry");
        assertEq(uint8(demo.phase()), uint8(OtterSandwichDemo.Phase.Settled), "no longer stuck");
    }

    /// @notice F9, the gap the first fix missed. `seedPlainPools` pins the Otter
    ///         pool's liquidity, but full-range custody is permissionless and no
    ///         batch is active yet — so a third party can add a position AFTER
    ///         seeding and before joining. Without a live re-check, "same
    ///         liquidity" would be true at seed time and false at settlement.
    function test_otterLiquidityChangeAfterSeedIsRefused() public {
        OtterSandwichDemo demo = _demo();
        demo.seedPlainPools();
        demo.runVanillaAttack();
        demo.attemptOtterSwap();

        // A third party adds full-range liquidity to the OTTER pool. The plain
        // pools are untouched, so only an explicit Otter-side check catches this.
        address outsider = makeAddr("outsider");
        deal(Currency.unwrap(otterKey.currency0), outsider, 1e21);
        deal(Currency.unwrap(otterKey.currency1), outsider, 1e21);
        vm.startPrank(outsider);
        IERC20A(Currency.unwrap(otterKey.currency0)).approve(address(vault), type(uint256).max);
        IERC20A(Currency.unwrap(otterKey.currency1)).approve(address(vault), type(uint256).max);
        vault.createPosition(
            otterKey,
            TickMath.minUsableTick(otterKey.tickSpacing),
            TickMath.maxUsableTick(otterKey.tickSpacing),
            1e18,
            type(uint256).max,
            type(uint256).max
        );
        vm.stopPrank();

        vm.expectPartialRevert(OtterSandwichDemo.OtterLiquidityDrifted.selector);
        demo.joinBatch();
    }

    /// @notice The same drift is caught earlier, at the attack, so a demo cannot
    ///         even measure against stale liquidity.
    function test_otterLiquidityChangeAfterSeedBlocksAttack() public {
        OtterSandwichDemo demo = _demo();
        demo.seedPlainPools();

        address outsider = makeAddr("outsider");
        deal(Currency.unwrap(otterKey.currency0), outsider, 1e21);
        deal(Currency.unwrap(otterKey.currency1), outsider, 1e21);
        vm.startPrank(outsider);
        IERC20A(Currency.unwrap(otterKey.currency0)).approve(address(vault), type(uint256).max);
        IERC20A(Currency.unwrap(otterKey.currency1)).approve(address(vault), type(uint256).max);
        vault.createPosition(
            otterKey,
            TickMath.minUsableTick(otterKey.tickSpacing),
            TickMath.maxUsableTick(otterKey.tickSpacing),
            1e18,
            type(uint256).max,
            type(uint256).max
        );
        vm.stopPrank();

        vm.expectPartialRevert(OtterSandwichDemo.OtterLiquidityDrifted.selector);
        demo.runVanillaAttack();
    }
}
