// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {OrderStatus} from "../../src/types/TandemTypes.sol";
import {TandemHarness} from "./TandemHarness.sol";

/// @notice Spoke stand-in. Records helper actions and emits the logs the harness captures.
///         It is not `TandemSpoke` and does not escrow tokens.
contract EchoSpoke {
    enum Kind {
        None,
        Bridge,
        Deposit,
        Refund,
        Poke
    }

    struct Action {
        Kind kind;
        address actor;
        bytes32 id;
        uint256 amount;
        uint256 chainId;
        uint256 dstChainId;
        address recipient;
        uint16 maxFeeBps;
        uint64 deadline;
    }

    event Ping(uint256 indexed id);
    event Bare(uint256 value);
    event Wide(uint256 indexed a, uint256 indexed b, uint256 indexed c);

    uint256 public nonce;
    Action[] internal _actions;
    address[] internal _takenSender;
    address[] internal _takenCaller;
    uint256[] internal _takenId;
    uint256[] internal _takenChain;

    function actionCount() external view returns (uint256) {
        return _actions.length;
    }

    function actionAt(uint256 index) external view returns (Action memory) {
        return _actions[index];
    }

    function noteBridge(
        address user,
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) external returns (bytes32 id) {
        id = keccak256(abi.encode(block.chainid, user, nonce));
        nonce++;
        _actions.push(
            Action({
                kind: Kind.Bridge,
                actor: user,
                id: id,
                amount: amount,
                chainId: block.chainid,
                dstChainId: dstChainId,
                recipient: recipient,
                maxFeeBps: maxFeeBps,
                deadline: deadline
            })
        );
    }

    function noteDeposit(address lp, uint256 amount) external returns (bytes32 id) {
        id = keccak256(abi.encode("deposit", block.chainid, lp, nonce));
        nonce++;
        _actions.push(
            Action({
                kind: Kind.Deposit,
                actor: lp,
                id: id,
                amount: amount,
                chainId: block.chainid,
                dstChainId: 0,
                recipient: address(0),
                maxFeeBps: 0,
                deadline: 0
            })
        );
    }

    function noteRefund(address caller, bytes32 orderId) external {
        _actions.push(
            Action({
                kind: Kind.Refund,
                actor: caller,
                id: orderId,
                amount: 0,
                chainId: block.chainid,
                dstChainId: 0,
                recipient: address(0),
                maxFeeBps: 0,
                deadline: 0
            })
        );
    }

    function notePoke(address caller, bytes32 orderId) external {
        _actions.push(
            Action({
                kind: Kind.Poke,
                actor: caller,
                id: orderId,
                amount: 0,
                chainId: block.chainid,
                dstChainId: 0,
                recipient: address(0),
                maxFeeBps: 0,
                deadline: 0
            })
        );
    }

    function ping(uint256 id) external {
        emit Ping(id);
    }

    function bare(uint256 value) external {
        emit Bare(value);
    }

    function wide(uint256 a, uint256 b, uint256 c) external {
        emit Wide(a, b, c);
    }

    /// @dev First argument is whatever the proxy writes over payload bytes [4:36].
    function take(address sender, uint256 id) external {
        _takenSender.push(sender);
        _takenCaller.push(msg.sender);
        _takenId.push(id);
        _takenChain.push(block.chainid);
    }

    function takenCount() external view returns (uint256) {
        return _takenId.length;
    }

    function takenId(uint256 index) external view returns (uint256) {
        return _takenId[index];
    }

    function takenSender(uint256 index) external view returns (address) {
        return _takenSender[index];
    }

    function takenCaller(uint256 index) external view returns (address) {
        return _takenCaller[index];
    }

    function takenChain(uint256 index) external view returns (uint256) {
        return _takenChain[index];
    }

    function clearTaken() external {
        delete _takenSender;
        delete _takenCaller;
        delete _takenId;
        delete _takenChain;
    }
}

