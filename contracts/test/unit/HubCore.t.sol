// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {TandemHub} from "../../src/hub/TandemHub.sol";
import {ITandemHub} from "../../src/interfaces/ITandemHub.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {HubParams, Order, OrderStatus, Tier} from "../../src/types/TandemTypes.sol";
import {OmniMockSystem} from "../harness/OmniMockSystem.sol";

/// @dev Emits the spoke events the hub routes. No custody and no callbacks.
contract TinySpoke {
    function emitOpened(
        bytes32 orderId,
        address sender,
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline,
        uint256 senderNonce,
        uint64 openedAtMs,
        uint256 spokeBalance
    ) external {
        emit ITandemSpoke.OrderOpened(
            orderId,
            sender,
            dstChainId,
            recipient,
            amount,
            maxFeeBps,
            deadline,
            senderNonce,
            openedAtMs,
            spokeBalance
        );
    }

    function emitFilled(
        bytes32 orderId,
        address recipient,
        uint256 amountOut,
        uint64 filledAtMs,
        uint256 spokeBalance
    ) external {
        emit ITandemSpoke.OrderFilled(orderId, recipient, amountOut, filledAtMs, spokeBalance);
    }

    function emitLiquidity(bytes32 depositId, address lp, uint256 amount, uint256 spokeBalance)
        external
    {
        emit ITandemSpoke.LiquidityAdded(depositId, lp, amount, spokeBalance);
    }
}

