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

import {OtterHook} from "../src/OtterHook.sol";
import {OtterOrderBook} from "../src/OtterOrderBook.sol";
import {OtterSettlement} from "../src/OtterSettlement.sol";
import {OtterLiquidityVault} from "../src/OtterLiquidityVault.sol";
import {HookMiner} from "./utils/HookMiner.sol";

interface IERC20V {
    function approve(address, uint256) external returns (bool);
}

/// @notice Regression suite for the concentrated-liquidity availability gate.
///
/// HISTORY: this file originally reproduced a reported denial-of-service — any
/// outsider could add a 1-unit range position to the registered batch pool and
/// freeze all order admission, because `_assertBatchSupported` refuses the pool
/// while `concentratedPositions` is nonzero and only the position's owner could
/// remove it. The tests asserted that vulnerable behaviour.
///
/// The vault now refuses a concentrated position on a pool that settlement has
/// registered for batching (`ConcentratedCustodyRestricted`). The assertions are
/// INVERTED rather than deleted, so this file proves the gate holds instead of
/// recording that it was once missing.
contract ConcentratedFreezeTest is Deployers {
    using PoolIdLibrary for PoolKey;

    OtterOrderBook book;
    OtterSettlement settlement;
    OtterHook hook;
    OtterLiquidityVault vault;
    PoolKey otterKey;
    bytes32 poolId;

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
        poolId = PoolId.unwrap(otterKey.toId());
        settlement.registerPool(otterKey);
        _modifyLiquidity(
            otterKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: LO, tickUpper: HI, liquidityDelta: int256(uint256(1e21)), salt: 0
            }),
            ZERO_BYTES
        );
    }

    /// @notice The reported freeze is now impossible. An outsider's range position
    ///         is rejected outright, so admission stays open.
    function test_outsiderCannotFreezeAdmission() public {
        address attacker = makeAddr("attacker");
        deal(Currency.unwrap(currency0), attacker, 1e21);
        deal(Currency.unwrap(currency1), attacker, 1e21);
        vm.startPrank(attacker);
        IERC20V(Currency.unwrap(currency0)).approve(address(vault), type(uint256).max);
        IERC20V(Currency.unwrap(currency1)).approve(address(vault), type(uint256).max);
        vm.expectRevert(OtterLiquidityVault.ConcentratedCustodyRestricted.selector);
        vault.createPosition(otterKey, -120, 120, 1, type(uint256).max, type(uint256).max);
        vm.stopPrank();

        // Admission is untouched.
        assertEq(vault.concentratedPositions(poolId), 0);
        vault.assertAdmissionSupported(poolId);
        vault.assertBatchSupported(poolId);
    }

    /// @notice The gate is on the position's range, not the caller, so the
    ///         deployment owner cannot impose the freeze either. An owner-only
    ///         restriction would have left the deployment key able to halt the
    ///         market, which is a weaker property.
    function test_deploymentOwnerCannotImposeTheFreezeEither() public {
        vm.expectRevert(OtterLiquidityVault.ConcentratedCustodyRestricted.selector);
        vault.createPosition(otterKey, -120, 120, 1e18, type(uint256).max, type(uint256).max);
        vault.assertAdmissionSupported(poolId);
    }

    /// @notice Concentrated custody remains available where batching is not in
    ///         play. The restriction is scoped to registered batch pools; it does
    ///         not remove the custody feature.
    function test_concentratedCustodyStillWorksOnAnUnregisteredPool() public {
        (PoolKey memory freeKey,) = initPool(currency0, currency1, IHooks(address(hook)), 0, 60, SQRT_PRICE_1_1);
        uint256 id = vault.createPosition(freeKey, -120, 120, 1e18, type(uint256).max, type(uint256).max);
        (address owner,,,,) = vault.positions(id);
        assertEq(owner, address(this));
        assertEq(vault.concentratedPositions(PoolId.unwrap(freeKey.toId())), 1);
    }
}
