// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {AbstractPayer} from "@reactive/src/base/AbstractPayer.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {TandemHub} from "../../src/hub/TandemHub.sol";
import {IMsClock} from "../../src/interfaces/IMsClock.sol";
import {ITandemHub} from "../../src/interfaces/ITandemHub.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {TandemSpoke} from "../../src/spoke/TandemSpoke.sol";
import {HubParams} from "../../src/types/TandemTypes.sol";

contract InterfaceConformanceTest is Test {
    function test_spokeEventSignatures() public pure {
        _event(
            ITandemSpoke.OrderOpened.selector,
            "OrderOpened(bytes32,address,uint256,address,uint256,uint16,uint64,uint256,uint64,uint256)"
        );
        _event(ITandemSpoke.OrderConfirmed.selector, "OrderConfirmed(bytes32)");
        _event(ITandemSpoke.OrderConfirmFailed.selector, "OrderConfirmFailed(bytes32)");
        _event(ITandemSpoke.RefundRequested.selector, "RefundRequested(bytes32,address)");
        _event(ITandemSpoke.OrderPoked.selector, "OrderPoked(bytes32,address)");
        _event(
            ITandemSpoke.OrderRefunded.selector, "OrderRefunded(bytes32,address,uint256,uint256)"
        );
        _event(ITandemSpoke.RefundFailed.selector, "RefundFailed(bytes32)");
        _event(
            ITandemSpoke.OrderFilled.selector, "OrderFilled(bytes32,address,uint256,uint64,uint256)"
        );
        _event(ITandemSpoke.FillRejected.selector, "FillRejected(bytes32,uint8,uint256)");
        _event(ITandemSpoke.OrderVoided.selector, "OrderVoided(bytes32,uint8)");
        _event(ITandemSpoke.FillAck.selector, "FillAck(bytes32,uint8,uint256)");
        _event(
            ITandemSpoke.LiquidityAdded.selector, "LiquidityAdded(bytes32,address,uint256,uint256)"
        );
        _event(
            ITandemSpoke.WithdrawalRequested.selector,
            "WithdrawalRequested(bytes32,address,uint256)"
        );
        _event(
            ITandemSpoke.WithdrawalReleased.selector,
            "WithdrawalReleased(bytes32,address,uint256,uint256)"
        );
        _event(ITandemSpoke.WithdrawalFailed.selector, "WithdrawalFailed(bytes32,address,uint256)");
        _event(ITandemSpoke.PausedSet.selector, "PausedSet(bool)");
        _event(ITandemSpoke.BoundsSet.selector, "BoundsSet(uint256,uint256)");
        _event(ITandemSpoke.SupportedDstSet.selector, "SupportedDstSet(uint256,bool)");
        _event(ITandemSpoke.OwnerSet.selector, "OwnerSet(address)");
    }

    function test_hubEventSignatures() public pure {
        _event(
            ITandemHub.OrderAccepted.selector,
            "OrderAccepted(bytes32,uint256,uint256,uint8,uint256,uint256)"
        );
        _event(ITandemHub.ConfirmRequested.selector, "ConfirmRequested(bytes32)");
        _event(ITandemHub.FillRequested.selector, "FillRequested(bytes32,uint256,uint16,uint8)");
        _event(ITandemHub.OrderQueued.selector, "OrderQueued(bytes32,uint256,uint256)");
        _event(ITandemHub.OrderFillObserved.selector, "OrderFillObserved(bytes32,uint256,uint64)");
        _event(ITandemHub.VoidRequested.selector, "VoidRequested(bytes32,uint8)");
        _event(ITandemHub.RefundIssued.selector, "RefundIssued(bytes32,uint8)");
        _event(ITandemHub.OrderRefundObserved.selector, "OrderRefundObserved(bytes32,uint256)");
        _event(ITandemHub.OrderOrphaned.selector, "OrderOrphaned(bytes32)");
        _event(
            ITandemHub.LiquidityCredited.selector,
            "LiquidityCredited(address,uint256,uint256,uint256)"
        );
        _event(
            ITandemHub.WithdrawalApproved.selector,
            "WithdrawalApproved(bytes32,address,uint256,uint256,uint256)"
        );
        _event(ITandemHub.WithdrawalDenied.selector, "WithdrawalDenied(bytes32,address,uint8)");
        _event(ITandemHub.WithdrawalObserved.selector, "WithdrawalObserved(bytes32,uint256)");
        _event(ITandemHub.DriftObserved.selector, "DriftObserved(uint256,uint256,uint256)");
        _event(ITandemHub.RoutePaused.selector, "RoutePaused(uint256,bool,uint8)");
        _event(ITandemHub.HubPausedSet.selector, "HubPausedSet(bool)");
        _event(ITandemHub.CronSubscription.selector, "CronSubscription(bool)");
        _event(ITandemHub.InvariantAlarm.selector, "InvariantAlarm(bytes32,uint8)");
        _event(ITandemHub.SpokeRegistered.selector, "SpokeRegistered(uint256,address,uint16)");
        _event(ITandemHub.SpokeDeactivated.selector, "SpokeDeactivated(uint256)");
        _event(ITandemHub.RegistryLockedSet.selector, "RegistryLockedSet()");
        _event(ITandemHub.ParamsSet.selector, "ParamsSet()");
        _event(ITandemHub.OwnerSet.selector, "OwnerSet(address)");
    }

    /// @dev Callback payloads from PRD §10.3. The first argument is the hub address the proxy overwrites.
    function test_callbackSelectors() public pure {
        _fn(ITandemSpoke.fill.selector, "fill(address,bytes32,address,uint256,uint64)");
        _fn(ITandemSpoke.voidOrder.selector, "voidOrder(address,bytes32,uint8)");
        _fn(ITandemSpoke.confirmOrder.selector, "confirmOrder(address,bytes32)");
        _fn(ITandemSpoke.refund.selector, "refund(address,bytes32,uint8)");
        _fn(ITandemSpoke.settle.selector, "settle(address,bytes32)");
        _fn(
            ITandemSpoke.releaseWithdrawal.selector,
            "releaseWithdrawal(address,bytes32,address,uint256)"
        );
    }

    function test_msClockSelector() public pure {
        assertEq(IMsClock.timestampMs.selector, bytes4(keccak256("timestampMs()")));
        assertEq(IMsClock.timestampMs.selector, bytes4(hex"5745a677"));
    }

    function test_defaultsMatchPrd() public pure {
        HubParams memory params_ = TandemDefaults.hubParams();
        assertEq(params_.minOrder, 1e6);
        assertEq(params_.maxOrder, 200e6);
        assertEq(params_.instantCap, 25e6);
        assertEq(params_.flatFee, 0);
        assertEq(params_.baseFeeBps, 5);
        assertEq(params_.imbalanceSlopeBps, 95);
        assertEq(params_.rebateBps, 5);
        assertEq(params_.minFeeBps, 0);
        assertEq(params_.maxFeeBpsCap, 100);
        assertEq(params_.minDeadlineBuffer, 60);
        assertEq(params_.retryAfter, 30);
        assertEq(params_.maxDrainPerReact, 1);
        assertEq(params_.cronSweepBatch, 5);
        assertEq(params_.gasFill, 350_000);
        assertEq(params_.gasVoid, 250_000);
        assertEq(params_.gasConfirm, 250_000);
        assertEq(params_.gasRefund, 300_000);
        assertEq(params_.gasRelease, 300_000);
        assertEq(params_.gasSettle, 150_000);
        assertEq(TandemDefaults.SPOKE_MIN_ORDER, 1e6);
        assertEq(TandemDefaults.SPOKE_MAX_ORDER, 200e6);
        assertEq(TandemDefaults.SPOKE_MIN_DEADLINE_BUFFER, 120);
        assertEq(TandemDefaults.SPOKE_POKE_COOLDOWN, 30);
        assertEq(TandemDefaults.FAUCET_AMOUNT, 100e6);
        assertEq(TandemDefaults.FAUCET_COOLDOWN, 1 hours);
        assertLt(params_.minDeadlineBuffer, TandemDefaults.SPOKE_MIN_DEADLINE_BUFFER);
    }

    function test_stubsRevertNotImplemented() public {
        TandemSpoke spoke = new TandemSpoke(
            IPayable(payable(address(0xBEEF))),
            address(0xCAFE),
            IERC20(address(0xA11CE)),
            address(0),
            TandemDefaults.SPOKE_MIN_ORDER,
            TandemDefaults.SPOKE_MAX_ORDER,
            address(this)
        );
        vm.expectRevert(ITandemSpoke.UnsupportedDestination.selector);
        spoke.bridge(1301, address(1), 1e6, 100, uint64(block.timestamp + 1 days));
        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), address(0xBEEF)
            )
        );
        spoke.fill(address(0xCAFE), bytes32(0), address(1), 1, uint64(block.timestamp + 1 days));
        vm.expectRevert(TandemSpoke.NotImplemented.selector);
        spoke.releaseWithdrawal(address(0xCAFE), bytes32(0), address(1), 1);

        TandemHub hub = new TandemHub(address(this), TandemDefaults.hubParams());
        hub.quote(84532, 1301, 1e6);
        vm.expectRevert(TandemHub.NotImplemented.selector);
        hub.lockRegistry();
        assertEq(hub.owner(), address(this));
        assertEq(spoke.owner(), address(this));
        assertEq(spoke.minDeadlineBuffer(), 120);
        assertEq(spoke.pokeCooldown(), 30);
    }

    function _event(bytes32 selector, string memory signature) internal pure {
        assertEq(selector, keccak256(bytes(signature)), signature);
    }

    function _fn(bytes4 selector, string memory signature) internal pure {
        assertEq(selector, bytes4(keccak256(bytes(signature))), signature);
    }
}
