// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {OrderStatus, Reason} from "../../src/types/TandemTypes.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §15.2 QueueFlow. B-3 drain, tombstones, pause unpause, and H11 expired.
contract QueueFlow is HubWorld {
    function _liquidity(uint256) internal override returns (uint256) {
        return 0;
    }

    function test_H1c_queuesWhenDestinationLiquidityIsShort() public {
        lpDeposit(BASE_SEPOLIA, lpBase, SEED);
        _pump();

        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();

        assertEq(uint8(_status(id)), uint8(OrderStatus.Queued), "queued");
        assertEq(_order(id).attempts, 0, "attempts");
        assertFalse(_order(id).reservationActive, "reservation");
        assertEq(_order(id).amountOut, 0);
        assertEq(tandemHub.queueLength(UNI_SEPOLIA), 1);
        assertEq(tandemHub.queueAt(UNI_SEPOLIA, 0), id);
        assertEq(_takePending().length, 0);
    }

    function test_queuedImpliesAttemptsZero() public {
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Queued));
        assertEq(_order(id).attempts, 0, "queued attempts");
        assertFalse(_order(id).reservationActive);

        warp(block.timestamp + 30);
        poke(BASE_SEPOLIA, alice, id);
        _pump();
        assertEq(_order(id).attempts, 0, "poke keeps attempts at 0");
        assertFalse(_order(id).reservationActive);
        assertTrue(
            _status(id) == OrderStatus.Queued || _status(id) == OrderStatus.RefundPending
                || _status(id) == OrderStatus.Refunded
        );
    }

    function test_drainOnLpDeposit() public {
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Queued), "queued");

        lpDeposit(UNI_SEPOLIA, lpUni, SEED);
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Filled), "drained");
        assertEq(_order(id).attempts, 1);
        assertGt(uniToken.balanceOf(bob), 0);
    }

    function test_drainOnOppositeFill() public {
        lpDeposit(BASE_SEPOLIA, lpBase, SEED);
        _pump();

        bytes32 queued = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(queued)), uint8(OrderStatus.Queued), "queued");

        bytes32 opposite = userBridge(UNI_SEPOLIA, alice, BASE_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(opposite)), uint8(OrderStatus.Filled), "opposite");
        assertEq(uint8(_status(queued)), uint8(OrderStatus.Filled), "drained");
        assertEq(_order(queued).attempts, 1);
    }

    function test_drainOnRouteUnpause() public {
        lpDeposit(BASE_SEPOLIA, lpBase, SEED);
        lpDeposit(UNI_SEPOLIA, lpUni, SEED);
        _pump();
        tandemHub.setRoutePaused(UNI_SEPOLIA, true);

        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Queued), "paused route queues");

        tandemHub.setRoutePaused(UNI_SEPOLIA, false);
        _pump();
        assertFalse(tandemHub.chainLedger(UNI_SEPOLIA).paused);
        assertEq(uint8(_status(id)), uint8(OrderStatus.Filled), "unpause drains");
    }

    function test_drainOnHubUnpause() public {
        lpDeposit(BASE_SEPOLIA, lpBase, SEED);
        _pump();
        bytes32 queued = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(queued)), uint8(OrderStatus.Queued), "queued");

        tandemHub.setPaused(true);
        lpDeposit(UNI_SEPOLIA, lpUni, SEED);
        _pump();
        assertEq(uint8(_status(queued)), uint8(OrderStatus.Queued), "stays queued while paused");

        tandemHub.setPaused(false);
        _pump();
        assertFalse(tandemHub.paused());
        assertEq(uint8(_status(queued)), uint8(OrderStatus.Filled), "unpause drains");
    }

    function test_strictFifo_enqueuesInOrder() public {
        bytes32 first = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        bytes32 second = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();

        assertEq(tandemHub.queueAt(UNI_SEPOLIA, 0), first);
        assertEq(tandemHub.queueAt(UNI_SEPOLIA, 1), second);
        assertEq(_order(first).attempts, 0);
        assertEq(_order(second).attempts, 0);
        assertEq(uint8(_status(first)), uint8(OrderStatus.Queued));
        assertEq(uint8(_status(second)), uint8(OrderStatus.Queued));
    }

    function test_strictFifo_fillsHeadBeforeTail() public {
        bytes32 first = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        bytes32 second = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(tandemHub.queueAt(UNI_SEPOLIA, 0), first);
        assertEq(tandemHub.queueAt(UNI_SEPOLIA, 1), second);

        lpDeposit(UNI_SEPOLIA, lpUni, 10e6);
        _pump();

        assertEq(uint8(_status(first)), uint8(OrderStatus.Filled), "head");
        assertEq(uint8(_status(second)), uint8(OrderStatus.Queued), "tail waits");
        assertEq(_order(second).attempts, 0, "tail attempts");
        assertEq(tandemHub.queueAt(UNI_SEPOLIA, 0), second);
    }

    function test_maxDrainPerReact_boundsOneReaction() public {
        bytes32[2] memory ids;
        for (uint256 i; i < 2; ++i) {
            ids[i] = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        }
        _pump();
        assertEq(tandemHub.queueLength(UNI_SEPOLIA), 2);
        for (uint256 i; i < 2; ++i) {
            assertEq(_order(ids[i]).attempts, 0, "queued attempts");
        }

        lpDeposit(UNI_SEPOLIA, lpUni, 100e6);
        _react(_pull(UNI_SEPOLIA, ITandemSpoke.LiquidityAdded.selector));

        assertEq(uint8(_status(ids[0])), uint8(OrderStatus.FillPending), "served 1");
        assertEq(uint8(_status(ids[1])), uint8(OrderStatus.Queued), "bound");
        assertEq(_order(ids[1]).attempts, 0);
        assertEq(_takePending().length, 1, "one fill (ADR-025)");
    }

    function test_expiredHeadRefundedAndSuccessorFills() public {
        uint64 short = _deadlineAfter(120);
        uint64 long = _deadlineAfter(7 days);
        bytes32 head = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, short);
        bytes32 next = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, long);
        _pump();

        warp(uint256(short) + 1);
        lpDeposit(UNI_SEPOLIA, lpUni, SEED);
        _pump();
        // ADR-025: expired refund consumes the single drain slot; successor needs another trigger.
        lpDeposit(UNI_SEPOLIA, lpUni, 1e6);
        _pump();

        assertEq(uint8(_order(head).reason), uint8(Reason.Expired), "reason");
        assertEq(uint8(_status(head)), uint8(OrderStatus.Refunded), "expired head");
        assertEq(_order(head).attempts, 0);
        assertEq(uint8(_status(next)), uint8(OrderStatus.Filled), "successor");
    }

    function test_tombstoneMidQueueDoesNotBlockFreshOrder() public {
        uint64 short = _deadlineAfter(120);
        uint64 long = _deadlineAfter(7 days);
        bytes32 head = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, long);
        bytes32 middle = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, short);
        bytes32 tail = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, long);
        _pump();
        assertEq(_order(head).attempts, 0, "queued attempts");

        warp(uint256(short) + 1);
        requestRefund(BASE_SEPOLIA, alice, middle);
        _pump();
        bytes32 fresh =
            userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadlineAfter(7 days));
        _pump();

        lpDeposit(UNI_SEPOLIA, lpUni, SEED);
        _pump();
        lpDeposit(UNI_SEPOLIA, lpUni, 1e6);
        _pump();
        lpDeposit(UNI_SEPOLIA, lpUni, 1e6);
        _pump();

        assertEq(uint8(_status(middle)), uint8(OrderStatus.Refunded), "tombstone");
        assertEq(uint8(_order(middle).reason), uint8(Reason.UserRequested));
        assertEq(uint8(_status(head)), uint8(OrderStatus.Filled), "head");
        assertEq(uint8(_status(tail)), uint8(OrderStatus.Filled), "tail");
        assertEq(uint8(_status(fresh)), uint8(OrderStatus.Filled), "fresh");
        assertTrue(_status(middle) != OrderStatus.Filled);
    }

    function test_over16ContiguousTombstonesDrainAcrossCalls() public {
        uint64 short = _deadlineAfter(120);
        uint64 long = _deadlineAfter(7 days);
        bytes32 head = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, long);
        bytes32[] memory buried = new bytes32[](17);
        for (uint256 i; i < buried.length; ++i) {
            buried[i] = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, short);
        }
        bytes32 tail = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, long);
        _pump();
        assertEq(_order(head).attempts, 0, "queued attempts");

        warp(uint256(short) + 1);
        for (uint256 i; i < buried.length; ++i) {
            requestRefund(BASE_SEPOLIA, alice, buried[i]);
        }
        _pump();
        bytes32 fresh =
            userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadlineAfter(7 days));
        _pump();

        // ADR-025: one fill (or SENTINEL stop) per react; keep draining across deposits.
        lpDeposit(UNI_SEPOLIA, lpUni, SEED);
        _pump();
        lpDeposit(UNI_SEPOLIA, lpUni, 1e6);
        _pump();
        lpDeposit(UNI_SEPOLIA, lpUni, 1e6);
        _pump();
        lpDeposit(UNI_SEPOLIA, lpUni, 1e6);
        _pump();

        for (uint256 i; i < buried.length; ++i) {
            assertEq(uint8(_status(buried[i])), uint8(OrderStatus.Refunded), "tombstone");
            assertTrue(_status(buried[i]) != OrderStatus.Filled);
        }
        assertEq(uint8(_status(head)), uint8(OrderStatus.Filled), "head");
        assertEq(uint8(_status(tail)), uint8(OrderStatus.Filled), "tail");
        assertEq(uint8(_status(fresh)), uint8(OrderStatus.Filled), "fresh across drains");
    }

    function test_H10b_pokeDrainsPastTheMaxDrainTail() public {
        bytes32[2] memory ids;
        for (uint256 i; i < 2; ++i) {
            ids[i] = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        }
        _pump();
        lpDeposit(UNI_SEPOLIA, lpUni, 100e6);
        _react(_pull(UNI_SEPOLIA, ITandemSpoke.LiquidityAdded.selector));
        assertEq(uint8(_status(ids[0])), uint8(OrderStatus.FillPending), "drain served head");
        assertEq(uint8(_status(ids[1])), uint8(OrderStatus.Queued), "tail still queued");
        assertEq(_order(ids[1]).attempts, 0);

        poke(BASE_SEPOLIA, alice, ids[1]);
        _react(_pull(BASE_SEPOLIA, ITandemSpoke.OrderPoked.selector));
        assertEq(uint8(_status(ids[1])), uint8(OrderStatus.FillPending), "H10b");
        assertEq(_order(ids[1]).attempts, 1);
    }

    function test_H11_cronSweepRefundsExpiredQueuedOrder() public {
        uint64 short = _deadlineAfter(120);
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, short);
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Queued));
        assertEq(_order(id).attempts, 0);

        warp(uint256(short) + 1);
        _reactCron();
        _pump();

        assertEq(uint8(_order(id).reason), uint8(Reason.Expired), "reason");
        assertEq(uint8(_status(id)), uint8(OrderStatus.Refunded), "H11");
        assertEq(_order(id).attempts, 0);
    }
}
