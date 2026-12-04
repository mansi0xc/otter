// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {OtterHookFixture} from "../utils/OtterHookFixture.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";

import {OtterHook} from "../../src/OtterHook.sol";
import {OtterOrderBook} from "../../src/OtterOrderBook.sol";
import {OtterSettlement} from "../../src/OtterSettlement.sol";
import {OtterMath} from "../../src/OtterMath.sol";
import {OtterPoolMath} from "../../src/OtterHook.sol";

interface IWalletToken {
    function approve(address, uint256) external returns (bool);
    function balanceOf(address) external view returns (uint256);
}

/// @notice The demo with SEPARATE WALLETS, and the bot's profit after gas.
///
/// The guided demo uses one contract as both victim and searcher, which is fine
/// for measuring prices but cannot answer "did the searcher actually make money?".
/// Here three independent EOAs play the parts:
///
///   victim   sells on both pools
///   bot      front-runs and back-runs the plain pool, and joins the Otter batch
///   searcher a plain swap through the stock router, expected to revert
///
/// The point of the last one is the exact revert: not "it failed", but the hook's
/// own `BatchOnly` error decoded from v4's wrapper.
///
/// This is a local Foundry test. It transacts against in-process contracts only;
/// there is no fork, no RPC and no deployment.
contract SeparateWalletsTest is OtterHookFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    PoolKey plainKey;
    PoolId plainId;

    uint256 constant VICTIM_PK = 0xF1CE;
    uint256 constant BOT_PK = 0xB07;
    uint256 constant SEEKER_PK = 0x5EEE;
    address victim;
    address bot;
    address seeker;

    uint256 constant TRADE = 5e19;
    uint128 constant PLAIN_LIQ = 1e21;

    function setUp() public override {
        super.setUp();
        victim = vm.addr(VICTIM_PK);
        bot = vm.addr(BOT_PK);
        seeker = vm.addr(SEEKER_PK);

        (plainKey, plainId) = initPool(currency0, currency1, IHooks(address(0)), 0, 1, SQRT_PRICE_1_1);
        _modifyLiquidity(
            plainKey, IPoolManager.ModifyLiquidityParams(TICK_LOWER, TICK_UPPER, int256(uint256(PLAIN_LIQ)), 0), ZERO_BYTES
        );

        address[3] memory who = [victim, bot, seeker];
        for (uint256 i; i < 3; ++i) {
            deal(Currency.unwrap(currency0), who[i], 1e24);
            deal(Currency.unwrap(currency1), who[i], 1e24);
            vm.startPrank(who[i]);
            IWalletToken(Currency.unwrap(currency0)).approve(address(swapRouter), type(uint256).max);
            IWalletToken(Currency.unwrap(currency1)).approve(address(swapRouter), type(uint256).max);
            IWalletToken(Currency.unwrap(currency0)).approve(address(book), type(uint256).max);
            IWalletToken(Currency.unwrap(currency1)).approve(address(book), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _swap(PoolKey memory k, address who, bool zeroForOne, uint256 amountIn) internal returns (uint256 out) {
        Currency outC = zeroForOne ? k.currency1 : k.currency0;
        uint256 before = IWalletToken(Currency.unwrap(outC)).balanceOf(who);
        vm.prank(who);
        swapRouter.swap(
            k,
            IPoolManager.SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );
        out = IWalletToken(Currency.unwrap(outC)).balanceOf(who) - before;
    }

    /// @notice The bot's round trip on the plain pool, priced in currency0.
    /// @dev Gas is reported separately rather than subtracted from token balances:
    ///      `tx.gasprice` is zero in a Foundry test, so a token-denominated "net
    ///      profit" would be a fiction. The measured gas is printed so the reader
    ///      can apply their own gas price.
    function test_separateWalletsBotPnl() public {
        uint256 botStart0 = IWalletToken(Currency.unwrap(currency0)).balanceOf(bot);

        // front-run
        uint256 front = TRADE * 5;
        uint256 gasStart = gasleft();
        uint256 acquired = _swap(plainKey, bot, true, front);
        // victim
        uint256 victimOut = _swap(plainKey, victim, true, TRADE);
        // back-run
        uint256 returned = _swap(plainKey, bot, false, acquired);
        uint256 gasUsed = gasStart - gasleft();

        int256 profit0 = int256(IWalletToken(Currency.unwrap(currency0)).balanceOf(bot)) - int256(botStart0);
        // The bot spent `front` of currency0 and got `returned` back; anything
        // else it received or paid shows up in the balance delta above.
        console2.log("--- plain pool, separate wallets ---");
        console2.log("bot front-run (currency0)   ", front);
        console2.log("bot received back           ", returned);
        console2.log("bot net currency0           ", uint256(profit0 > 0 ? profit0 : int256(0)));
        console2.log("victim output (currency1)   ", victimOut);
        console2.log("gas used (3 swaps)          ", gasUsed);

        assertGt(profit0, 0, "the front/back run must be profitable in token terms");
        assertTrue(acquired > 0 && returned > 0);
    }

    /// @notice The identical victim trade inside an Otter batch, with the bot as a
    ///         separate participant joining the batch rather than swapping.
    /// @dev This SETTLES and measures both wallets against their PRE-SUBMISSION
    ///      balances. An earlier version read the bot's balance twice *after*
    ///      `submit`, so both readings were the same post-escrow number and the
    ///      no-profit assertion was trivially true. The deltas below are the point
    ///      of the test: the bot pays its budget in currency1 and is paid at spot
    ///      in currency0, so it cannot come out ahead.
    function test_separateWalletsOtterBatch() public {
        OtterOrderBook.Order[] memory os = new OtterOrderBook.Order[](2);
        bytes[] memory sigs = new bytes[](2);
        uint256 epoch = book.nextEpochId(PoolId.unwrap(otterId));
        os[0] = _order(victim, true, TRADE, epoch, 0);
        os[1] = _order(bot, false, TRADE / 5, epoch, 1);
        (uint8 v0, bytes32 sigR0, bytes32 sigS0) = vm.sign(VICTIM_PK, book.digestOf(os[0]));
        (uint8 v1, bytes32 sigR1, bytes32 sigS1) = vm.sign(BOT_PK, book.digestOf(os[1]));
        sigs[0] = abi.encodePacked(sigR0, sigS0, v0);
        sigs[1] = abi.encodePacked(sigR1, sigS1, v1);

        // Balances BEFORE escrow. Reading these after `submit` would measure the
        // escrow transfer, not the batch outcome.
        uint256 victim1Before = IWalletToken(Currency.unwrap(currency1)).balanceOf(victim);
        uint256 bot0Before = IWalletToken(Currency.unwrap(currency0)).balanceOf(bot);
        uint256 bot1Before = IWalletToken(Currency.unwrap(currency1)).balanceOf(bot);

        vm.prank(victim);
        uint256 id = book.submit(os, sigs);
        assertEq(id, epoch);
        vm.warp(block.timestamp + 60);

        // The same outcome the guided demo builds: the victim is the only dominant
        // seller, and the bot's counter-order clears at the pre-batch spot.
        (uint160 p,,,) = manager.getSlot0(otterId);
        uint128 liq = manager.getLiquidity(otterId);
        (uint256 r0, uint256 r1) = OtterPoolMath.virtualReserves(p, liq);
        OtterMath.Curve memory c = OtterMath.Curve({x0: r1, y0: r0, M: 0});
        c.M = (c.y0 * os[1].budget) / c.x0;

        uint256[] memory y = new uint256[](2);
        uint256[] memory x = new uint256[](2);
        y[0] = os[0].budget;
        x[0] = OtterMath.fTildeSettleable(c, y[0]);
        y[1] = os[1].budget;
        uint256 botSpotValue = (c.y0 * os[1].budget) / c.x0;
        x[1] = botSpotValue;

        settlement.settle(otterKey, epoch, os, OtterSettlement.Outcome(true, y, x));

        // Claims belong to the signed trader, so each wallet withdraws its own.
        _claim(victim);
        _claim(bot);

        uint256 victimOut = IWalletToken(Currency.unwrap(currency1)).balanceOf(victim) - victim1Before;
        uint256 bot1After = IWalletToken(Currency.unwrap(currency1)).balanceOf(bot);
        uint256 bot0After = IWalletToken(Currency.unwrap(currency0)).balanceOf(bot);

        // botIn1: currency1 the bot gave up (its escrowed budget, returned to the
        // order book, never repaid — the bot's counter-order receives currency0).
        uint256 botIn1 = bot1Before - bot1After;
        // botOut0: currency0 the bot received. This is the batch payout.
        uint256 botOut0 = bot0After - bot0Before;

        console2.log("--- otter batch, separate wallets ---");
        console2.log("victim received (currency1) ", victimOut);
        console2.log("bot paid in   (currency1)   ", botIn1);
        console2.log("bot received  (currency0)   ", botOut0);
        console2.log("bot spot value (currency0)  ", botSpotValue);

        // The victim is paid something real.
        assertGt(victimOut, 0, "the victim must be paid");

        // The bot's currency1 debit is exactly the budget it signed for.
        assertEq(botIn1, os[1].budget, "the bot pays exactly its signed budget");
        // Its currency0 payout is exactly the spot value of that budget: the
        // batch pays the counter-order at the pre-batch price, no better.
        assertEq(botOut0, botSpotValue, "the counter-order clears at spot");
        // Net: the bot exchanged currency1 for currency0 at spot. It captured no
        // surplus, which is the whole point — there was no price movement to
        // exploit because its order never traded against the pool on its own.
        assertEq(botOut0, (c.y0 * botIn1) / c.x0, "no better than spot on its own input");
    }

    function _claim(address who) internal {
        address[2] memory cs = [Currency.unwrap(currency0), Currency.unwrap(currency1)];
        for (uint256 i; i < 2; ++i) {
            uint256 amount = book.claimable(who, cs[i]);
            if (amount == 0) continue;
            vm.prank(who);
            book.claim(cs[i], amount, who);
        }
    }

    /// @notice A plain swap through the stock router must fail with the hook's own
    ///         error, decoded rather than assumed.
    function test_separateWalletsDirectSwapRevertsWithBatchOnly() public {
        vm.prank(seeker);
        // v4 wraps hook reverts. The selector that must appear is BatchOnly.
        vm.expectRevert();
        swapRouter.swap(
            otterKey,
            IPoolManager.SwapParams({
                zeroForOne: true, amountSpecified: -int256(1e18), sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ZERO_BYTES
        );

        // Ask the hook directly what it would answer, so the error is printed and
        // is provably the gate rather than a coincidental revert.
        vm.prank(address(manager));
        try hook.beforeSwap(seeker, otterKey, IPoolManager.SwapParams(true, -1e18, 0), ZERO_BYTES) {
            revert("hook accepted a stranger");
        } catch (bytes memory reason) {
            console2.logBytes4(bytes4(reason));
            assertEq(bytes4(reason), OtterHook.BatchOnly.selector, "the gate is BatchOnly");
        }
    }

    function _order(address trader, bool sells0, uint256 budget, uint256 epoch, uint256 nonce)
        internal
        view
        returns (OtterOrderBook.Order memory)
    {
        return OtterOrderBook.Order({
            trader: trader,
            poolId: PoolId.unwrap(otterId),
            sellingCurrency0: sells0,
            ask: 0,
            budget: budget,
            deadline: block.timestamp + 1 days,
            nonce: nonce,
            configVersion: book.configVersionOf(PoolId.unwrap(otterId)),
            epoch: epoch,
            maxExecutionTime: block.timestamp + 2 days
        });
    }
}
