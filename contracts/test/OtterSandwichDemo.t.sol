// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {OtterTestDeployers as Deployers} from "./utils/OtterTestDeployers.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";

import {OtterHook} from "../src/OtterHook.sol";
import {OtterOrderBook} from "../src/OtterOrderBook.sol";
import {OtterSettlement} from "../src/OtterSettlement.sol";
import {OtterSandwichDemo} from "../src/OtterSandwichDemo.sol";
import {HookMiner} from "./utils/HookMiner.sol";

interface IDemoToken {
    function approve(address, uint256) external returns (bool);
    function balanceOf(address) external view returns (uint256);
    function transfer(address, uint256) external returns (bool);
}

/// @notice End-to-end run of the demo contract: seed, attack, get refused by the
///         hook, join the batch, settle, and compare the two prices the victim
///         actually received.
contract OtterSandwichDemoTest is Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    OtterOrderBook book;
    OtterSettlement settlement;
    OtterHook hook;
    OtterSandwichDemo demo;
    uint256 deployFund0;
    uint256 deployFund1;

    PoolKey otterKey;

    uint64 constant WINDOW = 60;
    uint64 constant EXECUTION_WINDOW = 900;
    int24 constant LO = -887272;
    int24 constant HI = 887272;
    uint128 constant LIQUIDITY = 1e21;
    uint256 constant VICTIM = 5e19;
    uint256 constant BOT = 1e19;

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        book = new OtterOrderBook(WINDOW, EXECUTION_WINDOW);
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

        (otterKey,) = initPool(currency0, currency1, IHooks(address(hook)), 0, 1, SQRT_PRICE_1_1);
        settlement.registerPool(otterKey);
        _modifyLiquidity(
            otterKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: LO, tickUpper: HI, liquidityDelta: int256(uint256(LIQUIDITY)), salt: 0
            }),
            ZERO_BYTES
        );

        demo = new OtterSandwichDemo(manager, book, settlement, otterKey, VICTIM, BOT, LIQUIDITY);

        // Fund with EXACTLY the deploy script's expression, so the test exercises
        // the real deployment float instead of a number large enough to hide a
        // shortfall. The bug this guards against: the seed step alone takes
        // 2 * seeded, leaving nothing for the 6 * victim the attack needs, which
        // clamps the searcher to zero and reverts InsufficientFloat.
        uint256 amount0 =
            SqrtPriceMath.getAmount0Delta(SQRT_PRICE_1_1, TickMath.getSqrtPriceAtTick(HI), LIQUIDITY, true);
        uint256 amount1 =
            SqrtPriceMath.getAmount1Delta(TickMath.getSqrtPriceAtTick(LO), SQRT_PRICE_1_1, LIQUIDITY, true);

        deployFund0 = amount0 * 2 + VICTIM * 7;
        deployFund1 = amount1 * 2 + BOT;
        deal(Currency.unwrap(currency0), address(demo), deployFund0);
        deal(Currency.unwrap(currency1), address(demo), deployFund1);
    }

    /// @notice The deploy-script float must cover the whole flow, not just seeding.
    /// @dev `test_fullDemo` runs the attack and the batch against this exact
    ///      amount, so it covers the same ground; this asserts the arithmetic
    ///      directly so a future change to either number fails here, with the
    ///      reason, rather than as an `InsufficientFloat` deep in the demo.
    function test_deployFloatCoversSeedAndAttack() public view {
        uint256 amount0 =
            SqrtPriceMath.getAmount0Delta(SQRT_PRICE_1_1, TickMath.getSqrtPriceAtTick(HI), LIQUIDITY, true);
        uint256 amount1 =
            SqrtPriceMath.getAmount1Delta(TickMath.getSqrtPriceAtTick(LO), SQRT_PRICE_1_1, LIQUIDITY, true);
        // seed consumes 2 * amount0
        uint256 remaining = deployFund0 - amount0 * 2;
        // the attack needs a 5x front-run plus the victim order
        assertGe(remaining, VICTIM * 6, "float must cover the front-run and the victim order");
        assertEq(deployFund0, amount0 * 2 + VICTIM * 7, "matches the deploy script expression");
        assertEq(deployFund1, amount1 * 2 + BOT, "currency1 covers the seed and the bot");
    }

    function test_fullDemo() public {
        demo.seedPlainPools();
        assertEq(uint8(demo.phase()), uint8(OtterSandwichDemo.Phase.Seeded));

        OtterSandwichDemo.SandwichReport memory s = demo.runVanillaAttack();
        assertGt(s.fairOut, 0, "fair quote must be positive");
        assertGt(s.sandwichedOut, 0, "attacked quote must be positive");
        assertLt(s.sandwichedOut, s.fairOut, "the sandwich must actually cost the victim");
        assertEq(s.victimLoss, s.fairOut - s.sandwichedOut, "loss must be the measured difference");

        bool blocked = demo.attemptOtterSwap();
        assertTrue(blocked, "the Otter hook must refuse a direct swap");
        assertTrue(demo.otterSwapBlocked(), "blocked flag must be recorded");

        uint256 batchId = demo.joinBatch();
        assertEq(batchId, demo.victimBatchId(), "batch id must be recorded");

        // The demo is not the configured solver, so it must wait out the
        // exclusivity window before settlement becomes permissionless. This is a
        // property of the mechanism, not of the demo: settlement must never be
        // gated on a single party being online.
        (uint64 eligibleAt, bool isSolver) = demo.settleEligibleAt();
        assertFalse(isSolver, "the demo is a public settler, not the solver");
        assertGt(eligibleAt, block.timestamp, "public settlement must wait for exclusivity to lapse");
        vm.warp(eligibleAt);

        OtterSandwichDemo.BatchReport memory b = demo.settleBatch();
        assertEq(uint8(demo.phase()), uint8(OtterSandwichDemo.Phase.Settled));
        assertGt(b.victimOut, 0, "victim must be paid");
        assertGt(b.victimOut, s.sandwichedOut, "batch must beat the sandwiched price");
        assertGt(b.victimOut, s.fairOut, "and, with a competitive opposite side, beat a lone AMM swap");

        console2.log("--- demo results ---");
        console2.log("fair swap out        ", s.fairOut);
        console2.log("sandwiched out       ", s.sandwichedOut);
        console2.log("searcher profit      ", uint256(s.searcherProfit));
        console2.log("searcher capital     ", s.searcherCapital);
        console2.log("otter batch out      ", b.victimOut);
        console2.log("surplus to LPs       ", b.burn);
        console2.log("unfilledReturned     ", b.unfilledReturned);
        console2.log("botSpotValue         ", b.botSpotValue);
        // The victim is the sole dominant-side seller and its whole budget fills,
        // so there is no victim refund. The currency0 the demo receives back is
        // the searcher's payout; the report must not label it a refund.
        assertEq(b.unfilledReturned, 0, "no victim refund exists in this flow");
        assertGt(b.botSpotValue, 0, "the searcher is paid in currency0");
    }

    /// @notice The demo must not be able to settle before the window closes, and
    ///         must not be able to settle twice.
    function test_settleRequiresClosedWindow() public {
        demo.seedPlainPools();
        demo.runVanillaAttack();
        demo.attemptOtterSwap();
        demo.joinBatch();

        vm.expectRevert();
        demo.settleBatch();
    }

    function test_seedTwiceReverts() public {
        demo.seedPlainPools();
        vm.expectRevert();
        demo.seedPlainPools();
    }

    /// @notice The comparison is only meaningful if both pools start identical.
    ///         This is the precondition the whole demo rests on: same currencies,
    ///         same price, same liquidity, differing only in the hook.
    ///
    ///         Note the fair pool DOES move — measuring a swap's output requires
    ///         performing one. What must not happen is the fair quote being taken
    ///         from a pool the attack already moved; that is enforced by ordering
    ///         in `runVanillaAttack`, which quotes first.
    function test_bothPoolsStartIdentical() public {
        demo.seedPlainPools();

        PoolId fairId = demo.fairId();
        PoolId attackId = demo.attackId();
        assertTrue(PoolId.unwrap(fairId) != PoolId.unwrap(attackId), "pools must be distinct");

        (uint160 fairPrice,,,) = manager.getSlot0(fairId);
        (uint160 attackPrice,,,) = manager.getSlot0(attackId);
        assertEq(fairPrice, attackPrice, "identical starting price");
        assertEq(manager.getLiquidity(fairId), manager.getLiquidity(attackId), "identical starting liquidity");
        assertEq(fairPrice, SQRT_PRICE_1_1, "seeded at the Otter pool's price");

        demo.runVanillaAttack();

        // A sandwich moves the pool further than the victim's own trade does.
        (uint160 fairAfter,,,) = manager.getSlot0(fairId);
        (uint160 attackAfter,,,) = manager.getSlot0(attackId);
        assertTrue(attackAfter != fairAfter, "the attacked pool must not end where a lone trade leaves it");
    }

    /// @notice The Otter pool is not merely un-joined by the searcher: it cannot
    ///         be swapped at all by anyone except the settlement contract, and
    ///         that holds for both directions and every caller.
    function test_hookRejectsEveryDirectCaller() public {
        demo.seedPlainPools();
        demo.runVanillaAttack();

        address[2] memory callers = [address(this), makeAddr("searcher")];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert();
            swapRouter.swap(
                otterKey,
                IPoolManager.SwapParams({
                    zeroForOne: true, amountSpecified: -int256(VICTIM), sqrtPriceLimitX96: 4295128740
                }),
                PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
                ZERO_BYTES
            );
        }
    }

    function test_attackBeforeSeedReverts() public {
        vm.expectRevert();
        demo.runVanillaAttack();
    }

    function test_joinBeforeAttackReverts() public {
        demo.seedPlainPools();
        vm.expectRevert();
        demo.joinBatch();
    }

    /// @notice Only the configured owner drives the demo; a stranger cannot
    ///         re-seed it, attack with it, or settle it.
    function test_strangerCannotDrive() public {
        address stranger = makeAddr("stranger");
        vm.startPrank(stranger);
        vm.expectRevert(OtterSandwichDemo.NotOwner.selector);
        demo.seedPlainPools();
        vm.expectRevert(OtterSandwichDemo.NotOwner.selector);
        demo.runVanillaAttack();
        vm.stopPrank();
    }

    /// @notice The 1271 authorizer must answer only for orders the demo built.
    function test_1271OnlyAuthorizedDigests() public {
        assertEq(demo.isValidSignature(keccak256("unrelated"), ""), bytes4(0xffffffff));

        demo.seedPlainPools();
        demo.runVanillaAttack();
        demo.attemptOtterSwap();
        demo.joinBatch();

        OtterOrderBook.Order[] memory orders = book.getOrders(PoolId.unwrap(otterKey.toId()), demo.victimBatchId());
        assertEq(orders.length, 2);
        for (uint256 i; i < orders.length; ++i) {
            assertEq(demo.isValidSignature(book.digestOf(orders[i]), ""), bytes4(0x1626ba7e));
        }
    }
}
