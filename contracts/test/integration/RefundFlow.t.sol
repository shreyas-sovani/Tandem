// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {
    DestStatus,
    Order,
    OrderStatus,
    Reason,
    SourceStatus
} from "../../src/types/TandemTypes.sol";
import {OmniMockSystem} from "../harness/OmniMockSystem.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §15.2 RefundFlow. H1a, H5–H9d, H12. Observation (H8) is still a stub.
contract RefundFlow is HubWorld {
    function test_H1a_hubPausedRefunds() public {
        _pauseViaUnexpectedFill();
        address carol = makeAddr("carol");
        baseToken.mint(carol, 10e6);
        uint256 before = baseToken.balanceOf(carol);
        bytes32 id = userBridge(BASE_SEPOLIA, carol, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();

        _assertIssued(id, Reason.HubPaused, 0);
        assertEq(baseToken.balanceOf(carol), before, "user repaid");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "hub");
    }

    function test_H1a_invalidRouteUnregisteredRefunds() public {
        onChain(BASE_SEPOLIA);
        spokeBase.setSupportedDst(999, true);
        uint256 before = baseToken.balanceOf(alice);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, 999, bob, 10e6, 100, _deadline());
        _pump();

        _assertIssued(id, Reason.InvalidRoute, 0);
        assertEq(baseToken.balanceOf(alice), before, "user repaid");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "hub");
    }

    function test_H1a_invalidRouteSameChainRefunds() public {
        bytes32 id = keccak256("same-chain");
        _react(
            _openedRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                id,
                alice,
                BASE_SEPOLIA,
                bob,
                10e6,
                100,
                _deadline()
            )
        );
        _pump();

        _assertIssued(id, Reason.InvalidRoute, 0);
        // The spoke never opened this order, so it cannot emit the observation.
        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.OrderRefunded.selector,
                id,
                uint256(uint160(alice)),
                abi.encode(uint256(10e6), uint256(0))
            )
        );
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "hub");
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 0);
    }

    function test_H1a_amountOutOfBoundsRefunds() public {
        onChain(BASE_SEPOLIA);
        spokeBase.setBounds(1, 500e6);
        uint256 before = baseToken.balanceOf(alice);

        bytes32 low = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 1, 100, _deadline());
        _pump();
        bytes32 high = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 201e6, 100, _deadline());
        _pump();

        _assertIssued(low, Reason.AmountOutOfBounds, 0);
        _assertIssued(high, Reason.AmountOutOfBounds, 0);
        assertEq(uint8(_sourceStatus(spokeBase, low)), uint8(SourceStatus.Refunded), "low spoke");
        assertEq(uint8(_sourceStatus(spokeBase, high)), uint8(SourceStatus.Refunded), "high spoke");
        assertEq(baseToken.balanceOf(alice), before, "user repaid");
        assertEq(uint8(_status(low)), uint8(OrderStatus.Refunded), "low hub");
        assertEq(uint8(_status(high)), uint8(OrderStatus.Refunded), "high hub");
    }

    function test_H1a_deadlineTooSoonRefunds() public {
        onChain(BASE_SEPOLIA);
        spokeBase.setMinDeadlineBuffer(0);
        uint64 soon = _deadlineAfter(30);
        uint256 before = baseToken.balanceOf(alice);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, soon);
        _pump();

        _assertIssued(id, Reason.DeadlineTooSoon, 0);
        assertEq(baseToken.balanceOf(alice), before, "user repaid");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "hub");
    }

    function test_feeTooHighRefunds() public {
        uint256 before = baseToken.balanceOf(alice);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 0, _deadline());
        _pump();

        _assertIssued(id, Reason.FeeTooHigh, 0);
        assertEq(baseToken.balanceOf(alice), before, "user repaid");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke");
        assertEq(uniToken.balanceOf(bob), 0, "no fill");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "hub");
    }

    function test_H9_refundRequestedFromQueueRefunds() public {
        address dry = makeAddr("dryRefund");
        tandemHub.registerSpoke(13, dry, 0);
        onChain(BASE_SEPOLIA);
        spokeBase.setSupportedDst(13, true);
        uint64 deadline = _deadlineAfter(120);
        uint256 before = baseToken.balanceOf(alice);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, 13, bob, 10e6, 100, deadline);
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Queued), "queued");
        assertEq(_order(id).attempts, 0);

        warp(uint256(deadline) + 1);
        requestRefund(BASE_SEPOLIA, alice, id);
        _pump();

        _assertIssued(id, Reason.UserRequested, 0);
        assertEq(baseToken.balanceOf(alice), before, "user repaid");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "H9");
        assertEq(tandemHub.queueLength(13), 0);
    }

    function test_H9b_H9d_fillPendingVoidsThenResends() public {
        dropFill = true;
        uint64 deadline = _deadlineAfter(120);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, deadline);
        pump(fifo(), drop());
        dropFill = false;
        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending), "pending");
        assertTrue(_order(id).reservationActive);

        warp(uint256(deadline) + 1);
        requestRefund(BASE_SEPOLIA, alice, id);
        _react(_pull(BASE_SEPOLIA, ITandemSpoke.RefundRequested.selector));

        Order memory voided = _order(id);
        assertEq(uint8(voided.status), uint8(OrderStatus.VoidPending), "H9b");
        assertEq(uint8(voided.reason), uint8(Reason.Expired), "reason");
        assertTrue(voided.reservationActive, "reservation held");
        OmniMockSystem.Callback[] memory first = _takePending();
        assertEq(first.length, 1, "void");
        assertEq(
            first[0].payload,
            abi.encodeCall(ITandemSpoke.voidOrder, (address(0), id, uint8(Reason.Expired)))
        );

        warp(block.timestamp + 30);
        requestRefund(BASE_SEPOLIA, alice, id);
        _react(_pull(BASE_SEPOLIA, ITandemSpoke.RefundRequested.selector));
        assertEq(uint8(_status(id)), uint8(OrderStatus.VoidPending), "H9d");
        assertTrue(_order(id).reservationActive, "still reserved");
        OmniMockSystem.Callback[] memory second = _takePending();
        assertEq(second.length, 1, "resent");
        assertEq(second[0].payload, first[0].payload);
    }

    function test_H9c_refundRequestedWhileAwaitingConfirmRefunds() public {
        uint256 amount = uint256(tandemHub.params().instantCap) + 1;
        uint64 deadline = _deadlineAfter(120);
        dropConfirm = true;
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, deadline);
        pump(fifo(), drop());
        dropConfirm = false;
        assertEq(uint8(_status(id)), uint8(OrderStatus.AwaitingConfirm), "H1b");
        assertEq(_order(id).attempts, 0);

        warp(uint256(deadline) + 1);
        requestRefund(BASE_SEPOLIA, alice, id);
        _pump();

        _assertIssued(id, Reason.UserRequested, 0);
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "H9c");
        assertEq(uniToken.balanceOf(bob), 0);
    }

    function test_H9d_refundPendingResendsRefund() public {
        dropRefund = true;
        uint64 deadline = _deadlineAfter(120);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 0, deadline);
        pump(fifo(), drop());
        dropRefund = false;
        assertEq(uint8(_status(id)), uint8(OrderStatus.RefundPending), "pending");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Open), "still open");

        warp(uint256(deadline) + 1);
        requestRefund(BASE_SEPOLIA, alice, id);
        _pump();

        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "H9d");
        assertEq(uint8(_order(id).reason), uint8(Reason.FeeTooHigh));
        assertEq(_order(id).attempts, 0);
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke");
    }

    function test_H6_voidThenRefund() public {
        dropFill = true;
        uint64 deadline = _deadlineAfter(120);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, deadline);
        pump(fifo(), drop());
        dropFill = false;
        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending), "pending");

        warp(uint256(deadline) + 1);
        heal();
        _pump();

        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.Voided), "voided");
        assertEq(uint8(_order(id).reason), uint8(Reason.Expired), "reason");
        assertFalse(tandemHub.chainLedger(UNI_SEPOLIA).paused, "route stays open");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "H6");
        assertFalse(_order(id).reservationActive);
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke");
    }

    function test_H5_fillRejected_pausesRouteAndRefunds() public {
        uint256 spokeBalance = uniToken.balanceOf(address(spokeUni));
        assertGt(spokeBalance, 0);
        _setTokenBalance(uniToken, address(spokeUni), 0);
        assertEq(uniToken.balanceOf(address(spokeUni)), 0, "dest drained");

        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();

        assertTrue(tandemHub.chainLedger(UNI_SEPOLIA).paused, "route");
        assertEq(uint8(_order(id).reason), uint8(Reason.InsufficientLiquidity), "reason");
        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.Voided), "dest");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "H5");
        assertFalse(_order(id).reservationActive);
    }

    function test_H7_fillAckAlreadyFilledCompletesWithoutRefund() public {
        dropOrderFilled = true;
        uint256 amount = 10e6;
        (,, uint256 amountOut) = _quote(BASE_SEPOLIA, UNI_SEPOLIA, amount);
        uint256 aliceBefore = baseToken.balanceOf(alice);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, _deadline());
        pump(drop(), duplicate(10_000, 1));

        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.Filled), "dest");
        assertEq(uniToken.balanceOf(bob), amountOut, "paid once");
        assertEq(baseToken.balanceOf(alice), aliceBefore - amount, "not refunded");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Open), "source open");

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Filled), "H7");
        assertEq(order.fillTxHash, 0, "unknown fill tx");
        assertEq(order.filledAtMs, 0);
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Settled), "settle");
    }

    function test_H7b_fillAckAlreadyVoidedRefunds() public {
        dropFill = true;
        uint64 deadline = _deadlineAfter(120);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, deadline);
        pump(fifo(), drop());
        dropFill = false;
        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending), "pending");

        dropOrderVoided = true;
        warp(uint256(deadline) + 1);
        heal();
        _deliver(
            UNI_SEPOLIA,
            address(spokeUni),
            abi.encodeWithSelector(
                ITandemSpoke.fill.selector, address(0), id, bob, uint256(1), deadline
            )
        );
        pump(drop(), fifo());

        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.Voided), "voided");
        assertEq(uint8(_order(id).reason), uint8(Reason.Expired), "reason");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "H7b");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke");
    }

    function test_H12_stubRefund_lateOpenIgnored() public {
        dropOrderOpened = true;
        uint64 deadline = _deadlineAfter(120);
        uint256 before = baseToken.balanceOf(alice);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, deadline);
        pump(drop(), fifo());
        assertEq(uint8(_status(id)), uint8(OrderStatus.None), "unseen");

        warp(uint256(deadline) + 1);
        requestRefund(BASE_SEPOLIA, alice, id);
        _pump();

        Order memory stub = _order(id);
        assertEq(uint8(stub.status), uint8(OrderStatus.Refunded), "H12");
        assertEq(uint8(stub.reason), uint8(Reason.UserRequested), "reason");
        assertTrue(stub.unescrowed, "unescrowed");
        assertEq(stub.attempts, 0);
        assertEq(baseToken.balanceOf(alice), before, "repaid");
        assertEq(uniToken.balanceOf(bob), 0);

        heal();
        _pump();
        Order memory late = _order(id);
        assertEq(uint8(late.status), uint8(OrderStatus.Refunded), "late open ignored");
        assertEq(late.attempts, 0);
        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.None), "no fill");
        assertEq(uniToken.balanceOf(bob), 0);
    }

    function _assertIssued(bytes32 id, Reason reason, uint256 attempts) internal view {
        Order memory order = _order(id);
        assertEq(uint8(order.reason), uint8(reason), "reason");
        assertEq(uint256(order.attempts), attempts, "attempts");
        assertFalse(order.reservationActive, "reservation");
    }
}
