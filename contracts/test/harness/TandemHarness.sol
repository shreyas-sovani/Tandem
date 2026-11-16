// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ITandemHub} from "../../src/interfaces/ITandemHub.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {TandemTypes} from "../../src/types/TandemTypes.sol";
import {Order, OrderStatus} from "../../src/types/TandemTypes.sol";
import {MockCallbackProxy} from "./MockCallbackProxy.sol";
import {OmniMockSystem} from "./OmniMockSystem.sol";
import {MockMsClock} from "./mocks/MockMsClock.sol";
import {MockToken} from "./mocks/MockToken.sol";

/// @notice Abstract multi-chain Omni simulator for Tandem tests.
/// @dev `OmniMockSystem.matches` compares chain id and contract exactly. `0` and `address(0)`
///      are not wildcards. Only a stored topic equal to `REACTIVE_IGNORE` matches any value.
///      Subscriptions created through this harness must use the real chain id and the real
///      spoke address.
///
///      Stub mode is the default because `TandemSpoke` user functions and `TandemHub.react`
///      still revert. In stub mode `userBridge`, `lpDeposit`, `requestRefund`, and `poke` do
///      not call production spokes. They append an `Intent` and, when the spoke slot has code,
///      call that address (an echo, or a finished spoke) with the production selector.
///      `expectOrderStatus` then reads `stubOrderStatus`, which those helpers update, rather
///      than `TandemHub.getOrder`. Set `stubMode` false only after the production contracts
///      implement those calls. `useSubjects` wires the hub and the two spokes; this base does
///      not deploy them.
contract TandemHarness is Test {
    uint256 public constant LASNA_CHAIN_ID = TandemTypes.LASNA_CHAIN_ID;
    uint256 public constant BASE_SEPOLIA = 84532;
    uint256 public constant UNICHAIN_SEPOLIA = 1301;
    address public constant SYSTEM_ADDRESS = 0x8888888888888888888888888888888888888888;
    /// @notice Hard ceiling for one `react` (H-INV-6). The probe measures `gasleft` around the call.
    uint256 public constant REACT_GAS_BUDGET = 600_000;
    /// @notice `Duplicate` probability scale. `10_000` duplicates every item; `0` duplicates none.
    uint256 public constant DUPLICATE_BPS = 10_000;

    enum DeliveryMode {
        FIFO,
        LIFO,
        Shuffle,
        Duplicate,
        Drop,
        Delay
    }

    enum IntentKind {
        Bridge,
        LpDeposit,
        Refund,
        Poke
    }

    /// @notice One `pump` call. Event and callback queues use separate fields.
    /// @dev Modes are exclusive per queue. `Shuffle` reads the seed. `Duplicate` reads `p` in
    ///      basis points (`DUPLICATE_BPS` = 100%). `Drop` calls `_shouldDropEvent` or
    ///      `_shouldDropCallback` (true means drop). `Delay` reads `n`: see `pump`.
    struct Policy {
        DeliveryMode events;
        DeliveryMode callbacks;
        uint256 eventSeed;
        uint256 callbackSeed;
        uint256 eventP;
        uint256 callbackP;
        uint256 eventDelay;
        uint256 callbackDelay;
    }

    /// @notice Fields a drop predicate can see for one origin log.
    struct EventRef {
        uint256 chainId;
        address emitter;
        uint256 topic0;
        uint256 topic1;
        uint256 topic2;
        uint256 topic3;
        bytes data;
    }

    /// @notice Fields a drop predicate can see for one callback. `payload` is still un-injected.
    struct CallbackRef {
        uint256 chainId;
        address recipient;
        address requester;
        uint64 gasLimit;
        bytes payload;
    }

    /// @notice Bookkeeping for a stub-mode helper call. Not chain state.
    struct Intent {
        IntentKind kind;
        uint256 chainId;
        address actor;
        bytes32 id;
        uint256 amount;
        uint256 dstChainId;
        address recipient;
        uint16 maxFeeBps;
        uint64 deadline;
    }

    struct CapturedLog {
        uint256 chainId;
        address emitter;
        bytes32 topic0;
        bytes32 topic1;
        bytes32 topic2;
        bytes32 topic3;
        uint256 topicCount;
        bytes data;
        uint256 blockNumber;
        uint256 logIndex;
        uint256 txHash;
        uint256 blockHash;
        bool holdStamped;
        uint256 readyEpoch;
    }

    struct QueuedCallback {
        OmniMockSystem.Callback cb;
        bool holdStamped;
        uint256 readyEpoch;
    }

    error UnknownChain(uint256 chainId);
    error SpokeNotSet(uint256 chainId);
    error NoHub();

    /// @notice When true, user helpers record intents and call echo code instead of `TandemSpoke`.
    bool public stubMode = true;
    uint256 public maxSteps = 16;

    OmniMockSystem public system;
    MockCallbackProxy public baseProxy;
    MockCallbackProxy public unichainProxy;
    MockToken public baseToken;
    MockToken public unichainToken;
    MockMsClock public clock;

    /// @notice Reactive whose `getOrder` is read when `stubMode` is false. `pump` itself calls
    ///         every subscriber returned by `matches`, which is the hub once it has subscribed.
    address public hub;
    address public baseSpoke;
    address public unichainSpoke;

    mapping(uint256 chainId => MockCallbackProxy proxy) public proxyOf;
    mapping(uint256 chainId => MockToken token) public tokenOf;
    mapping(bytes32 orderId => OrderStatus status) public stubOrderStatus;
    mapping(bytes32 orderId => uint256 count) public pokesOf;

    mapping(uint256 chainId => uint256 blockNumber) internal _nextBlock;
    mapping(uint256 chainId => uint256 logIndex) internal _nextLogIndex;
    mapping(address emitter => bool observed) internal _observed;

    CapturedLog[] internal _logs;
    QueuedCallback[] internal _callbacks;
    CapturedLog[] internal _droppedLogs;
    QueuedCallback[] internal _droppedCallbacks;
    Intent[] internal _intents;
    uint256[] internal _reactGas;

    uint256 internal _activeChainId;
    uint256 internal _pumpEpoch;
    uint256 internal _txSerial;
    uint256 internal _stubSerial;

    function setUp() public virtual {
        OmniMockSystem impl = new OmniMockSystem();
        vm.etch(SYSTEM_ADDRESS, address(impl).code);
        system = OmniMockSystem(payable(SYSTEM_ADDRESS));

        baseProxy = new MockCallbackProxy();
        unichainProxy = new MockCallbackProxy();
        baseToken = new MockToken();
        unichainToken = new MockToken();
        clock = new MockMsClock();

        proxyOf[BASE_SEPOLIA] = baseProxy;
        proxyOf[UNICHAIN_SEPOLIA] = unichainProxy;
        tokenOf[BASE_SEPOLIA] = baseToken;
        tokenOf[UNICHAIN_SEPOLIA] = unichainToken;

        stubMode = true;
        _activeChainId = LASNA_CHAIN_ID;
        vm.chainId(LASNA_CHAIN_ID);
        clock.setTimestampMs(uint64(block.timestamp * 1000));

        vm.label(SYSTEM_ADDRESS, "OmniMockSystem");
        vm.label(address(baseProxy), "BaseSepoliaProxy");
        vm.label(address(unichainProxy), "UnichainSepoliaProxy");
        vm.label(address(baseToken), "BaseMockToken");
        vm.label(address(unichainToken), "UnichainMockToken");
        vm.label(address(clock), "MockMsClock");
        vm.recordLogs();
    }

    /// @notice Point the harness at a hub and two spokes. Observes the spokes for log capture.
    /// @dev Does not call `registerSpoke` or seed liquidity. Those production bodies still revert.
    function useSubjects(address hub_, address baseSpoke_, address unichainSpoke_) internal {
        if (baseSpoke != address(0)) _observed[baseSpoke] = false;
        if (unichainSpoke != address(0)) _observed[unichainSpoke] = false;
        hub = hub_;
        baseSpoke = baseSpoke_;
        unichainSpoke = unichainSpoke_;
        if (baseSpoke_ != address(0)) _observed[baseSpoke_] = true;
        if (unichainSpoke_ != address(0)) _observed[unichainSpoke_] = true;
    }

    /// @notice Also capture logs from `emitter` (an extra echo, not one of the two spokes).
    function observe(address emitter) internal {
        _observed[emitter] = true;
    }

    /// @dev Harvests the previous chain's buffered logs, then sets `vm.chainId`.
    function onChain(uint256 chainId) internal {
        _harvest();
        _activeChainId = chainId;
        vm.chainId(chainId);
    }

    /// @notice Deliver queued origin logs and callbacks until nothing due remains, or `maxSteps`.
    /// @dev `Delay(n)` stamps an item once with `readyEpoch = pumpEpoch + n`. It stays queued
    ///      while `pumpEpoch < readyEpoch`, then is delivered FIFO. Epoch increments once per
    ///      `pump` call. `Delay(0)` is due immediately, `Delay(1)` on the next call, `Delay(2)`
    ///      on the call after that. A later `Delay` does not restart the wait.
    function pump(Policy memory policy) public returns (uint256 steps) {
        ++_pumpEpoch;
        for (uint256 step; step < maxSteps; ++step) {
            _harvest();
            _ingestCallbacks();
            if (_logs.length == 0 && _callbacks.length == 0) break;

            uint256 eventCalls = _applyEvents(policy);
            _activeChainId = LASNA_CHAIN_ID;
            vm.chainId(LASNA_CHAIN_ID);
            _harvest();
            uint256 callbackCalls = _applyCallbacks(policy);
            steps++;
            // Held items are not due. Stop so this call cannot count their wait down twice.
            if (eventCalls == 0 && callbackCalls == 0) break;
        }
    }

    /// @notice Re-deliver dropped logs, then dropped callbacks, in the order they were dropped.
    /// @dev FIFO, ignoring the adversarial policy. Callbacks created by the re-delivered logs
    ///      are delivered after the previously dropped callbacks. Delay holds are left in place.
    function heal() public returns (uint256 eventsDelivered, uint256 callbacksDelivered) {
        CapturedLog[] memory logs = _drainDroppedLogs();
        for (uint256 i; i < logs.length; ++i) {
            eventsDelivered += _reactMatched(logs[i]);
        }
        _activeChainId = LASNA_CHAIN_ID;
        vm.chainId(LASNA_CHAIN_ID);
        _harvest();

        QueuedCallback[] memory dropped = _drainDroppedCallbacks();
        OmniMockSystem.Callback[] memory fresh = system.takePending();
        for (uint256 i; i < dropped.length; ++i) {
            _deliverCallback(dropped[i].cb);
            callbacksDelivered++;
        }
        for (uint256 i; i < fresh.length; ++i) {
            _deliverCallback(fresh[i]);
            callbacksDelivered++;
        }
    }

    function same(DeliveryMode mode) internal pure returns (Policy memory policy_) {
        policy_.events = mode;
        policy_.callbacks = mode;
    }

    /// @dev Fisher-Yates used by `DeliveryMode.Shuffle`. Does not mutate `values`.
    function permutation(uint256[] memory values, uint256 seed)
        internal
        pure
        returns (uint256[] memory out)
    {
        uint256 n = values.length;
        uint256[] memory idx = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            idx[i] = i;
        }
        idx = _shuffleIdx(idx, seed);
        out = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            out[i] = values[idx[i]];
        }
    }

    /// @dev Stub mode records the intent and calls the echo when the spoke has code.
    ///      Live mode calls `ITandemSpoke.bridge` on the source spoke.
    function userBridge(
        address sender,
        uint256 srcChainId,
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) internal returns (bytes32 orderId) {
        address spoke = _requireSpoke(srcChainId);
        onChain(srcChainId);
        if (!stubMode || spoke.code.length != 0) {
            vm.prank(sender);
            orderId = ITandemSpoke(spoke).bridge(dstChainId, recipient, amount, maxFeeBps, deadline);
        } else {
            orderId = keccak256(
                abi.encode(
                    "tandem.stub.bridge", srcChainId, sender, recipient, amount, ++_stubSerial
                )
            );
        }
        if (stubMode) {
            noteOrderStatus(orderId, OrderStatus.AwaitingConfirm);
            _pushIntent(
                IntentKind.Bridge,
                srcChainId,
                sender,
                orderId,
                amount,
                dstChainId,
                recipient,
                maxFeeBps,
                deadline
            );
        }
        _harvest();
    }

    /// @dev Stub mode records the intent and calls the echo when the spoke has code.
    function lpDeposit(address lp, uint256 chainId, uint256 amount)
        internal
        returns (bytes32 depositId)
    {
        address spoke = _requireSpoke(chainId);
        onChain(chainId);
        if (!stubMode || spoke.code.length != 0) {
            vm.prank(lp);
            depositId = ITandemSpoke(spoke).addLiquidity(amount);
        } else {
            depositId =
                keccak256(abi.encode("tandem.stub.deposit", chainId, lp, amount, ++_stubSerial));
        }
        if (stubMode) {
            _pushIntent(IntentKind.LpDeposit, chainId, lp, depositId, amount, 0, lp, 0, 0);
        }
        _harvest();
    }

    /// @dev Stub mode records `RefundPending` on the stub ledger and calls the echo when it has code.
    function requestRefund(address caller, uint256 chainId, bytes32 orderId) internal {
        address spoke = _requireSpoke(chainId);
        onChain(chainId);
        if (!stubMode || spoke.code.length != 0) {
            vm.prank(caller);
            ITandemSpoke(spoke).requestRefund(orderId);
        }
        if (stubMode) {
            noteOrderStatus(orderId, OrderStatus.RefundPending);
            _pushIntent(IntentKind.Refund, chainId, caller, orderId, 0, 0, caller, 0, 0);
        }
        _harvest();
    }

    /// @dev Stub mode does not change `stubOrderStatus`. It counts the poke and calls the echo.
    function poke(address caller, uint256 chainId, bytes32 orderId) internal {
        address spoke = _requireSpoke(chainId);
        onChain(chainId);
        if (!stubMode || spoke.code.length != 0) {
            vm.prank(caller);
            ITandemSpoke(spoke).poke(orderId);
        }
        if (stubMode) {
            pokesOf[orderId] += 1;
            _pushIntent(IntentKind.Poke, chainId, caller, orderId, 0, 0, caller, 0, 0);
        }
        _harvest();
    }

    /// @dev Moves `block.timestamp` forward and sets the mock clock to that timestamp in milliseconds.
    function warp(uint256 secondsForward) internal {
        vm.warp(block.timestamp + secondsForward);
        clock.setTimestampMs(uint64(block.timestamp * 1000));
    }

    /// @dev Stub mode compares `stubOrderStatus`. Live mode reads `ITandemHub.getOrder`.
    function expectOrderStatus(bytes32 orderId, OrderStatus status) internal view {
        if (stubMode) {
            assertEq(uint8(stubOrderStatus[orderId]), uint8(status), "stub order status");
            return;
        }
        if (hub == address(0)) revert NoHub();
        Order memory order = ITandemHub(hub).getOrder(orderId);
        assertEq(uint8(order.status), uint8(status), "order status");
    }

    /// @dev Stub-ledger write used by the helpers. Live tests should leave `stubMode` false.
    function noteOrderStatus(bytes32 orderId, OrderStatus status) internal {
        stubOrderStatus[orderId] = status;
    }

    /// @dev Drop hook. Return true to withhold the log until `heal`. Default drops nothing.
    function _shouldDropEvent(EventRef memory) internal view virtual returns (bool) {
        return false;
    }

    /// @dev Drop hook. Return true to withhold the callback until `heal`. Default drops nothing.
    function _shouldDropCallback(CallbackRef memory) internal view virtual returns (bool) {
        return false;
    }

    function discardCaptured() internal {
        _harvest();
        delete _logs;
        delete _callbacks;
        delete _droppedLogs;
        delete _droppedCallbacks;
    }

    function pendingEventCount() public view returns (uint256) {
        return _logs.length;
    }

    function pendingCallbackCount() public view returns (uint256) {
        return _callbacks.length;
    }

    function droppedEventCount() public view returns (uint256) {
        return _droppedLogs.length;
    }

    function droppedCallbackCount() public view returns (uint256) {
        return _droppedCallbacks.length;
    }

    function pendingEventChain(uint256 index) public view returns (uint256) {
        return _logs[index].chainId;
    }

    function pendingEventTopic1(uint256 index) public view returns (uint256) {
        return uint256(_logs[index].topic1);
    }

    function reactGasCount() public view returns (uint256) {
        return _reactGas.length;
    }

    function reactGas(uint256 index) public view returns (uint256) {
        return _reactGas[index];
    }

    function intentCount() public view returns (uint256) {
        return _intents.length;
    }

    function intents(uint256 index) public view returns (Intent memory) {
        return _intents[index];
    }

    function _applyEvents(Policy memory policy) internal returns (uint256 delivered) {
        uint256 n = _logs.length;
        if (n == 0) return 0;
        CapturedLog[] memory items = _drainLogs();
        if (policy.events == DeliveryMode.Delay) return _delayLogs(items, policy.eventDelay);

        bool[] memory drop = new bool[](n);
        if (policy.events == DeliveryMode.Drop) {
            for (uint256 i; i < n; ++i) {
                if (_shouldDropEvent(_eventRef(items[i]))) {
                    drop[i] = true;
                    _droppedLogs.push(items[i]);
                }
            }
        }

        (uint256[] memory deliverIdx, uint256[] memory keepIdx) =
            _plan(n, drop, policy.events, policy.eventSeed, policy.eventP);
        for (uint256 i; i < keepIdx.length; ++i) {
            _logs.push(items[keepIdx[i]]);
        }
        for (uint256 i; i < deliverIdx.length; ++i) {
            delivered += _reactMatched(items[deliverIdx[i]]);
        }
    }

    function _applyCallbacks(Policy memory policy) internal returns (uint256 delivered) {
        _ingestCallbacks();
        uint256 n = _callbacks.length;
        if (n == 0) return 0;
        QueuedCallback[] memory items = _drainCallbacks();
        if (policy.callbacks == DeliveryMode.Delay) {
            return _delayCallbacks(items, policy.callbackDelay);
        }

        bool[] memory drop = new bool[](n);
        if (policy.callbacks == DeliveryMode.Drop) {
            for (uint256 i; i < n; ++i) {
                if (_shouldDropCallback(_callbackRef(items[i].cb))) {
                    drop[i] = true;
                    _droppedCallbacks.push(items[i]);
                }
            }
        }

        (uint256[] memory deliverIdx, uint256[] memory keepIdx) =
            _plan(n, drop, policy.callbacks, policy.callbackSeed, policy.callbackP);
        for (uint256 i; i < keepIdx.length; ++i) {
            _callbacks.push(items[keepIdx[i]]);
        }
        for (uint256 i; i < deliverIdx.length; ++i) {
            _deliverCallback(items[deliverIdx[i]].cb);
            delivered++;
        }
    }

    function _delayLogs(CapturedLog[] memory items, uint256 delayN)
        internal
        returns (uint256 delivered)
    {
        uint256 n = items.length;
        CapturedLog[] memory due = new CapturedLog[](n);
        uint256 d;
        for (uint256 i; i < n; ++i) {
            CapturedLog memory item = items[i];
            if (!item.holdStamped) {
                item.readyEpoch = _pumpEpoch + delayN;
                item.holdStamped = true;
            }
            if (_pumpEpoch < item.readyEpoch) _logs.push(item);
            else due[d++] = item;
        }
        for (uint256 i; i < d; ++i) {
            delivered += _reactMatched(due[i]);
        }
    }

    function _delayCallbacks(QueuedCallback[] memory items, uint256 delayN)
        internal
        returns (uint256 delivered)
    {
        uint256 n = items.length;
        QueuedCallback[] memory due = new QueuedCallback[](n);
        uint256 d;
        for (uint256 i; i < n; ++i) {
            QueuedCallback memory item = items[i];
            if (!item.holdStamped) {
                item.readyEpoch = _pumpEpoch + delayN;
                item.holdStamped = true;
            }
            if (_pumpEpoch < item.readyEpoch) _callbacks.push(item);
            else due[d++] = item;
        }
        for (uint256 i; i < d; ++i) {
            _deliverCallback(due[i].cb);
            delivered++;
        }
    }

    /// @dev Ordering for every mode except `Delay`. `drop[i]` removes that index before ordering.
    function _plan(uint256 n, bool[] memory drop, DeliveryMode mode, uint256 seed, uint256 p)
        internal
        pure
        returns (uint256[] memory deliver, uint256[] memory keep)
    {
        uint256 liveCount;
        for (uint256 i; i < n; ++i) {
            if (!drop[i]) ++liveCount;
        }
        uint256[] memory live = new uint256[](liveCount);
        uint256 k;
        for (uint256 i; i < n; ++i) {
            if (!drop[i]) live[k++] = i;
        }

        if (mode == DeliveryMode.LIFO) live = _reverseIdx(live);
        else if (mode == DeliveryMode.Shuffle) live = _shuffleIdx(live, seed);
        else if (mode == DeliveryMode.Duplicate) live = _duplicateIdx(live, seed, p);

        return (live, new uint256[](0));
    }

    function _reverseIdx(uint256[] memory idx) internal pure returns (uint256[] memory) {
        uint256 n = idx.length;
        for (uint256 i; i < n / 2; ++i) {
            (idx[i], idx[n - 1 - i]) = (idx[n - 1 - i], idx[i]);
        }
        return idx;
    }

    function _shuffleIdx(uint256[] memory idx, uint256 seed)
        internal
        pure
        returns (uint256[] memory)
    {
        uint256 n = idx.length;
        if (n < 2) return idx;
        uint256 state = seed;
        for (uint256 i = n - 1; i > 0; --i) {
            state = uint256(keccak256(abi.encode(state)));
            uint256 j = state % (i + 1);
            (idx[i], idx[j]) = (idx[j], idx[i]);
        }
        return idx;
    }

    function _duplicateIdx(uint256[] memory idx, uint256 seed, uint256 p)
        internal
        pure
        returns (uint256[] memory out)
    {
        if (p > DUPLICATE_BPS) p = DUPLICATE_BPS;
        uint256 n = idx.length;
        uint256[] memory buf = new uint256[](n * 2);
        uint256 k;
        for (uint256 i; i < n; ++i) {
            buf[k++] = idx[i];
            if (_duplicatePick(seed, i, p)) buf[k++] = idx[i];
        }
        out = new uint256[](k);
        for (uint256 i; i < k; ++i) {
            out[i] = buf[i];
        }
    }

    /// @dev True when item `index` gets one extra delivery. `p` is in basis points.
    function _duplicatePick(uint256 seed, uint256 index, uint256 p) internal pure returns (bool) {
        if (p == 0) return false;
        if (p >= DUPLICATE_BPS) return true;
        return uint256(keccak256(abi.encode(seed, index))) % DUPLICATE_BPS < p;
    }

    function _reactMatched(CapturedLog memory log_) internal returns (uint256 calls) {
        IReactive.LogRecord memory record = _toRecord(log_);
        address[] memory subscribers = system.matches(record);
        for (uint256 i; i < subscribers.length; ++i) {
            address subscriber = subscribers[i];
            if (subscriber.code.length == 0) revert SpokeNotSet(uint256(uint160(subscriber)));
            _activeChainId = LASNA_CHAIN_ID;
            vm.chainId(LASNA_CHAIN_ID);
            vm.prank(SYSTEM_ADDRESS);
            uint256 gasBefore = gasleft();
            IReactive(payable(subscriber)).react(record);
            uint256 gasUsed = gasBefore - gasleft();
            _reactGas.push(gasUsed);
            assertLe(gasUsed, REACT_GAS_BUDGET, "react() gas");
            calls++;
        }
    }

    function _deliverCallback(OmniMockSystem.Callback memory cb) internal {
        MockCallbackProxy proxy = proxyOf[cb.chainId];
        if (address(proxy) == address(0)) revert UnknownChain(cb.chainId);
        _activeChainId = cb.chainId;
        vm.chainId(cb.chainId);
        proxy.deliver(
            MockCallbackProxy.Callback({
                requester: cb.requester,
                version: cb.version,
                chainId: cb.chainId,
                recipient: cb.recipient,
                gasLimit: cb.gasLimit,
                payload: cb.payload
            })
        );
        _harvest();
    }

    function _harvest() internal {
        Vm.Log[] memory entries = vm.getRecordedLogs();
        vm.recordLogs();
        uint256 chainId = _activeChainId;
        for (uint256 i; i < entries.length; ++i) {
            Vm.Log memory entry = entries[i];
            if (!_observed[entry.emitter] || entry.topics.length == 0) continue;
            CapturedLog memory skeleton = _skeleton(chainId, entry);
            if (system.matches(_toRecord(skeleton)).length == 0) continue;
            _logs.push(_stamp(skeleton));
        }
    }

    function _ingestCallbacks() internal {
        OmniMockSystem.Callback[] memory fresh = system.takePending();
        for (uint256 i; i < fresh.length; ++i) {
            _callbacks.push(QueuedCallback({cb: fresh[i], holdStamped: false, readyEpoch: 0}));
        }
    }

    function _skeleton(uint256 chainId, Vm.Log memory entry)
        internal
        pure
        returns (CapturedLog memory log_)
    {
        log_.chainId = chainId;
        log_.emitter = entry.emitter;
        log_.topicCount = entry.topics.length;
        if (entry.topics.length > 0) log_.topic0 = entry.topics[0];
        if (entry.topics.length > 1) log_.topic1 = entry.topics[1];
        if (entry.topics.length > 2) log_.topic2 = entry.topics[2];
        if (entry.topics.length > 3) log_.topic3 = entry.topics[3];
        log_.data = entry.data;
    }

    /// @dev Per-chain `blockNumber` and `logIndex` each increase by 1. `txHash` is globally unique.
    ///      `topicCount` becomes `LogRecord.opCode`.
    function _stamp(CapturedLog memory log_) internal returns (CapturedLog memory) {
        uint256 chainId = log_.chainId;
        log_.blockNumber = ++_nextBlock[chainId];
        log_.logIndex = _nextLogIndex[chainId]++;
        uint256 serial = ++_txSerial;
        log_.blockHash =
            uint256(keccak256(abi.encode(bytes32("tandem.block"), chainId, log_.blockNumber)));
        log_.txHash = uint256(
            keccak256(
                abi.encode(bytes32("tandem.tx"), chainId, log_.blockNumber, log_.logIndex, serial)
            )
        );
        return log_;
    }

    function _toRecord(CapturedLog memory log_)
        internal
        pure
        returns (IReactive.LogRecord memory record)
    {
        record.chainId = log_.chainId;
        record.contractAddress = log_.emitter;
        record.topic0 = uint256(log_.topic0);
        record.topic1 = uint256(log_.topic1);
        record.topic2 = uint256(log_.topic2);
        record.topic3 = uint256(log_.topic3);
        record.data = log_.data;
        record.blockNumber = log_.blockNumber;
        record.opCode = log_.topicCount;
        record.blockHash = log_.blockHash;
        record.txHash = log_.txHash;
        record.logIndex = log_.logIndex;
    }

    function _eventRef(CapturedLog memory log_) internal pure returns (EventRef memory ref) {
        ref.chainId = log_.chainId;
        ref.emitter = log_.emitter;
        ref.topic0 = uint256(log_.topic0);
        ref.topic1 = uint256(log_.topic1);
        ref.topic2 = uint256(log_.topic2);
        ref.topic3 = uint256(log_.topic3);
        ref.data = log_.data;
    }

    function _callbackRef(OmniMockSystem.Callback memory cb)
        internal
        pure
        returns (CallbackRef memory ref)
    {
        ref.chainId = cb.chainId;
        ref.recipient = cb.recipient;
        ref.requester = cb.requester;
        ref.gasLimit = cb.gasLimit;
        ref.payload = cb.payload;
    }

    function _drainLogs() internal returns (CapturedLog[] memory items) {
        uint256 n = _logs.length;
        items = new CapturedLog[](n);
        for (uint256 i; i < n; ++i) {
            items[i] = _logs[i];
        }
        delete _logs;
    }

    function _drainCallbacks() internal returns (QueuedCallback[] memory items) {
        uint256 n = _callbacks.length;
        items = new QueuedCallback[](n);
        for (uint256 i; i < n; ++i) {
            items[i] = _callbacks[i];
        }
        delete _callbacks;
    }

    function _drainDroppedLogs() internal returns (CapturedLog[] memory items) {
        uint256 n = _droppedLogs.length;
        items = new CapturedLog[](n);
        for (uint256 i; i < n; ++i) {
            items[i] = _droppedLogs[i];
        }
        delete _droppedLogs;
    }

    function _drainDroppedCallbacks() internal returns (QueuedCallback[] memory items) {
        uint256 n = _droppedCallbacks.length;
        items = new QueuedCallback[](n);
        for (uint256 i; i < n; ++i) {
            items[i] = _droppedCallbacks[i];
        }
        delete _droppedCallbacks;
    }

    function _requireSpoke(uint256 chainId) internal view returns (address spoke) {
        if (chainId == BASE_SEPOLIA) spoke = baseSpoke;
        else if (chainId == UNICHAIN_SEPOLIA) spoke = unichainSpoke;
        else revert UnknownChain(chainId);
        if (spoke == address(0)) revert SpokeNotSet(chainId);
    }

    function _pushIntent(
        IntentKind kind,
        uint256 chainId,
        address actor,
        bytes32 id,
        uint256 amount,
        uint256 dstChainId,
        address recipient,
        uint16 maxFeeBps,
        uint64 deadline
    ) internal {
        _intents.push(
            Intent({
                kind: kind,
                chainId: chainId,
                actor: actor,
                id: id,
                amount: amount,
                dstChainId: dstChainId,
                recipient: recipient,
                maxFeeBps: maxFeeBps,
                deadline: deadline
            })
        );
    }
}
