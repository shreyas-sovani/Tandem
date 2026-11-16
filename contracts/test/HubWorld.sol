// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Vm.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {TandemDefaults} from "../src/config/TandemDefaults.sol";
import {TandemHub} from "../src/hub/TandemHub.sol";
import {ITandemSpoke} from "../src/interfaces/ITandemSpoke.sol";
import {FeeMath} from "../src/libraries/FeeMath.sol";
import {TandemSpoke} from "../src/spoke/TandemSpoke.sol";
import {
    DestStatus,
    HubParams,
    Order,
    OrderStatus,
    Reason,
    SourceStatus,
    TandemTypes
} from "../src/types/TandemTypes.sol";
import {MockCallbackProxy} from "./harness/MockCallbackProxy.sol";
import {OmniMockSystem} from "./harness/OmniMockSystem.sol";
import {TandemHarness} from "./harness/TandemHarness.sol";
import {MockToken} from "./harness/mocks/MockToken.sol";

/// @notice Shared Lasna hub and two-spoke world for the QA-1 suites.
/// @dev Spec behavior lives in the child tests. This base only wires the harness.
abstract contract HubWorld is TandemHarness {
    uint256 internal constant SEED = 500e6;
    uint256 internal constant USER_FUNDS = 1_000_000e6;

    TandemHub public tandemHub;
    TandemSpoke public spokeBase;
    TandemSpoke public spokeUni;

    address public alice;
    address public bob;
    address public lpBase;
    address public lpUni;
    bytes32 public baseDepositId;
    bytes32 public uniDepositId;

    bool internal dropFill;
    bool internal dropSettle;
    bool internal dropRefund;
    bool internal dropConfirm;
    bool internal dropVoid;
    bool internal dropOrderOpened;
    bool internal dropOrderFilled;
    bool internal dropOrderRefunded;
    bool internal dropOrderVoided;
    bool internal dropFillRejected;

    uint256 internal logSeq;

    function setUp() public virtual override {
        super.setUp();
        warp(1_700_000_000);
        maxSteps = 64;

        tandemHub = new TandemHub(address(this), _params());
        spokeBase = new TandemSpoke(
            IPayable(payable(address(baseProxy))),
            address(tandemHub),
            baseToken,
            address(clock),
            TandemDefaults.SPOKE_MIN_ORDER,
            TandemDefaults.SPOKE_MAX_ORDER,
            address(this)
        );
        spokeUni = new TandemSpoke(
            IPayable(payable(address(uniProxy))),
            address(tandemHub),
            uniToken,
            address(clock),
            TandemDefaults.SPOKE_MIN_ORDER,
            TandemDefaults.SPOKE_MAX_ORDER,
            address(this)
        );
        _wireSubjects(address(tandemHub), address(spokeBase), address(spokeUni));

        vm.label(address(tandemHub), "TandemHub");
        vm.label(address(spokeBase), "spokeBase");
        vm.label(address(spokeUni), "spokeUni");

        tandemHub.registerSpoke(BASE_SEPOLIA, address(spokeBase), _weight(BASE_SEPOLIA));
        tandemHub.registerSpoke(UNI_SEPOLIA, address(spokeUni), _weight(UNI_SEPOLIA));

        onChain(BASE_SEPOLIA);
        spokeBase.setSupportedDst(UNI_SEPOLIA, true);
        onChain(UNI_SEPOLIA);
        spokeUni.setSupportedDst(BASE_SEPOLIA, true);

        alice = makeAddr("alice");
        bob = makeAddr("bob");
        lpBase = makeAddr("lpBase");
        lpUni = makeAddr("lpUni");
        vm.label(alice, "alice");
        vm.label(bob, "bob");
        vm.label(lpBase, "lpBase");
        vm.label(lpUni, "lpUni");

        baseToken.mint(alice, USER_FUNDS);
        uniToken.mint(alice, USER_FUNDS);

        uint256 baseLiq = _liquidity(BASE_SEPOLIA);
        uint256 uniLiq = _liquidity(UNI_SEPOLIA);
        if (baseLiq != 0) baseDepositId = lpDeposit(BASE_SEPOLIA, lpBase, baseLiq);
        if (uniLiq != 0) uniDepositId = lpDeposit(UNI_SEPOLIA, lpUni, uniLiq);
        onChain(LASNA);
        pump(fifo(), fifo());
    }

    function _params() internal virtual returns (HubParams memory) {
        return TandemDefaults.hubParams();
    }

    function _weight(uint256) internal virtual returns (uint16) {
        return 5000;
    }

    function _liquidity(uint256) internal virtual returns (uint256) {
        return SEED;
    }

    function _deadline() internal view returns (uint64) {
        return uint64(block.timestamp + 1 days);
    }

    function _deadlineAfter(uint256 delaySeconds) internal view returns (uint64) {
        return uint64(block.timestamp + delaySeconds);
    }

    function _pump() internal {
        pump(fifo(), fifo());
    }

    function _spoke(uint256 chainId) internal view returns (TandemSpoke) {
        if (chainId == BASE_SEPOLIA) return spokeBase;
        if (chainId == UNI_SEPOLIA) return spokeUni;
        revert("spoke");
    }

    function _token(uint256 chainId) internal view returns (MockToken) {
        if (chainId == BASE_SEPOLIA) return baseToken;
        if (chainId == UNI_SEPOLIA) return uniToken;
        revert("token");
    }

    function _status(bytes32 id) internal view returns (OrderStatus) {
        return tandemHub.getOrder(id).status;
    }

    function _order(bytes32 id) internal view returns (Order memory) {
        return tandemHub.getOrder(id);
    }

    function _sourceStatus(TandemSpoke spoke, bytes32 id)
        internal
        view
        returns (SourceStatus status)
    {
        (,, status,,,) = spoke.sourceOrders(id);
    }

    function _destStatus(TandemSpoke spoke, bytes32 id) internal view returns (DestStatus status) {
        (status,) = spoke.destFills(id);
    }

    function _quote(uint256 src, uint256 dst, uint256 amount)
        internal
        view
        returns (uint16 feeBps, uint256 fee, uint256 amountOut)
    {
        (feeBps, fee, amountOut) = FeeMath.quoteFee(
            amount,
            tandemHub.totalAssets(),
            tandemHub.chainLedger(src).weightBps,
            tandemHub.chainLedger(dst).weightBps,
            _available(src),
            _available(dst),
            tandemHub.params()
        );
    }

    function _available(uint256 chainId) internal view returns (uint256) {
        return tandemHub.chainLedger(chainId).poolBalance - tandemHub.chainLedger(chainId).reserved;
    }

    function userBridge(
        uint256 srcChainId,
        address sender,
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) internal override returns (bytes32 id) {
        TandemSpoke spoke = _spoke(srcChainId);
        MockToken token = _token(srcChainId);
        onChain(srcChainId);
        if (token.balanceOf(sender) < amount) token.mint(sender, amount);
        vm.startPrank(sender);
        if (token.allowance(sender, address(spoke)) < amount) {
            token.approve(address(spoke), type(uint256).max);
        }
        id = spoke.bridge(dstChainId, recipient, amount, maxFeeBps, deadline);
        vm.stopPrank();
    }

    function lpDeposit(uint256 chainId, address lp, uint256 amount)
        internal
        override
        returns (bytes32 depositId)
    {
        TandemSpoke spoke = _spoke(chainId);
        MockToken token = _token(chainId);
        onChain(chainId);
        token.mint(lp, amount);
        vm.startPrank(lp);
        token.approve(address(spoke), type(uint256).max);
        depositId = spoke.addLiquidity(amount);
        vm.stopPrank();
    }

    function requestRefund(uint256 chainId, address caller, bytes32 orderId) internal override {
        onChain(chainId);
        vm.prank(caller);
        _spoke(chainId).requestRefund(orderId);
    }

    function poke(uint256 chainId, address caller, bytes32 orderId) internal override {
        onChain(chainId);
        vm.prank(caller);
        _spoke(chainId).poke(orderId);
    }

    function expectOrderStatus(bytes32 id, OrderStatus status) internal view override {
        assertEq(uint8(_status(id)), uint8(status));
    }

    function _dropCallback(uint256, address, bytes memory payload)
        internal
        view
        override
        returns (bool)
    {
        bytes4 sel = _selector(payload);
        if (dropFill && sel == ITandemSpoke.fill.selector) return true;
        if (dropSettle && sel == ITandemSpoke.settle.selector) return true;
        if (dropRefund && sel == ITandemSpoke.refund.selector) return true;
        if (dropConfirm && sel == ITandemSpoke.confirmOrder.selector) return true;
        if (dropVoid && sel == ITandemSpoke.voidOrder.selector) return true;
        return false;
    }

    function _dropEvent(uint256, address, bytes32[] memory topics, bytes memory)
        internal
        view
        override
        returns (bool)
    {
        if (topics.length == 0) return false;
        if (dropOrderOpened && topics[0] == ITandemSpoke.OrderOpened.selector) return true;
        if (dropOrderFilled && topics[0] == ITandemSpoke.OrderFilled.selector) return true;
        if (dropOrderRefunded && topics[0] == ITandemSpoke.OrderRefunded.selector) return true;
        if (dropOrderVoided && topics[0] == ITandemSpoke.OrderVoided.selector) return true;
        if (dropFillRejected && topics[0] == ITandemSpoke.FillRejected.selector) return true;
        return false;
    }

    function _react(IReactive.LogRecord memory rec) internal {
        onChain(LASNA);
        vm.prank(SYSTEM_ADDRESS);
        tandemHub.react(rec);
    }

    function _reactOn(TandemHub target, IReactive.LogRecord memory rec) internal {
        onChain(LASNA);
        vm.prank(SYSTEM_ADDRESS);
        target.react(rec);
    }

    function _reactCron() internal {
        IReactive.LogRecord memory rec;
        rec.chainId = LASNA;
        rec.contractAddress = TandemTypes.CRON_SOURCE;
        rec.topic0 = TandemTypes.CRON100_TOPIC_0;
        rec.opCode = 1;
        rec.blockNumber = ++logSeq;
        rec.txHash = logSeq;
        rec.blockHash = logSeq;
        _react(rec);
    }

    function _deliver(uint256 chainId, address recipient, bytes memory payload) internal {
        onChain(chainId);
        proxyOf[chainId].deliver(
            MockCallbackProxy.Callback({
                requester: address(tandemHub),
                version: ISystemContract.CallbackVersion.V_1_0,
                chainId: chainId,
                recipient: recipient,
                gasLimit: 400_000,
                payload: payload
            })
        );
    }

    function _takePending() internal returns (OmniMockSystem.Callback[] memory) {
        return system.takePending();
    }

    function _fromLog(uint256 chainId, Vm.Log memory log, uint256 txHash)
        internal
        returns (IReactive.LogRecord memory rec)
    {
        rec.chainId = chainId;
        rec.contractAddress = log.emitter;
        uint256 n = log.topics.length;
        rec.opCode = n;
        if (n > 0) rec.topic0 = uint256(log.topics[0]);
        if (n > 1) rec.topic1 = uint256(log.topics[1]);
        if (n > 2) rec.topic2 = uint256(log.topics[2]);
        if (n > 3) rec.topic3 = uint256(log.topics[3]);
        rec.data = log.data;
        rec.blockNumber = ++logSeq;
        rec.logIndex = logSeq;
        rec.txHash = txHash == 0 ? logSeq : txHash;
        rec.blockHash = rec.txHash;
    }

    function _pull(uint256 chainId, bytes32 topic0)
        internal
        returns (IReactive.LogRecord memory rec)
    {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        vm.recordLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length == 0 || logs[i].topics[0] != topic0) continue;
            return _fromLog(
                chainId,
                logs[i],
                uint256(logs[i].topics.length > 1 ? logs[i].topics[1] : bytes32(0))
            );
        }
        revert("missing log");
    }

    function _idRecord(uint256 chainId, address emitter, bytes32 topic0, bytes32 id, uint256 topic2)
        internal
        returns (IReactive.LogRecord memory rec)
    {
        rec.chainId = chainId;
        rec.contractAddress = emitter;
        rec.topic0 = uint256(topic0);
        rec.topic1 = uint256(id);
        rec.opCode = 2;
        if (topic2 != 0) {
            rec.topic2 = topic2;
            rec.opCode = 3;
        }
        rec.blockNumber = ++logSeq;
        rec.logIndex = logSeq;
        rec.txHash = logSeq;
        rec.blockHash = logSeq;
    }

    function _dataRecord(
        uint256 chainId,
        address emitter,
        bytes32 topic0,
        bytes32 id,
        uint256 topic2,
        bytes memory data
    ) internal returns (IReactive.LogRecord memory rec) {
        rec = _idRecord(chainId, emitter, topic0, id, topic2);
        rec.data = data;
    }

    function _openedRecord(
        uint256 src,
        address spoke,
        bytes32 id,
        address sender,
        uint256 dst,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) internal returns (IReactive.LogRecord memory rec) {
        rec.chainId = src;
        rec.contractAddress = spoke;
        rec.topic0 = uint256(ITandemSpoke.OrderOpened.selector);
        rec.topic1 = uint256(id);
        rec.topic2 = uint256(uint160(sender));
        rec.topic3 = dst;
        rec.data = abi.encode(
            recipient,
            amount,
            maxFeeBps,
            deadline,
            uint256(1),
            uint64(block.timestamp) * 1000,
            amount
        );
        rec.opCode = 4;
        rec.blockNumber = ++logSeq;
        rec.logIndex = logSeq;
        rec.txHash = uint256(id) == 0 ? logSeq : uint256(id);
        rec.blockHash = rec.txHash;
    }

    function _filledRecord(
        uint256 chainId,
        address spoke,
        bytes32 id,
        address recipient,
        uint256 amountOut,
        uint64 filledAtMs,
        uint256 spokeBalance
    ) internal returns (IReactive.LogRecord memory rec) {
        rec = _dataRecord(
            chainId,
            spoke,
            ITandemSpoke.OrderFilled.selector,
            id,
            uint256(uint160(recipient)),
            abi.encode(amountOut, filledAtMs, spokeBalance)
        );
    }

    function _setTokenBalance(MockToken token, address account, uint256 value) internal {
        bytes32 slot = keccak256(abi.encode(account, uint256(1)));
        vm.store(address(token), slot, bytes32(value));
    }

    function _selector(bytes memory payload) internal pure returns (bytes4 sel) {
        if (payload.length < 4) return bytes4(0);
        assembly ("memory-safe") {
            sel := mload(add(payload, 32))
        }
    }

    function _pauseViaUnexpectedFill() internal returns (bytes32 queuedId) {
        address dry = makeAddr("drySpoke");
        tandemHub.registerSpoke(10, dry, 0);
        onChain(BASE_SEPOLIA);
        spokeBase.setSupportedDst(10, true);
        queuedId = userBridge(BASE_SEPOLIA, alice, 10, bob, 10e6, 100, _deadline());
        _pump();
        assertEq(uint8(_status(queuedId)), uint8(OrderStatus.Queued), "alarm setup");
        _react(_filledRecord(10, dry, queuedId, bob, 0, 1, 0));
        assertTrue(tandemHub.paused(), "H4y");
    }
}
