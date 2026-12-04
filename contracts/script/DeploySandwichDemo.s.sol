// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {ERC20} from "solmate/src/tokens/ERC20.sol";
import {SafeTransferLib} from "solmate/src/utils/SafeTransferLib.sol";

import {OtterSandwichDemo} from "../src/OtterSandwichDemo.sol";
import {OtterOrderBook} from "../src/OtterOrderBook.sol";
import {OtterSettlement} from "../src/OtterSettlement.sol";

/// @title DeploySandwichDemo
/// @notice Deploys `OtterSandwichDemo` against an existing Otter deployment and
///         funds it, so the demo is a running contract rather than a test.
///
///   forge script script/DeploySandwichDemo.s.sol \
///     --rpc-url $RPC_URL --broadcast -vvvv
///
/// Required env (no defaults; the script fails without them):
///   PRIVATE_KEY   the demo's owner. Holds the whole demo float.
///   POOL_MANAGER  the v4 PoolManager the existing stack uses
///   ORDER_BOOK    existing OtterOrderBook
///   SETTLEMENT    existing OtterSettlement
///   HOOK          existing OtterHook (its pool is the one being protected)
///   TOKEN0        the Otter pool's currency0
///   TOKEN1        the Otter pool's currency1
///   LIQUIDITY     full-range liquidity mirrored into each plain pool. There is
///                 deliberately no default: it must equal the Otter pool's live
///                 active liquidity, because the demo pins that value and refuses
///                 to seed otherwise.
///
/// Optional env:
///   TICK_SPACING       the Otter pool's tick spacing. Default 1.
///   FEE                the Otter pool's fee. Default 0; the mechanism requires it.
///   VICTIM_SIZE        the trade being attacked, currency0 raw units. Default 50e18.
///   BOT_SIZE           the searcher's opposite-side order. Default 10e18.
///
/// The demo owns its float. Nothing here pulls from the deployer after the single
/// funding transfer at the end, so the amounts that can move are fixed and
/// inspectable before anyone calls it.
contract DeploySandwichDemo is Script {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    int24 constant LO = -887272;
    int24 constant HI = 887272;

    uint256 constant SEPOLIA_CHAIN_ID = 11155111;

    function run() external {
        // Checked before any address or token work: running this against another
        // chain would deploy a demo wired to addresses that do not exist there.
        require(block.chainid == SEPOLIA_CHAIN_ID, "Sepolia deployment only");

        address pmAddress = vm.envAddress("POOL_MANAGER");
        require(pmAddress.code.length > 0, "no code at POOL_MANAGER");
        IPoolManager manager = IPoolManager(pmAddress);

        OtterOrderBook book = OtterOrderBook(vm.envAddress("ORDER_BOOK"));
        // Settlement has a payable receive(), so address -> contract needs an
        // explicit payable cast in 0.8.26.
        OtterSettlement settlement = OtterSettlement(payable(vm.envAddress("SETTLEMENT")));
        IHooks hook = IHooks(vm.envAddress("HOOK"));
        require(address(book).code.length > 0, "no code at ORDER_BOOK");
        require(address(settlement).code.length > 0, "no code at SETTLEMENT");
        require(address(hook).code.length > 0, "no code at HOOK");

        require(address(settlement.poolManager()) == pmAddress, "settlement/manager mismatch");
        require(address(settlement.orderBook()) == address(book), "settlement/book mismatch");

        int24 tickSpacing = int24(int256(vm.envOr("TICK_SPACING", uint256(1))));
        uint24 fee = uint24(vm.envOr("FEE", uint256(0)));
        uint256 victimSize = vm.envOr("VICTIM_SIZE", uint256(50e18));
        uint256 botSize = vm.envOr("BOT_SIZE", uint256(10e18));
        uint128 liquidity = uint128(vm.envUint("LIQUIDITY"));

        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(vm.envAddress("TOKEN0")),
            currency1: Currency.wrap(vm.envAddress("TOKEN1")),
            fee: fee,
            tickSpacing: tickSpacing,
            hooks: hook
        });
        PoolId id = key.toId();

        // The demo reads its comparison price from the live Otter pool, so an
        // uninitialized pool cannot produce a runnable demo. There used to be a
        // SQRT_PRICE_X96 fallback here, but it only affected this script's funding
        // math: `seedPlainPools` would still revert on a zero price, leaving gas
        // spent and a demo that cannot start. Fail here instead, before funding.
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(id);
        require(sqrtPriceX96 != 0, "Otter pool not initialized: initialize it before deploying the demo");

        // The demo now refuses to seed unless this matches the pool's live
        // liquidity, so surface a mismatch before any funds move.
        uint128 liveLiquidity = manager.getLiquidity(id);
        require(
            liveLiquidity == liquidity,
            "LIQUIDITY must equal the Otter pool's active liquidity; the demo pins it"
        );

        uint256 amount0 = SqrtPriceMath.getAmount0Delta(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(HI), liquidity, true
        );
        uint256 amount1 = SqrtPriceMath.getAmount1Delta(
            TickMath.getSqrtPriceAtTick(LO), sqrtPriceX96, liquidity, true
        );
        // Funding must cover the whole flow, not just the seed:
        //   two plain pools   2 * amount0
        //   the front-run     5 * victimSize   (searcherCapital in the demo)
        //   the victim order  1 * victimSize
        // = 2 * amount0 + 6 * victimSize, funded with one V of headroom.
        // Under-funding silently clamps the searcher to zero and reverts
        // InsufficientFloat, so this is the number that must be right.
        uint256 fund0 = amount0 * 2 + victimSize * 7;
        uint256 fund1 = amount1 * 2 + botSize;

        uint256 privateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(privateKey);

        require(ERC20(Currency.unwrap(key.currency0)).balanceOf(deployer) >= fund0, "insufficient currency0 float");
        require(ERC20(Currency.unwrap(key.currency1)).balanceOf(deployer) >= fund1, "insufficient currency1 float");

        vm.startBroadcast(privateKey);
        OtterSandwichDemo demo =
            new OtterSandwichDemo(manager, book, settlement, key, victimSize, botSize, liquidity);
        SafeTransferLib.safeTransfer(ERC20(Currency.unwrap(key.currency0)), address(demo), fund0);
        SafeTransferLib.safeTransfer(ERC20(Currency.unwrap(key.currency1)), address(demo), fund1);
        vm.stopBroadcast();

        console2.log("=== OtterSandwichDemo deployed ===");
        console2.log("chainId        ", block.chainid);
        console2.log("OtterSandwichDemo", address(demo));
        console2.log("owner          ", deployer);
        console2.log("PoolManager    ", pmAddress);
        console2.log("OtterOrderBook ", address(book));
        console2.log("OtterSettlement", address(settlement));
        console2.log("OtterHook      ", address(hook));
        console2.log("currency0      ", Currency.unwrap(key.currency0));
        console2.log("currency1      ", Currency.unwrap(key.currency1));
        console2.logBytes32(PoolId.unwrap(id));
        console2.log("sqrtPriceX96   ", sqrtPriceX96);
        console2.log("seeded amount0 ", amount0);
        console2.log("seeded amount1 ", amount1);
        console2.log("victim size    ", victimSize);
        console2.log("bot size       ", botSize);
        console2.log("float0         ", fund0);
        console2.log("float1         ", fund1);
    }
}
