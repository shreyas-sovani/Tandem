// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {OrderStatus} from "../../src/types/TandemTypes.sol";
import {TandemHarness} from "./TandemHarness.sol";

/// @notice Echo spoke. Stands in for `TandemSpoke` while that contract still reverts.
/// @dev `bridge` / `addLiquidity` / `requestRefund` / `poke` match the production selectors so
///      `TandemHarness` can call them in stub mode. `Signal` is the event the echo reactive
///      subscribes to. `onCallback` records the proxy-injected requester.
contract HarnessEchoSpoke {
    event Signal(uint256 indexed nonce, uint256 indexed salt);
    event Other(uint256 indexed nonce);

    uint256 public bridgeCount;
    address[] public bridgeSenders;
    bytes32[] public deposits;
    address[] public depositCallers;
    bytes32[] public refunds;
    address[] public refundCallers;
    bytes32[] public pokes;
    address[] public pokeCallers;

    struct Hit {
        address sender;
        uint256 nonce;
        uint256 chainId;
    }

    Hit[] internal _hits;

    function signal(uint256 nonce, uint256 salt) external {
        emit Signal(nonce, salt);
    }

    function other(uint256 nonce) external {
        emit Other(nonce);
    }

    function bridge(
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) external returns (bytes32 orderId) {
        orderId = keccak256(
            abi.encode(
                block.chainid,
                msg.sender,
                dstChainId,
                recipient,
                amount,
                maxFeeBps,
                deadline,
                ++bridgeCount
            )
        );
        bridgeSenders.push(msg.sender);
        emit Signal(uint256(orderId), uint256(uint160(msg.sender)));
    }

    function addLiquidity(uint256 amount) external returns (bytes32 depositId) {
        depositId =
            keccak256(abi.encode("deposit", block.chainid, msg.sender, amount, deposits.length));
        deposits.push(depositId);
        depositCallers.push(msg.sender);
    }

    function requestRefund(bytes32 orderId) external {
        refunds.push(orderId);
        refundCallers.push(msg.sender);
    }

    function poke(bytes32 orderId) external {
        pokes.push(orderId);
        pokeCallers.push(msg.sender);
    }

    function onCallback(address sender, uint256 nonce) external {
        _hits.push(Hit({sender: sender, nonce: nonce, chainId: block.chainid}));
    }

    function hitCount() external view returns (uint256) {
        return _hits.length;
    }

    function hit(uint256 index) external view returns (Hit memory) {
        return _hits[index];
    }

    function callbackNonces() external view returns (uint256[] memory out) {
        out = new uint256[](_hits.length);
        for (uint256 i; i < _hits.length; ++i) {
            out[i] = _hits[i].nonce;
        }
    }

    function callbackSenders() external view returns (address[] memory out) {
        out = new address[](_hits.length);
        for (uint256 i; i < _hits.length; ++i) {
            out[i] = _hits[i].sender;
        }
    }

    function callbackChainIds() external view returns (uint256[] memory out) {
        out = new uint256[](_hits.length);
        for (uint256 i; i < _hits.length; ++i) {
            out[i] = _hits[i].chainId;
        }
    }
}

