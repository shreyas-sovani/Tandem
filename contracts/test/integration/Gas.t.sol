// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {console2} from "forge-std/console2.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {DestStatus, OrderStatus} from "../../src/types/TandemTypes.sol";
import {OmniMockSystem} from "../harness/OmniMockSystem.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §11.6 budgets. ADR-025: a fill reaction drains one queued order, not three.
contract Gas is HubWorld {
    uint256 internal constant REACT_BUDGET = 600_000;
    uint256 internal constant FILL_BUDGET = 120_000;
    uint256 internal constant BRIDGE_BUDGET = 150_000;

    function test_bridgeAtMost150k() public {
        uint64 deadline = _deadline();
        onChain(BASE_SEPOLIA);
        vm.prank(alice);
        baseToken.approve(address(spokeBase), type(uint256).max);

        vm.prank(alice);
        uint256 before = gasleft();
        spokeBase.bridge(UNI_SEPOLIA, bob, 10e6, 100, deadline);
        uint256 caller = before - gasleft();
        uint256 callee = vm.lastCallGas().gasTotalUsed;

        console2.log("bridge gasTotalUsed", callee);
        console2.log("bridge callerDelta", caller);
        assertLe(callee, BRIDGE_BUDGET);
        assertLe(caller, BRIDGE_BUDGET);
    }

    function test_fillAtMost120k() public {
        uint64 deadline = _deadline();
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, deadline);
        _react(_pull(BASE_SEPOLIA, ITandemSpoke.OrderOpened.selector));

        OmniMockSystem.Callback[] memory pending = _takePending();
        assertEq(pending.length, 1, "fill callback");
        (, bytes32 payloadId, address recipient, uint256 amountOut, uint64 payloadDeadline) =
            abi.decode(_args(pending[0].payload), (address, bytes32, address, uint256, uint64));
        assertEq(payloadId, id);

        onChain(UNI_SEPOLIA);
        vm.prank(address(uniProxy));
        uint256 before = gasleft();
        spokeUni.fill(address(tandemHub), payloadId, recipient, amountOut, payloadDeadline);
        uint256 caller = before - gasleft();
        uint256 callee = vm.lastCallGas().gasTotalUsed;

        console2.log("fill gasTotalUsed", callee);
        console2.log("fill callerDelta", caller);
        assertEq(uint8(_destStatus(spokeUni, id)), uint8(DestStatus.Filled));
        assertLe(callee, FILL_BUDGET);
        assertLe(caller, FILL_BUDGET);
    }

    function test_reactOrderOpened_instantFillable() public {
        (uint256 callee, uint256 caller) = _openInstant(10e6);
        console2.log("react(OrderOpened) instant gasTotalUsed", callee);
        console2.log("react(OrderOpened) instant callerDelta", caller);
        assertLe(callee, REACT_BUDGET);
        assertLe(caller, REACT_BUDGET);
    }

    /// @dev ADR-025. `react(OrderFilled)` releases one queued fill under the default drain bound.
    function test_reactOrderFilled_drainsOne() public {
        (uint256 callee, uint256 caller) = _drainOne();
        console2.log("react(OrderFilled) drain 1 gasTotalUsed", callee);
        console2.log("react(OrderFilled) drain 1 callerDelta", caller);
        assertLe(callee, REACT_BUDGET);
        assertLe(caller, REACT_BUDGET);
    }

    function test_worstCaseReact() public {
        uint256 snap = vm.snapshotState();
        uint256 bestCallee;
        uint256 bestCaller;
        string memory bestName;

        (uint256 callee, uint256 caller) = _openInstant(10e6);
        _log("react(OrderOpened) instant fillable", callee, caller);
        _restore(snap);
        (bestCallee, bestCaller, bestName) = _keep(
            bestCallee, bestCaller, bestName, "react(OrderOpened) instant fillable", callee, caller
        );

        (callee, caller) = _openVerified();
        _log("react(OrderOpened) verified", callee, caller);
        _restore(snap);
        (bestCallee, bestCaller, bestName) =
            _keep(bestCallee, bestCaller, bestName, "react(OrderOpened) verified", callee, caller);

        (callee, caller) = _openFeeRefund();
        _log("react(OrderOpened) fee refund", callee, caller);
        _restore(snap);
        (bestCallee, bestCaller, bestName) = _keep(
            bestCallee, bestCaller, bestName, "react(OrderOpened) fee refund", callee, caller
        );

        (callee, caller) = _plainFilled();
        _log("react(OrderFilled) no queue", callee, caller);
        _restore(snap);
        (bestCallee, bestCaller, bestName) =
            _keep(bestCallee, bestCaller, bestName, "react(OrderFilled) no queue", callee, caller);

        (callee, caller) = _drainOne();
        _log("react(OrderFilled) drain 1", callee, caller);
        _restore(snap);
        (bestCallee, bestCaller, bestName) =
            _keep(bestCallee, bestCaller, bestName, "react(OrderFilled) drain 1", callee, caller);

        (callee, caller) = _liquidityDrainOne();
        _log("react(LiquidityAdded) drain 1", callee, caller);
        _restore(snap);
        (bestCallee, bestCaller, bestName) = _keep(
            bestCallee, bestCaller, bestName, "react(LiquidityAdded) drain 1", callee, caller
        );

        (callee, caller) = _tombstoneDrain();
        _log("react(LiquidityAdded) 16 tombstones + 1 fill", callee, caller);
        _restore(snap);
        (bestCallee, bestCaller, bestName) = _keep(
            bestCallee,
            bestCaller,
            bestName,
            "react(LiquidityAdded) 16 tombstones + 1 fill",
            callee,
            caller
        );

        console2.log("WORST", bestName);
        console2.log("WORST gasTotalUsed", bestCallee);
        console2.log("WORST callerDelta", bestCaller);
        assertLe(bestCallee, REACT_BUDGET);
        assertLe(bestCaller, REACT_BUDGET);
    }

    function _restore(uint256 snap) internal {
        require(vm.revertToState(snap), "snapshot");
        discardRecordedLogs();
    }

    function _openInstant(uint256 amount) internal returns (uint256 callee, uint256 caller) {
        uint64 deadline = _deadline();
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, deadline);
        (callee, caller) = _measure(_pull(BASE_SEPOLIA, ITandemSpoke.OrderOpened.selector));
        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending), "instant");
    }

    function _openVerified() internal returns (uint256 callee, uint256 caller) {
        uint64 deadline = _deadline();
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 26e6, 100, deadline);
        (callee, caller) = _measure(_pull(BASE_SEPOLIA, ITandemSpoke.OrderOpened.selector));
        assertEq(uint8(_status(id)), uint8(OrderStatus.AwaitingConfirm), "verified");
    }

    function _openFeeRefund() internal returns (uint256 callee, uint256 caller) {
        uint64 deadline = _deadline();
        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 0, deadline);
        (callee, caller) = _measure(_pull(BASE_SEPOLIA, ITandemSpoke.OrderOpened.selector));
        assertEq(uint8(_status(id)), uint8(OrderStatus.RefundPending), "fee");
    }

    function _plainFilled() internal returns (uint256 callee, uint256 caller) {
        uint64 deadline = _deadline();
        bytes32 id = userBridge(UNI_SEPOLIA, alice, BASE_SEPOLIA, bob, 10e6, 100, deadline);
        _react(_pull(UNI_SEPOLIA, ITandemSpoke.OrderOpened.selector));
        assertEq(uint8(_status(id)), uint8(OrderStatus.FillPending), "plain pending");
        _deliverAll();
        (callee, caller) = _measure(_pull(BASE_SEPOLIA, ITandemSpoke.OrderFilled.selector));
        assertEq(uint8(_status(id)), uint8(OrderStatus.Filled), "plain filled");
    }

    function _drainOne() internal returns (uint256 callee, uint256 caller) {
        _drainUniUntil(25e6);
        uint64 deadline = _deadline();
        bytes32 queued = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 25e6, 100, deadline);
        _pump();
        assertEq(uint8(_status(queued)), uint8(OrderStatus.Queued), "queued");

        bytes32 back = userBridge(UNI_SEPOLIA, alice, BASE_SEPOLIA, bob, 25e6, 100, deadline);
        _react(_pull(UNI_SEPOLIA, ITandemSpoke.OrderOpened.selector));
        assertEq(uint8(_status(back)), uint8(OrderStatus.FillPending), "return pending");
        _deliverAll();
        (callee, caller) = _measure(_pull(BASE_SEPOLIA, ITandemSpoke.OrderFilled.selector));
        assertEq(uint8(_status(back)), uint8(OrderStatus.Filled), "return filled");
        assertEq(uint8(_status(queued)), uint8(OrderStatus.FillPending), "drained one");
    }

    function _liquidityDrainOne() internal returns (uint256 callee, uint256 caller) {
        _drainUniUntil(25e6);
        bytes32 queued = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 25e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(queued)), uint8(OrderStatus.Queued), "queued for deposit");

        bytes32 depositId = lpDeposit(UNI_SEPOLIA, lpUni, 50e6);
        (callee, caller) = _measure(_pull(UNI_SEPOLIA, ITandemSpoke.LiquidityAdded.selector));
        assertTrue(tandemHub.depositCredited(depositId), "credited");
        assertEq(uint8(_status(queued)), uint8(OrderStatus.FillPending), "deposit drained one");
    }

    function _tombstoneDrain() internal returns (uint256 callee, uint256 caller) {
        tandemHub.setRoutePaused(UNI_SEPOLIA, true);
        uint64 long = _deadlineAfter(7 days);
        uint64 short = _deadlineAfter(120);
        bytes32 head = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, long);
        bytes32[] memory buried = new bytes32[](16);
        for (uint256 i; i < buried.length; ++i) {
            buried[i] = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, short);
        }
        bytes32 tail = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, 10e6, 100, long);
        _pump();
        assertEq(uint8(_status(head)), uint8(OrderStatus.Queued), "head");

        warp(uint256(short) + 1);
        for (uint256 i; i < buried.length; ++i) {
            requestRefund(BASE_SEPOLIA, alice, buried[i]);
        }
        _pump();

        tandemHub.setRoutePaused(UNI_SEPOLIA, false);
        _pump();
        assertEq(uint8(_status(head)), uint8(OrderStatus.Filled), "head filled");

        lpDeposit(UNI_SEPOLIA, lpUni, 1e6);
        (callee, caller) = _measure(_pull(UNI_SEPOLIA, ITandemSpoke.LiquidityAdded.selector));
        assertTrue(
            _status(tail) == OrderStatus.FillPending || _status(tail) == OrderStatus.Filled,
            "tail advanced"
        );
    }

    function _drainUniUntil(uint256 amount) internal {
        uint64 deadline = _deadline();
        for (uint256 i; i < 30; ++i) {
            (,, uint256 amountOut) = _quote(BASE_SEPOLIA, UNI_SEPOLIA, amount);
            if (amountOut == 0 || _available(UNI_SEPOLIA) < amountOut) return;
            userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, deadline);
            _pump();
        }
    }

    function _deliverAll() internal {
        OmniMockSystem.Callback[] memory pending = _takePending();
        for (uint256 i; i < pending.length; ++i) {
            _deliver(pending[i].chainId, pending[i].recipient, pending[i].payload);
        }
    }

    function _measure(IReactive.LogRecord memory rec)
        internal
        returns (uint256 callee, uint256 caller)
    {
        onChain(LASNA);
        vm.prank(SYSTEM_ADDRESS);
        uint256 before = gasleft();
        tandemHub.react(rec);
        caller = before - gasleft();
        callee = vm.lastCallGas().gasTotalUsed;
    }

    function _keep(
        uint256 bestCallee,
        uint256 bestCaller,
        string memory bestName,
        string memory name,
        uint256 callee,
        uint256 caller
    ) internal pure returns (uint256, uint256, string memory) {
        if (callee > bestCallee) {
            bestCallee = callee;
            bestName = name;
        }
        if (caller > bestCaller) bestCaller = caller;
        return (bestCallee, bestCaller, bestName);
    }

    function _log(string memory name, uint256 callee, uint256 caller) internal pure {
        console2.log(name);
        console2.log("  gasTotalUsed", callee);
        console2.log("  callerDelta", caller);
        assertLe(callee, REACT_BUDGET, name);
        assertLe(caller, REACT_BUDGET, name);
    }

    function _args(bytes memory payload) internal pure returns (bytes memory args) {
        require(payload.length >= 4, "payload");
        args = new bytes(payload.length - 4);
        for (uint256 i; i < args.length; ++i) {
            args[i] = payload[i + 4];
        }
    }
}