contract HubCore is Test {
    uint256 internal constant LASNA = 5318007;
    uint256 internal constant BASE = 84532;
    uint256 internal constant UNI = 1301;
    address internal constant SYSTEM_ADDRESS = 0x8888888888888888888888888888888888888888;

    uint256 internal constant SEED = 500e6;
    uint256 internal constant AMOUNT = 100e6;
    uint256 internal constant AMOUNT_OUT = 99_760_000;
    uint16 internal constant FEE_BPS = 24;
    uint16 internal constant MAX_FEE_BPS = 100;

    TandemHub internal hub;
    OmniMockSystem internal system;
    TinySpoke internal baseSpoke;
    TinySpoke internal uniSpoke;
    address internal user;
    address internal recipient;
    address internal lp;
    uint64 internal deadline;
    mapping(uint256 chainId => uint256 nextBlock) internal _nextBlock;

    function setUp() public {
        vm.chainId(LASNA);
        vm.warp(1_700_000_000);
        deadline = uint64(block.timestamp + 1 days);

        OmniMockSystem deployed = new OmniMockSystem();
        vm.etch(SYSTEM_ADDRESS, address(deployed).code);
        system = OmniMockSystem(payable(SYSTEM_ADDRESS));
        vm.label(SYSTEM_ADDRESS, "OmniMockSystem");

        HubParams memory params_ = TandemDefaults.hubParams();
        // The FeeMath worked example bridges 100 tUSDC. The default instant cap is 25 tUSDC.
        params_.instantCap = 100e6;
        hub = new TandemHub(address(this), params_);
        vm.label(address(hub), "TandemHub");

        baseSpoke = new TinySpoke();
        uniSpoke = new TinySpoke();
        user = makeAddr("user");
        recipient = makeAddr("recipient");
        lp = makeAddr("lp");

        hub.registerSpoke(BASE, address(baseSpoke), 5000);
        hub.registerSpoke(UNI, address(uniSpoke), 5000);
        _assertWildcard(BASE, address(baseSpoke));
        _assertWildcard(UNI, address(uniSpoke));
        _credit(baseSpoke, BASE, SEED);
        _credit(uniSpoke, UNI, SEED);
    }

    function test_foreignLogDoesNotRevert() public {
        bytes32 id = keccak256("foreign");
        IReactive.LogRecord memory rec = _opened(UNI, id, 11, SEED + AMOUNT);
        rec.chainId = 1;
        rec.contractAddress = makeAddr("foreign");
        _react(rec);

        rec = _opened(UNI, id, 12, SEED + AMOUNT);
        rec.contractAddress = makeAddr("imposter");
        _react(rec);

        assertEq(uint8(hub.getOrder(id).status), uint8(OrderStatus.None));
        assertFalse(hub.paused());
        assertEq(system.takePending().length, 0);
    }

    function test_unknownTopicDoesNotRevert() public {
        IReactive.LogRecord memory rec = _bare(BASE, address(baseSpoke), 0x1234);
        _react(rec);

        rec = _bare(BASE, address(baseSpoke), uint256(ITandemSpoke.OrderConfirmed.selector));
        rec.topic1 = uint256(keccak256("absent"));
        rec.opCode = 2;
        _react(rec);

        assertEq(hub.activeOrderCount(), 0);
        assertFalse(hub.paused());
    }

    function test_orderOpenedWrongOpCodeDoesNotOpen() public {
        bytes32 id = keccak256("bad-opcode");
        IReactive.LogRecord memory rec = _opened(UNI, id, 21, SEED + AMOUNT);
        rec.opCode = 3;
        _react(rec);
        assertEq(uint8(hub.getOrder(id).status), uint8(OrderStatus.None));

        rec.opCode = 4;
        rec.data = hex"1234";
        _react(rec);
        assertEq(uint8(hub.getOrder(id).status), uint8(OrderStatus.None));
        assertEq(system.takePending().length, 0);
    }

    function test_registerSpokeIsOwnerOnlyAndSubscribesWildcard() public {
        _assertWildcard(BASE, address(baseSpoke));
        _assertWildcard(UNI, address(uniSpoke));

        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        hub.registerSpoke(10, makeAddr("x"), 0);

        vm.expectRevert(ITandemHub.UnknownChain.selector);
        hub.registerSpoke(block.chainid, makeAddr("lasna"), 1);

        vm.expectRevert(ITandemHub.UnknownChain.selector);
        hub.registerSpoke(10, address(0), 1);

        vm.expectRevert(ITandemHub.AlreadyRegistered.selector);
        hub.registerSpoke(BASE, address(baseSpoke), 5000);
    }

    function test_orderOpenedRequestsFillWhenLiquid() public {
        bytes32 id = keccak256("instant");
        uint256 txHash = uint256(keccak256("open-tx"));
        IReactive.LogRecord memory rec = _opened(UNI, id, txHash, SEED + AMOUNT);

        vm.expectEmit(true, true, true, true, address(hub));
        emit ITandemHub.OrderAccepted(id, BASE, UNI, uint8(Tier.Instant), AMOUNT, txHash);
        vm.expectEmit(true, false, false, true, address(hub));
        emit ITandemHub.FillRequested(id, AMOUNT_OUT, FEE_BPS, 1);
        _react(rec);

        Order memory order = hub.getOrder(id);
        assertEq(uint8(order.status), uint8(OrderStatus.FillPending));
        assertEq(order.attempts, 1);
        assertTrue(order.reservationActive);
        assertEq(order.feeBps, FEE_BPS);
        assertEq(order.amountOut, AMOUNT_OUT);
        assertEq(order.amount, AMOUNT);
        assertEq(order.sender, user);
        assertEq(order.recipient, recipient);
        assertEq(order.deadline, deadline);
        assertEq(order.openTxHash, txHash);
        assertEq(hub.chainLedger(BASE).escrow, AMOUNT);
        assertEq(hub.chainLedger(UNI).reserved, AMOUNT_OUT);
        assertEq(hub.chainLedger(BASE).poolBalance, SEED);
        assertEq(hub.chainLedger(UNI).poolBalance, SEED);
        assertEq(hub.activeOrderCount(), 1);

        OmniMockSystem.Callback[] memory pending = system.takePending();
        assertEq(pending.length, 1);
        assertEq(pending[0].requester, address(hub));
        assertEq(uint8(pending[0].version), uint8(ISystemContract.CallbackVersion.V_1_0));
        assertEq(pending[0].chainId, UNI);
        assertEq(pending[0].recipient, address(uniSpoke));
        assertEq(pending[0].gasLimit, 350_000);
        assertEq(
            pending[0].payload,
            abi.encodeCall(ITandemSpoke.fill, (address(0), id, recipient, AMOUNT_OUT, deadline))
        );
    }

    function test_duplicateOrderOpenedIsIgnored() public {
        bytes32 id = keccak256("dup");
        IReactive.LogRecord memory rec = _opened(UNI, id, 31, SEED + AMOUNT);
        _react(rec);
        system.takePending();

        vm.recordLogs();
        _react(rec);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(system.takePending().length, 0);

        Order memory order = hub.getOrder(id);
        assertEq(uint8(order.status), uint8(OrderStatus.FillPending));
        assertEq(order.attempts, 1);
        assertEq(order.amountOut, AMOUNT_OUT);
        assertEq(hub.chainLedger(BASE).escrow, AMOUNT);
        assertEq(hub.chainLedger(UNI).reserved, AMOUNT_OUT);
        assertEq(hub.activeOrderCount(), 1);
    }

    function test_orderFilledInFillPendingFinalizes() public {
        bytes32 id = keccak256("finalize");
        _react(_opened(UNI, id, 41, SEED + AMOUNT));
        system.takePending();

        uint256 fillTx = uint256(keccak256("fill-tx"));
        uint64 filledAtMs = 1_700_000_123_000;
        uint256 dstBalance = SEED - AMOUNT_OUT;
        IReactive.LogRecord memory filled =
            _filled(uniSpoke, UNI, id, fillTx, filledAtMs, AMOUNT_OUT, dstBalance);
        vm.expectEmit(true, false, false, true, address(hub));
        emit ITandemHub.OrderFillObserved(id, fillTx, filledAtMs);
        _react(filled);

        Order memory order = hub.getOrder(id);
        assertEq(uint8(order.status), uint8(OrderStatus.Filled));
        assertFalse(order.reservationActive);
        assertEq(order.attempts, 1);
        assertEq(order.fillTxHash, fillTx);
        assertEq(order.filledAtMs, filledAtMs);
        assertEq(order.completedAt, uint64(block.timestamp));
        assertEq(hub.chainLedger(BASE).escrow, 0);
        assertEq(hub.chainLedger(BASE).poolBalance, SEED + AMOUNT);
        assertEq(hub.chainLedger(UNI).poolBalance, dstBalance);
        assertEq(hub.chainLedger(UNI).reserved, 0);
        assertEq(hub.totalAssets(), SEED + AMOUNT + dstBalance);
        assertEq(hub.activeOrderCount(), 0);
        assertFalse(hub.paused());

        OmniMockSystem.Callback[] memory pending = system.takePending();
        assertEq(pending.length, 1);
        assertEq(pending[0].requester, address(hub));
        assertEq(pending[0].chainId, BASE);
        assertEq(pending[0].recipient, address(baseSpoke));
        assertEq(pending[0].gasLimit, 150_000);
        assertEq(pending[0].payload, abi.encodeCall(ITandemSpoke.settle, (address(0), id)));

        uint64 completedAt = order.completedAt;
        vm.warp(block.timestamp + 10);
        _react(_filled(uniSpoke, UNI, id, fillTx + 1, filledAtMs + 1, AMOUNT_OUT, dstBalance));
        Order memory again = hub.getOrder(id);
        assertEq(uint8(again.status), uint8(OrderStatus.Filled));
        assertEq(again.completedAt, completedAt);
        assertEq(again.fillTxHash, fillTx);
        assertEq(hub.chainLedger(BASE).poolBalance, SEED + AMOUNT);
        assertEq(hub.chainLedger(UNI).poolBalance, dstBalance);
        assertEq(system.takePending().length, 0);
        assertFalse(hub.paused());
    }

    function test_unexpectedOrderFilledPausesHub() public {
        TinySpoke dry = new TinySpoke();
        hub.registerSpoke(10, address(dry), 0);

        bytes32 id = keccak256("queued");
        _react(_opened(10, id, 51, SEED + AMOUNT));
        assertEq(system.takePending().length, 0);

        Order memory before = hub.getOrder(id);
        assertEq(uint8(before.status), uint8(OrderStatus.Queued));
        assertEq(before.attempts, 0);
        assertFalse(before.reservationActive);
        assertEq(before.amountOut, 0);
        assertEq(hub.queueLength(10), 1);

        IReactive.LogRecord memory filled = _filled(dry, 10, id, 52, 1, 0, 0);
        vm.expectEmit(true, false, false, true, address(hub));
        emit ITandemHub.InvariantAlarm(id, 1);
        vm.expectEmit(false, false, false, true, address(hub));
        emit ITandemHub.HubPausedSet(true);
        _react(filled);

        Order memory unchanged = hub.getOrder(id);
        assertEq(uint8(unchanged.status), uint8(before.status));
        assertEq(unchanged.amount, before.amount);
        assertEq(unchanged.amountOut, before.amountOut);
        assertEq(unchanged.feeBps, before.feeBps);
        assertEq(unchanged.attempts, before.attempts);
        assertEq(unchanged.sender, before.sender);
        assertEq(unchanged.recipient, before.recipient);
        assertEq(unchanged.deadline, before.deadline);
        assertEq(unchanged.reservationActive, before.reservationActive);
        assertEq(hub.chainLedger(BASE).escrow, before.amount);
        assertEq(hub.queueLength(10), 1);
        assertTrue(hub.paused());
        assertEq(system.takePending().length, 0);
    }

    /// @dev §11.6 target is 250_000. The cap asserted here is 600_000 (H-INV-6).
    function test_reactOrderOpenedGas() public {
        bytes32 id = keccak256("gas-order");
        IReactive.LogRecord memory rec =
            _opened(UNI, id, uint256(keccak256("gas-open")), SEED + AMOUNT);

        vm.prank(SYSTEM_ADDRESS);
        uint256 before = gasleft();
        hub.react(rec);
        uint256 callerDelta = before - gasleft();
        uint256 callee = vm.lastCallGas().gasTotalUsed;

        console2.log("react(OrderOpened) gasTotalUsed", callee);
        console2.log("react(OrderOpened) callerDelta", callerDelta);

        assertEq(uint8(hub.getOrder(id).status), uint8(OrderStatus.FillPending));
        assertLe(callee, 600_000);
        assertLe(callerDelta, 600_000);
    }

    function _credit(TinySpoke spoke, uint256 chainId, uint256 amount) internal {
        vm.recordLogs();
        spoke.emitLiquidity(keccak256(abi.encode("deposit", chainId)), lp, amount, amount);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        _react(_toRecord(chainId, logs[0], chainId));
    }

    function _opened(uint256 dstChainId, bytes32 orderId, uint256 txHash, uint256 spokeBalance)
        internal
        returns (IReactive.LogRecord memory rec)
    {
        vm.recordLogs();
        baseSpoke.emitOpened(
            orderId,
            user,
            dstChainId,
            recipient,
            AMOUNT,
            MAX_FEE_BPS,
            deadline,
            1,
            1_700_000_000_000,
            spokeBalance
        );
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        rec = _toRecord(BASE, logs[0], txHash);
        assertEq(rec.opCode, 4);
        assertEq(rec.topic0, uint256(ITandemSpoke.OrderOpened.selector));
    }

    function _filled(
        TinySpoke spoke,
        uint256 chainId,
        bytes32 orderId,
        uint256 txHash,
        uint64 filledAtMs,
        uint256 amountOut,
        uint256 spokeBalance
    ) internal returns (IReactive.LogRecord memory rec) {
        vm.recordLogs();
        spoke.emitFilled(orderId, recipient, amountOut, filledAtMs, spokeBalance);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        rec = _toRecord(chainId, logs[0], txHash);
    }

    function _bare(uint256 chainId, address emitter, uint256 topic0)
        internal
        returns (IReactive.LogRecord memory rec)
    {
        rec.chainId = chainId;
        rec.contractAddress = emitter;
        rec.topic0 = topic0;
        rec.opCode = 1;
        rec.blockNumber = ++_nextBlock[chainId];
        rec.txHash = rec.blockNumber;
        rec.blockHash = rec.blockNumber;
    }

    function _toRecord(uint256 chainId, Vm.Log memory log, uint256 txHash)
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
        rec.blockNumber = ++_nextBlock[chainId];
        rec.txHash = txHash;
        rec.blockHash = txHash;
    }

    function _react(IReactive.LogRecord memory rec) internal {
        vm.prank(SYSTEM_ADDRESS);
        hub.react(rec);
    }

    function _assertWildcard(uint256 chainId, address spoke) internal view {
        IReactive.LogRecord memory rec;
        rec.chainId = chainId;
        rec.contractAddress = spoke;
        rec.topic0 = 1;
        rec.topic1 = 2;
        rec.topic2 = 3;
        rec.topic3 = 4;
        address[] memory subs = system.matches(rec);
        assertEq(subs.length, 1);
        assertEq(subs[0], address(hub));
    }
}