/// @notice Echo reactive. Subscribes to each echo spoke on its real chain id and contract.
/// @dev Topics other than topic0 use `REACTIVE_IGNORE`. Chain id and contract are exact, because
///      the mock does not treat `0` or `address(0)` as wildcards.
contract HarnessEchoReactive is AbstractReactive {
    uint64 internal constant CALLBACK_GAS = 400_000;

    struct Seen {
        uint256 nonce;
        uint256 chainId;
        address emitter;
        uint256 blockNumber;
        uint256 logIndex;
        uint256 txHash;
        uint256 opCode;
        uint256 reactChainId;
    }

    Seen[] internal _seen;

    constructor(
        address baseSpoke_,
        uint256 baseChainId_,
        address unichainSpoke_,
        uint256 unichainChainId_
    ) {
        uint256 topic0 = uint256(HarnessEchoSpoke.Signal.selector);
        SYSTEM.subscribe(
            baseChainId_, baseSpoke_, topic0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
        SYSTEM.subscribe(
            unichainChainId_,
            unichainSpoke_,
            topic0,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE
        );
    }

    function react(IReactive.LogRecord calldata log_) external override onlySystem {
        _seen.push(
            Seen({
                nonce: log_.topic1,
                chainId: log_.chainId,
                emitter: log_.contractAddress,
                blockNumber: log_.blockNumber,
                logIndex: log_.logIndex,
                txHash: log_.txHash,
                opCode: log_.opCode,
                reactChainId: block.chainid
            })
        );
        bytes memory payload =
            abi.encodeWithSelector(HarnessEchoSpoke.onCallback.selector, address(0), log_.topic1);
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: log_.chainId,
                recipient: log_.contractAddress,
                gasLimit: CALLBACK_GAS,
                payload: payload
            })
        );
    }

    function seenCount() external view returns (uint256) {
        return _seen.length;
    }

    function seen(uint256 index) external view returns (Seen memory) {
        return _seen[index];
    }

    function seenNonces() external view returns (uint256[] memory out) {
        out = new uint256[](_seen.length);
        for (uint256 i; i < _seen.length; ++i) {
            out[i] = _seen[i].nonce;
        }
    }
}

/// @notice Subscribes to whatever criteria the test asks for, and counts `react` calls.
contract HarnessProbe is AbstractReactive {
    uint256 public hits;

    function watch(
        uint256 chainId,
        address target,
        uint256 topic0,
        uint256 topic1,
        uint256 topic2,
        uint256 topic3
    ) external {
        SYSTEM.subscribe(chainId, target, topic0, topic1, topic2, topic3);
    }

    function react(IReactive.LogRecord calldata) external override onlySystem {
        hits++;
    }
}

