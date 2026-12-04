// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {ERC20} from "solmate/src/tokens/ERC20.sol";
import {SafeTransferLib} from "solmate/src/utils/SafeTransferLib.sol";

import {OtterHook} from "../src/OtterHook.sol";
import {OtterOrderBook} from "../src/OtterOrderBook.sol";
import {OtterSettlement} from "../src/OtterSettlement.sol";
import {OtterLiquidityVault} from "../src/OtterLiquidityVault.sol";
import {HookMiner} from "../test/utils/HookMiner.sol";

/// @title Deploy
/// @notice Deploys the Otter stack and stands up a pool.
///
///   forge script script/Deploy.s.sol \
///     --rpc-url $RPC_URL --broadcast --verify -vvvv
///
/// Required env:
///   POOL_MANAGER   Sepolia's v4 PoolManager:
///                  0xE03A1074c86CFeDd5C142C4F04F1a1536e203543
///   PRIVATE_KEY    deployer key
///
/// Optional env:
///   TOKEN0, TOKEN1        existing ERC20s. If unset, two MockERC20s are deployed
///                         and minted to the deployer.
///   REWARD_COMMUNITY      fixed rounding-dust recipient. Default deployer.
///   WINDOW                batch window in seconds. Default 60.
///   NATIVE_ETH            true for native ETH/currency1. TOKEN0 must be unset.
///   SQRT_PRICE_X96        initial raw-unit price, Q64.96. Default 1:1.
///   LIQUIDITY             full-range seed. Default ERC20 1e21 / native 1e18.
///   SEED_AMOUNT0_MAX, SEED_AMOUNT1_MAX optional principal limits; defaults
///                         to the exact required amounts at SQRT_PRICE_X96.
///   SOLVER                the address with exclusive settlement rights for
///                         EXCLUSIVITY_WINDOW seconds after each batch's window
///                         closes. Defaults to the deployer. See OtterSettlement's
///                         TRUST MODEL note for why this exists and what it does
///                         NOT do.
///   EXCLUSIVITY_WINDOW    seconds of SOLVER exclusivity after a window closes,
///                         after which settlement is permissionless. Default 60.
///   EXECUTION_WINDOW       seconds after close before permissionless expiry.
///                          Default 300. Must exceed EXCLUSIVITY_WINDOW.
///
/// POOL_MANAGER is deliberately NOT hardcoded per chain. The Uniswap docs warn
/// that v4 addresses differ between chains and the published table has been
/// unreliable; a wrong address here fails in confusing ways deep inside the hook
/// address validation. Look it up for your chain, pass it in, and this script
/// checks there is code at it before touching anything.
contract Deploy is Script {
    using PoolIdLibrary for PoolKey;

    /// Foundry routes salted `new` through the deterministic CREATE2 factory, so
    /// THIS is the deployer the hook address must be mined against — not the EOA
    /// and not the script contract.
    address constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    uint160 constant SQRT_PRICE_1_1 = 79228162514264337593543950336; // 1 << 96

    /// Full range at tickSpacing 1. The legacy auction only admits full-range
    /// liquidity until the tick-aware execution step is implemented.
    int24 constant TICK_LOWER = -887272;
    int24 constant TICK_UPPER = 887272;

    /// Fee MUST be zero: a non-zero LP fee makes the realised swap diverge from F~
    /// and breaks curve conservation. LPs are paid from the redistributed surplus
    /// instead, credited to the recorded opening LP owners in OtterRewardLedger.
    /// Rounding dust has a fixed community recipient, defaulting to the deployer.
    uint24 constant FEE = 0;
    int24 constant TICK_SPACING = 1;
    uint256 constant SEPOLIA_CHAIN_ID = 11155111;

    function run() external {
        require(block.chainid == SEPOLIA_CHAIN_ID, "Sepolia deployment only");
        address pmAddress = vm.envAddress("POOL_MANAGER");
        require(pmAddress.code.length > 0, "no code at POOL_MANAGER: wrong address or wrong chain");
        IPoolManager manager = IPoolManager(pmAddress);

        uint64 window = _duration("WINDOW", 60);
        bool nativePair = vm.envOr("NATIVE_ETH", false);
        uint256 liquidity = vm.envOr("LIQUIDITY", nativePair ? uint256(1e18) : uint256(1e21));
        require(liquidity > 0 && liquidity <= (uint256(1) << 88) - 1, "unsupported liquidity");
        uint256 rawPrice = vm.envOr("SQRT_PRICE_X96", uint256(SQRT_PRICE_1_1));
        require(rawPrice >= uint256(1) << 64 && rawPrice < uint256(1) << 128, "unsupported price");
        uint160 sqrtPrice = uint160(rawPrice);
        uint256 amount0 =
            SqrtPriceMath.getAmount0Delta(sqrtPrice, TickMath.getSqrtPriceAtTick(TICK_UPPER), uint128(liquidity), true);
        uint256 amount1 =
            SqrtPriceMath.getAmount1Delta(TickMath.getSqrtPriceAtTick(TICK_LOWER), sqrtPrice, uint128(liquidity), true);
        uint256 amount0Max = vm.envOr("SEED_AMOUNT0_MAX", amount0);
        uint256 amount1Max = vm.envOr("SEED_AMOUNT1_MAX", amount1);
        require(amount0 <= amount0Max && amount1 <= amount1Max, "seed exceeds principal limit");
        uint256 privateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(privateKey);
        address solver = vm.envOr("SOLVER", deployer);
        uint64 exclusivityWindow = _duration("EXCLUSIVITY_WINDOW", 60);
        uint64 executionWindow = _duration("EXECUTION_WINDOW", 300);
        require(exclusivityWindow < executionWindow, "no public fallback interval");

        vm.startBroadcast(privateKey);

        // --- tokens ---------------------------------------------------
        (Currency currency0, Currency currency1) =
            _resolveTokens(deployer, nativePair, amount0 > amount1 ? amount0 : amount1);

        // --- core -----------------------------------------------------
        OtterOrderBook book = new OtterOrderBook(window, executionWindow);
        OtterSettlement settlement = new OtterSettlement(manager, book, solver, exclusivityWindow);
        book.setSettlement(address(settlement));

        // --- hook: mine a salt carrying swap + add/remove-liquidity permissions ---
        bytes memory args = abi.encode(manager, address(settlement));
        // 0x2AA0: swap + add/remove liquidity + donate + initialize.
        // BEFORE_INITIALIZE is included so `beforeInitialize` can gate the
        // permissionless `PoolManager.initialize`; the flag and the function body
        // must change together, or every initialization reverts.
        uint160 hookFlags = uint160(
            Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG | Hooks.BEFORE_DONATE_FLAG
        );
        (address predicted, bytes32 salt) =
            HookMiner.find(CREATE2_DEPLOYER, hookFlags, type(OtterHook).creationCode, args);

        OtterHook hook = new OtterHook{salt: salt}(manager, address(settlement));
        require(address(hook) == predicted, "hook address mismatch: wrong CREATE2 deployer?");
        require(
            uint160(address(hook)) & Hooks.ALL_HOOK_MASK == hookFlags, "hook address encodes unexpected permissions"
        );
        settlement.setApprovedHook(address(hook));

        // --- pool -----------------------------------------------------
        PoolKey memory key = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook))
        });
        manager.initialize(key, sqrtPrice);

        // Escrow needs to know which two tokens this poolId trades before any
        // order can be submitted against it — see OtterOrderBook's ESCROW note.
        settlement.registerPool(key, vm.envOr("REWARD_COMMUNITY", deployer));

        // --- liquidity ------------------------------------------------
        OtterLiquidityVault vault = hook.liquidityVault();
        require(liquidity > 0 && liquidity <= vault.MAX_POOL_LIQUIDITY(), "unsupported liquidity");
        if (!nativePair) SafeTransferLib.safeApprove(ERC20(Currency.unwrap(currency0)), address(vault), amount0);
        SafeTransferLib.safeApprove(ERC20(Currency.unwrap(currency1)), address(vault), amount1);
        uint256 positionId = vault.createPosition{value: nativePair ? amount0 : 0}(
            key, TICK_LOWER, TICK_UPPER, uint128(liquidity), amount0Max, amount1Max
        );

        vm.stopBroadcast();

        // Fail closed. Foundry prints whatever the script logs even when the
        // broadcast's creates reverted, so a bare "deployed" banner has already
        // been reported once for a run where all four core addresses were empty.
        // Check the code exists — inside the script, against the chain — before
        // reporting anything.
        _requireDeployed(address(book), "OtterOrderBook");
        _requireDeployed(address(settlement), "OtterSettlement");
        _requireDeployed(address(hook), "OtterHook");
        _requireDeployed(address(vault), "OtterLiquidityVault");
        _requireDeployed(Currency.unwrap(key.currency0), "currency0");
        _requireDeployed(Currency.unwrap(key.currency1), "currency1");

        _report(key, book, settlement, hook, vault, window, executionWindow, liquidity, solver, exclusivityWindow);
        console2.log("sqrtPriceX96   ", rawPrice);
        console2.log("seed amount0   ", amount0);
        console2.log("seed amount1   ", amount1);
        console2.log("LP position ID ", positionId);
        console2.log("LP owner       ", deployer);
    }

    function _requireDeployed(address target, string memory label) private view {
        require(target.code.length > 0, string.concat("not deployed: ", label));
    }

    function _duration(string memory name, uint256 defaultValue) private view returns (uint64) {
        uint256 value = vm.envOr(name, defaultValue);
        require(value <= type(uint64).max, "duration overflow");
        return uint64(value);
    }

    function _resolveTokens(address deployer, bool nativePair, uint256 seedAmount)
        private
        returns (Currency currency0, Currency currency1)
    {
        address t0 = vm.envOr("TOKEN0", address(0));
        address t1 = vm.envOr("TOKEN1", address(0));

        if (nativePair) {
            require(t0 == address(0), "NATIVE_ETH requires TOKEN0 unset/zero");
            if (t1 == address(0)) {
                MockERC20 token = new MockERC20("Otter Test Token", "OTT", 18);
                token.mint(deployer, seedAmount * 1000);
                t1 = address(token);
            }
            require(t1.code.length > 0, "TOKEN1 has no code");
            return (Currency.wrap(address(0)), Currency.wrap(t1));
        }
        require((t0 == address(0)) == (t1 == address(0)), "set both ERC20 tokens or neither");
        if (t0 == address(0)) {
            MockERC20 a = new MockERC20("Otter Test A", "OTA", 18);
            MockERC20 b = new MockERC20("Otter Test B", "OTB", 18);
            // mint generously: the deployer seeds liquidity and the demo traders
            a.mint(deployer, seedAmount * 1000);
            b.mint(deployer, seedAmount * 1000);
            (t0, t1) = (address(a), address(b));
        }

        require(t0 != t1 && t0.code.length > 0 && t1.code.length > 0, "invalid ERC20 pair");
        // v4 requires currency0 < currency1 by address
        (currency0, currency1) =
            t0 < t1 ? (Currency.wrap(t0), Currency.wrap(t1)) : (Currency.wrap(t1), Currency.wrap(t0));
    }

    function _report(
        PoolKey memory key,
        OtterOrderBook book,
        OtterSettlement settlement,
        OtterHook hook,
        OtterLiquidityVault vault,
        uint64 window,
        uint64 executionWindow,
        uint256 liquidity,
        address solver,
        uint64 exclusivityWindow
    ) private view {
        PoolId id = key.toId();

        console2.log("=== Otter deployed ===");
        console2.log("chainId        ", block.chainid);
        console2.log("PoolManager    ", address(settlement.poolManager()));
        console2.log("OtterOrderBook ", address(book));
        console2.log("OtterSettlement", address(settlement));
        console2.log("OtterHook      ", address(hook));
        console2.log("  permissions  ", uint256(uint160(address(hook)) & Hooks.ALL_HOOK_MASK));
        console2.log("LiquidityVault ", address(vault));
        console2.log("currency0      ", Currency.unwrap(key.currency0));
        console2.log("currency1      ", Currency.unwrap(key.currency1));
        console2.log("window (s)     ", window);
        console2.log("execute window (s)", executionWindow);
        console2.log("liquidity      ", liquidity);
        console2.log("solver         ", solver);
        console2.log("exclusivity (s)", exclusivityWindow);
        console2.logBytes32(PoolId.unwrap(id));

        // The script intentionally logs addresses rather than writing a report:
        // Foundry executes a local simulation before every broadcast, and a file
        // written here could otherwise contain simulated (not deployed) addresses.
    }
}
