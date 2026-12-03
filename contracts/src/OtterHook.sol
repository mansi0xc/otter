// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {OtterLiquidityVault} from "./OtterLiquidityVault.sol";
import {IOtterBatchStatus} from "./interfaces/IOtterLiquidityGuard.sol";

/// @title OtterPoolMath
/// @notice Recovers the constant-product reserves the paper's `F` is defined on
///         from a v4 pool's price and liquidity.
///
/// The paper models the AMM as `F(y) = x0 - k/(y0 + y)` with `k = x0*y0`. A v4
/// pool is concentrated liquidity, not constant product — but inside any range
/// where liquidity is constant, v3/v4 math IS constant product on the virtual
/// reserves:
///
///     r0 = L / sqrt(P)     r1 = L * sqrt(P)     r0 * r1 = L^2
///
/// **This equality is exact only while `L` does not change across the swap.** The
/// legacy auction is therefore gated to full-range liquidity at admission and
/// swap time. The authenticated vault may hold concentrated positions, but this
/// library must not price batches against them; tick-aware settlement is a
/// separate remediation step. Integer reserve/step rounding also remains part
/// of the reviewed mechanism's numerical limitations.
///
/// The pool fee is also set to zero. A non-zero LP fee would make the realised
/// swap differ from `F`, breaking curve conservation. LPs are compensated from
/// the redistributed surplus `B_X` instead, which the paper explicitly permits
/// as a burn destination (§3.6).
library OtterPoolMath {
    /// @param sqrtPriceX96 current pool price, Q64.96
    /// @param liquidity current in-range liquidity
    /// @return r0 virtual reserve of currency0
    /// @return r1 virtual reserve of currency1
    function virtualReserves(uint160 sqrtPriceX96, uint128 liquidity) internal pure returns (uint256 r0, uint256 r1) {
        r0 = FullMath.mulDiv(liquidity, FixedPoint96.Q96, sqrtPriceX96);
        r1 = FullMath.mulDiv(liquidity, sqrtPriceX96, FixedPoint96.Q96);
    }
}

interface IOtterSettlementView {
    function orderBook() external view returns (address);
    /// @notice Used to gate `beforeInitialize`. Settlement's owner is the
    ///         deployment identity; it is not otherwise privileged over funds.
    function owner() external view returns (address);
}