/// @notice Reactive stand-in. Records every `LogRecord` the harness delivers.
contract EchoHub is AbstractReactive {
    uint64 public constant CALLBACK_GAS = 500_000;

    struct Seen {
        uint256 chainId;
        address emitter;
        uint256 opCode;
        uint256 blockNumber;
        uint256 logIndex;
        uint256 txHash;
        uint256 topic0;
        uint256 topic1;
        uint256 reactChainId;
        bytes data;
    }

    Seen[] internal _seen;
    mapping(bytes32 orderId => OrderStatus status) public statusOf;
    uint256[] public warps;

    uint256 public extraGas;
    uint256 public sink;
    bool public mirror;
    uint256 public mirrorChain;
    address public mirrorTo;

    function subscribe(
        uint256 chainId,
        address target,
        uint256 topic0,
        uint256 topic1,
        uint256 topic2,
        uint256 topic3
    ) external {
        SYSTEM.subscribe(chainId, target, topic0, topic1, topic2, topic3);
    }

    function setExtraGas(uint256 target) external {
        extraGas = target;
    }

    function setMirror(uint256 chainId, address recipient) external {
        mirror = true;
        mirrorChain = chainId;
        mirrorTo = recipient;
    }

    function setStatus(bytes32 orderId, OrderStatus status) external {
        statusOf[orderId] = status;
    }

    function noteWarp(uint256 timestamp) external {
        warps.push(timestamp);
    }

    function queue(uint256 chainId, address recipient, uint256 id) external {
        _request(chainId, recipient, id);
    }

    function seenCount() external view returns (uint256) {
        return _seen.length;
    }

    function seenAt(uint256 index) external view returns (Seen memory) {
        return _seen[index];
    }

    function clear() external {
        delete _seen;
    }

    function react(IReactive.LogRecord calldata log_) external override onlySystem {
        if (extraGas != 0) _burn(extraGas);

        Seen storage row = _seen.push();
        row.chainId = log_.chainId;
        row.emitter = log_.contractAddress;
        row.opCode = log_.opCode;
        row.blockNumber = log_.blockNumber;
        row.logIndex = log_.logIndex;
        row.txHash = log_.txHash;
        row.topic0 = log_.topic0;
        row.topic1 = log_.topic1;
        row.data = log_.data;
        row.reactChainId = block.chainid;

        if (mirror && log_.opCode >= 2) _request(mirrorChain, mirrorTo, log_.topic1);
    }

    function _request(uint256 chainId, address recipient, uint256 id) internal {
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: chainId,
                recipient: recipient,
                gasLimit: CALLBACK_GAS,
                payload: abi.encodeWithSelector(EchoSpoke.take.selector, address(0), id)
            })
        );
    }

    function _burn(uint256 target) internal {
        uint256 start = gasleft();
        uint256 guard;
        while (start - gasleft() < target) {
            sink += 1;
            guard++;
            if (guard > 100_000) break;
        }
    }
}

