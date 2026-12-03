// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {OtterHookFixture, IFixtureToken} from "./utils/OtterHookFixture.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

import {OtterOrderBook} from "../src/OtterOrderBook.sol";
import {OtterSettlement} from "../src/OtterSettlement.sol";
import {OtterMath} from "../src/OtterMath.sol";
import {OtterHook, OtterPoolMath} from "../src/OtterHook.sol";

/// @notice The surplus receipt is only useful if it is correct. Two properties
///         matter and both are easy to get wrong:
///
///         1. Payouts must be per CURRENCY. The dominant side is paid in the token
///            it receives; the minority side is paid in the token it receives,
///            which is the other one. A single summed field has no unit.
///         2. It is emitted for single-sided batches too, where one currency's
///            payout is zero and the rest is rounding dust.
///
///         The first version of this suite settled a batch with no minority order,
///         where a mixed-currency sum happened to look plausible. The first test
///         below settles a TWO-SIDED batch and checks each currency against the
///         order book's own credits.
contract OtterSurplusReceiptTest is OtterHookFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @dev field order: totalIn, paid0, paid1, surplus, modelled, solver, lpCount
    bytes32 internal constant RECEIPT_TOPIC =
        keccak256("SurplusReceipt(bytes32,uint256,bytes32,uint256,uint256,uint256,uint256,uint256,address,uint256)");

    uint256 internal constant TRADER_PK = 0xA11CE;

    function _receipt(Vm.Log[] memory logs) internal pure returns (Vm.Log memory found, bool ok) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == RECEIPT_TOPIC) return (logs[i], true);
        }
        return (found, false);
    }

    function _mk(address trader, bool sells0, uint256 budget, uint256 epoch, uint256 nonce)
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

    /// @dev A two-sided batch: the dominant side sells currency0, the minority
    ///      side sells currency1. That is the shape whose payouts live in
    ///      different tokens, so only this shape can catch a summed total.
    function _settleTwoSided() internal returns (uint256 epoch, Vm.Log[] memory logs) {
        address trader = vm.addr(TRADER_PK);
        deal(Currency.unwrap(currency0), trader, 10e18);
        deal(Currency.unwrap(currency1), trader, 10e18);
        vm.startPrank(trader);
        IFixtureToken(Currency.unwrap(currency0)).approve(address(book), type(uint256).max);
        IFixtureToken(Currency.unwrap(currency1)).approve(address(book), type(uint256).max);
        vm.stopPrank();

        uint256 epochId = book.nextEpochId(PoolId.unwrap(otterId));
        OtterOrderBook.Order[] memory orders = new OtterOrderBook.Order[](2);
        orders[0] = _mk(trader, true, 5e18, epochId, 0); // dominant: sells currency0
        orders[1] = _mk(trader, false, 1e18, epochId, 1); // minority: sells currency1
        bytes[] memory sigs = new bytes[](2);
        (uint8 v0, bytes32 sigR0, bytes32 sigS0) = vm.sign(TRADER_PK, book.digestOf(orders[0]));
        (uint8 v1, bytes32 sigR1, bytes32 sigS1) = vm.sign(TRADER_PK, book.digestOf(orders[1]));
        sigs[0] = abi.encodePacked(sigR0, sigS0, v0);
        sigs[1] = abi.encodePacked(sigR1, sigS1, v1);

        vm.prank(trader);
        epoch = book.submit(orders, sigs);
        vm.warp(block.timestamp + 60);

        (uint160 p,,,) = manager.getSlot0(otterId);
        uint128 liq = manager.getLiquidity(otterId);
        (uint256 r0, uint256 r1) = OtterPoolMath.virtualReserves(p, liq);
        OtterMath.Curve memory c = OtterMath.Curve({x0: r1, y0: r0, M: 0});

        // The minority fills in full at spot, so M follows from its budget.
        uint256 minorityBudget = orders[1].budget;
        c.M = (c.y0 * minorityBudget) / c.x0;

        uint256[] memory y = new uint256[](2);
        uint256[] memory x = new uint256[](2);
        y[0] = orders[0].budget;
        x[0] = OtterMath.fTildeSettleable(c, y[0]);
        y[1] = minorityBudget;
        x[1] = (c.y0 * minorityBudget) / c.x0;

        vm.recordLogs();
        settlement.settle(otterKey, epoch, orders, OtterSettlement.Outcome(true, y, x));
        logs = vm.getRecordedLogs();
    }

    /// @notice Payouts must not be summed across currencies. Each field is checked
    ///         against what the order book actually credited.
    function test_receiptReportsPayoutsPerCurrency() public {
        (uint256 epoch, Vm.Log[] memory logs) = _settleTwoSided();
        (Vm.Log memory log, bool ok) = _receipt(logs);
        assertTrue(ok, "every settlement must emit a receipt");

        assertEq(log.topics.length, 4, "poolId, epoch, snapshotHash indexed");
        assertEq(uint256(log.topics[1]), uint256(PoolId.unwrap(otterId)), "poolId");
        assertEq(uint256(log.topics[2]), epoch, "epoch");
        assertEq(log.topics[3], book.snapshotHash(PoolId.unwrap(otterId), epoch), "opening snapshot binds it");

        (uint256 totalIn, uint256 paid0, uint256 paid1, uint256 surplus, uint256 modelled, address solver, uint256 lpCount) =
            abi.decode(log.data, (uint256, uint256, uint256, uint256, uint256, address, uint256));

        assertEq(solver, address(this), "solver is the caller");
        assertGt(totalIn, 0, "dominant input recorded");
        assertEq(lpCount, 1, "one opening position");

        // Compare against the real credits, per currency. Dominant sells
        // currency0, so it is paid currency1; the minority is paid currency0.
        address trader = vm.addr(TRADER_PK);
        assertGt(paid0, 0, "the minority side is paid in currency0");
        assertGt(paid1, 0, "the dominant side is paid in currency1");
        assertEq(paid0, book.claimable(trader, Currency.unwrap(currency0)), "currency0 payout matches the book");
        assertEq(paid1, book.claimable(trader, Currency.unwrap(currency1)), "currency1 payout matches the book");

        assertEq(
            surplus,
            settlement.rewardLedger().epochSurplus(
                PoolId.unwrap(otterId), epoch, Currency.unwrap(otterKey.currency1)
            ),
            "surplus equals the ledger credit"
        );
        assertLe(modelled, surplus + 1e6, "model and realised differ only by the allowance");
    }

    /// @notice A single-sided batch pays nothing in currency0. This makes the split
    ///         visible rather than inferred, and records the honest fact that one
    ///         seller leaves only rounding dust as surplus — it has no competitor,
    ///         so its Clarke pivot is its whole marginal contribution.
    function test_receiptSingleSidedPaysOnlyOneCurrency() public {
        (OtterOrderBook.Order[] memory orders, bytes[] memory sigs) = _prepareActiveOrder();
        uint256 epoch = book.submit(orders, sigs);
        vm.warp(block.timestamp + 60);

        (uint160 p,,,) = manager.getSlot0(otterId);
        uint128 liq = manager.getLiquidity(otterId);
        (uint256 r0, uint256 r1) = OtterPoolMath.virtualReserves(p, liq);
        OtterMath.Curve memory c = OtterMath.Curve({x0: r1, y0: r0, M: 0});

        uint256[] memory y = new uint256[](orders.length);
        uint256[] memory x = new uint256[](orders.length);
        y[0] = orders[0].budget;
        x[0] = OtterMath.fTildeSettleable(c, y[0]);

        vm.recordLogs();
        settlement.settle(otterKey, epoch, orders, OtterSettlement.Outcome(true, y, x));

        (Vm.Log memory log, bool ok) = _receipt(vm.getRecordedLogs());
        assertTrue(ok, "single-sided settlements still publish a receipt");
        (uint256 totalIn, uint256 paid0, uint256 paid1, uint256 surplus,, uint256 lpCount) = _decode(log);
        assertGt(totalIn, 0, "dominant input recorded");
        assertGt(lpCount, 0, "the opening position is counted");
        assertEq(paid0, 0, "no minority side, so nothing is paid in currency0");
        assertGt(paid1, 0, "the dominant side is still paid in currency1");
        assertLt(surplus, 1e6, "one seller leaves only rounding dust");
    }

    function _decode(Vm.Log memory log)
        internal
        pure
        returns (uint256, uint256, uint256, uint256, uint256, uint256)
    {
        (uint256 a, uint256 b, uint256 c, uint256 d, uint256 e,, uint256 g) =
            abi.decode(log.data, (uint256, uint256, uint256, uint256, uint256, address, uint256));
        return (a, b, c, d, e, g);
    }
}
