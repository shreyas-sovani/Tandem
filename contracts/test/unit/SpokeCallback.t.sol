// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {AbstractPayer} from "@reactive/src/base/AbstractPayer.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {TandemSpoke} from "../../src/spoke/TandemSpoke.sol";
import {AckStatus, DestStatus, Reason, SourceStatus} from "../../src/types/TandemTypes.sol";
import {MockCallbackProxy} from "../harness/MockCallbackProxy.sol";
import {MockMsClock} from "../harness/mocks/MockMsClock.sol";
import {MockToken} from "../harness/mocks/MockToken.sol";

contract SpokeCallbackTest is Test {
    uint256 internal constant SRC = 84532;
    uint256 internal constant DST = 1301;
    uint64 internal constant CLOCK_MS = 1_711_000_000_123;
    /// @dev `HubParams.gasFill`. The proxy keeps 130_000, so `fill` receives 220_000.
    uint64 internal constant GAS_LIMIT = 350_000;

    MockToken internal token;
    MockMsClock internal clock;
    MockCallbackProxy internal proxy;
    TandemSpoke internal spoke;
    address internal hub;
    address internal owner;
    address internal alice;
    address internal recipient;
    address internal placeholder;

    function setUp() public {
        hub = makeAddr("hub");
        owner = makeAddr("owner");
        alice = makeAddr("alice");
        recipient = makeAddr("recipient");
        placeholder = makeAddr("placeholder");
        token = new MockToken();
        clock = new MockMsClock();
        proxy = new MockCallbackProxy();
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
        token.mint(alice, 1_000_000e6);
        vm.prank(alice);
        token.approve(address(spoke), type(uint256).max);
        assertTrue(placeholder != hub);
    }

    function test_callbacksRevertForWrongCaller() public {
        address imposter = makeAddr("imposter");
        uint64 deadline = _future();
        bytes32 id = keccak256("wrong-caller");
        _expectNotAuthorized();
        spoke.fill(imposter, id, recipient, 1, deadline);
        _expectNotAuthorized();
        spoke.voidOrder(imposter, id, 1);
        _expectNotAuthorized();
        spoke.confirmOrder(imposter, id);
        _expectNotAuthorized();
        spoke.settle(imposter, id);
        _expectNotAuthorized();
        spoke.refund(imposter, id, 1);

        (DestStatus destStatus, uint128 amountOut) = spoke.destFills(id);
        assertEq(uint8(destStatus), uint8(DestStatus.None));
        assertEq(amountOut, 0);
        assertEq(uint8(_sourceStatus(id)), uint8(SourceStatus.None));
    }

    function test_callbacksRevertForWrongInjectedSender() public {
        address imposter = makeAddr("imposter");
        uint64 deadline = _future();
        bytes32 id = keccak256("wrong-sender");
        _expectSenderRejected(imposter);
        vm.prank(address(proxy));
        spoke.fill(imposter, id, recipient, 1, deadline);
        _expectSenderRejected(imposter);
        vm.prank(address(proxy));
        spoke.voidOrder(imposter, id, 1);
        _expectSenderRejected(imposter);
        vm.prank(address(proxy));
        spoke.confirmOrder(imposter, id);
        _expectSenderRejected(imposter);
        vm.prank(address(proxy));
        spoke.settle(imposter, id);
        _expectSenderRejected(imposter);
        vm.prank(address(proxy));
        spoke.refund(imposter, id, 1);

        (DestStatus destStatus, uint128 amountOut) = spoke.destFills(id);
        assertEq(uint8(destStatus), uint8(DestStatus.None));
        assertEq(amountOut, 0);
        assertEq(uint8(_sourceStatus(id)), uint8(SourceStatus.None));
    }

    function test_deliverRejectsRequesterThatIsNotTheHub() public {
        token.mint(address(spoke), 5e6);
        address imposter = makeAddr("imposter");
        bytes32 id = keccak256("bad-deliver");
        vm.recordLogs();
        _deliverFrom(imposter, _fillPayload(id, recipient, 1e6, _future()));

        (DestStatus destStatus, uint128 amountOut) = spoke.destFills(id);
        assertEq(uint8(destStatus), uint8(DestStatus.None));
        assertEq(amountOut, 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(address(spoke)), 5e6);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        assertEq(logs[0].emitter, address(proxy));
        assertEq(logs[0].topics[0], proxy.CALLBACK_FAILURE_TOPIC());
        assertEq(logs[0].topics[1], bytes32(uint256(uint160(address(spoke)))));
        bytes memory echoed = abi.decode(logs[0].data, (bytes));
        assertEq(bytes4(_wordAt(echoed, 0)), TandemSpoke.fill.selector);
        assertEq(address(uint160(uint256(_wordAt(echoed, 4)))), imposter);
        assertTrue(imposter != placeholder);
    }

    function test_fillPaysRecipientAndEmitsOrderFilled() public {
        uint256 amountOut = 4e6;
        token.mint(address(spoke), amountOut);
        bytes32 id = keccak256("fill");
        uint64 deadline = uint64(block.timestamp);
        assertEq(deadline, block.timestamp);
        assertTrue(placeholder != hub);

        vm.recordLogs();
        _deliverFill(id, recipient, amountOut, deadline);

        assertEq(token.balanceOf(recipient), amountOut);
        assertEq(token.balanceOf(address(spoke)), 0);
        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Filled));
        assertEq(stored, amountOut);

        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderFilled.selector);
        assertEq(log.topics[1], id);
        assertEq(log.topics[2], bytes32(uint256(uint160(recipient))));
        (uint256 loggedAmount, uint64 filledAt, uint256 spokeBalance) =
            abi.decode(log.data, (uint256, uint64, uint256));
        assertEq(loggedAmount, amountOut);
        assertEq(filledAt, CLOCK_MS);
        assertEq(spokeBalance, 0);
        assertEq(_spokeTopicCount(ITandemSpoke.OrderVoided.selector), 0);
        assertEq(_spokeTopicCount(ITandemSpoke.FillRejected.selector), 0);
        _assertNoCallbackFailure();
    }

    function test_fillAckAlreadyFilledReturnsStoredAmount() public {
        token.mint(address(spoke), 10e6);
        bytes32 id = keccak256("ack-filled");
        uint64 deadline = _future();
        _deliverFill(id, recipient, 4e6, deadline);
        assertEq(token.balanceOf(recipient), 4e6);

        address other = makeAddr("other");
        uint256 recipientBefore = token.balanceOf(recipient);
        uint256 spokeBefore = token.balanceOf(address(spoke));
        vm.recordLogs();
        _deliverFill(id, other, 1, deadline);

        (uint8 ack, uint256 acked) = _decodedAck(id);
        assertEq(ack, uint8(AckStatus.AlreadyFilled));
        assertEq(ack, 1);
        assertEq(uint8(AckStatus.None), 0);
        assertEq(acked, 4e6);
        assertEq(token.balanceOf(recipient), recipientBefore);
        assertEq(token.balanceOf(other), 0);
        assertEq(token.balanceOf(address(spoke)), spokeBefore);
        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Filled));
        assertEq(stored, 4e6);
    }

    function test_fillAckAlreadyVoidedReturnsZero() public {
        token.mint(address(spoke), 5e6);
        bytes32 id = keccak256("ack-void");
        uint64 deadline = uint64(block.timestamp + 10);
        vm.warp(uint256(deadline) + 1);
        _deliverFill(id, recipient, 1e6, deadline);
        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Voided));
        assertEq(stored, 0);

        vm.recordLogs();
        _deliverFill(id, recipient, 1e6, uint64(block.timestamp + 1 days));
        (uint8 ack, uint256 acked) = _decodedAck(id);
        assertEq(ack, uint8(AckStatus.AlreadyVoided));
        assertEq(ack, 2);
        assertEq(acked, 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(address(spoke)), 5e6);
        (status,) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Voided));
    }

    function test_fillExpiredVoidsWithoutPaying() public {
        token.mint(address(spoke), 5e6);
        bytes32 id = keccak256("expired");
        uint64 deadline = uint64(block.timestamp + 30);
        vm.warp(uint256(deadline) + 1);
        vm.recordLogs();
        _deliverFill(id, recipient, 1e6, deadline);

        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderVoided.selector);
        assertEq(log.topics[1], id);
        uint8 reason = abi.decode(log.data, (uint8));
        assertEq(uint8(Reason.Expired), 5);
        assertEq(reason, 5);
        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Voided));
        assertEq(stored, 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(address(spoke)), 5e6);
        assertEq(_spokeTopicCount(ITandemSpoke.OrderFilled.selector), 0);
        _assertNoCallbackFailure();
    }

    function test_fillInsufficientBalanceVoidsAndStaysVoided() public {
        token.mint(address(spoke), 2e6);
        bytes32 id = keccak256("short");
        uint64 deadline = _future();
        vm.recordLogs();
        _deliverFill(id, recipient, 2e6 + 1, deadline);

        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.FillRejected.selector);
        assertEq(log.topics[1], id);
        (uint8 reason, uint256 balance) = abi.decode(log.data, (uint8, uint256));
        assertEq(uint8(Reason.InsufficientLiquidity), 10);
        assertEq(reason, 10);
        assertEq(balance, 2e6);
        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Voided));
        assertEq(stored, 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(address(spoke)), 2e6);
        assertEq(_spokeTopicCount(ITandemSpoke.OrderFilled.selector), 0);
        _assertNoCallbackFailure();

        token.mint(address(spoke), 100e6);
        vm.recordLogs();
        _deliverFill(id, recipient, 1e6, deadline);
        (uint8 ack, uint256 acked) = _decodedAck(id);
        assertEq(ack, uint8(AckStatus.AlreadyVoided));
        assertEq(acked, 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(address(spoke)), 102e6);
    }

    function test_fillTransferReturnFalseVoids() public {
        _assertFillTransferFailure(MockToken.TransferMode.ReturnFalse);
    }

    function test_fillTransferRevertVoids() public {
        _assertFillTransferFailure(MockToken.TransferMode.Revert);
    }

    function test_fillAboveUint128VoidsWithoutRevert() public {
        uint256 amountOut = uint256(type(uint128).max) + 1;
        token.mint(address(spoke), amountOut);
        bytes32 id = keccak256("wide");
        vm.recordLogs();
        _deliverFill(id, recipient, amountOut, _future());

        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Voided));
        assertEq(stored, 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(address(spoke)), amountOut);
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderVoided.selector);
        assertEq(abi.decode(log.data, (uint8)), uint8(Reason.TransferFailed));
        _assertNoCallbackFailure();
    }

    function test_fillGasAtMost120k() public {
        token.mint(address(spoke), 5e6);
        bytes32 id = keccak256("gas");
        uint64 deadline = _future();
        vm.prank(address(proxy));
        uint256 before = gasleft();
        spoke.fill(hub, id, recipient, 1e6, deadline);
        uint256 used = before - gasleft();
        console2.log("fill gas", used);
        assertLe(used, 120_000);
        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Filled));
        assertEq(stored, 1e6);
        assertEq(token.balanceOf(recipient), 1e6);
    }

    function test_voidOrderVoidsThenAcks() public {
        bytes32 id = keccak256("void");
        vm.recordLogs();
        _deliverVoid(id, 255);
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderVoided.selector);
        assertEq(log.topics[1], id);
        assertEq(abi.decode(log.data, (uint8)), 255);
        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Voided));
        assertEq(stored, 0);

        vm.recordLogs();
        _deliverVoid(id, uint8(Reason.Expired));
        (uint8 ack, uint256 acked) = _decodedAck(id);
        assertEq(ack, uint8(AckStatus.AlreadyVoided));
        assertEq(acked, 0);
        (status,) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Voided));
    }

    function test_voidOrderAcksAlreadyFilled() public {
        token.mint(address(spoke), 5e6);
        bytes32 id = keccak256("void-filled");
        _deliverFill(id, recipient, 2e6, _future());
        vm.recordLogs();
        _deliverVoid(id, uint8(Reason.Expired));
        (uint8 ack, uint256 acked) = _decodedAck(id);
        assertEq(ack, uint8(AckStatus.AlreadyFilled));
        assertEq(acked, 2e6);
        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Filled));
        assertEq(stored, 2e6);
        assertEq(token.balanceOf(recipient), 2e6);
    }

    function test_refundPaysSenderOnce() public {
        uint256 amount = 3e6;
        bytes32 id = _open(amount);
        uint256 aliceBal = token.balanceOf(alice);
        uint256 spokeBal = token.balanceOf(address(spoke));
        vm.recordLogs();
        _deliverRefund(id, uint8(Reason.UserRequested));

        (address sender, SourceStatus status, uint128 stored) = _source(id);
        assertEq(sender, alice);
        assertEq(uint8(status), uint8(SourceStatus.Refunded));
        assertEq(stored, amount);
        assertEq(token.balanceOf(alice), aliceBal + amount);
        assertEq(token.balanceOf(address(spoke)), spokeBal - amount);

        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderRefunded.selector);
        assertEq(log.topics[1], id);
        assertEq(log.topics[2], bytes32(uint256(uint160(alice))));
        (uint256 loggedAmount, uint256 loggedBalance) = abi.decode(log.data, (uint256, uint256));
        assertEq(loggedAmount, amount);
        assertEq(loggedBalance, spokeBal - amount);
        assertEq(_spokeTopicCount(ITandemSpoke.RefundFailed.selector), 0);
        _assertNoCallbackFailure();
    }

    function test_duplicateRefundReemitsStoredAmountAndCurrentBalance() public {
        uint256 amount = 3e6;
        bytes32 id = _open(amount);
        _deliverRefund(id, uint8(Reason.UserRequested));
        token.mint(address(spoke), 8e6);
        uint256 aliceBal = token.balanceOf(alice);
        uint256 spokeBal = token.balanceOf(address(spoke));
        vm.recordLogs();
        _deliverRefund(id, uint8(Reason.Expired));

        assertEq(token.balanceOf(alice), aliceBal);
        assertEq(token.balanceOf(address(spoke)), spokeBal);
        (address sender, SourceStatus status, uint128 stored) = _source(id);
        assertEq(sender, alice);
        assertEq(uint8(status), uint8(SourceStatus.Refunded));
        assertEq(stored, amount);
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderRefunded.selector);
        assertEq(log.topics[2], bytes32(uint256(uint160(alice))));
        (uint256 loggedAmount, uint256 loggedBalance) = abi.decode(log.data, (uint256, uint256));
        assertEq(loggedAmount, amount);
        assertEq(loggedBalance, spokeBal);
        assertEq(_spokeTopicCount(ITandemSpoke.RefundFailed.selector), 0);
    }

    function test_refundOnSettledIsNoOp() public {
        bytes32 id = _open(1e6);
        vm.recordLogs();
        _deliverSettle(id);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(uint8(_sourceStatus(id)), uint8(SourceStatus.Settled));

        uint256 aliceBal = token.balanceOf(alice);
        uint256 spokeBal = token.balanceOf(address(spoke));
        vm.recordLogs();
        _deliverRefund(id, uint8(Reason.UserRequested));
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(uint8(_sourceStatus(id)), uint8(SourceStatus.Settled));
        assertEq(token.balanceOf(alice), aliceBal);
        assertEq(token.balanceOf(address(spoke)), spokeBal);
    }

    function test_refundOnAbsentOrderIsNoOp() public {
        bytes32 id = keccak256("missing-refund");
        vm.recordLogs();
        _deliverRefund(id, uint8(Reason.UserRequested));
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(uint8(_sourceStatus(id)), uint8(SourceStatus.None));
    }

    function test_refundReturnFalseRestoresOpen() public {
        _assertRefundFailureRestoresOpen(MockToken.TransferMode.ReturnFalse);
    }

    function test_refundRevertRestoresOpen() public {
        _assertRefundFailureRestoresOpen(MockToken.TransferMode.Revert);
    }

    function test_confirmEmitsConfirmedOnlyWhenOpen() public {
        bytes32 id = _open(1e6);
        vm.recordLogs();
        _deliverConfirm(id);
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderConfirmed.selector);
        assertEq(log.topics[1], id);
        assertEq(log.data.length, 0);
        assertEq(uint8(_sourceStatus(id)), uint8(SourceStatus.Open));
        _assertNoCallbackFailure();

        bytes32 missing = keccak256("absent-confirm");
        vm.recordLogs();
        _deliverConfirm(missing);
        log = _onlyLog(address(spoke), ITandemSpoke.OrderConfirmFailed.selector);
        assertEq(log.topics[1], missing);
        assertEq(log.data.length, 0);
        assertEq(uint8(_sourceStatus(missing)), uint8(SourceStatus.None));
        assertEq(uint8(_sourceStatus(id)), uint8(SourceStatus.Open));

        bytes32 settled = _open(1e6);
        _deliverSettle(settled);
        vm.recordLogs();
        _deliverConfirm(settled);
        log = _onlyLog(address(spoke), ITandemSpoke.OrderConfirmFailed.selector);
        assertEq(log.topics[1], settled);
        assertEq(uint8(_sourceStatus(settled)), uint8(SourceStatus.Settled));
    }

    function test_settleMovesOpenToSettledAndLeavesOtherStatuses() public {
        bytes32 openId = _open(1e6);
        bytes32 refundedId = _open(1e6);
        _deliverRefund(refundedId, uint8(Reason.UserRequested));
        bytes32 missing = keccak256("absent-settle");

        vm.recordLogs();
        _deliverSettle(openId);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(uint8(_sourceStatus(openId)), uint8(SourceStatus.Settled));

        vm.recordLogs();
        _deliverSettle(openId);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(uint8(_sourceStatus(openId)), uint8(SourceStatus.Settled));

        vm.recordLogs();
        _deliverSettle(refundedId);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(uint8(_sourceStatus(refundedId)), uint8(SourceStatus.Refunded));

        vm.recordLogs();
        _deliverSettle(missing);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(uint8(_sourceStatus(missing)), uint8(SourceStatus.None));
    }

    function test_fillAndRefundRunWhilePaused() public {
        bytes32 orderId = _open(1e6);
        vm.prank(owner);
        spoke.setPaused(true);
        assertTrue(spoke.paused());

        token.mint(address(spoke), 5e6);
        bytes32 fillId = keccak256("paused-fill");
        _deliverFill(fillId, recipient, 1e6, _future());
        assertEq(uint8(_destStatus(fillId)), uint8(DestStatus.Filled));
        assertEq(token.balanceOf(recipient), 1e6);

        _deliverRefund(orderId, uint8(Reason.UserRequested));
        assertEq(uint8(_sourceStatus(orderId)), uint8(SourceStatus.Refunded));
    }

    function test_withdrawalsStillRevertNotImplemented() public {
        vm.expectRevert(TandemSpoke.NotImplemented.selector);
        spoke.requestWithdrawal(1);
        vm.expectRevert(TandemSpoke.NotImplemented.selector);
        spoke.pokeWithdrawal(bytes32(0));
        vm.expectRevert(TandemSpoke.NotImplemented.selector);
        spoke.releaseWithdrawal(hub, bytes32(0), alice, 1);
    }

    function _assertFillTransferFailure(MockToken.TransferMode mode) internal {
        uint256 amountOut = 2e6;
        token.mint(address(spoke), 5e6);
        token.setTransferMode(mode);
        bytes32 id = keccak256(abi.encode("fill-fail", uint8(mode)));
        uint64 deadline = _future();
        vm.recordLogs();
        _deliverFill(id, recipient, amountOut, deadline);

        (DestStatus status, uint128 stored) = spoke.destFills(id);
        assertEq(uint8(status), uint8(DestStatus.Voided));
        assertEq(stored, amountOut);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(address(spoke)), 5e6);
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderVoided.selector);
        assertEq(log.topics[1], id);
        assertEq(uint8(Reason.TransferFailed), 8);
        assertEq(abi.decode(log.data, (uint8)), 8);
        assertEq(_spokeTopicCount(ITandemSpoke.OrderFilled.selector), 0);
        _assertNoCallbackFailure();

        token.setTransferMode(MockToken.TransferMode.Success);
        vm.recordLogs();
        _deliverFill(id, recipient, amountOut, deadline);
        (uint8 ack, uint256 acked) = _decodedAck(id);
        assertEq(ack, uint8(AckStatus.AlreadyVoided));
        assertEq(acked, 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(address(spoke)), 5e6);
    }

    function _assertRefundFailureRestoresOpen(MockToken.TransferMode mode) internal {
        uint256 amount = 2e6;
        bytes32 id = _open(amount);
        token.setTransferMode(mode);
        uint256 aliceBal = token.balanceOf(alice);
        uint256 spokeBal = token.balanceOf(address(spoke));
        vm.recordLogs();
        _deliverRefund(id, uint8(Reason.UserRequested));

        (address sender, SourceStatus status, uint128 stored) = _source(id);
        assertEq(sender, alice);
        assertEq(uint8(status), uint8(SourceStatus.Open));
        assertEq(stored, amount);
        assertEq(token.balanceOf(alice), aliceBal);
        assertEq(token.balanceOf(address(spoke)), spokeBal);
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.RefundFailed.selector);
        assertEq(log.topics[1], id);
        assertEq(log.data.length, 0);
        assertEq(_spokeTopicCount(ITandemSpoke.OrderRefunded.selector), 0);
        _assertNoCallbackFailure();

        token.setTransferMode(MockToken.TransferMode.Success);
        _deliverRefund(id, uint8(Reason.UserRequested));
        (, status, stored) = _source(id);
        assertEq(uint8(status), uint8(SourceStatus.Refunded));
        assertEq(stored, amount);
        assertEq(token.balanceOf(alice), aliceBal + amount);
        assertEq(token.balanceOf(address(spoke)), spokeBal - amount);
    }

    function _open(uint256 amount) internal returns (bytes32 id) {
        vm.prank(alice);
        id = spoke.bridge(DST, recipient, amount, 25, _future());
    }

    function _future() internal view returns (uint64) {
        return uint64(block.timestamp + 1 days);
    }

    function _deliverFill(bytes32 orderId, address to, uint256 amountOut, uint64 deadline)
        internal
    {
        _deliver(_fillPayload(orderId, to, amountOut, deadline));
    }

    function _fillPayload(bytes32 orderId, address to, uint256 amountOut, uint64 deadline)
        internal
        view
        returns (bytes memory)
    {
        return abi.encodeWithSelector(
            TandemSpoke.fill.selector, placeholder, orderId, to, amountOut, deadline
        );
    }

    function _deliverVoid(bytes32 orderId, uint8 reason) internal {
        _deliver(
            abi.encodeWithSelector(TandemSpoke.voidOrder.selector, placeholder, orderId, reason)
        );
    }

    function _deliverConfirm(bytes32 orderId) internal {
        _deliver(abi.encodeWithSelector(TandemSpoke.confirmOrder.selector, placeholder, orderId));
    }

    function _deliverSettle(bytes32 orderId) internal {
        _deliver(abi.encodeWithSelector(TandemSpoke.settle.selector, placeholder, orderId));
    }

    function _deliverRefund(bytes32 orderId, uint8 reason) internal {
        _deliver(abi.encodeWithSelector(TandemSpoke.refund.selector, placeholder, orderId, reason));
    }

    function _deliver(bytes memory payload) internal {
        _deliverFrom(hub, payload);
    }

    function _deliverFrom(address requester, bytes memory payload) internal {
        proxy.deliver(
            MockCallbackProxy.Callback({
                requester: requester,
                version: ISystemContract.CallbackVersion.V_1_0,
                chainId: DST,
                recipient: address(spoke),
                gasLimit: GAS_LIMIT,
                payload: payload
            })
        );
    }

    function _expectNotAuthorized() internal {
        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), address(proxy)
            )
        );
    }

    function _expectSenderRejected(address imposter) internal {
        vm.expectRevert(
            abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, imposter, hub)
        );
    }

    function _source(bytes32 orderId)
        internal
        view
        returns (address sender, SourceStatus status, uint128 amount)
    {
        (sender,, status,, amount,) = spoke.sourceOrders(orderId);
    }

    function _sourceStatus(bytes32 orderId) internal view returns (SourceStatus status) {
        (, status,) = _source(orderId);
    }

    function _destStatus(bytes32 orderId) internal view returns (DestStatus status) {
        (status,) = spoke.destFills(orderId);
    }

    function _decodedAck(bytes32 orderId) internal returns (uint8 status, uint256 amountOut) {
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.FillAck.selector);
        assertEq(log.topics[1], orderId);
        (status, amountOut) = abi.decode(log.data, (uint8, uint256));
    }

    function _onlyLog(address emitter, bytes32 topic0) internal returns (Vm.Log memory found) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 hits;
        for (uint256 i; i < logs.length; i++) {
            if (
                logs[i].emitter == emitter && logs[i].topics.length > 0
                    && logs[i].topics[0] == topic0
            ) {
                found = logs[i];
                hits++;
            }
        }
        assertEq(hits, 1);
    }

    function _spokeTopicCount(bytes32 topic0) internal returns (uint256 hits) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            if (
                logs[i].emitter == address(spoke) && logs[i].topics.length > 0
                    && logs[i].topics[0] == topic0
            ) {
                hits++;
            }
        }
    }

    function _assertNoCallbackFailure() internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == proxy.CALLBACK_FAILURE_TOPIC()) {
                assertTrue(false, "callback failed");
            }
        }
    }

    function _wordAt(bytes memory data, uint256 offset) internal pure returns (bytes32 word) {
        assembly {
            word := mload(add(data, add(32, offset)))
        }
    }
}
