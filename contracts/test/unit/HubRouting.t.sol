// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {Order, OrderStatus, Reason} from "../../src/types/TandemTypes.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §15.2 HubRouting. Topic effects that are still stubs are expected to fail.
contract HubRouting is HubWorld {
    function test_foreignChainAndContractIgnoredWithoutRevert() public {
        bytes32 id = keccak256("foreign");
        IReactive.LogRecord memory rec = _openedRecord(
            BASE_SEPOLIA, address(spokeBase), id, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline()
        );
        rec.chainId = 1;
        _react(rec);

        rec.chainId = BASE_SEPOLIA;
        rec.contractAddress = makeAddr("imposter");
        _react(rec);

        assertEq(uint8(_status(id)), uint8(OrderStatus.None), "foreign");
        assertFalse(tandemHub.paused());
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 0);

        bytes32 realId = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(realId)), uint8(OrderStatus.Filled), "later order");
    }

    /// @dev Chain id 0 and address(0) are exact criteria. Only a stored topic equal to
    ///      `REACTIVE_IGNORE` matches every value in that position.
    function test_chainZeroAndAddressZeroAreNotWildcards() public {
        IReactive.LogRecord memory rec;
        rec.chainId = 0;
        rec.contractAddress = address(spokeBase);
        rec.topic0 = uint256(ITandemSpoke.OrderOpened.selector);
        rec.topic1 = 1;
        rec.topic2 = 2;
        rec.topic3 = 3;
        assertEq(system.matches(rec).length, 0, "chain 0");

        rec.chainId = BASE_SEPOLIA;
        rec.contractAddress = address(0);
        assertEq(system.matches(rec).length, 0, "address 0");

        rec.contractAddress = address(spokeBase);
        rec.topic0 = uint256(keccak256("not-a-real-topic"));
        address[] memory subs = system.matches(rec);
        assertEq(subs.length, 1, "topic wildcard");
        assertEq(subs[0], address(tandemHub));

        bytes32 id = keccak256("chain-zero");
        IReactive.LogRecord memory opened = _openedRecord(
            BASE_SEPOLIA, address(spokeBase), id, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline()
        );
        opened.chainId = 0;
        _react(opened);
        opened.chainId = BASE_SEPOLIA;
        opened.contractAddress = address(0);
        _react(opened);
        assertEq(uint8(_status(id)), uint8(OrderStatus.None), "ignored");
        assertFalse(tandemHub.paused());
        assertEq(_takePending().length, 0);
    }

    function test_unknownTopicIgnored() public {
        IReactive.LogRecord memory rec;
        rec.chainId = BASE_SEPOLIA;
        rec.contractAddress = address(spokeBase);
        rec.topic0 = uint256(keccak256("Unknown(bytes32)"));
        rec.topic1 = uint256(keccak256("nope"));
        rec.data = hex"1234";
        rec.opCode = 2;
        rec.blockNumber = 1;
        rec.txHash = 1;
        _react(rec);

        assertFalse(tandemHub.paused());
        assertEq(tandemHub.activeOrderCount(), 0);

        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Filled), "later order");
    }

    function test_malformedDataDoesNotBrickOtherOrders() public {
        bytes32 garbage = keccak256("malformed");
        IReactive.LogRecord memory opened = _openedRecord(
            BASE_SEPOLIA,
            address(spokeBase),
            garbage,
            alice,
            UNI_SEPOLIA,
            bob,
            10e6,
            100,
            _deadline()
        );
        opened.opCode = 3;
        _react(opened);
        assertEq(uint8(_status(garbage)), uint8(OrderStatus.None), "bad opcode");

        opened.opCode = 4;
        opened.data = hex"1234";
        _react(opened);
        assertEq(uint8(_status(garbage)), uint8(OrderStatus.None), "short data");

        IReactive.LogRecord memory filled =
            _filledRecord(UNI_SEPOLIA, address(spokeUni), garbage, bob, 1, 1, 0);
        filled.data = hex"00";
        _react(filled);

        assertFalse(tandemHub.paused(), "malformed fill");
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Filled), "later order");
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 0);
    }

    function test_unlistedStatusIsIgnoredWithoutRevert() public {
        bytes32 id = keccak256("absent");
        bytes32[8] memory topics = [
            ITandemSpoke.OrderConfirmed.selector,
            ITandemSpoke.OrderConfirmFailed.selector,
            ITandemSpoke.FillRejected.selector,
            ITandemSpoke.OrderVoided.selector,
            ITandemSpoke.FillAck.selector,
            ITandemSpoke.OrderRefunded.selector,
            ITandemSpoke.RefundFailed.selector,
            ITandemSpoke.OrderPoked.selector
        ];
        for (uint256 i; i < topics.length; ++i) {
            _react(
                _idRecord(BASE_SEPOLIA, address(spokeBase), topics[i], id, uint256(uint160(alice)))
            );
            assertFalse(tandemHub.paused(), "paused");
            assertEq(uint8(_status(id)), uint8(OrderStatus.None), "status");
        }
    }

    /// @dev H1 / H1c. The open is routed into a fill request.
    function test_topicOrderOpened_routesInstantFill() public {
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        IReactive.LogRecord memory rec = _pull(BASE_SEPOLIA, ITandemSpoke.OrderOpened.selector);
        _react(rec);

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.FillPending), "H1c");
        assertEq(order.attempts, 1);
        assertTrue(order.reservationActive);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 10e6);
    }

    /// @dev H4.
    function test_topicOrderFilled_finalizesFillPending() public {
        bytes32 id = _holdFill();
        uint256 amountOut = _order(id).amountOut;
        _react(
            _filledRecord(
                UNI_SEPOLIA,
                address(spokeUni),
                id,
                bob,
                amountOut,
                1_700_000_000_000,
                SEED - amountOut
            )
        );

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Filled), "H4");
        assertFalse(order.reservationActive);
        assertEq(tandemHub.chainLedger(UNI_SEPOLIA).reserved, 0);
        assertFalse(tandemHub.paused());
    }

    /// @dev H2.
    function test_topicOrderConfirmed_routesAwaitingOrderToFill() public {
        bytes32 id = _awaitingConfirm();
        _react(
            _idRecord(BASE_SEPOLIA, address(spokeBase), ITandemSpoke.OrderConfirmed.selector, id, 0)
        );
        OrderStatus status = _status(id);
        assertTrue(
            status == OrderStatus.FillPending || status == OrderStatus.Queued
                || status == OrderStatus.RefundPending,
            "H2"
        );
    }

    /// @dev H3.
    function test_topicOrderConfirmFailed_orphansAwaitingOrder() public {
        bytes32 id = _awaitingConfirm();
        uint256 escrowBefore = tandemHub.chainLedger(BASE_SEPOLIA).escrow;
        _react(
            _idRecord(
                BASE_SEPOLIA, address(spokeBase), ITandemSpoke.OrderConfirmFailed.selector, id, 0
            )
        );

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Orphaned), "H3");
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, escrowBefore - order.amount);
        assertEq(tandemHub.activeOrderCount(), 0);
    }

    /// @dev H5.
    function test_topicFillRejected_pausesRouteAndRefunds() public {
        bytes32 id = _holdFill();
        _react(
            _dataRecord(
                UNI_SEPOLIA,
                address(spokeUni),
                ITandemSpoke.FillRejected.selector,
                id,
                0,
                abi.encode(uint8(Reason.InsufficientLiquidity), uint256(0))
            )
        );

        assertTrue(tandemHub.chainLedger(UNI_SEPOLIA).paused, "route");
        Order memory order = _order(id);
        assertEq(uint8(order.reason), uint8(Reason.InsufficientLiquidity), "reason");
        assertTrue(
            order.status == OrderStatus.RefundPending || order.status == OrderStatus.Refunded, "H5"
        );
        assertFalse(order.reservationActive);
    }

    /// @dev H6.
    function test_topicOrderVoided_refundsFillPending() public {
        bytes32 id = _holdFill();
        _react(
            _dataRecord(
                UNI_SEPOLIA,
                address(spokeUni),
                ITandemSpoke.OrderVoided.selector,
                id,
                0,
                abi.encode(uint8(Reason.Expired))
            )
        );
        Order memory order = _order(id);
        assertEq(uint8(order.reason), uint8(Reason.Expired), "reason");
        assertTrue(
            order.status == OrderStatus.RefundPending || order.status == OrderStatus.Refunded, "H6"
        );
        assertFalse(tandemHub.chainLedger(UNI_SEPOLIA).paused);
    }

    /// @dev H7.
    function test_topicFillAckAlreadyFilled_completesWithoutRefund() public {
        bytes32 id = _holdFill();
        uint256 escrow = tandemHub.chainLedger(BASE_SEPOLIA).escrow;
        _react(
            _dataRecord(
                UNI_SEPOLIA,
                address(spokeUni),
                ITandemSpoke.FillAck.selector,
                id,
                0,
                abi.encode(uint8(1), uint256(1))
            )
        );
        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Filled), "H7");
        assertEq(order.fillTxHash, 0);
        assertEq(order.filledAtMs, 0);
        assertLt(tandemHub.chainLedger(BASE_SEPOLIA).escrow, escrow);
    }

    /// @dev H7b.
    function test_topicFillAckAlreadyVoided_refunds() public {
        bytes32 id = _holdFill();
        _react(
            _dataRecord(
                UNI_SEPOLIA,
                address(spokeUni),
                ITandemSpoke.FillAck.selector,
                id,
                0,
                abi.encode(uint8(2), uint256(0))
            )
        );
        Order memory order = _order(id);
        assertEq(uint8(order.reason), uint8(Reason.Expired), "reason");
        assertTrue(
            order.status == OrderStatus.RefundPending || order.status == OrderStatus.Refunded, "H7b"
        );
    }

    /// @dev RefundFailed is an explicit no-op.
    function test_topicRefundFailed_changesNothing() public {
        bytes32 id = _refundPending();
        Order memory prior = _order(id);
        uint256 escrow = tandemHub.chainLedger(BASE_SEPOLIA).escrow;
        _react(
            _idRecord(BASE_SEPOLIA, address(spokeBase), ITandemSpoke.RefundFailed.selector, id, 0)
        );

        Order memory later = _order(id);
        assertEq(uint8(later.status), uint8(prior.status), "status");
        assertEq(uint8(later.reason), uint8(prior.reason), "reason");
        assertEq(later.attempts, prior.attempts);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, escrow);
        assertFalse(tandemHub.paused());
    }

    /// @dev H8.
    function test_topicOrderRefunded_completesRefundPending() public {
        bytes32 id = _refundPending();
        Order memory pending = _order(id);
        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.OrderRefunded.selector,
                id,
                uint256(uint160(alice)),
                abi.encode(uint256(pending.amount), uint256(0))
            )
        );
        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Refunded), "H8");
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 0);
        assertGt(order.refundTxHash, 0);
        assertEq(tandemHub.activeOrderCount(), 0);
    }

    /// @dev H9.
    function test_topicRefundRequested_refundsQueuedOrder() public {
        bytes32 id = _queueOnDryDest();
        _react(
            _idRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.RefundRequested.selector,
                id,
                uint256(uint160(alice))
            )
        );
        Order memory order = _order(id);
        assertEq(uint8(order.reason), uint8(Reason.UserRequested), "reason");
        assertTrue(
            order.status == OrderStatus.RefundPending || order.status == OrderStatus.Refunded, "H9"
        );
        assertEq(order.attempts, 0);
    }

    /// @dev H10.
    function test_topicOrderPoked_resendsFill() public {
        bytes32 id = _holdFill();
        warp(block.timestamp + 30);
        _react(
            _idRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.OrderPoked.selector,
                id,
                uint256(uint160(alice))
            )
        );
        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.FillPending), "status");
        assertEq(order.attempts, 2, "H10");
        assertTrue(order.reservationActive);
    }

    /// @dev Deposit topic is routed into a balance credit. Share mint is LpFlow.
    function test_topicLiquidityAdded_creditsPoolOnce() public {
        uint256 before = tandemHub.chainLedger(BASE_SEPOLIA).poolBalance;
        bytes32 depositId = keccak256("routed-deposit");
        IReactive.LogRecord memory rec = _dataRecord(
            BASE_SEPOLIA,
            address(spokeBase),
            ITandemSpoke.LiquidityAdded.selector,
            depositId,
            uint256(uint160(lpBase)),
            abi.encode(uint256(7e6), uint256(7e6))
        );
        _react(rec);
        _react(rec);

        assertTrue(tandemHub.depositCredited(depositId), "credited");
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).poolBalance, before + 7e6, "once");
    }

    /// @dev P1 withdrawal topic.
    function test_topicWithdrawalRequested_approvesOrDenies() public {
        bytes32 requestId = keccak256("wd-route");
        uint256 shares = tandemHub.sharesOf(lpBase) + 1;
        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.WithdrawalRequested.selector,
                requestId,
                uint256(uint160(lpBase)),
                abi.encode(shares)
            )
        );
        assertGt(tandemHub.withdrawals(requestId).status, 0, "routed");
    }

    function test_topicWithdrawalReleased_observesApprovedWithdrawal() public {
        bytes32 requestId = _approvedWithdrawal();
        uint256 amount = tandemHub.withdrawals(requestId).amount;
        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.WithdrawalReleased.selector,
                requestId,
                uint256(uint160(lpBase)),
                abi.encode(amount, uint256(0))
            )
        );
        assertEq(tandemHub.withdrawals(requestId).status, 2, "released");
        assertEq(tandemHub.pendingWithdrawalAssets(), 0);
    }

    function test_topicWithdrawalFailed_remintsShares() public {
        bytes32 requestId = _approvedWithdrawal();
        uint256 amount = tandemHub.withdrawals(requestId).amount;
        uint256 supply = tandemHub.totalShares();
        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.WithdrawalFailed.selector,
                requestId,
                uint256(uint160(lpBase)),
                abi.encode(amount)
            )
        );
        assertEq(tandemHub.withdrawals(requestId).status, 3, "failed");
        assertGt(tandemHub.totalShares(), supply, "remint");
        assertEq(tandemHub.pendingWithdrawalAssets(), 0);
    }

    function _holdFill() internal returns (bytes32 id) {
        dropFill = true;
        id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, _deadline());
        pump(fifo(), drop());
        dropFill = false;
        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending), "held");
        assertEq(_order(id).attempts, 1);
    }

    function _awaitingConfirm() internal returns (bytes32 id) {
        uint256 amount = uint256(tandemHub.params().instantCap) + 1;
        dropConfirm = true;
        id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, _deadline());
        pump(fifo(), drop());
        dropConfirm = false;
        assertEq(uint8(_status(id)), uint8(OrderStatus.AwaitingConfirm), "H1b");
        assertEq(_order(id).attempts, 0);
    }

    function _refundPending() internal returns (bytes32 id) {
        dropOrderRefunded = true;
        id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 0, _deadline());
        pump(drop(), fifo());
        dropOrderRefunded = false;
        assertEq(uint8(_order(id).reason), uint8(Reason.FeeTooHigh), "fee");
        assertEq(uint8(_status(id)), uint8(OrderStatus.RefundPending), "pending");
    }

    function _queueOnDryDest() internal returns (bytes32 id) {
        address dry = makeAddr("dryRoute");
        tandemHub.registerSpoke(11, dry, 0);
        onChain(BASE_SEPOLIA);
        spokeBase.setSupportedDst(11, true);
        id = userBridge(BASE_SEPOLIA, alice, 11, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Queued), "queued");
        assertEq(_order(id).attempts, 0);
    }

    function _approvedWithdrawal() internal returns (bytes32 requestId) {
        requestId = keccak256("wd-approved");
        uint256 shares = tandemHub.sharesOf(lpBase);
        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.WithdrawalRequested.selector,
                requestId,
                uint256(uint160(lpBase)),
                abi.encode(shares)
            )
        );
        assertEq(tandemHub.withdrawals(requestId).status, 1, "approved");
    }
}
