// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AbstractPayer} from "@reactive/src/base/AbstractPayer.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {TandemSpoke} from "../../src/spoke/TandemSpoke.sol";
import {DestStatus, Reason, SourceStatus} from "../../src/types/TandemTypes.sol";
import {MockCallbackProxy} from "../harness/MockCallbackProxy.sol";
import {MockMsClock} from "../harness/mocks/MockMsClock.sol";
import {MockToken} from "../harness/mocks/MockToken.sol";

/// @notice Reverts on native receipt so `withdrawNative` can fail closed.
contract SpokeAdminEthRejecter {
    error Rejected();

    receive() external payable {
        revert Rejected();
    }
}

/// @notice Owner controls from PRD §11.4.5 / ADR-012. None of them move the spoke's token.
contract SpokeAdminTest is Test {
    uint256 internal constant SRC = 84532;
    uint256 internal constant DST = 1301;
    uint256 internal constant ALICE_MINT = 1_000_000e6;
    uint256 internal constant AMOUNT = 1e6;
    uint256 internal constant LIQ = 5e6;
    uint64 internal constant CLOCK_MS = 1_711_000_000_123;

    event PausedSet(bool paused);
    event BoundsSet(uint256 minOrder, uint256 maxOrder);
    event SupportedDstSet(uint256 indexed chainId, bool supported);
    event OwnerSet(address indexed owner);
    event RefundRequested(bytes32 indexed orderId, address indexed caller);
    event OrderPoked(bytes32 indexed orderId, address indexed caller);
    event OrderConfirmed(bytes32 indexed orderId);
    event LiquidityAdded(
        bytes32 indexed depositId, address indexed lp, uint256 amount, uint256 spokeBalance
    );

    MockToken internal token;
    MockMsClock internal clock;
    MockCallbackProxy internal proxy;
    TandemSpoke internal spoke;
    SpokeAdminEthRejecter internal rejecter;
    address internal hub;
    address internal owner;
    address internal alice;
    address internal bob;
    address internal recipient;
    address internal sink;

    function setUp() public {
        hub = makeAddr("hub");
        owner = makeAddr("owner");
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        recipient = makeAddr("recipient");
        sink = makeAddr("sink");
        token = new MockToken();
        clock = new MockMsClock();
        proxy = new MockCallbackProxy();
        rejecter = new SpokeAdminEthRejecter();
        vm.chainId(SRC);
        vm.warp(1_700_000_000);
        clock.setTimestampMs(CLOCK_MS);
        spoke = new TandemSpoke(
            IPayable(payable(address(proxy))),
            hub,
            IERC20(address(token)),
            address(clock),
            TandemDefaults.SPOKE_MIN_ORDER,
            TandemDefaults.SPOKE_MAX_ORDER,
            owner
        );
        vm.prank(owner);
        spoke.setSupportedDst(DST, true);
        token.mint(alice, ALICE_MINT);
        vm.prank(alice);
        token.approve(address(spoke), type(uint256).max);
    }

    function test_ownerSettersUpdateStorageAndEmit() public {
        vm.expectEmit(false, false, false, true, address(spoke));
        emit PausedSet(true);
        vm.prank(owner);
        spoke.setPaused(true);
        assertTrue(spoke.paused());

        vm.expectEmit(false, false, false, true, address(spoke));
        emit PausedSet(false);
        vm.prank(owner);
        spoke.setPaused(false);
        assertFalse(spoke.paused());

        vm.expectEmit(false, false, false, true, address(spoke));
        emit BoundsSet(2e6, 9e6);
        vm.prank(owner);
        spoke.setBounds(2e6, 9e6);
        assertEq(spoke.minOrder(), 2e6);
        assertEq(spoke.maxOrder(), 9e6);

        token.mint(address(spoke), 11e6);
        uint256 tokens = token.balanceOf(address(spoke));
        vm.prank(owner);
        vm.expectRevert(ITandemSpoke.AmountOutOfBounds.selector);
        spoke.setBounds(9, 4);
        assertEq(spoke.minOrder(), 2e6);
        assertEq(spoke.maxOrder(), 9e6);
        assertEq(token.balanceOf(address(spoke)), tokens);

        vm.prank(owner);
        spoke.setBounds(5e6, 5e6);
        assertEq(spoke.minOrder(), spoke.maxOrder());
        vm.prank(owner);
        spoke.setBounds(TandemDefaults.SPOKE_MIN_ORDER, TandemDefaults.SPOKE_MAX_ORDER);

        vm.expectEmit(true, false, false, true, address(spoke));
        emit SupportedDstSet(DST, false);
        vm.prank(owner);
        spoke.setSupportedDst(DST, false);
        assertFalse(spoke.supportedDst(DST));
        uint256 nonce = spoke.senderNonce(alice);
        uint64 unsupportedDeadline = _deadline();
        vm.expectRevert(ITandemSpoke.UnsupportedDestination.selector);
        vm.prank(alice);
        spoke.bridge(DST, recipient, AMOUNT, 25, unsupportedDeadline);
        assertEq(spoke.senderNonce(alice), nonce);
        vm.expectEmit(true, false, false, true, address(spoke));
        emit SupportedDstSet(DST, true);
        vm.prank(owner);
        spoke.setSupportedDst(DST, true);

        vm.prank(owner);
        spoke.setMinDeadlineBuffer(10_000);
        assertEq(spoke.minDeadlineBuffer(), 10_000);
        vm.expectRevert(ITandemSpoke.DeadlineTooSoon.selector);
        vm.prank(alice);
        spoke.bridge(DST, recipient, AMOUNT, 25, uint64(block.timestamp + 120));
        assertEq(spoke.senderNonce(alice), nonce);
        vm.prank(owner);
        spoke.setMinDeadlineBuffer(TandemDefaults.SPOKE_MIN_DEADLINE_BUFFER);
        assertEq(spoke.minDeadlineBuffer(), 120);

        bytes32 id = _bridge(alice, AMOUNT);
        vm.prank(owner);
        spoke.setPokeCooldown(1_000);
        assertEq(spoke.pokeCooldown(), 1_000);
        vm.prank(bob);
        spoke.poke(id);
        vm.expectRevert(ITandemSpoke.PokeTooSoon.selector);
        vm.prank(bob);
        spoke.poke(id);
        vm.warp(block.timestamp + 1_000);
        vm.prank(bob);
        spoke.poke(id);
        assertEq(_pokeCount(id), 2);

        vm.prank(owner);
        vm.expectRevert(ITandemSpoke.ZeroAddress.selector);
        spoke.setOwner(address(0));
        assertEq(spoke.owner(), owner);
        assertEq(token.balanceOf(address(spoke)), tokens + AMOUNT);

        vm.expectEmit(true, false, false, true, address(spoke));
        emit OwnerSet(bob);
        vm.prank(owner);
        spoke.setOwner(bob);
        assertEq(spoke.owner(), bob);
        vm.prank(owner);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setPaused(true);
        vm.prank(bob);
        spoke.setPaused(false);
        assertFalse(spoke.paused());
        assertEq(token.balanceOf(address(spoke)), tokens + AMOUNT);
    }

    function test_settersRevertForNonOwner() public {
        token.mint(address(spoke), 3e6);
        vm.deal(address(spoke), 1 ether);
        uint256 tokens = token.balanceOf(address(spoke));
        uint256 aliceBal = token.balanceOf(alice);
        uint256 ethBal = address(spoke).balance;

        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setPaused(true);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setBounds(1, 2);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setSupportedDst(DST, false);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setPokeCooldown(1);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setMinDeadlineBuffer(1);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setOwner(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.withdrawNative(payable(sink), 1 ether);

        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setPaused(true);
        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setBounds(4e6, 4e6);
        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setSupportedDst(SRC, true);
        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setPokeCooldown(9);
        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setMinDeadlineBuffer(9);
        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setOwner(bob);
        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.withdrawNative(payable(bob), 1 ether);

        assertEq(token.balanceOf(address(spoke)), tokens);
        assertEq(token.balanceOf(alice), aliceBal);
        assertEq(token.balanceOf(bob), 0);
        assertEq(token.balanceOf(sink), 0);
        assertEq(address(spoke).balance, ethBal);
        assertEq(address(bob).balance, 0);
        assertEq(spoke.owner(), owner);
        assertFalse(spoke.paused());
        assertEq(spoke.minOrder(), TandemDefaults.SPOKE_MIN_ORDER);
        assertEq(spoke.maxOrder(), TandemDefaults.SPOKE_MAX_ORDER);
        assertTrue(spoke.supportedDst(DST));
        assertFalse(spoke.supportedDst(SRC));
        assertEq(spoke.pokeCooldown(), TandemDefaults.SPOKE_POKE_COOLDOWN);
        assertEq(spoke.minDeadlineBuffer(), TandemDefaults.SPOKE_MIN_DEADLINE_BUFFER);
    }

    function testFuzz_nonOwnerSettersRevert(address caller, uint8 which) public {
        vm.assume(caller != owner);
        token.mint(address(spoke), 8e6);
        vm.deal(address(spoke), 3 ether);
        uint256 tokens = token.balanceOf(address(spoke));
        uint256 aliceBal = token.balanceOf(alice);
        uint256 ethBal = address(spoke).balance;

        uint256 action = bound(uint256(which), 0, 6);
        if (action == 0) {
            vm.prank(caller);
            vm.expectRevert(ITandemSpoke.NotOwner.selector);
            spoke.setPaused(true);
        } else if (action == 1) {
            vm.prank(caller);
            vm.expectRevert(ITandemSpoke.NotOwner.selector);
            spoke.setBounds(1, 2);
        } else if (action == 2) {
            vm.prank(caller);
            vm.expectRevert(ITandemSpoke.NotOwner.selector);
            spoke.setSupportedDst(DST, false);
        } else if (action == 3) {
            vm.prank(caller);
            vm.expectRevert(ITandemSpoke.NotOwner.selector);
            spoke.setPokeCooldown(1);
        } else if (action == 4) {
            vm.prank(caller);
            vm.expectRevert(ITandemSpoke.NotOwner.selector);
            spoke.setMinDeadlineBuffer(1);
        } else if (action == 5) {
            vm.prank(caller);
            vm.expectRevert(ITandemSpoke.NotOwner.selector);
            spoke.setOwner(caller);
        } else {
            vm.prank(caller);
            vm.expectRevert(ITandemSpoke.NotOwner.selector);
            spoke.withdrawNative(payable(sink), 1 ether);
        }

        assertEq(token.balanceOf(address(spoke)), tokens);
        assertEq(token.balanceOf(alice), aliceBal);
        assertEq(address(spoke).balance, ethBal);
        assertEq(spoke.owner(), owner);
        assertFalse(spoke.paused());
        assertEq(spoke.minOrder(), TandemDefaults.SPOKE_MIN_ORDER);
        assertEq(spoke.maxOrder(), TandemDefaults.SPOKE_MAX_ORDER);
        assertTrue(spoke.supportedDst(DST));
        assertEq(spoke.pokeCooldown(), TandemDefaults.SPOKE_POKE_COOLDOWN);
        assertEq(spoke.minDeadlineBuffer(), TandemDefaults.SPOKE_MIN_DEADLINE_BUFFER);
    }

    function test_withdrawNativeMovesEthOnly() public {
        token.mint(address(spoke), 7e6);
        token.mint(alice, 1);
        vm.deal(address(spoke), 1 ether);
        uint256 tokens = token.balanceOf(address(spoke));
        uint256 aliceBal = token.balanceOf(alice);
        uint256 supply = token.totalSupply();

        vm.prank(owner);
        spoke.withdrawNative(payable(sink), 0.4 ether);
        assertEq(sink.balance, 0.4 ether);
        assertEq(address(spoke).balance, 0.6 ether);
        assertEq(token.balanceOf(sink), 0);
        _assertUnmoved(tokens, aliceBal, supply);

        vm.prank(owner);
        spoke.withdrawNative(payable(sink), 0.6 ether);
        assertEq(sink.balance, 1 ether);
        assertEq(address(spoke).balance, 0);
        _assertUnmoved(tokens, aliceBal, supply);

        vm.deal(address(spoke), 1 ether);
        vm.prank(owner);
        spoke.withdrawNative(payable(sink), 0);
        assertEq(address(spoke).balance, 1 ether);
        assertEq(sink.balance, 1 ether);
        _assertUnmoved(tokens, aliceBal, supply);

        vm.prank(owner);
        vm.expectRevert(ITandemSpoke.ZeroAddress.selector);
        spoke.withdrawNative(payable(address(0)), 1);
        assertEq(address(spoke).balance, 1 ether);
        _assertUnmoved(tokens, aliceBal, supply);

        vm.prank(owner);
        vm.expectRevert(AbstractPayer.TransferFailed.selector);
        spoke.withdrawNative(payable(address(rejecter)), 0.25 ether);
        assertEq(address(rejecter).balance, 0);
        assertEq(address(spoke).balance, 1 ether);
        _assertUnmoved(tokens, aliceBal, supply);

        vm.prank(owner);
        vm.expectRevert(AbstractPayer.TransferFailed.selector);
        spoke.withdrawNative(payable(sink), 1 ether + 1);
        assertEq(sink.balance, 1 ether);
        assertEq(address(spoke).balance, 1 ether);
        _assertUnmoved(tokens, aliceBal, supply);

        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.withdrawNative(payable(bob), 1 ether);
        assertEq(bob.balance, 0);
        assertEq(address(spoke).balance, 1 ether);
        _assertUnmoved(tokens, aliceBal, supply);
    }

    function test_ownerCallsLeaveTokenBalanceUnchanged() public {
        token.mint(address(spoke), 42e6);
        uint256 tokens = token.balanceOf(address(spoke));
        uint256 aliceBal = token.balanceOf(alice);
        uint256 supply = token.totalSupply();
        vm.deal(address(spoke), 2 ether);

        vm.recordLogs();
        vm.startPrank(owner);
        spoke.setPaused(true);
        spoke.setPaused(false);
        spoke.setBounds(2e6, 8e6);
        spoke.setSupportedDst(424_242, true);
        spoke.setPokeCooldown(7);
        spoke.setMinDeadlineBuffer(9);
        spoke.withdrawNative(payable(sink), 1 ether);
        spoke.setOwner(bob);
        vm.stopPrank();

        _assertUnmoved(tokens, aliceBal, supply);
        _assertNoTokenLogs();
        assertEq(address(sink).balance, 1 ether);
        assertEq(address(spoke).balance, 1 ether);
        assertEq(token.balanceOf(sink), 0);
        assertEq(spoke.owner(), bob);
        assertFalse(spoke.paused());
        assertEq(spoke.minOrder(), 2e6);
        assertEq(spoke.maxOrder(), 8e6);
        assertTrue(spoke.supportedDst(424_242));
        assertTrue(spoke.supportedDst(DST));
        assertEq(spoke.pokeCooldown(), 7);
        assertEq(spoke.minDeadlineBuffer(), 9);

        vm.recordLogs();
        vm.prank(bob);
        spoke.withdrawNative(payable(sink), 1 ether);
        _assertUnmoved(tokens, aliceBal, supply);
        _assertNoTokenLogs();
        assertEq(address(spoke).balance, 0);
        assertEq(address(sink).balance, 2 ether);
        assertEq(token.balanceOf(sink), 0);
    }

    /// @dev Fuzz input for every owner entry point. One memory struct keeps the call under the stack limit.
    struct OwnerFuzz {
        bool paused;
        uint256 minOrder;
        uint256 maxOrder;
        uint256 chainId;
        bool supported;
        uint32 cooldown;
        uint32 buffer;
        uint160 nextOwner;
        uint96 nativeAmount;
    }

    /// @dev Every owner entry point, including `withdrawNative`, leaves TOKEN balances unchanged.
    function testFuzz_ownerCallsLeaveTokenBalanceUnchanged(OwnerFuzz memory fuzz) public {
        token.mint(address(spoke), 42e6);
        uint256 tokens = token.balanceOf(address(spoke));
        uint256 supply = token.totalSupply();
        vm.deal(address(spoke), 10 ether);

        _applyOwnerFuzz(fuzz, tokens);

        assertEq(token.balanceOf(address(spoke)), tokens);
        assertEq(token.balanceOf(alice), ALICE_MINT);
        assertEq(token.balanceOf(sink), 0);
        assertEq(token.totalSupply(), supply);
    }

    function _applyOwnerFuzz(OwnerFuzz memory fuzz, uint256 tokens) internal {
        if (fuzz.minOrder > fuzz.maxOrder) {
            (fuzz.minOrder, fuzz.maxOrder) = (fuzz.maxOrder, fuzz.minOrder);
        }
        address nextOwner = address(uint160(bound(fuzz.nextOwner, 1, type(uint160).max)));
        uint256 nativeAmount = bound(uint256(fuzz.nativeAmount), 0, 10 ether);

        vm.startPrank(owner);
        spoke.setPaused(fuzz.paused);
        assertEq(token.balanceOf(address(spoke)), tokens);
        spoke.setBounds(fuzz.minOrder, fuzz.maxOrder);
        assertEq(token.balanceOf(address(spoke)), tokens);
        spoke.setSupportedDst(fuzz.chainId, fuzz.supported);
        assertEq(token.balanceOf(address(spoke)), tokens);
        spoke.setPokeCooldown(fuzz.cooldown);
        assertEq(token.balanceOf(address(spoke)), tokens);
        spoke.setMinDeadlineBuffer(fuzz.buffer);
        assertEq(token.balanceOf(address(spoke)), tokens);
        spoke.withdrawNative(payable(sink), nativeAmount);
        assertEq(token.balanceOf(address(spoke)), tokens);
        spoke.setOwner(nextOwner);
        assertEq(token.balanceOf(address(spoke)), tokens);
        vm.stopPrank();

        assertEq(address(sink).balance, nativeAmount);
        assertEq(address(spoke).balance, 10 ether - nativeAmount);
        assertEq(spoke.owner(), nextOwner);
        assertEq(spoke.paused(), fuzz.paused);
        assertEq(spoke.minOrder(), fuzz.minOrder);
        assertEq(spoke.maxOrder(), fuzz.maxOrder);
        assertEq(spoke.supportedDst(fuzz.chainId), fuzz.supported);
        assertEq(spoke.pokeCooldown(), fuzz.cooldown);
        assertEq(spoke.minDeadlineBuffer(), fuzz.buffer);

        vm.prank(nextOwner);
        spoke.withdrawNative(payable(sink), 0);
        assertEq(token.balanceOf(address(spoke)), tokens);
        assertEq(address(spoke).balance, 10 ether - nativeAmount);

        if (nextOwner != owner) {
            vm.prank(owner);
            vm.expectRevert(ITandemSpoke.NotOwner.selector);
            spoke.setPaused(!fuzz.paused);
            assertEq(spoke.paused(), fuzz.paused);
        }
    }

    function test_pauseBlocksBridgeAndAddLiquidityOnly() public {
        bytes32 pokeId = _bridge(alice, AMOUNT);
        bytes32 refundId = _bridge(alice, AMOUNT);
        vm.prank(alice);
        bytes32 depositId = spoke.addLiquidity(LIQ);

        vm.expectEmit(false, false, false, true, address(spoke));
        emit PausedSet(true);
        vm.prank(owner);
        spoke.setPaused(true);
        assertTrue(spoke.paused());
        _assertPausedBlocksAlice();

        uint256 bal = token.balanceOf(address(spoke));
        vm.prank(bob);
        spoke.poke(refundId);
        assertEq(_pokeCount(refundId), 1);
        assertEq(uint8(_status(refundId)), uint8(SourceStatus.Open));
        assertEq(token.balanceOf(address(spoke)), bal);

        vm.warp(_deadlineOf(pokeId) + 1);
        vm.expectEmit(true, true, false, true, address(spoke));
        emit RefundRequested(pokeId, bob);
        vm.prank(bob);
        spoke.requestRefund(pokeId);
        assertEq(_pokeCount(pokeId), 1);
        assertEq(uint8(_status(pokeId)), uint8(SourceStatus.Open));
        assertEq(token.balanceOf(address(spoke)), bal);

        vm.warp(block.timestamp + spoke.pokeCooldown());
        vm.expectEmit(true, true, false, true, address(spoke));
        emit OrderPoked(pokeId, bob);
        vm.prank(bob);
        spoke.poke(pokeId);
        assertEq(_pokeCount(pokeId), 2);
        assertEq(uint8(_status(pokeId)), uint8(SourceStatus.Open));
        assertEq(token.balanceOf(address(spoke)), bal);

        vm.expectEmit(true, true, false, true, address(spoke));
        emit LiquidityAdded(depositId, alice, LIQ, bal);
        vm.prank(bob);
        spoke.reannounceDeposit(depositId);
        assertEq(token.balanceOf(address(spoke)), bal);

        proxy.setDebt(address(spoke), 1);
        vm.deal(address(spoke), 1 ether);
        vm.prank(bob);
        spoke.coverDebt();
        assertEq(address(proxy).balance, 1);
        assertEq(address(spoke).balance, 1 ether - 1);
        assertEq(proxy.debt(address(spoke)), 0);
        assertEq(token.balanceOf(address(spoke)), bal);
        assertTrue(spoke.paused());
        _assertPausedBlocksAlice();

        vm.expectEmit(false, false, false, true, address(spoke));
        emit PausedSet(false);
        vm.prank(owner);
        spoke.setPaused(false);
        assertFalse(spoke.paused());
        uint256 nonce = spoke.senderNonce(alice);
        uint256 lpNonce = spoke.lpNonce(alice);
        uint64 reopened = _deadline();
        vm.prank(alice);
        spoke.bridge(DST, recipient, AMOUNT, 25, reopened);
        vm.prank(alice);
        spoke.addLiquidity(AMOUNT);
        assertEq(spoke.senderNonce(alice), nonce + 1);
        assertEq(spoke.lpNonce(alice), lpNonce + 1);
        assertEq(token.balanceOf(address(spoke)), bal + (2 * AMOUNT));
    }

    function test_callbacksRunWhilePaused() public {
        bytes32 confirmId = _bridge(alice, AMOUNT);
        bytes32 settleId = _bridge(alice, AMOUNT);
        bytes32 refundId = _bridge(alice, AMOUNT);
        vm.prank(owner);
        spoke.setPaused(true);
        assertTrue(spoke.paused());

        bytes32 fillId = keccak256("paused-fill");
        uint64 fillDeadline = uint64(block.timestamp + 1 days);
        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), address(proxy)
            )
        );
        spoke.fill(hub, fillId, recipient, AMOUNT, fillDeadline);
        (DestStatus untouched,) = spoke.destFills(fillId);
        assertEq(uint8(untouched), uint8(DestStatus.None));

        uint256 spokeBeforeFill = token.balanceOf(address(spoke));
        vm.prank(address(proxy));
        spoke.fill(hub, fillId, recipient, AMOUNT, fillDeadline);
        (DestStatus filled, uint128 storedOut) = spoke.destFills(fillId);
        assertEq(uint8(filled), uint8(DestStatus.Filled));
        assertEq(storedOut, AMOUNT);
        assertEq(token.balanceOf(recipient), AMOUNT);
        assertEq(token.balanceOf(address(spoke)), spokeBeforeFill - AMOUNT);

        bytes32 voidId = keccak256("paused-void");
        vm.prank(address(proxy));
        spoke.voidOrder(hub, voidId, uint8(Reason.UserRequested));
        (DestStatus voided, uint128 voidStored) = spoke.destFills(voidId);
        assertEq(uint8(voided), uint8(DestStatus.Voided));
        assertEq(voidStored, 0);

        vm.expectEmit(true, false, false, true, address(spoke));
        emit OrderConfirmed(confirmId);
        vm.prank(address(proxy));
        spoke.confirmOrder(hub, confirmId);
        assertEq(uint8(_status(confirmId)), uint8(SourceStatus.Open));

        vm.prank(address(proxy));
        spoke.settle(hub, settleId);
        assertEq(uint8(_status(settleId)), uint8(SourceStatus.Settled));

        uint256 aliceBefore = token.balanceOf(alice);
        uint256 spokeBeforeRefund = token.balanceOf(address(spoke));
        vm.prank(address(proxy));
        spoke.refund(hub, refundId, uint8(Reason.UserRequested));
        assertEq(uint8(_status(refundId)), uint8(SourceStatus.Refunded));
        assertEq(token.balanceOf(alice), aliceBefore + AMOUNT);
        assertEq(token.balanceOf(address(spoke)), spokeBeforeRefund - AMOUNT);

        uint256 bal = token.balanceOf(address(spoke));
        vm.prank(bob);
        spoke.poke(refundId);
        assertEq(_pokeCount(refundId), 1);
        assertEq(uint8(_status(refundId)), uint8(SourceStatus.Refunded));
        assertEq(token.balanceOf(address(spoke)), bal);
        assertTrue(spoke.paused());

        uint64 blockedDeadline = _deadline();
        vm.expectRevert(ITandemSpoke.SpokePaused.selector);
        vm.prank(alice);
        spoke.bridge(DST, recipient, AMOUNT, 25, blockedDeadline);
        vm.expectRevert(ITandemSpoke.SpokePaused.selector);
        vm.prank(alice);
        spoke.addLiquidity(AMOUNT);
    }

    function _assertPausedBlocksAlice() internal {
        uint256 nonce = spoke.senderNonce(alice);
        uint256 lpNonce = spoke.lpNonce(alice);
        uint256 bal = token.balanceOf(address(spoke));
        uint256 aliceBal = token.balanceOf(alice);
        uint64 deadline = _deadline();
        vm.expectRevert(ITandemSpoke.SpokePaused.selector);
        vm.prank(alice);
        spoke.bridge(DST, recipient, AMOUNT, 25, deadline);
        vm.expectRevert(ITandemSpoke.SpokePaused.selector);
        vm.prank(alice);
        spoke.addLiquidity(AMOUNT);
        vm.expectRevert(ITandemSpoke.SpokePaused.selector);
        vm.prank(alice);
        spoke.addLiquidity(0);
        assertEq(spoke.senderNonce(alice), nonce);
        assertEq(spoke.lpNonce(alice), lpNonce);
        assertEq(token.balanceOf(address(spoke)), bal);
        assertEq(token.balanceOf(alice), aliceBal);
    }

    function _assertUnmoved(uint256 tokens, uint256 aliceBal, uint256 supply) internal view {
        assertEq(token.balanceOf(address(spoke)), tokens);
        assertEq(token.balanceOf(alice), aliceBal);
        assertEq(token.totalSupply(), supply);
    }

    function _assertNoTokenLogs() internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            assertTrue(logs[i].emitter != address(token));
        }
    }

    function _bridge(address sender, uint256 amount) internal returns (bytes32 id) {
        uint64 deadline = _deadline();
        vm.prank(sender);
        id = spoke.bridge(DST, recipient, amount, 25, deadline);
    }

    function _deadline() internal view returns (uint64) {
        return uint64(block.timestamp + spoke.minDeadlineBuffer());
    }

    function _deadlineOf(bytes32 orderId) internal view returns (uint64 deadline) {
        (,,, deadline,,) = spoke.sourceOrders(orderId);
    }

    function _pokeCount(bytes32 orderId) internal view returns (uint8 pokeCount) {
        (, pokeCount,,,,) = spoke.sourceOrders(orderId);
    }

    function _status(bytes32 orderId) internal view returns (SourceStatus status) {
        (,, status,,,) = spoke.sourceOrders(orderId);
    }
}
