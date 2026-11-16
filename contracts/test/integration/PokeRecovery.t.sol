// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {
    DestStatus,
    Order,
    OrderStatus,
    Reason,
    SourceStatus
} from "../../src/types/TandemTypes.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §15.2 PokeRecovery. H7, H8, H10, H10c. Resend is still a stub.
contract PokeRecovery is HubWorld {
    function test_H10_droppedFillCallback_pokeFills() public {
        dropFill = true;
        uint256 amount = 10e6;
        (,, uint256 amountOut) = _quote(BASE_SEPOLIA, UNI_SEPOLIA, amount);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, _deadline());
        pump(fifo(), drop());
        dropFill = false;

        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending), "held");
        assertEq(_order(id).attempts, 1);
        assertTrue(_order(id).reservationActive);
        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.None), "fill dropped");

        warp(block.timestamp + 30);
        poke(BASE_SEPOLIA, alice, id);
        _pump();

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Filled), "poked");
        assertEq(order.attempts, 2, "H10");
        assertFalse(order.reservationActive);
        assertEq(uniToken.balanceOf(bob), amountOut);
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Settled), "settle");
    }

    function test_H7_H10_droppedOrderFilled_pokeAckFills() public {
        dropOrderFilled = true;
        uint256 amount = 10e6;
        (,, uint256 amountOut) = _quote(BASE_SEPOLIA, UNI_SEPOLIA, amount);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, _deadline());
        pump(drop(), fifo());

        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.Filled), "spoke filled");
        assertEq(uniToken.balanceOf(bob), amountOut, "paid");
        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending), "event dropped");

        warp(block.timestamp + 30);
        poke(BASE_SEPOLIA, alice, id);
        _pump();

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Filled), "H7");
        assertEq(order.fillTxHash, 0, "ack has no fill tx");
        assertEq(order.filledAtMs, 0);
        assertEq(uniToken.balanceOf(bob), amountOut, "not paid twice");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Settled), "settle");
    }

    function test_H8_H10_droppedRefund_pokeReemitsAndCompletes() public {
        dropOrderRefunded = true;
        uint256 before = baseToken.balanceOf(alice);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 0, _deadline());
        pump(drop(), fifo());
        dropOrderRefunded = false;

        assertEq(uint8(_status(id)), uint8(OrderStatus.RefundPending), "pending");
        assertEq(uint8(_order(id).reason), uint8(Reason.FeeTooHigh));
        assertEq(
            uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Refunded), "spoke refunded"
        );
        assertEq(baseToken.balanceOf(alice), before, "repaid");

        warp(block.timestamp + 30);
        poke(BASE_SEPOLIA, alice, id);
        _pump();

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Refunded), "H8");
        assertGt(order.refundTxHash, 0);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 0);
        assertEq(tandemHub.activeOrderCount(), 0);
    }

    function test_H10c_droppedSettle_pokeSettles() public {
        dropSettle = true;
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        pump(fifo(), drop());
        dropSettle = false;

        assertEq(uint8(_status(id)), uint8(OrderStatus.Filled), "filled");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Open), "settle dropped");

        poke(BASE_SEPOLIA, alice, id);
        _pump();

        assertEq(uint8(_status(id)), uint8(OrderStatus.Filled), "stays filled");
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Settled), "H10c");
    }

    function test_H10_attemptsSaturateAt255WithoutRevert() public {
        dropFill = true;
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        pump(fifo(), drop());
        assertEq(_order(id).attempts, 1, "first fill");
        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending));

        uint256 guard;
        while (_order(id).attempts < 255) {
            tandemHub.adminResend(id);
            guard++;
            require(guard < 300, "attempts");
        }
        tandemHub.adminResend(id);

        Order memory order = _order(id);
        assertEq(order.attempts, 255, "saturated");
        assertEq(uint8(order.status), uint8(OrderStatus.FillPending));
        assertTrue(order.reservationActive, "no second reservation");
    }
}