/// @notice Self-test for `TandemHarness`. Policies run against `EchoHub` and `EchoSpoke`.
contract TandemHarnessTest is TandemHarness {
    uint256 internal constant DROPPED = type(uint256).max;

    EchoHub internal echoHub;
    EchoSpoke internal baseEcho;
    EchoSpoke internal uniEcho;

    function setUp() public override {
        super.setUp();
        echoHub = new EchoHub();
        baseEcho = new EchoSpoke();
        uniEcho = new EchoSpoke();
        _wireSubjects(address(echoHub), address(baseEcho), address(uniEcho));
        vm.label(address(echoHub), "echoHub");
        vm.label(address(baseEcho), "baseEcho");
        vm.label(address(uniEcho), "uniEcho");
        discardRecordedLogs();
    }

    // -------------------------------------------------------------------------
    // Self-test actions. These overrides record on `EchoSpoke` and `EchoHub`.
    // They do not call production `TandemSpoke` user functions
    // (`bridge`, `addLiquidity`, `requestRefund`, `poke`). `warp` still advances
    // the Foundry timestamp and `MockMsClock`, then records that timestamp on the
    // echo hub. `expectOrderStatus` reads the status the echo hub stored.
    // -------------------------------------------------------------------------

    function userBridge(
        uint256 srcChainId,
        address user,
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) internal override returns (bytes32 orderId) {
        onChain(srcChainId);
        orderId =
            _echo(srcChainId).noteBridge(user, dstChainId, recipient, amount, maxFeeBps, deadline);
        echoHub.setStatus(orderId, OrderStatus.Queued);
    }

    function lpDeposit(uint256 chainId, address lp, uint256 amount)
        internal
        override
        returns (bytes32 depositId)
    {
        onChain(chainId);
        depositId = _echo(chainId).noteDeposit(lp, amount);
    }

    function requestRefund(uint256 chainId, address caller, bytes32 orderId) internal override {
        onChain(chainId);
        _echo(chainId).noteRefund(caller, orderId);
    }

    function poke(uint256 chainId, address caller, bytes32 orderId) internal override {
        onChain(chainId);
        _echo(chainId).notePoke(caller, orderId);
    }

    function warp(uint256 timestamp) internal override {
        super.warp(timestamp);
        echoHub.noteWarp(timestamp);
    }

    function expectOrderStatus(bytes32 orderId, OrderStatus status) internal view override {
        assertEq(uint8(echoHub.statusOf(orderId)), uint8(status));
    }

    function _dropEvent(uint256, address, bytes32[] memory topics, bytes memory)
        internal
        pure
        override
        returns (bool)
    {
        return topics.length > 1 && uint256(topics[1]) == DROPPED;
    }

    function _dropCallback(uint256, address, bytes memory payload)
        internal
        pure
        override
        returns (bool)
    {
        return _callbackId(payload) == DROPPED;
    }

    function test_fixturesAreEtchedAndDeployed() public view {
        assertEq(address(system), SYSTEM_ADDRESS);
        assertEq(SYSTEM_ADDRESS.code, address(systemRuntime).code);
        assertEq(system.REACTIVE_IGNORE(), REACTIVE_IGNORE);
        assertEq(
            REACTIVE_IGNORE, 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad
        );

        assertTrue(address(baseProxy) != address(0));
        assertTrue(address(uniProxy) != address(0));
        assertTrue(address(baseProxy) != address(uniProxy));
        assertEq(address(proxyOf[BASE_SEPOLIA]), address(baseProxy));
        assertEq(address(proxyOf[UNI_SEPOLIA]), address(uniProxy));

        assertTrue(address(baseToken) != address(uniToken));
        assertEq(baseToken.decimals(), 6);
        assertEq(uniToken.decimals(), 6);
        assertGt(address(clock).code.length, 0);
        assertEq(clock.timestampMs(), 0);

        assertEq(hub, address(echoHub));
        assertEq(baseSpoke, address(baseEcho));
        assertEq(uniSpoke, address(uniEcho));
    }

    function test_onChainSetsChainId() public {
        onChain(BASE_SEPOLIA);
        assertEq(this.chain(), BASE_SEPOLIA);
        onChain(UNI_SEPOLIA);
        assertEq(this.chain(), UNI_SEPOLIA);
        onChain(LASNA);
        assertEq(this.chain(), LASNA);
    }

    function test_fifoDeliversEventsInCaptureOrderAcrossChains() public {
        _subscribeBoth();
        _emit(BASE_SEPOLIA, _one(1));
        _emit(UNI_SEPOLIA, _one(2));
        _emit(BASE_SEPOLIA, _one(3));

        pump(fifo(), fifo());

        assertEq(_ids(), _three(1, 2, 3));
        assertEq(_sourceChains(), _three(BASE_SEPOLIA, UNI_SEPOLIA, BASE_SEPOLIA));
        assertEq(echoHub.seenAt(0).emitter, address(baseEcho));
        assertEq(echoHub.seenAt(1).emitter, address(uniEcho));
        assertEq(echoHub.seenAt(2).emitter, address(baseEcho));
        _assertReactedOnLasna(3);
    }

    function test_lifoDeliversEventsNewestFirst() public {
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        _emit(BASE_SEPOLIA, _three(1, 2, 3));

        pump(lifo(), fifo());

        assertEq(_ids(), _three(3, 2, 1));
    }

    function test_shuffleOneSeedIsDeterministicAndNotFifo() public {
        uint256 seed = 1;
        uint256[] memory ids = _seq(5);
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        _emit(BASE_SEPOLIA, ids);
        pump(shuffle(seed), fifo());

        uint256[] memory first = _ids();
        assertTrue(_isPerm(first, 5), "shuffle dropped or duplicated an id");
        assertFalse(_isAsc(first), "shuffle matched FIFO");
        assertFalse(_isDesc(first), "shuffle matched LIFO");

        echoHub.clear();
        _emit(BASE_SEPOLIA, ids);
        pump(shuffle(seed), fifo());
        assertEq(_ids(), first);

        echoHub.clear();
        _emit(BASE_SEPOLIA, ids);
        pump(shuffle(seed + 1), fifo());
        assertFalse(_equal(_ids(), first), "a second seed matched the first permutation");
    }

    function test_duplicateRepeatsWhenCertainAndSkipsWhenZero() public {
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        _emit(BASE_SEPOLIA, _three(1, 2, 3));
        pump(duplicate(10_000, 1), fifo());
        assertEq(_ids(), _six(1, 1, 2, 2, 3, 3));

        echoHub.clear();
        _emit(BASE_SEPOLIA, _three(1, 2, 3));
        pump(duplicate(0, 1), fifo());
        assertEq(_ids(), _three(1, 2, 3));
    }

    function test_duplicateSeedSelectsAStableSubset() public {
        uint256 p = 5_000;
        uint256 seed = _mixedSeed(p, 6);
        uint256[] memory ids = _seq(6);
        uint256[] memory expected = _expand(ids, seed, p);

        _subscribe(BASE_SEPOLIA, address(baseEcho));
        _emit(BASE_SEPOLIA, ids);
        pump(duplicate(p, seed), fifo());
        assertEq(_ids(), expected);
        assertGt(expected.length, ids.length);
        assertLt(expected.length, ids.length * 2);

        echoHub.clear();
        _emit(BASE_SEPOLIA, ids);
        pump(duplicate(p, seed), fifo());
        assertEq(_ids(), expected);
    }

    function test_dropPredicateHoldsEventsUntilHeal() public {
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        uint256[] memory ids = new uint256[](3);
        ids[0] = 1;
        ids[1] = DROPPED;
        ids[2] = 3;
        _emit(BASE_SEPOLIA, ids);

        pump(drop(), fifo());
        assertEq(_ids(), _two(1, 3));

        heal();
        assertEq(_ids(), _three(1, 3, DROPPED));

        uint256 seen = echoHub.seenCount();
        pump(fifo(), fifo());
        assertEq(echoHub.seenCount(), seen);
    }

    function test_delayHoldsEventsForNSteps() public {
        maxSteps = 1;
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        _emit(BASE_SEPOLIA, _two(1, 2));

        pump(delay(2), fifo());
        assertEq(echoHub.seenCount(), 0);
        pump(delay(2), fifo());
        assertEq(echoHub.seenCount(), 0);
        pump(delay(2), fifo());
        assertEq(_ids(), _two(1, 2));
    }

    function test_callbackFifoAndLifoApply() public {
        echoHub.queue(UNI_SEPOLIA, address(uniEcho), 1);
        echoHub.queue(UNI_SEPOLIA, address(uniEcho), 2);
        echoHub.queue(UNI_SEPOLIA, address(uniEcho), 3);
        pump(fifo(), fifo());
        assertEq(_taken(uniEcho), _three(1, 2, 3));

        uniEcho.clearTaken();
        echoHub.queue(UNI_SEPOLIA, address(uniEcho), 1);
        echoHub.queue(UNI_SEPOLIA, address(uniEcho), 2);
        echoHub.queue(UNI_SEPOLIA, address(uniEcho), 3);
        pump(fifo(), lifo());
        assertEq(_taken(uniEcho), _three(3, 2, 1));
    }

    function test_callbackShuffleOneSeedIsDeterministic() public {
        uint256 seed = 1;
        _queue(1);
        _queue(2);
        _queue(3);
        _queue(4);
        _queue(5);
        pump(fifo(), shuffle(seed));

        uint256[] memory first = _taken(uniEcho);
        assertTrue(_isPerm(first, 5), "callback shuffle dropped or duplicated an id");
        assertFalse(_isAsc(first), "callback shuffle matched FIFO");
        assertFalse(_isDesc(first), "callback shuffle matched LIFO");

        uniEcho.clearTaken();
        _queue(1);
        _queue(2);
        _queue(3);
        _queue(4);
        _queue(5);
        pump(fifo(), shuffle(seed));
        assertEq(_taken(uniEcho), first);
    }

    function test_callbackDuplicateRepeatsInOrder() public {
        _queue(1);
        _queue(2);
        pump(fifo(), duplicate(10_000, 3));
        assertEq(_taken(uniEcho), _four(1, 1, 2, 2));

        uniEcho.clearTaken();
        _queue(1);
        _queue(2);
        pump(fifo(), duplicate(0, 3));
        assertEq(_taken(uniEcho), _two(1, 2));
    }

    function test_dropPredicateHoldsCallbacksUntilHeal() public {
        _queue(1);
        _queue(DROPPED);
        _queue(3);

        pump(fifo(), drop());
        assertEq(_taken(uniEcho), _two(1, 3));

        heal();
        assertEq(_taken(uniEcho), _three(1, 3, DROPPED));

        uint256 seen = uniEcho.takenCount();
        pump(fifo(), fifo());
        assertEq(uniEcho.takenCount(), seen);
    }

    function test_delayHoldsCallbacksForNSteps() public {
        maxSteps = 1;
        _queue(1);
        _queue(2);

        pump(fifo(), delay(2));
        assertEq(uniEcho.takenCount(), 0);
        pump(fifo(), delay(2));
        assertEq(uniEcho.takenCount(), 0);
        pump(fifo(), delay(2));
        assertEq(_taken(uniEcho), _two(1, 2));
    }

    function test_eventAndCallbackPoliciesApplySeparately() public {
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        _emit(BASE_SEPOLIA, _three(1, 2, 3));
        _queue(10);
        _queue(20);
        _queue(30);

        pump(lifo(), fifo());

        assertEq(_ids(), _three(3, 2, 1));
        assertEq(_taken(uniEcho), _three(10, 20, 30));
        assertEq(uniEcho.takenChain(0), UNI_SEPOLIA);
        assertEq(uniEcho.takenChain(1), UNI_SEPOLIA);
        assertEq(uniEcho.takenChain(2), UNI_SEPOLIA);
    }

    function test_logRecordUsesPerChainCountersAndTopicCount() public {
        _subscribeBoth();
        onChain(BASE_SEPOLIA);
        baseEcho.bare(11);
        baseEcho.wide(1, 2, 3);
        onChain(UNI_SEPOLIA);
        uniEcho.ping(9);

        pump(fifo(), fifo());

        EchoHub.Seen memory bareRow = echoHub.seenAt(0);
        EchoHub.Seen memory wideRow = echoHub.seenAt(1);
        EchoHub.Seen memory pingRow = echoHub.seenAt(2);

        assertEq(bareRow.chainId, BASE_SEPOLIA);
        assertEq(bareRow.emitter, address(baseEcho));
        assertEq(bareRow.opCode, 1);
        assertEq(bareRow.topic0, uint256(keccak256("Bare(uint256)")));
        assertEq(bareRow.topic1, 0);
        assertEq(bareRow.data, abi.encode(uint256(11)));
        assertEq(bareRow.blockNumber, 0);
        assertEq(bareRow.logIndex, 0);

        assertEq(wideRow.chainId, BASE_SEPOLIA);
        assertEq(wideRow.emitter, address(baseEcho));
        assertEq(wideRow.opCode, 4);
        assertEq(wideRow.topic0, uint256(keccak256("Wide(uint256,uint256,uint256)")));
        assertEq(wideRow.topic1, 1);
        assertEq(wideRow.data.length, 0);
        assertEq(wideRow.blockNumber, 1);
        assertEq(wideRow.logIndex, 1);
        assertGt(wideRow.blockNumber, bareRow.blockNumber);
        assertGt(wideRow.logIndex, bareRow.logIndex);

        assertEq(pingRow.chainId, UNI_SEPOLIA);
        assertEq(pingRow.emitter, address(uniEcho));
        assertEq(pingRow.opCode, 2);
        assertEq(pingRow.topic0, uint256(keccak256("Ping(uint256)")));
        assertEq(pingRow.topic1, 9);
        assertEq(pingRow.blockNumber, 0);
        assertEq(pingRow.logIndex, 0);

        assertTrue(bareRow.txHash != 0 && wideRow.txHash != 0 && pingRow.txHash != 0);
        assertTrue(bareRow.txHash != wideRow.txHash);
        assertTrue(bareRow.txHash != pingRow.txHash);
        assertTrue(wideRow.txHash != pingRow.txHash);
        _assertReactedOnLasna(3);
    }

    function test_zeroChainIdAndZeroAddressAreExact() public {
        echoHub.subscribe(
            0, address(baseEcho), REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
        onChain(BASE_SEPOLIA);
        baseEcho.ping(1);
        pump(fifo(), fifo());
        assertEq(echoHub.seenCount(), 0);

        onChain(0);
        baseEcho.ping(2);
        pump(fifo(), fifo());
        assertEq(echoHub.seenCount(), 1);
        assertEq(echoHub.seenAt(0).chainId, 0);
        assertEq(echoHub.seenAt(0).topic1, 2);
        assertEq(echoHub.seenAt(0).emitter, address(baseEcho));

        echoHub.clear();
        echoHub.subscribe(
            BASE_SEPOLIA,
            address(0),
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE
        );
        onChain(BASE_SEPOLIA);
        baseEcho.ping(3);
        pump(fifo(), fifo());
        assertEq(
            echoHub.seenCount(),
            0,
            "address(0) subscription matched a real spoke; 0 was treated as a wildcard"
        );
    }

    function test_topicWildcardIsOnlyTheStoredIgnoreSentinel() public {
        uint256 pingTopic = uint256(keccak256("Ping(uint256)"));
        echoHub.subscribe(
            BASE_SEPOLIA,
            address(baseEcho),
            pingTopic,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE
        );

        onChain(BASE_SEPOLIA);
        baseEcho.bare(5);
        pump(fifo(), fifo());
        assertEq(echoHub.seenCount(), 0);

        baseEcho.ping(9);
        pump(fifo(), fifo());
        assertEq(echoHub.seenCount(), 1);
        assertEq(echoHub.seenAt(0).topic1, 9);

        echoHub.subscribe(
            BASE_SEPOLIA,
            address(baseEcho),
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE
        );
        baseEcho.bare(6);
        pump(fifo(), fifo());
        assertEq(echoHub.seenCount(), 2);
        assertEq(echoHub.seenAt(1).opCode, 1);
        assertEq(echoHub.seenAt(1).data, abi.encode(uint256(6)));
    }

    function test_pumpReactsOnLasnaAndDeliversOnDestinationProxy() public {
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        echoHub.setMirror(UNI_SEPOLIA, address(uniEcho));
        onChain(BASE_SEPOLIA);
        baseEcho.ping(7);

        pump(fifo(), fifo());

        assertEq(echoHub.seenCount(), 1);
        assertEq(echoHub.seenAt(0).reactChainId, LASNA);
        assertEq(echoHub.seenAt(0).chainId, BASE_SEPOLIA);
        assertEq(uniEcho.takenCount(), 1);
        assertEq(uniEcho.takenId(0), 7);
        assertEq(uniEcho.takenSender(0), address(echoHub));
        assertEq(uniEcho.takenCaller(0), address(uniProxy));
        assertEq(uniEcho.takenChain(0), UNI_SEPOLIA);
    }

    function test_reactGasStaysWithinBudget() public {
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        _emit(BASE_SEPOLIA, _one(1));
        pump(fifo(), fifo());

        assertEq(reactCount, 1);
        assertGt(lastReactGas, 0);
        assertLe(lastReactGas, MAX_REACT_GAS);
    }

    function test_reactGasProbeRejectsOverBudget() public {
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        echoHub.setExtraGas(700_000);
        _emit(BASE_SEPOLIA, _one(1));

        vm.expectPartialRevert(ReactGasExceeded.selector);
        this.pump(fifo(), fifo());
    }

    function test_helpersRecordOnEchoContracts() public {
        address user = makeAddr("user");
        address lp = makeAddr("lp");
        uint64 deadline = uint64(vm.getBlockTimestamp() + 1 days);

        bytes32 orderId = userBridge(BASE_SEPOLIA, user, UNI_SEPOLIA, user, 1_000_000, 30, deadline);
        bytes32 depositId = lpDeposit(BASE_SEPOLIA, lp, 5_000_000);
        requestRefund(BASE_SEPOLIA, user, orderId);
        poke(BASE_SEPOLIA, user, orderId);
        expectOrderStatus(orderId, OrderStatus.Queued);

        assertEq(baseEcho.actionCount(), 4);
        assertEq(uniEcho.actionCount(), 0);

        EchoSpoke.Action memory bridgeAction = baseEcho.actionAt(0);
        assertEq(uint8(bridgeAction.kind), uint8(EchoSpoke.Kind.Bridge));
        assertEq(bridgeAction.actor, user);
        assertEq(bridgeAction.id, orderId);
        assertEq(bridgeAction.amount, 1_000_000);
        assertEq(bridgeAction.chainId, BASE_SEPOLIA);
        assertEq(bridgeAction.dstChainId, UNI_SEPOLIA);
        assertEq(bridgeAction.recipient, user);
        assertEq(bridgeAction.maxFeeBps, 30);
        assertEq(bridgeAction.deadline, deadline);

        EchoSpoke.Action memory depositAction = baseEcho.actionAt(1);
        assertEq(uint8(depositAction.kind), uint8(EchoSpoke.Kind.Deposit));
        assertEq(depositAction.actor, lp);
        assertEq(depositAction.id, depositId);
        assertEq(depositAction.amount, 5_000_000);
        assertEq(depositAction.chainId, BASE_SEPOLIA);

        EchoSpoke.Action memory refundAction = baseEcho.actionAt(2);
        assertEq(uint8(refundAction.kind), uint8(EchoSpoke.Kind.Refund));
        assertEq(refundAction.actor, user);
        assertEq(refundAction.id, orderId);

        EchoSpoke.Action memory pokeAction = baseEcho.actionAt(3);
        assertEq(uint8(pokeAction.kind), uint8(EchoSpoke.Kind.Poke));
        assertEq(pokeAction.actor, user);
        assertEq(pokeAction.id, orderId);

        warp(1_700_000_000);
        assertEq(vm.getBlockTimestamp(), 1_700_000_000);
        assertEq(clock.timestampMs(), 1_700_000_000 * 1000);
        assertEq(echoHub.warps(0), 1_700_000_000);

        vm.expectRevert();
        this.checkStatus(orderId, OrderStatus.Filled);
    }

    function chain() external view returns (uint256) {
        return block.chainid;
    }

    function checkStatus(bytes32 orderId, OrderStatus status) external view {
        expectOrderStatus(orderId, status);
    }

    function _subscribeBoth() internal {
        _subscribe(BASE_SEPOLIA, address(baseEcho));
        _subscribe(UNI_SEPOLIA, address(uniEcho));
    }

    function _subscribe(uint256 chainId, address target) internal {
        echoHub.subscribe(
            chainId, target, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
    }

    function _emit(uint256 chainId, uint256[] memory ids) internal {
        onChain(chainId);
        EchoSpoke spoke = _echo(chainId);
        uint256 n = ids.length;
        for (uint256 i; i < n; ++i) {
            spoke.ping(ids[i]);
        }
    }

    function _queue(uint256 id) internal {
        echoHub.queue(UNI_SEPOLIA, address(uniEcho), id);
    }

    function _echo(uint256 chainId) internal view returns (EchoSpoke) {
        if (chainId == BASE_SEPOLIA) return baseEcho;
        if (chainId == UNI_SEPOLIA) return uniEcho;
        revert("echo chain");
    }

    function _ids() internal view returns (uint256[] memory ids) {
        uint256 n = echoHub.seenCount();
        ids = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            ids[i] = echoHub.seenAt(i).topic1;
        }
    }

    function _sourceChains() internal view returns (uint256[] memory chains) {
        uint256 n = echoHub.seenCount();
        chains = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            chains[i] = echoHub.seenAt(i).chainId;
        }
    }

    function _taken(EchoSpoke spoke) internal view returns (uint256[] memory ids) {
        uint256 n = spoke.takenCount();
        ids = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            ids[i] = spoke.takenId(i);
        }
    }

    function _assertReactedOnLasna(uint256 n) internal view {
        for (uint256 i; i < n; ++i) {
            assertEq(echoHub.seenAt(i).reactChainId, LASNA);
        }
    }

    function _mixedSeed(uint256 p, uint256 n) internal pure returns (uint256 seed) {
        for (seed = 1; seed < 50; ++seed) {
            uint256 extras;
            for (uint256 i; i < n; ++i) {
                if (willDuplicate(seed, p, i)) ++extras;
            }
            if (extras > 0 && extras < n) return seed;
        }
        revert("no mixed duplicate seed");
    }

    function _expand(uint256[] memory ids, uint256 seed, uint256 p)
        internal
        pure
        returns (uint256[] memory out)
    {
        uint256 n = ids.length;
        uint256 extras;
        for (uint256 i; i < n; ++i) {
            if (willDuplicate(seed, p, i)) ++extras;
        }
        out = new uint256[](n + extras);
        uint256 w;
        for (uint256 i; i < n; ++i) {
            out[w++] = ids[i];
            if (willDuplicate(seed, p, i)) out[w++] = ids[i];
        }
    }

    function _callbackId(bytes memory payload) internal pure returns (uint256 id) {
        if (payload.length < 68) return 0;
        bytes memory body = new bytes(payload.length - 4);
        for (uint256 i; i < body.length; ++i) {
            body[i] = payload[i + 4];
        }
        (, id) = abi.decode(body, (address, uint256));
    }

    function _seq(uint256 n) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            ids[i] = i + 1;
        }
    }

    function _one(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _two(uint256 a, uint256 b) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](2);
        ids[0] = a;
        ids[1] = b;
    }

    function _three(uint256 a, uint256 b, uint256 c) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](3);
        ids[0] = a;
        ids[1] = b;
        ids[2] = c;
    }

    function _four(uint256 a, uint256 b, uint256 c, uint256 d)
        internal
        pure
        returns (uint256[] memory ids)
    {
        ids = new uint256[](4);
        ids[0] = a;
        ids[1] = b;
        ids[2] = c;
        ids[3] = d;
    }

    function _six(uint256 a, uint256 b, uint256 c, uint256 d, uint256 e, uint256 f)
        internal
        pure
        returns (uint256[] memory ids)
    {
        ids = new uint256[](6);
        ids[0] = a;
        ids[1] = b;
        ids[2] = c;
        ids[3] = d;
        ids[4] = e;
        ids[5] = f;
    }

    function _isAsc(uint256[] memory ids) internal pure returns (bool) {
        if (ids.length < 2) return true;
        for (uint256 i = 1; i < ids.length; ++i) {
            if (ids[i] <= ids[i - 1]) return false;
        }
        return true;
    }

    function _isDesc(uint256[] memory ids) internal pure returns (bool) {
        if (ids.length < 2) return true;
        for (uint256 i = 1; i < ids.length; ++i) {
            if (ids[i] >= ids[i - 1]) return false;
        }
        return true;
    }

    function _isPerm(uint256[] memory ids, uint256 n) internal pure returns (bool) {
        if (ids.length != n) return false;
        bool[] memory seen = new bool[](n + 1);
        for (uint256 i; i < n; ++i) {
            if (ids[i] == 0 || ids[i] > n || seen[ids[i]]) return false;
            seen[ids[i]] = true;
        }
        return true;
    }

    function _equal(uint256[] memory a, uint256[] memory b) internal pure returns (bool) {
        if (a.length != b.length) return false;
        for (uint256 i; i < a.length; ++i) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }
}