/// @notice Batch-only swaps and exclusive authenticated LP custody. The vault
/// supports range positions; the legacy auction remains gated to full-range
/// pools until tick-aware settlement is implemented.
contract OtterHook is IHooks {
    using PoolIdLibrary for PoolKey;

    IPoolManager public immutable poolManager;
    address public immutable settlement;
    IOtterBatchStatus public immutable orderBook;
    OtterLiquidityVault public immutable liquidityVault;
    /// @notice Aggregate uncollected donation ceiling per pool/currency. Fees
    /// harvested by the vault release capacity; principal and fee delivery do
    /// not. This prevents core's signed accrued-fee delta from overflowing.
    uint256 public constant MAX_UNCOLLECTED_DONATIONS = (1 << 120) - 1;
    mapping(PoolId => uint256) public totalDonated0;
    mapping(PoolId => uint256) public totalDonated1;

    error NotPoolManager();
    error BatchOnly(address sender);
    error VaultOnly(address sender);
    error ActiveBatch(bytes32 poolId, uint256 batchId);
    error HookNotImplemented();
    error DonationLimit();
    /// @notice `PoolManager.initialize` is permissionless, so an untrusted caller
    ///         could initialize this hook's pool key at an arbitrary price before
    ///         the deployer does. The gate is defence in depth rather than the
    ///         security argument: an unregistered pool is inert anyway (orders
    ///         revert `PoolNotRegistered`, swaps revert `BatchOnly`), so a
    ///         front-run pool costs the attacker gas and yields nothing. This
    ///         stops the deployer being griefed out of an initialization.
    error InitializeOnlyThroughOwner(address sender);

    constructor(IPoolManager poolManager_, address settlement_) {
        poolManager = poolManager_;
        settlement = settlement_;
        orderBook = IOtterBatchStatus(IOtterSettlementView(settlement_).orderBook());
        liquidityVault = new OtterLiquidityVault(poolManager_, orderBook, address(this));
    }

    modifier onlyPoolManager() {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        _;
    }

    function beforeSwap(address sender, PoolKey calldata key, IPoolManager.SwapParams calldata, bytes calldata)
        external
        view
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (sender != settlement) revert BatchOnly(sender);
        liquidityVault.assertBatchSupported(PoolId.unwrap(key.toId()));
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function beforeAddLiquidity(
        address sender,
        PoolKey calldata key,
        IPoolManager.ModifyLiquidityParams calldata,
        bytes calldata
    ) external view onlyPoolManager returns (bytes4) {
        _checkLiquidity(sender, key);
        return IHooks.beforeAddLiquidity.selector;
    }

    function beforeRemoveLiquidity(
        address sender,
        PoolKey calldata key,
        IPoolManager.ModifyLiquidityParams calldata,
        bytes calldata
    ) external view onlyPoolManager returns (bytes4) {
        // Includes zero-delta fee collection, which is also owner-authenticated.
        _checkLiquidity(sender, key);
        return IHooks.beforeRemoveLiquidity.selector;
    }

    function _checkLiquidity(address sender, PoolKey calldata key) private view {
        if (sender != address(liquidityVault)) revert VaultOnly(sender);
        bytes32 poolId = PoolId.unwrap(key.toId());
        if (orderBook.isBatchActive(poolId)) revert ActiveBatch(poolId, orderBook.currentBatchId(poolId));
    }

    // ------------------------------------------------------------------
    // Unused permissions. The hook address does not carry these flags, so the
    // PoolManager never calls them; they revert rather than silently succeed.
    // ------------------------------------------------------------------

    /// @notice The pool may only be initialized by the settlement owner.
    /// @dev `msg.sender` here is the PoolManager, so the external account is
    ///      carried in the `sender` argument. This is the one callback that runs
    ///      BEFORE the pool exists, so it cannot consult `orderBook.registered` —
    ///      registration happens after `initialize` in the deploy script. It
    ///      therefore gates on the deployer identity, and the security argument
    ///      stays the inertness of an unregistered pool rather than this check.
    ///
    ///      The address must be mined for `BEFORE_INITIALIZE_FLAG` for v4 to call
    ///      this at all. Setting the flag without this body would revert every
    ///      initialization, including the deployer's.
    function beforeInitialize(address sender, PoolKey calldata, uint160)
        external
        view
        onlyPoolManager
        returns (bytes4)
    {
        if (sender != IOtterSettlementView(settlement).owner()) {
            revert InitializeOnlyThroughOwner(sender);
        }
        return IHooks.beforeInitialize.selector;
    }

    function afterInitialize(address, PoolKey calldata, uint160, int24) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterAddLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert HookNotImplemented();
    }

    function afterRemoveLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert HookNotImplemented();
    }

    function afterSwap(address, PoolKey calldata, IPoolManager.SwapParams calldata, BalanceDelta, bytes calldata)
        external
        pure
        returns (bytes4, int128)
    {
        revert HookNotImplemented();
    }

    function beforeDonate(address, PoolKey calldata key, uint256 amount0, uint256 amount1, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4)
    {
        PoolId id = key.toId();
        uint256 donated0 = totalDonated0[id];
        uint256 donated1 = totalDonated1[id];
        uint256 outstanding0 = donated0 - liquidityVault.totalFeesCollected0(id);
        uint256 outstanding1 = donated1 - liquidityVault.totalFeesCollected1(id);
        if (amount0 > MAX_UNCOLLECTED_DONATIONS - outstanding0 || amount1 > MAX_UNCOLLECTED_DONATIONS - outstanding1) {
            revert DonationLimit();
        }
        totalDonated0[id] = donated0 + amount0;
        totalDonated1[id] = donated1 + amount1;
        return IHooks.beforeDonate.selector;
    }

    function afterDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        revert HookNotImplemented();
    }
}
