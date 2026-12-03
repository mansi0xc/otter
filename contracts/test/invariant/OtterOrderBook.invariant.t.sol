// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {OtterTestDeployers as Deployers} from "../utils/OtterTestDeployers.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {ERC20} from "solmate/src/tokens/ERC20.sol";

import {OtterHook} from "../../src/OtterHook.sol";
import {OtterOrderBook} from "../../src/OtterOrderBook.sol";
import {OtterSettlement} from "../../src/OtterSettlement.sol";
import {OtterLiquidityVault} from "../../src/OtterLiquidityVault.sol";
import {HookMiner} from "../utils/HookMiner.sol";

interface IInvariantToken {
    function approve(address, uint256) external returns (bool);
}

/// @notice Handler for the order-book solvency invariant.
/// @dev Every action goes through here so the fuzzer can only reach states a real
///      caller could. Each handler call is guarded: a revert is swallowed and
///      counted, because "this action is invalid right now" is a legitimate
///      outcome, not an invariant failure.
contract OrderBookHandler is Test {
    OtterOrderBook public immutable book;
    address public immutable currency0;
    address public immutable currency1;
    bytes32 public immutable poolId;

    uint256 public submitted;
    uint256 public refunded;
    uint256 public claimed;
    uint256 public reverted;
    uint256[] public liveEpochs;

    address[] public traders;

    constructor(OtterOrderBook book_, address c0, address c1, bytes32 poolId_) {
        book = book_;
        currency0 = c0;
        currency1 = c1;
        poolId = poolId_;
        // Traders and their keys are supplied by the test's setUp, which knows
        // the private keys; deriving them here would make the handler unusable.
    }

    function addTrader(address who) external {
        traders.push(who);
    }

    /// @notice Submit a batch of one or two orders from funded traders.
    function submitOrders(uint256 seed, uint96 budget0, uint96 budget1, bool sell0) external {
        (uint256 id,,, ) = _preview();
        uint256 epoch = id;
        uint256 baseNonce = seed % 1000;
        address t0 = traders[seed % traders.length];
        address t1 = traders[(seed + 1) % traders.length];

        OtterOrderBook.Order[] memory os = new OtterOrderBook.Order[](2);
        bytes[] memory sigs = new bytes[](2);
        os[0] = _order(t0, sell0, uint256(budget0) + 1, epoch, baseNonce * 2);
        os[1] = _order(t1, !sell0, uint256(budget1) + 1, epoch, baseNonce * 2 + 1);
        // These are EOAs, so the book checks real ECDSA signatures.
        bytes32 d0 = book.digestOf(os[0]);
        bytes32 d1 = book.digestOf(os[1]);
        sigs[0] = _sig(t0, d0);
        sigs[1] = _sig(t1, d1);

        vm.prank(t0);
        try book.submit(os, sigs) returns (uint256) {
            submitted++;
            liveEpochs.push(epoch);
        } catch {
            reverted++;
        }
    }

    mapping(address => uint256) private _pk;

    function setKeys(address[] calldata who, uint256[] calldata keys) external {
        for (uint256 i; i < who.length; ++i) _pk[who[i]] = keys[i];
    }

    function _sig(address trader, bytes32 digest) internal view returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(_pk[trader], digest);
        return abi.encodePacked(r, s, v);
    }

    function _order(address trader, bool sells0, uint256 budget, uint256 epoch, uint256 nonce)
        internal
        view
        returns (OtterOrderBook.Order memory)
    {
        return OtterOrderBook.Order({
            trader: trader,
            poolId: poolId,
            sellingCurrency0: sells0,
            ask: 0,
            budget: budget,
            deadline: block.timestamp + 1 days,
            nonce: nonce,
            configVersion: book.configVersionOf(poolId),
            epoch: epoch,
            maxExecutionTime: block.timestamp + 2 days
        });
    }

    function _preview() internal view returns (uint256, uint64, uint64, uint256) {
        return book.previewEpoch(poolId);
    }

    /// @notice Expire a live epoch far enough in the future and refund one record.
    function expireAndRefund(uint256 seed) external {
        if (liveEpochs.length == 0) { reverted++; return; }
        uint256 epoch = liveEpochs[seed % liveEpochs.length];
        vm.warp(block.timestamp + 2 days);
        try book.expire(poolId, epoch) {} catch { reverted++; }
        (, uint32 count,) = book.batches(poolId, epoch);
        if (count == 0) return;
        uint256 idx = seed % count;
        try book.refundOrder(poolId, epoch, idx) {
            refunded++;
        } catch {
            reverted++;
        }
    }

    /// @notice Claim whatever a random trader holds, in one currency.
    function claimAny(uint256 seed) external {
        address t = traders[seed % traders.length];
        address c = seed % 2 == 0 ? currency0 : currency1;
        uint256 amount = book.claimable(t, c);
        if (amount == 0) { reverted++; return; }
        vm.prank(t);
        try book.claim(c, amount, t) {
            claimed++;
        } catch {
            reverted++;
        }
    }

    /// @notice Try to claim twice, as a fuzzable ACTION rather than an invariant.
    /// @dev The first claim legitimately succeeds, so this mutates the book. It was
    ///      previously called from inside `invariant_noDoubleClaim`, which meant the
    ///      invariant itself claimed a credit on every check — an action masquerading
    ///      as a view. It records the outcome for the invariant to read instead.
    function claimTwice(uint256 seed) external {
        address t = traders[seed % traders.length];
        address c = seed % 2 == 0 ? currency0 : currency1;
        uint256 amount = book.claimable(t, c);
        if (amount == 0) { reverted++; return; }
        vm.prank(t);
        try book.claim(c, amount, t) {} catch { reverted++; return; }
        // The same amount is now unclaimable; a success here would be a bug.
        vm.prank(t);
        try book.claim(c, amount, t) {
            doubleClaimSucceeded = true;
        } catch {
            claimed++;
        }
    }

    /// @notice Set only if a credit was ever claimable twice. The invariant reads it.
    bool public doubleClaimSucceeded;
}

