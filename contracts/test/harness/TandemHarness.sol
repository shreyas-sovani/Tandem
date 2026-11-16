// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {OrderStatus} from "../../src/types/TandemTypes.sol";
import {MockCallbackProxy} from "./MockCallbackProxy.sol";
import {OmniMockSystem} from "./OmniMockSystem.sol";
import {MockMsClock} from "./mocks/MockMsClock.sol";
import {MockToken} from "./mocks/MockToken.sol";

/// @notice Abstract multi-chain harness with adversarial event and callback delivery.
/// @dev Stub mode: this base does not construct `TandemHub` or `TandemSpoke`. Those
///      contracts are not required for the self-test, `TandemHub.react` still reverts
///      `NotImplemented`, and spoke user functions stay unwired. A concrete suite assigns
///      `hub`, `baseSpoke`, and `uniSpoke`, subscribes through the etched system contract,
///      and overrides the user-flow helpers. `pump` delivers a log to every subscriber
///      `OmniMockSystem.matches` returns. Chain id `0` and `address(0)` are forwarded
///      unchanged. Only a stored topic equal to `REACTIVE_IGNORE` is a wildcard, and that
///      comparison lives in `OmniMockSystem`.
abstract contract TandemHarness is Test {
    uint256 public constant LASNA = 5318007;
    uint256 public constant BASE_SEPOLIA = 84532;
    uint256 public constant UNI_SEPOLIA = 1301;
    address public constant SYSTEM_ADDRESS = 0x8888888888888888888888888888888888888888;
    uint256 public constant REACTIVE_IGNORE =
        0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;
    uint256 public constant MAX_REACT_GAS = 600_000;

    enum Mode {
        FIFO,
        LIFO,
        Shuffle,
        Duplicate,
        Drop,
        Delay
    }

    /// @notice One side of a pump. `p` is parts per 10_000 (`10_000` duplicates every item).
    ///         `seed` drives Shuffle and Duplicate. `n` is the Delay, in pump steps.
    struct DeliveryPolicy {
        Mode mode;
        uint256 seed;
        uint256 p;
        uint256 n;
    }

    enum ItemState {
        Pending,
        Delivered,
        Dropped,
        Skipped
    }

    struct StoredEvent {
        uint256 chainId;
        address emitter;
        bytes32[] topics;
        bytes data;
        uint256 bornStep;
        ItemState state;
    }

    struct StoredCallback {
        address requester;
        ISystemContract.CallbackVersion version;
        uint256 chainId;
        address recipient;
        uint64 gasLimit;
        bytes payload;
        uint256 bornStep;
        ItemState state;
    }

    error StubMode(string helper);
    error MissingProxy(uint256 chainId);
    error ReactGasExceeded(uint256 used, uint256 limit);

    OmniMockSystem internal systemRuntime;
    OmniMockSystem public system;
    MockCallbackProxy public baseProxy;
    MockCallbackProxy public uniProxy;
    MockToken public baseToken;
    MockToken public uniToken;
    MockMsClock public clock;

    /// @notice Subjects a concrete suite wires in. Zero until then.
    address public hub;
    address public baseSpoke;
    address public uniSpoke;

    mapping(uint256 chainId => MockCallbackProxy proxy) public proxyOf;

    /// @notice Steps one `pump` call may run before it stops. Delay needs one step per tick.
    uint256 public maxSteps = 8;

    uint256 public reactCount;
    uint256 public lastReactGas;

    DeliveryPolicy internal eventPolicy;
    DeliveryPolicy internal callbackPolicy;
    StoredEvent[] internal eventQueue;
    StoredCallback[] internal callbackQueue;

    uint256 internal activeChain;
    uint256 internal clockStep;
    uint256 internal txNonce;
    mapping(uint256 chainId => uint256 next) internal nextBlock;
    mapping(uint256 chainId => uint256 next) internal nextLogIndex;

    function setUp() public virtual {
        systemRuntime = new OmniMockSystem();
        vm.etch(SYSTEM_ADDRESS, address(systemRuntime).code);
        system = OmniMockSystem(payable(SYSTEM_ADDRESS));

        assertGt(SYSTEM_ADDRESS.code.length, 0);
        assertEq(SYSTEM_ADDRESS.code, address(systemRuntime).code);
        assertEq(system.REACTIVE_IGNORE(), REACTIVE_IGNORE);

        baseProxy = new MockCallbackProxy();
        uniProxy = new MockCallbackProxy();
        proxyOf[BASE_SEPOLIA] = baseProxy;
        proxyOf[UNI_SEPOLIA] = uniProxy;

        baseToken = new MockToken();
        uniToken = new MockToken();
        clock = new MockMsClock();

        vm.label(SYSTEM_ADDRESS, "OmniMockSystem");
        vm.label(address(baseProxy), "baseProxy");
        vm.label(address(uniProxy), "uniProxy");
        vm.label(address(baseToken), "baseToken");
        vm.label(address(uniToken), "uniToken");
        vm.label(address(clock), "msClock");

        activeChain = LASNA;
        vm.chainId(LASNA);
        vm.recordLogs();
    }

    function _wireSubjects(address hub_, address baseSpoke_, address uniSpoke_) internal {
        hub = hub_;
        baseSpoke = baseSpoke_;
        uniSpoke = uniSpoke_;
    }

    /// @notice Sets `vm.chainId` and tags logs already in the buffer with the previous chain.
    ///         Call it before emitting, then `pump`. The flush is what makes the tag the chain
    ///         the logs were emitted on, because `vm.getRecordedLogs` has no chain field.
    function onChain(uint256 chainId_) internal {
        _capture(activeChain, clockStep);
        activeChain = chainId_;
        vm.chainId(chainId_);
    }

    /// @notice Deliver queued logs and callbacks until nothing is pending or `maxSteps` is hit.
    ///         Event and callback policies are independent. Each `react` reverts
    ///         `ReactGasExceeded` when the `gasleft` delta around that call exceeds
    ///         `MAX_REACT_GAS` (600_000).
    function pump(DeliveryPolicy memory eventDelivery, DeliveryPolicy memory callbackDelivery)
        public
    {
        eventPolicy = eventDelivery;
        callbackPolicy = callbackDelivery;
        uint256 steps = maxSteps;
        for (uint256 i; i < steps; ++i) {
            bool did = _runStep(clockStep);
            clockStep++;
            if (!did && !_hasPending()) break;
        }
    }

    /// @notice Re-deliver every dropped event and callback, bypassing Drop and Delay.
    ///         Items that were delivered or skipped stay put.
    function heal() public {
        uint256 n = eventQueue.length;
        for (uint256 i; i < n; ++i) {
            if (eventQueue[i].state != ItemState.Dropped) continue;
            eventQueue[i].state = ItemState.Delivered;
            if (!_sendEvent(i)) eventQueue[i].state = ItemState.Skipped;
        }
        n = callbackQueue.length;
        for (uint256 i; i < n; ++i) {
            if (callbackQueue[i].state != ItemState.Dropped) continue;
            callbackQueue[i].state = ItemState.Delivered;
            _sendCallback(i);
        }
    }

    /// @dev `p >= 10_000` is always, `p == 0` is never. Otherwise the roll is
    ///      `keccak256(abi.encode(seed, index)) % 10_000 < p`, with `index` the item's
    ///      position in that delivery batch (FIFO order, starting at 0).
    function willDuplicate(uint256 seed, uint256 p, uint256 index) public pure returns (bool) {
        if (p == 0) return false;
        if (p >= 10_000) return true;
        return uint256(keccak256(abi.encode(seed, index))) % 10_000 < p;
    }

    function fifo() internal pure returns (DeliveryPolicy memory policy) {
        policy.mode = Mode.FIFO;
    }

    function lifo() internal pure returns (DeliveryPolicy memory policy) {
        policy.mode = Mode.LIFO;
    }

    function shuffle(uint256 seed) internal pure returns (DeliveryPolicy memory policy) {
        policy.mode = Mode.Shuffle;
        policy.seed = seed;
    }

    function duplicate(uint256 p, uint256 seed)
        internal
        pure
        returns (DeliveryPolicy memory policy)
    {
        policy.mode = Mode.Duplicate;
        policy.p = p;
        policy.seed = seed;
    }

    function drop() internal pure returns (DeliveryPolicy memory policy) {
        policy.mode = Mode.Drop;
    }

    /// @dev An item captured at clock `c` is eligible once the step clock is `>= c + n`.
    ///      The clock starts at 0 and increments once per step, after the step runs.
    ///      `Delay(n)` for `n > 0` therefore does not deliver on the capture step.
    function delay(uint256 n) internal pure returns (DeliveryPolicy memory policy) {
        policy.mode = Mode.Delay;
        policy.n = n;
    }

    /// @notice Stub user-flow helpers. `warp` is live: it sets `block.timestamp` and the
    ///         mock millisecond clock (`timestamp * 1000`). The others revert until a suite
    ///         overrides them. This self-test's overrides record on its echo contracts.
    function userBridge(uint256, address, uint256, address, uint256, uint16, uint64)
        internal
        virtual
        returns (bytes32)
    {
        revert StubMode("userBridge");
    }

    function lpDeposit(uint256, address, uint256) internal virtual returns (bytes32) {
        revert StubMode("lpDeposit");
    }

    function requestRefund(uint256, address, bytes32) internal virtual {
        revert StubMode("requestRefund");
    }

    function poke(uint256, address, bytes32) internal virtual {
        revert StubMode("poke");
    }

    function warp(uint256 timestamp) internal virtual {
        vm.warp(timestamp);
        clock.setTimestampMs(uint64(timestamp * 1000));
    }

    function expectOrderStatus(bytes32, OrderStatus) internal view virtual {
        revert StubMode("expectOrderStatus");
    }

    /// @dev Drop mode asks these hooks. The default drops nothing.
    function _dropEvent(uint256, address, bytes32[] memory, bytes memory)
        internal
        view
        virtual
        returns (bool)
    {
        return false;
    }

    function _dropCallback(uint256, address, bytes memory) internal view virtual returns (bool) {
        return false;
    }

    function discardRecordedLogs() internal {
        vm.getRecordedLogs();
        vm.recordLogs();
    }

    function _runStep(uint256 clock_) internal returns (bool did) {
        _capture(activeChain, clock_);
        if (_dispatchEvents(clock_)) did = true;
        _drainCallbacks(clock_);
        if (_dispatchCallbacks(clock_)) did = true;
    }

    function _dispatchEvents(uint256 clock_) internal returns (bool did) {
        uint256[] memory idxs = _eligibleEvents(clock_);
        _reorder(idxs, eventPolicy);
        uint256 n = idxs.length;
        for (uint256 i; i < n; ++i) {
            uint256 index = idxs[i];
            if (eventQueue[index].state != ItemState.Pending) continue;
            if (eventPolicy.mode == Mode.Drop && _eventDropped(index)) {
                eventQueue[index].state = ItemState.Dropped;
                did = true;
                continue;
            }
            eventQueue[index].state = ItemState.Delivered;
            if (!_sendEvent(index)) {
                eventQueue[index].state = ItemState.Skipped;
                continue;
            }
            did = true;
            if (
                eventPolicy.mode == Mode.Duplicate
                    && willDuplicate(eventPolicy.seed, eventPolicy.p, i)
            ) {
                _sendEvent(index);
            }
        }
    }

    function _dispatchCallbacks(uint256 clock_) internal returns (bool did) {
        uint256[] memory idxs = _eligibleCallbacks(clock_);
        _reorder(idxs, callbackPolicy);
        uint256 n = idxs.length;
        for (uint256 i; i < n; ++i) {
            uint256 index = idxs[i];
            if (callbackQueue[index].state != ItemState.Pending) continue;
            if (callbackPolicy.mode == Mode.Drop && _callbackDropped(index)) {
                callbackQueue[index].state = ItemState.Dropped;
                did = true;
                continue;
            }
            callbackQueue[index].state = ItemState.Delivered;
            _sendCallback(index);
            did = true;
            if (
                callbackPolicy.mode == Mode.Duplicate
                    && willDuplicate(callbackPolicy.seed, callbackPolicy.p, i)
            ) {
                _sendCallback(index);
            }
        }
    }

    /// @dev `CallbackRequest` is emitted by the system contract. It is not an event to
    ///      react to. `takePending` is the callback queue, so dropping this log leaves
    ///      the queued callback in place.
    function _capture(uint256 chainId_, uint256 bornStep) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        vm.recordLogs();
        uint256 n = logs.length;
        for (uint256 i; i < n; ++i) {
            _consider(chainId_, logs[i], bornStep);
        }
    }

    function _consider(uint256 chainId_, Vm.Log memory log, uint256 bornStep) internal {
        if (log.emitter == SYSTEM_ADDRESS || log.topics.length == 0) return;
        if (!_logMatches(chainId_, log)) return;

        StoredEvent storage stored = eventQueue.push();
        stored.chainId = chainId_;
        stored.emitter = log.emitter;
        stored.data = log.data;
        stored.bornStep = bornStep;
        stored.state = ItemState.Pending;
        uint256 n = log.topics.length;
        for (uint256 i; i < n; ++i) {
            stored.topics.push(log.topics[i]);
        }
    }

    function _drainCallbacks(uint256 bornStep) internal {
        OmniMockSystem.Callback[] memory pending = system.takePending();
        uint256 n = pending.length;
        for (uint256 i; i < n; ++i) {
            StoredCallback storage stored = callbackQueue.push();
            stored.requester = pending[i].requester;
            stored.version = pending[i].version;
            stored.chainId = pending[i].chainId;
            stored.recipient = pending[i].recipient;
            stored.gasLimit = pending[i].gasLimit;
            stored.payload = pending[i].payload;
            stored.bornStep = bornStep;
            stored.state = ItemState.Pending;
        }
    }

    function _sendEvent(uint256 index) internal returns (bool sent) {
        address[] memory subs = _subscribers(index);
        if (subs.length == 0) return false;

        IReactive.LogRecord memory rec = _materialize(index);
        uint256 n = subs.length;
        for (uint256 i; i < n; ++i) {
            _react(subs[i], rec);
        }
        _capture(LASNA, clockStep);
        vm.chainId(activeChain);
        return true;
    }

    function _sendCallback(uint256 index) internal {
        StoredCallback storage stored = callbackQueue[index];
        MockCallbackProxy proxy = proxyOf[stored.chainId];
        if (address(proxy) == address(0)) revert MissingProxy(stored.chainId);

        MockCallbackProxy.Callback memory cb = MockCallbackProxy.Callback({
            requester: stored.requester,
            version: stored.version,
            chainId: stored.chainId,
            recipient: stored.recipient,
            gasLimit: stored.gasLimit,
            payload: stored.payload
        });

        vm.chainId(stored.chainId);
        proxy.deliver(cb);
        _capture(stored.chainId, clockStep);
        vm.chainId(activeChain);
    }

    /// @dev Asserts H-INV-6 for this call. The delta includes the external-call overhead,
    ///      so the callee's own gas is below the number checked here.
    function _react(address subscriber, IReactive.LogRecord memory rec) internal {
        vm.chainId(LASNA);
        vm.prank(SYSTEM_ADDRESS);
        uint256 before = gasleft();
        IReactive(payable(subscriber)).react(rec);
        uint256 used = before - gasleft();
        lastReactGas = used;
        reactCount++;
        if (used > MAX_REACT_GAS) revert ReactGasExceeded(used, MAX_REACT_GAS);
    }

    function _materialize(uint256 index) internal returns (IReactive.LogRecord memory rec) {
        StoredEvent storage stored = eventQueue[index];
        rec.chainId = stored.chainId;
        rec.contractAddress = stored.emitter;
        uint256 n = stored.topics.length;
        rec.opCode = n;
        if (n > 0) rec.topic0 = uint256(stored.topics[0]);
        if (n > 1) rec.topic1 = uint256(stored.topics[1]);
        if (n > 2) rec.topic2 = uint256(stored.topics[2]);
        if (n > 3) rec.topic3 = uint256(stored.topics[3]);
        rec.data = stored.data;

        uint256 blockNumber = nextBlock[stored.chainId];
        uint256 logIndex = nextLogIndex[stored.chainId];
        nextBlock[stored.chainId] = blockNumber + 1;
        nextLogIndex[stored.chainId] = logIndex + 1;
        rec.blockNumber = blockNumber;
        rec.logIndex = logIndex;
        rec.txHash = uint256(keccak256(abi.encode("tandem.harness.tx", stored.chainId, txNonce)));
        rec.blockHash =
            uint256(keccak256(abi.encode("tandem.harness.block", stored.chainId, blockNumber)));
        txNonce++;
    }

    function _subscribers(uint256 index) internal view returns (address[] memory subs) {
        StoredEvent storage stored = eventQueue[index];
        subs = system.matches(_keyed(stored.chainId, stored.emitter, stored.topics));
    }

    function _logMatches(uint256 chainId_, Vm.Log memory log) internal view returns (bool) {
        return system.matches(_keyed(chainId_, log.emitter, log.topics)).length > 0;
    }

    function _keyed(uint256 chainId_, address emitter, bytes32[] memory topics)
        internal
        pure
        returns (IReactive.LogRecord memory rec)
    {
        rec.chainId = chainId_;
        rec.contractAddress = emitter;
        uint256 n = topics.length;
        if (n > 0) rec.topic0 = uint256(topics[0]);
        if (n > 1) rec.topic1 = uint256(topics[1]);
        if (n > 2) rec.topic2 = uint256(topics[2]);
        if (n > 3) rec.topic3 = uint256(topics[3]);
    }

    function _eventDropped(uint256 index) internal view returns (bool) {
        StoredEvent storage stored = eventQueue[index];
        uint256 n = stored.topics.length;
        bytes32[] memory topics = new bytes32[](n);
        for (uint256 i; i < n; ++i) {
            topics[i] = stored.topics[i];
        }
        return _dropEvent(stored.chainId, stored.emitter, topics, stored.data);
    }

    function _callbackDropped(uint256 index) internal view returns (bool) {
        StoredCallback storage stored = callbackQueue[index];
        return _dropCallback(stored.chainId, stored.recipient, stored.payload);
    }

    function _eligibleEvents(uint256 clock_) internal view returns (uint256[] memory idxs) {
        uint256 n = eventQueue.length;
        uint256 count;
        for (uint256 i; i < n; ++i) {
            if (_eventReady(i, clock_)) ++count;
        }
        idxs = new uint256[](count);
        uint256 w;
        for (uint256 i; i < n; ++i) {
            if (_eventReady(i, clock_)) idxs[w++] = i;
        }
    }

    function _eligibleCallbacks(uint256 clock_) internal view returns (uint256[] memory idxs) {
        uint256 n = callbackQueue.length;
        uint256 count;
        for (uint256 i; i < n; ++i) {
            if (_callbackReady(i, clock_)) ++count;
        }
        idxs = new uint256[](count);
        uint256 w;
        for (uint256 i; i < n; ++i) {
            if (_callbackReady(i, clock_)) idxs[w++] = i;
        }
    }

    function _eventReady(uint256 index, uint256 clock_) internal view returns (bool) {
        StoredEvent storage stored = eventQueue[index];
        if (stored.state != ItemState.Pending) return false;
        uint256 wait = eventPolicy.mode == Mode.Delay ? eventPolicy.n : 0;
        return stored.bornStep + wait <= clock_;
    }

    function _callbackReady(uint256 index, uint256 clock_) internal view returns (bool) {
        StoredCallback storage stored = callbackQueue[index];
        if (stored.state != ItemState.Pending) return false;
        uint256 wait = callbackPolicy.mode == Mode.Delay ? callbackPolicy.n : 0;
        return stored.bornStep + wait <= clock_;
    }

    function _hasPending() internal view returns (bool) {
        uint256 n = eventQueue.length;
        for (uint256 i; i < n; ++i) {
            if (eventQueue[i].state == ItemState.Pending) return true;
        }
        n = callbackQueue.length;
        for (uint256 i; i < n; ++i) {
            if (callbackQueue[i].state == ItemState.Pending) return true;
        }
        return false;
    }

    function _reorder(uint256[] memory idxs, DeliveryPolicy memory policy) internal pure {
        if (policy.mode == Mode.LIFO) {
            _reverse(idxs);
        } else if (policy.mode == Mode.Shuffle) {
            _shuffle(idxs, policy.seed);
        }
    }

    function _reverse(uint256[] memory items) internal pure {
        uint256 n = items.length;
        for (uint256 i; i < n / 2; ++i) {
            uint256 j = n - 1 - i;
            (items[i], items[j]) = (items[j], items[i]);
        }
    }

    /// @dev Fisher-Yates. `j = keccak256(abi.encode(seed, i)) % (i + 1)`, `i` from `n - 1` to `1`.
    ///      The same seed and the same capture order produce the same permutation.
    function _shuffle(uint256[] memory items, uint256 seed) internal pure {
        uint256 n = items.length;
        if (n < 2) return;
        for (uint256 i = n - 1; i > 0; --i) {
            uint256 j = uint256(keccak256(abi.encode(seed, i))) % (i + 1);
            if (i != j) (items[i], items[j]) = (items[j], items[i]);
        }
    }
}