/// @notice Burns enough cold `SSTORE`s to exceed the 600_000 `react` budget.
contract HarnessGasHog is AbstractReactive {
    function watch(uint256 chainId, address target, uint256 topic0) external {
        SYSTEM.subscribe(chainId, target, topic0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function react(IReactive.LogRecord calldata) external override onlySystem {
        for (uint256 i; i < 40; ++i) {
            assembly {
                sstore(add(i, 1), timestamp())
            }
        }
    }
}

/// @notice Proves each delivery policy against echo contracts, not the production spoke or hub.
contract TandemHarnessTest is TandemHarness {
    uint8 internal constant DROP_ODD_TOPIC = 1;
    uint8 internal constant DROP_ODD_CALLBACK = 1;

    uint256 internal constant SHUFFLE_SEED = 42;
    uint256 internal constant OTHER_SEED = 99;

    HarnessEchoSpoke internal baseEcho;
    HarnessEchoSpoke internal uniEcho;
    HarnessEchoReactive internal echo;

    uint8 internal eventDropKind;
    uint8 internal callbackDropKind;

    function setUp() public override {
        super.setUp();
        baseEcho = new HarnessEchoSpoke();
        uniEcho = new HarnessEchoSpoke();
        echo = new HarnessEchoReactive(
            address(baseEcho), BASE_SEPOLIA, address(uniEcho), UNICHAIN_SEPOLIA
        );
        useSubjects(address(echo), address(baseEcho), address(uniEcho));
        discardCaptured();
    }

    function _shouldDropEvent(EventRef memory ev) internal view override returns (bool) {
        if (eventDropKind == DROP_ODD_TOPIC) return ev.topic1 % 2 == 1;
        return false;
    }

    function _shouldDropCallback(CallbackRef memory cb) internal view override returns (bool) {
        if (callbackDropKind == DROP_ODD_CALLBACK) return _payloadNonce(cb.payload) % 2 == 1;
        return false;
    }

    function test_fixtures_etchedSystemProxiesTokensClockAndStubMode() public view {
        assertEq(address(system), SYSTEM_ADDRESS);
        assertGt(SYSTEM_ADDRESS.code.length, 0);
        assertEq(
            system.REACTIVE_IGNORE(),
            0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad
        );
        assertTrue(address(baseProxy) != address(unichainProxy));
        assertEq(address(proxyOf[BASE_SEPOLIA]), address(baseProxy));
        assertEq(address(proxyOf[UNICHAIN_SEPOLIA]), address(unichainProxy));
        assertTrue(address(baseToken) != address(unichainToken));
        assertEq(baseToken.decimals(), 6);
        assertEq(unichainToken.decimals(), 6);
        assertEq(uint256(clock.timestampMs()), block.timestamp * 1000);
        assertTrue(stubMode);
        assertEq(hub, address(echo));
        assertEq(baseSpoke, address(baseEcho));
        assertEq(unichainSpoke, address(uniEcho));
    }

    function test_onChain_setsChainIdBeforeTheNextCall() public {
        onChain(BASE_SEPOLIA);
        assertEq(block.chainid, BASE_SEPOLIA);
        onChain(UNICHAIN_SEPOLIA);
        assertEq(block.chainid, UNICHAIN_SEPOLIA);
        onChain(LASNA_CHAIN_ID);
        assertEq(block.chainid, LASNA_CHAIN_ID);
    }

    function test_fifo_deliversEventsAndCallbacksInOrder() public {
        _emit(3);
        uint256 steps = _pump(same(DeliveryMode.FIFO));
        assertEq(steps, 1);
        _assertBase(3);
        _assertSenders(address(echo));
        assertGt(reactGasCount(), 0);
        for (uint256 i; i < reactGasCount(); ++i) {
            assertGt(reactGas(i), 0);
            assertLe(reactGas(i), REACT_GAS_BUDGET);
        }
    }

    function test_secondPump_doesNotRedeliver() public {
        _emit(2);
        _pump(same(DeliveryMode.FIFO));
        uint256 steps = _pump(same(DeliveryMode.FIFO));
        assertEq(steps, 0);
        _assertBase(2);
        assertEq(pendingEventCount(), 0);
        assertEq(pendingCallbackCount(), 0);
    }

    function test_lifo_reversesEvents() public {
        _emit(3);
        Policy memory policy = same(DeliveryMode.LIFO);
        policy.callbacks = DeliveryMode.FIFO;
        _pump(policy);
        uint256[] memory reversed = _seq(1, 3);
        reversed = _reverse(reversed);
        _assertBaseArrays(reversed, reversed);
    }

    function test_lifo_reversesCallbacksWithoutReversingEvents() public {
        _emit(3);
        Policy memory policy = same(DeliveryMode.FIFO);
        policy.callbacks = DeliveryMode.LIFO;
        _pump(policy);
        _assertBaseArrays(_seq(1, 3), _reverse(_seq(1, 3)));
    }

    function test_shuffle_fixedSeedIsDeterministicAndApplied() public {
        uint256[] memory values = _seq(1, 6);
        uint256[] memory first = permutation(values, SHUFFLE_SEED);
        uint256[] memory second = permutation(values, SHUFFLE_SEED);
        assertEq(first, second, "same seed");
        assertFalse(_same(first, values), "seed is not identity");
        assertFalse(_same(first, permutation(values, OTHER_SEED)), "seeds differ");
        assertEq(_sort(first), values, "permutation");

        _emit(6);
        Policy memory policy = same(DeliveryMode.Shuffle);
        policy.eventSeed = SHUFFLE_SEED;
        policy.callbacks = DeliveryMode.FIFO;
        _pump(policy);
        _assertBaseArrays(first, first);
    }

    function test_duplicate_pZeroDeliversOnce() public {
        _emit(3);
        Policy memory policy = same(DeliveryMode.Duplicate);
        policy.eventP = 0;
        policy.callbacks = DeliveryMode.FIFO;
        _pump(policy);
        _assertBase(3);
    }

    function test_duplicate_pMaxDeliversEachEventTwice() public {
        _emit(3);
        Policy memory policy = same(DeliveryMode.Duplicate);
        policy.eventP = DUPLICATE_BPS;
        policy.callbacks = DeliveryMode.FIFO;
        _pump(policy);
        _assertBaseArrays(_pairs(3), _pairs(3));
    }

    function test_duplicate_callbacksRepeatIndependentlyOfEvents() public {
        _emit(3);
        Policy memory policy = same(DeliveryMode.FIFO);
        policy.callbacks = DeliveryMode.Duplicate;
        policy.callbackP = DUPLICATE_BPS;
        _pump(policy);
        _assertBaseArrays(_seq(1, 3), _pairs(3));
    }

    function test_drop_predicateSkipsOddEvents_andHealRedeliversThem() public {
        _emit(4);
        eventDropKind = DROP_ODD_TOPIC;
        Policy memory policy = same(DeliveryMode.Drop);
        policy.callbacks = DeliveryMode.FIFO;
        _pump(policy);
        assertEq(echo.seenNonces(), _evens(4), "kept");
        assertEq(droppedEventCount(), 2);
        assertEq(baseEcho.callbackNonces(), _evens(4));

        heal();
        assertEq(echo.seenNonces(), _concat(_evens(4), _odds(4)), "healed reacts");
        assertEq(baseEcho.callbackNonces(), _concat(_evens(4), _odds(4)), "healed callbacks");
        assertEq(droppedEventCount(), 0);
        assertEq(pendingEventCount(), 0);
    }

    function test_drop_predicateSkipsOddCallbacks_andHealRedeliversThem() public {
        _emit(4);
        callbackDropKind = DROP_ODD_CALLBACK;
        Policy memory policy = same(DeliveryMode.FIFO);
        policy.callbacks = DeliveryMode.Drop;
        _pump(policy);
        assertEq(echo.seenNonces(), _seq(1, 4), "all events reacted");
        assertEq(baseEcho.callbackNonces(), _evens(4), "even callbacks");
        assertEq(droppedCallbackCount(), 2);

        uint256 reacts = echo.seenCount();
        heal();
        assertEq(echo.seenCount(), reacts, "heal did not re-react");
        assertEq(baseEcho.callbackNonces(), _concat(_evens(4), _odds(4)));
        assertEq(droppedCallbackCount(), 0);
    }

    function test_delay_holdsEventsForNPumpsThenDeliversFifo() public {
        _emit(2);
        Policy memory policy = same(DeliveryMode.Delay);
        policy.eventDelay = 2;
        policy.callbacks = DeliveryMode.FIFO;

        _pump(policy);
        assertEq(echo.seenCount(), 0);
        assertEq(pendingEventCount(), 2);
        assertEq(baseEcho.hitCount(), 0);

        _pump(policy);
        assertEq(echo.seenCount(), 0);
        assertEq(pendingEventCount(), 2);

        _pump(policy);
        _assertBase(2);
        assertEq(pendingEventCount(), 0);
    }

    function test_delay_holdsCallbacksUntilTheNextPump() public {
        _emit(3);
        Policy memory policy = same(DeliveryMode.FIFO);
        policy.callbacks = DeliveryMode.Delay;
        policy.callbackDelay = 1;

        _pump(policy);
        assertEq(echo.seenNonces(), _seq(1, 3));
        assertEq(baseEcho.hitCount(), 0);
        assertEq(pendingCallbackCount(), 3);

        _pump(policy);
        assertEq(echo.seenCount(), 3);
        assertEq(baseEcho.callbackNonces(), _seq(1, 3));
        assertEq(pendingCallbackCount(), 0);
    }

    function test_logRecord_isMonotonicPerChainWithUniqueTxHashAndTopicCount() public {
        _signal(BASE_SEPOLIA, 1);
        _signal(BASE_SEPOLIA, 2);
        _signal(UNICHAIN_SEPOLIA, 7);
        _signal(BASE_SEPOLIA, 3);
        _pump(same(DeliveryMode.FIFO));

        assertEq(echo.seenCount(), 4);
        _assertRow(0, 1, BASE_SEPOLIA, address(baseEcho), 1, 0);
        _assertRow(1, 2, BASE_SEPOLIA, address(baseEcho), 2, 1);
        _assertRow(2, 7, UNICHAIN_SEPOLIA, address(uniEcho), 1, 0);
        _assertRow(3, 3, BASE_SEPOLIA, address(baseEcho), 3, 2);

        uint256[] memory hashes = new uint256[](4);
        for (uint256 i; i < 4; ++i) {
            HarnessEchoReactive.Seen memory row = echo.seen(i);
            assertEq(row.opCode, 3, "opCode is topic count");
            assertEq(row.reactChainId, LASNA_CHAIN_ID);
            hashes[i] = row.txHash;
        }
        for (uint256 i; i < 4; ++i) {
            for (uint256 j = i + 1; j < 4; ++j) {
                assertTrue(hashes[i] != hashes[j], "txHash unique");
            }
        }
        assertEq(baseEcho.callbackChainIds(), _three(BASE_SEPOLIA, BASE_SEPOLIA, BASE_SEPOLIA));
        // The fourth callback is on Unichain, recorded by that echo, not the base one.
        assertEq(uniEcho.callbackChainIds(), _one(UNICHAIN_SEPOLIA));
        assertEq(uniEcho.callbackNonces(), _one(7));
        assertEq(baseEcho.callbackNonces(), _three(1, 2, 3));
        _assertSenders(address(echo));
        assertEq(uniEcho.callbackSenders()[0], address(echo));
    }

    function test_chainIdZeroAndAddressZeroAreNotWildcards() public {
        uint256 topic0 = uint256(HarnessEchoSpoke.Signal.selector);
        uint256 ignore = system.REACTIVE_IGNORE();

        HarnessProbe chainZero = new HarnessProbe();
        HarnessProbe addressZero = new HarnessProbe();
        HarnessProbe topicZero = new HarnessProbe();
        chainZero.watch(0, address(baseEcho), ignore, ignore, ignore, ignore);
        addressZero.watch(BASE_SEPOLIA, address(0), ignore, ignore, ignore, ignore);
        topicZero.watch(BASE_SEPOLIA, address(baseEcho), topic0, 0, 0, 0);

        _signal(BASE_SEPOLIA, 5);
        onChain(BASE_SEPOLIA);
        baseEcho.other(9);
        _pump(same(DeliveryMode.FIFO));

        assertEq(echo.seenNonces(), _one(5), "exact subscription matched");
        assertEq(chainZero.hits(), 0, "chain id 0 is exact");
        assertEq(addressZero.hits(), 0, "address(0) is exact");
        assertEq(topicZero.hits(), 0, "topic 0 is exact; REACTIVE_IGNORE is the wildcard");
        assertEq(baseEcho.callbackNonces(), _one(5));
        assertEq(pendingEventCount(), 0);
    }

    function test_gasProbe_revertsWhenReactExceedsBudget() public {
        HarnessEchoSpoke side = new HarnessEchoSpoke();
        observe(address(side));
        HarnessGasHog hog = new HarnessGasHog();
        hog.watch(BASE_SEPOLIA, address(side), uint256(HarnessEchoSpoke.Signal.selector));

        onChain(BASE_SEPOLIA);
        side.signal(1, 0);
        vm.expectRevert();
        this.pump(same(DeliveryMode.FIFO));
    }

    function test_stubHelpers_recordIntentsAgainstEchoes() public {
        assertTrue(stubMode);
        address alice = makeAddr("alice");
        uint64 deadline = uint64(block.timestamp + 1 days);

        bytes32 orderId =
            userBridge(alice, BASE_SEPOLIA, UNICHAIN_SEPOLIA, alice, 5e6, 30, deadline);
        assertTrue(orderId != bytes32(0));
        assertEq(intentCount(), 1);
        Intent memory bridged = intents(0);
        assertEq(uint8(bridged.kind), uint8(IntentKind.Bridge));
        assertEq(bridged.chainId, BASE_SEPOLIA);
        assertEq(bridged.dstChainId, UNICHAIN_SEPOLIA);
        assertEq(bridged.actor, alice);
        assertEq(bridged.recipient, alice);
        assertEq(bridged.amount, 5e6);
        assertEq(uint256(bridged.maxFeeBps), 30);
        assertEq(uint256(bridged.deadline), uint256(deadline));
        assertEq(bridged.id, orderId);
        expectOrderStatus(orderId, OrderStatus.AwaitingConfirm);
        assertEq(baseEcho.bridgeSenders(0), alice);
        assertEq(pendingEventCount(), 1);
        assertEq(pendingEventChain(0), BASE_SEPOLIA);
        assertEq(pendingEventTopic1(0), uint256(orderId));

        bytes32 depositId = lpDeposit(alice, UNICHAIN_SEPOLIA, 10e6);
        assertEq(intentCount(), 2);
        assertEq(uint8(intents(1).kind), uint8(IntentKind.LpDeposit));
        assertEq(intents(1).chainId, UNICHAIN_SEPOLIA);
        assertEq(intents(1).id, depositId);
        assertEq(uniEcho.deposits(0), depositId);
        assertEq(uniEcho.depositCallers(0), alice);
        assertEq(pendingEventCount(), 1, "lp echo does not emit Signal");

        requestRefund(alice, BASE_SEPOLIA, orderId);
        expectOrderStatus(orderId, OrderStatus.RefundPending);
        assertEq(baseEcho.refunds(0), orderId);
        assertEq(baseEcho.refundCallers(0), alice);
        assertEq(uint8(intents(2).kind), uint8(IntentKind.Refund));

        uint256 timestampBefore = block.timestamp;
        warp(45);
        assertEq(block.timestamp, timestampBefore + 45);
        assertEq(uint256(clock.timestampMs()), block.timestamp * 1000);

        poke(alice, BASE_SEPOLIA, orderId);
        expectOrderStatus(orderId, OrderStatus.RefundPending);
        assertEq(pokesOf[orderId], 1);
        assertEq(baseEcho.pokes(0), orderId);
        assertEq(baseEcho.pokeCallers(0), alice);
        assertEq(uint8(intents(3).kind), uint8(IntentKind.Poke));
        assertEq(intentCount(), 4);
    }

    function _pump(Policy memory policy) internal returns (uint256 steps) {
        steps = pump(policy);
        uint256 n = reactGasCount();
        for (uint256 i; i < n; ++i) {
            assertGt(reactGas(i), 0);
            assertLe(reactGas(i), REACT_GAS_BUDGET);
        }
    }

    function _emit(uint256 n) internal {
        for (uint256 i = 1; i <= n; ++i) {
            _signal(BASE_SEPOLIA, i);
        }
    }

    function _signal(uint256 chainId, uint256 nonce) internal {
        onChain(chainId);
        if (chainId == BASE_SEPOLIA) baseEcho.signal(nonce, 0);
        else if (chainId == UNICHAIN_SEPOLIA) uniEcho.signal(nonce, 0);
        else revert UnknownChain(chainId);
    }

    function _assertBase(uint256 n) internal view {
        _assertBaseArrays(_seq(1, n), _seq(1, n));
    }

    function _assertBaseArrays(uint256[] memory reacts, uint256[] memory callbacks) internal view {
        assertEq(echo.seenNonces(), reacts, "react order");
        assertEq(baseEcho.callbackNonces(), callbacks, "callback order");
    }

    function _assertSenders(address sender) internal view {
        address[] memory senders = baseEcho.callbackSenders();
        for (uint256 i; i < senders.length; ++i) {
            assertEq(senders[i], sender, "injected requester");
        }
    }

    function _assertRow(
        uint256 index,
        uint256 nonce,
        uint256 chainId,
        address emitter,
        uint256 blockNumber,
        uint256 logIndex
    ) internal view {
        HarnessEchoReactive.Seen memory row = echo.seen(index);
        assertEq(row.nonce, nonce);
        assertEq(row.chainId, chainId);
        assertEq(row.emitter, emitter);
        assertEq(row.blockNumber, blockNumber);
        assertEq(row.logIndex, logIndex);
        assertGt(row.txHash, 0);
    }

    function _seq(uint256 from, uint256 to) internal pure returns (uint256[] memory out) {
        out = new uint256[](to - from + 1);
        for (uint256 i; i < out.length; ++i) {
            out[i] = from + i;
        }
    }

    function _one(uint256 value) internal pure returns (uint256[] memory out) {
        out = new uint256[](1);
        out[0] = value;
    }

    function _three(uint256 a, uint256 b, uint256 c) internal pure returns (uint256[] memory out) {
        out = new uint256[](3);
        out[0] = a;
        out[1] = b;
        out[2] = c;
    }

    function _pairs(uint256 n) internal pure returns (uint256[] memory out) {
        out = new uint256[](n * 2);
        for (uint256 i; i < n; ++i) {
            out[i * 2] = i + 1;
            out[i * 2 + 1] = i + 1;
        }
    }

    function _evens(uint256 n) internal pure returns (uint256[] memory out) {
        uint256 count = n / 2;
        out = new uint256[](count);
        uint256 k;
        for (uint256 i = 1; i <= n; ++i) {
            if (i % 2 == 0) out[k++] = i;
        }
    }

    function _odds(uint256 n) internal pure returns (uint256[] memory out) {
        out = new uint256[]((n + 1) / 2);
        uint256 k;
        for (uint256 i = 1; i <= n; ++i) {
            if (i % 2 == 1) out[k++] = i;
        }
    }

    function _concat(uint256[] memory a, uint256[] memory b)
        internal
        pure
        returns (uint256[] memory out)
    {
        out = new uint256[](a.length + b.length);
        for (uint256 i; i < a.length; ++i) {
            out[i] = a[i];
        }
        for (uint256 i; i < b.length; ++i) {
            out[a.length + i] = b[i];
        }
    }

    function _reverse(uint256[] memory input) internal pure returns (uint256[] memory out) {
        out = new uint256[](input.length);
        for (uint256 i; i < input.length; ++i) {
            out[i] = input[input.length - 1 - i];
        }
    }

    function _sort(uint256[] memory input) internal pure returns (uint256[] memory out) {
        out = new uint256[](input.length);
        for (uint256 i; i < input.length; ++i) {
            out[i] = input[i];
        }
        for (uint256 i; i < out.length; ++i) {
            for (uint256 j = i + 1; j < out.length; ++j) {
                if (out[j] < out[i]) (out[i], out[j]) = (out[j], out[i]);
            }
        }
    }

    function _same(uint256[] memory a, uint256[] memory b) internal pure returns (bool) {
        return keccak256(abi.encode(a)) == keccak256(abi.encode(b));
    }

    /// @dev Second ABI word of a callback payload. The proxy overwrites the first argument only.
    function _payloadNonce(bytes memory payload) internal pure returns (uint256 word) {
        if (payload.length < 68) return 0;
        assembly {
            word := mload(add(payload, 68))
        }
    }
}
