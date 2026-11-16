// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {OmniMockSystem} from "../harness/OmniMockSystem.sol";
import {
    HubParams,
    Order,
    OrderStatus,
    Quote,
    SourceStatus,
    Tier
} from "../../src/types/TandemTypes.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §15.2 InstantFlow. H1, H1', H1c, H4, H4x, H4y.
contract InstantFlow is HubWorld {
    uint256 internal constant AMOUNT = 100e6;
    uint256 internal constant AMOUNT_OUT = 99_760_000;
    uint256 internal constant RETURN_OUT = 99_950_000;

    function _params() internal override returns (HubParams memory params_) {
        params_ = TandemDefaults.hubParams();
        params_.instantCap = uint128(AMOUNT);
    }

    function test_H1_H1c_fillCallbackPayload() public {
        uint64 deadline = _deadline();
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, AMOUNT, 100, deadline);
        _react(_pull(BASE_SEPOLIA, ITandemSpoke.OrderOpened.selector));

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.FillPending), "H1c");
        assertEq(uint8(order.tier), uint8(Tier.Instant), "tier");
        assertEq(order.attempts, 1);
        assertTrue(order.reservationActive);
        assertEq(uint256(order.feeBps), 24);
        assertEq(order.amountOut, AMOUNT_OUT);
        assertEq(order.amount, AMOUNT);
        assertEq(order.sender, alice);
        assertEq(order.recipient, bob);
        assertEq(order.deadline, deadline);
        assertEq(uint256(order.srcChainId), BASE_SEPOLIA);
        assertEq(uint256(order.dstChainId), UNI_SEPOLIA);
        assertEq(order.openedAtMs, uint64(block.timestamp) * 1000);
        assertEq(order.acceptedAt, uint64(block.timestamp));
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, AMOUNT);
        assertEq(tandemHub.chainLedger(UNI_SEPOLIA).reserved, AMOUNT_OUT);

        OmniMockSystem.Callback[] memory pending = _takePending();
        assertEq(pending.length, 1);
        assertEq(pending[0].requester, address(tandemHub));
        assertEq(pending[0].chainId, UNI_SEPOLIA);
        assertEq(pending[0].recipient, address(spokeUni));
        assertEq(
            pending[0].payload,
            abi.encodeCall(ITandemSpoke.fill, (address(0), id, bob, AMOUNT_OUT, deadline))
        );
    }

    function test_bothDirections_ledgerFeeAccrualAndTimeline() public {
        Quote memory forward = tandemHub.quote(BASE_SEPOLIA, UNI_SEPOLIA, AMOUNT);
        assertEq(uint256(forward.feeBps), 24, "worked fee");
        assertEq(forward.amountOut, AMOUNT_OUT, "worked out");
        assertEq(uint8(forward.tier), uint8(Tier.Instant));
        assertTrue(forward.fillableNow);

        uint64 deadline = _deadline();
        uint256 aliceBase = baseToken.balanceOf(alice);
        bytes32 first = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, AMOUNT, 100, deadline);
        _pump();
        _assertFilled(first, BASE_SEPOLIA, UNI_SEPOLIA, AMOUNT, AMOUNT_OUT, 24, deadline);

        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).poolBalance, SEED + AMOUNT);
        assertEq(tandemHub.chainLedger(UNI_SEPOLIA).poolBalance, SEED - AMOUNT_OUT);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, 0);
        assertEq(tandemHub.chainLedger(UNI_SEPOLIA).reserved, 0);
        assertEq(tandemHub.totalAssets(), SEED * 2 + 240_000, "fee accrual");
        assertEq(uniToken.balanceOf(bob), AMOUNT_OUT);
        assertEq(baseToken.balanceOf(alice), aliceBase - AMOUNT);
        assertEq(uint8(_sourceStatus(spokeBase, first)), uint8(SourceStatus.Settled), "settle");
        assertEq(tandemHub.activeOrderCount(), 0);

        Quote memory back = tandemHub.quote(UNI_SEPOLIA, BASE_SEPOLIA, AMOUNT);
        assertEq(uint256(back.feeBps), 5, "return fee");
        assertEq(back.amountOut, RETURN_OUT, "return out");

        uint256 aliceUni = uniToken.balanceOf(alice);
        bytes32 second = userBridge(UNI_SEPOLIA, alice, BASE_SEPOLIA, bob, AMOUNT, 100, deadline);
        _pump();
        _assertFilled(second, UNI_SEPOLIA, BASE_SEPOLIA, AMOUNT, RETURN_OUT, 5, deadline);

        assertEq(tandemHub.chainLedger(UNI_SEPOLIA).poolBalance, SEED - AMOUNT_OUT + AMOUNT);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).poolBalance, SEED + AMOUNT - RETURN_OUT);
        assertEq(tandemHub.totalAssets(), SEED * 2 + 240_000 + 50_000, "both fees");
        assertEq(baseToken.balanceOf(bob), RETURN_OUT);
        assertEq(uniToken.balanceOf(alice), aliceUni - AMOUNT);
        assertEq(
            uint8(_sourceStatus(spokeUni, second)), uint8(SourceStatus.Settled), "return settle"
        );
    }

    function test_H1prime_duplicateOrderOpenedIgnored() public {
        dropFill = true;
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, AMOUNT, 100, _deadline());
        pump(fifo(), drop());
        dropFill = false;

        uint256 escrow = tandemHub.chainLedger(BASE_SEPOLIA).escrow;
        _react(
            _openedRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                id,
                alice,
                UNI_SEPOLIA,
                bob,
                AMOUNT * 2,
                100,
                _deadline()
            )
        );

        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.FillPending), "H1'");
        assertEq(order.amount, AMOUNT);
        assertEq(order.amountOut, AMOUNT_OUT);
        assertEq(order.attempts, 1);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).escrow, escrow);
        assertEq(_takePending().length, 0);
    }

    function test_H4x_duplicateOrderFilledIgnored() public {
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, AMOUNT, 100, _deadline());
        _pump();
        Order memory filled = _order(id);
        assertEq(uint8(filled.status), uint8(OrderStatus.Filled), "filled");

        uint256 basePool = tandemHub.chainLedger(BASE_SEPOLIA).poolBalance;
        uint256 uniPool = tandemHub.chainLedger(UNI_SEPOLIA).poolBalance;
        _react(
            _filledRecord(
                UNI_SEPOLIA, address(spokeUni), id, bob, AMOUNT_OUT, filled.filledAtMs + 1, uniPool
            )
        );

        Order memory again = _order(id);
        assertEq(uint8(again.status), uint8(OrderStatus.Filled), "H4x");
        assertEq(again.fillTxHash, filled.fillTxHash);
        assertEq(again.filledAtMs, filled.filledAtMs);
        assertEq(again.completedAt, filled.completedAt);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).poolBalance, basePool);
        assertEq(tandemHub.chainLedger(UNI_SEPOLIA).poolBalance, uniPool);
        assertFalse(tandemHub.paused());
        assertEq(uniToken.balanceOf(bob), AMOUNT_OUT);
    }

    function test_H4y_unexpectedFillPausesHub() public {
        bytes32 id = _pauseViaUnexpectedFill();
        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Queued), "unchanged");
        assertEq(order.attempts, 0);
        assertFalse(order.reservationActive);
        assertTrue(tandemHub.paused(), "H4y");
        assertEq(_takePending().length, 0);
    }

    function _assertFilled(
        bytes32 id,
        uint256 src,
        uint256 dst,
        uint256 amount,
        uint256 amountOut,
        uint256 feeBps,
        uint64 deadline
    ) internal view {
        Order memory order = _order(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Filled), "H4");
        assertEq(uint8(order.tier), uint8(Tier.Instant), "tier");
        assertEq(order.attempts, 1);
        assertFalse(order.reservationActive);
        assertEq(uint256(order.feeBps), feeBps, "fee");
        assertEq(order.amountOut, amountOut, "out");
        assertEq(order.amount, amount);
        assertEq(order.sender, alice);
        assertEq(order.recipient, bob);
        assertEq(order.deadline, deadline);
        assertEq(uint256(order.srcChainId), src);
        assertEq(uint256(order.dstChainId), dst);
        assertEq(order.openedAtMs, uint64(block.timestamp) * 1000, "openedAtMs");
        assertEq(order.acceptedAt, uint64(block.timestamp), "acceptedAt");
        assertEq(order.filledAtMs, uint64(block.timestamp) * 1000, "filledAtMs");
        assertEq(order.completedAt, uint64(block.timestamp), "completedAt");
        assertGt(order.openTxHash, 0, "openTx");
        assertGt(order.fillTxHash, 0, "fillTx");
        assertTrue(order.openTxHash != order.fillTxHash, "txs differ");
    }
}