/// @notice One invariant: the order book always holds enough to cover every
///         escrowed budget and every unclaimed credit.
///
///         `balance >= totalEscrow + totalClaimable`, per currency.
///
/// This is the property whose violation would mean someone cannot withdraw. It is
/// checked after every handler call, so any sequence the fuzzer finds that breaks
/// it fails the run.
contract OtterOrderBookInvariantTest is Deployers {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    OtterOrderBook book;
    OtterSettlement settlement;
    OtterHook hook;
    OtterLiquidityVault vault;
    OrderBookHandler handler;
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

        (otterKey, ) = initPool(currency0, currency1, IHooks(address(hook)), 0, 1, SQRT_PRICE_1_1);
        poolId = PoolId.unwrap(otterKey.toId());
        settlement.registerPool(otterKey);
        _modifyLiquidity(
            otterKey,
            IPoolManager.ModifyLiquidityParams({tickLower: LO, tickUpper: HI, liquidityDelta: 1e21, salt: 0}),
            ZERO_BYTES
        );

        handler = new OrderBookHandler(book, Currency.unwrap(currency0), Currency.unwrap(currency1), poolId);
        // Only the four state-changing actions are fuzzable. `setKeys` and
        // `addTrader` exist for setup; letting the fuzzer call them with random
        // arguments would clobber the real keys and make every later signature
        // fail, which would fuzz almost nothing while still passing.
        bytes4[] memory selectors = new bytes4[](4);
        selectors[0] = OrderBookHandler.submitOrders.selector;
        selectors[1] = OrderBookHandler.expireAndRefund.selector;
        selectors[2] = OrderBookHandler.claimAny.selector;
        selectors[3] = OrderBookHandler.claimTwice.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        // Forge also mines the other deployed contracts; their calls revert
        // immediately because they are called without the setup a real caller
        // would have. That is harmless noise and does not weaken the invariant,
        // which is checked after every call: the handler is the only actor that
        // can drive the book into a new state. `excludeContract` is deliberately
        // not used here because forge-std only records it and Forge applies its
        // own precedence once `targetSelector` is set.

        // Give the handler's traders known keys so it can produce real signatures.
        address[] memory who = new address[](4);
        uint256[] memory keys = new uint256[](4);
        for (uint256 i; i < 4; ++i) {
            keys[i] = 0x1000 + i;
            who[i] = vm.addr(keys[i]);
            deal(Currency.unwrap(currency0), who[i], 1e30);
            deal(Currency.unwrap(currency1), who[i], 1e30);
            vm.startPrank(who[i]);
            IInvariantToken(Currency.unwrap(currency0)).approve(address(book), type(uint256).max);
            IInvariantToken(Currency.unwrap(currency1)).approve(address(book), type(uint256).max);
            vm.stopPrank();
            handler.addTrader(who[i]);
        }
        handler.setKeys(who, keys);
    }

    /// @notice The solvency invariant, per currency.
    function invariant_bookCoversEscrowAndClaims() public view {
        address[2] memory currencies = [Currency.unwrap(currency0), Currency.unwrap(currency1)];
        for (uint256 i; i < 2; ++i) {
            uint256 balance = ERC20(currencies[i]).balanceOf(address(book));
            uint256 owed = book.totalEscrow(currencies[i]) + book.totalClaimable(currencies[i]);
            assertGe(balance, owed, "book holds less than it owes");
        }
    }

    /// @notice A credit must never be claimable twice. Pure: it reads a flag the
    ///         handler sets, so checking the property cannot itself change state.
    function invariant_noDoubleClaim() public view {
        assertFalse(handler.doubleClaimSucceeded(), "a credit was claimable twice");
    }
}
