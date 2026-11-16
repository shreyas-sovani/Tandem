// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {DestStatus, Order, OrderStatus, SourceStatus, Tier} from "../../src/types/TandemTypes.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §15.2 VerifiedFlow. H1b, H2, H3, and the instant-cap boundary.
contract VerifiedFlow is HubWorld {
    function test_H1b_H2_confirmSuccessFills() public {
        uint256 amount = uint256(tandemHub.params().instantCap) + 1;
        uint64 deadline = _deadline();
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, deadline);
        _pump();

        Order memory order = _order(id);
        assertEq(uint8(order.tier), uint8(Tier.Verified), "tier");
        assertEq(uint8(order.status), uint8(OrderStatus.Filled), "H2");
        assertEq(order.attempts, 1);
        assertFalse(order.reservationActive);
        assertGt(order.amountOut, 0);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 0);
        assertEq(tandemHub.chainLedger(UNI_SEPOLIA).reserved, 0);
        assertEq(uniToken.balanceOf(bob), order.amountOut);
        assertEq(uint8(_sourceStatus(spokeBase, id)), uint8(SourceStatus.Settled), "settle");
        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.Filled), "dest");
        assertEq(order.deadline, deadline);
    }

    function test_H3_confirmFailureOrphans() public {
        uint256 amount = uint256(tandemHub.params().instantCap) + 1;
        dropConfirm = true;
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, _deadline());
        pump(fifo(), drop());
        dropConfirm = false;

        assertEq(uint8(_status(id)), uint8(OrderStatus.AwaitingConfirm), "H1b");
        assertEq(_order(id).attempts, 0);
        uint256 bobBefore = uniToken.balanceOf(bob);

        _deliver(
            BASE_SEPOLIA,
            address(spokeBase),
            abi.encodeWithSelector(ITandemSpoke.refund.selector, address(0), id, uint8(0))
        );
        _deliver(
            BASE_SEPOLIA,
            address(spokeBase),
            abi.encodeWithSelector(ITandemSpoke.confirmOrder.selector, address(0), id)
        );
        _pump();

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Orphaned), "H3");
        assertEq(order.attempts, 0);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 0, "escrow");
        assertEq(order.completedAt, uint64(block.timestamp));
        assertEq(tandemHub.activeOrderCount(), 0);
        assertEq(uniToken.balanceOf(bob), bobBefore, "no fill");
        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.None));
    }

    function test_amountExactlyInstantCapStaysInstant() public {
        uint256 amount = uint256(tandemHub.params().instantCap);
        (uint16 feeBps,, uint256 amountOut) = _quote(BASE_SEPOLIA, UNI_SEPOLIA, amount);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, _deadline());
        _pump();

        Order memory order = _order(id);
        assertEq(order.amount, amount);
        assertEq(uint8(order.tier), uint8(Tier.Instant), "cap is instant");
        assertEq(uint8(order.status), uint8(OrderStatus.Filled), "filled");
        assertTrue(order.status != OrderStatus.AwaitingConfirm);
        assertEq(uint256(order.feeBps), uint256(feeBps));
        assertEq(order.amountOut, amountOut);
        assertEq(uniToken.balanceOf(bob), amountOut);
    }
}
