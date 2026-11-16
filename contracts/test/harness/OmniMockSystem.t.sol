// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {AbstractPayer} from "@reactive/src/base/AbstractPayer.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {OmniMockSystem} from "./OmniMockSystem.sol";

/// @dev Calls the etched system the same way a hub would.
contract TinyReactive is AbstractReactive {
    uint256 public seenChainId;

    function subscribeTo(
        uint256 chainId,
        address target,
        uint256 topic0,
        uint256 topic1,
        uint256 topic2,
        uint256 topic3
    ) external {
        SYSTEM.subscribe(chainId, target, topic0, topic1, topic2, topic3);
    }

    function react(IReactive.LogRecord calldata log_) external override onlySystem {
        seenChainId = log_.chainId;
    }
}

contract OmniMockSystemTest is Test {
    address internal constant SYSTEM_ADDRESS = 0x8888888888888888888888888888888888888888;
    bytes32 internal constant CALLBACK_REQUEST_TOPIC =
        0xef94dbc611c4b95bf4b8ba34b413972180c2faf26fbb480befacedd83e07b133;
    uint256 internal constant REACTIVE_IGNORE =
        0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;

    OmniMockSystem internal deployed;
    OmniMockSystem internal system;

    function setUp() public {
        deployed = new OmniMockSystem();
        vm.etch(SYSTEM_ADDRESS, address(deployed).code);
        system = OmniMockSystem(payable(SYSTEM_ADDRESS));
    }

    function test_etchesRuntimeCodeAtSystemAddress() public view {
        assertEq(address(system), SYSTEM_ADDRESS);
        assertGt(SYSTEM_ADDRESS.code.length, 0);
        assertEq(SYSTEM_ADDRESS.code, address(deployed).code);
    }

    function test_subscribeStoresCallerAndMatchesExactLog() public {
        address alice = makeAddr("alice");
        address bob = makeAddr("bob");
        uint256 chainId = 84532;
        address spoke = makeAddr("spoke");
        uint256 t0 = 11;
        uint256 t1 = 22;
        uint256 t2 = 33;
        uint256 t3 = 44;

        _subscribe(alice, chainId, spoke, t0, t1, t2, t3);
        _subscribe(bob, chainId, spoke, t0, t1, t2, t3);

        address[] memory subscribers = system.matches(_log(chainId, spoke, t0, t1, t2, t3));
        assertEq(subscribers.length, 2);
        assertEq(subscribers[0], alice);
        assertEq(subscribers[1], bob);

        assertEq(system.matches(_log(chainId + 1, spoke, t0, t1, t2, t3)).length, 0);
        assertEq(system.matches(_log(chainId, makeAddr("other"), t0, t1, t2, t3)).length, 0);
        assertEq(system.matches(_log(chainId, spoke, t0 + 1, t1, t2, t3)).length, 0);
        assertEq(system.matches(_log(chainId, spoke, t0, t1 + 1, t2, t3)).length, 0);
        assertEq(system.matches(_log(chainId, spoke, t0, t1, t2 + 1, t3)).length, 0);
        assertEq(system.matches(_log(chainId, spoke, t0, t1, t2, t3 + 1)).length, 0);
    }

    function test_unsubscribeRemovesOnlyTheExactSubscription() public {
        address alice = makeAddr("alice");
        address bob = makeAddr("bob");
        uint256 chainId = 1301;
        address spoke = makeAddr("spoke");
        address other = makeAddr("other");
        uint256 t0 = 1;
        uint256 t1 = 2;
        uint256 t2 = 3;
        uint256 t3 = 4;

        _subscribe(alice, chainId, spoke, t0, t1, t2, t3);
        _subscribe(alice, chainId, other, t0, t1, t2, t3);

        _unsubscribe(alice, chainId + 1, spoke, t0, t1, t2, t3);
        _unsubscribe(alice, chainId, spoke, t0 + 1, t1, t2, t3);
        _unsubscribe(alice, chainId, spoke, t0, t1 + 1, t2, t3);
        _unsubscribe(alice, chainId, spoke, t0, t1, t2 + 1, t3);
        _unsubscribe(alice, chainId, spoke, t0, t1, t2, t3 + 1);
        _unsubscribe(bob, chainId, spoke, t0, t1, t2, t3);

        assertEq(system.matches(_log(chainId, spoke, t0, t1, t2, t3)).length, 1);
        assertEq(system.matches(_log(chainId, other, t0, t1, t2, t3)).length, 1);

        _unsubscribe(alice, chainId, spoke, t0, t1, t2, t3);

        assertEq(system.matches(_log(chainId, spoke, t0, t1, t2, t3)).length, 0);
        address[] memory remaining = system.matches(_log(chainId, other, t0, t1, t2, t3));
        assertEq(remaining.length, 1);
        assertEq(remaining[0], alice);
    }

    function test_unsubscribeOfIgnoreRequiresTheStoredSentinel() public {
        address alice = makeAddr("alice");
        uint256 chainId = 84532;
        address spoke = makeAddr("spoke");

        _subscribe(alice, chainId, spoke, REACTIVE_IGNORE, 5, REACTIVE_IGNORE, REACTIVE_IGNORE);
        _unsubscribe(alice, chainId, spoke, 123, 5, REACTIVE_IGNORE, REACTIVE_IGNORE);

        address[] memory still = system.matches(_log(chainId, spoke, 999, 5, 1, 2));
        assertEq(still.length, 1);
        assertEq(still[0], alice);

        _unsubscribe(alice, chainId, spoke, REACTIVE_IGNORE, 5, REACTIVE_IGNORE, REACTIVE_IGNORE);
        assertEq(system.matches(_log(chainId, spoke, 999, 5, 1, 2)).length, 0);
    }

    function test_unsubscribeRemovesOneDuplicateAtATime() public {
        address alice = makeAddr("alice");
        uint256 chainId = 84532;
        address spoke = makeAddr("spoke");

        _subscribe(alice, chainId, spoke, 1, 2, 3, 4);
        _subscribe(alice, chainId, spoke, 1, 2, 3, 4);
        assertEq(system.matches(_log(chainId, spoke, 1, 2, 3, 4)).length, 2);

        _unsubscribe(alice, chainId, spoke, 1, 2, 3, 4);
        address[] memory left = system.matches(_log(chainId, spoke, 1, 2, 3, 4));
        assertEq(left.length, 1);
        assertEq(left[0], alice);

        _unsubscribe(alice, chainId, spoke, 1, 2, 3, 4);
        assertEq(system.matches(_log(chainId, spoke, 1, 2, 3, 4)).length, 0);

        _unsubscribe(alice, chainId, spoke, 1, 2, 3, 4);
        assertEq(system.matches(_log(chainId, spoke, 1, 2, 3, 4)).length, 0);
    }

    function test_matchesTreatsReactiveIgnoreAsTopicWildcard() public {
        address alice = makeAddr("alice");
        address bob = makeAddr("bob");
        uint256 chainId = 84532;
        address spoke = makeAddr("spoke");

        _subscribe(alice, chainId, spoke, REACTIVE_IGNORE, 5, REACTIVE_IGNORE, REACTIVE_IGNORE);
        _subscribe(bob, chainId, spoke, 7, 5, 1, 2);

        address[] memory found = system.matches(_log(chainId, spoke, 7, 5, 1, 2));
        assertEq(found.length, 2);
        assertEq(found[0], alice);
        assertEq(found[1], bob);

        found = system.matches(_log(chainId, spoke, 8, 5, 1, 2));
        assertEq(found.length, 1);
        assertEq(found[0], alice);

        assertEq(system.matches(_log(chainId, spoke, 7, 6, 1, 2)).length, 0);
        assertEq(system.matches(_log(chainId + 1, spoke, 7, 5, 1, 2)).length, 0);
        assertEq(system.matches(_log(chainId, makeAddr("other"), 7, 5, 1, 2)).length, 0);

        // The sentinel on the log is a normal topic value. Only a stored criterion is wild.
        found = system.matches(_log(chainId, spoke, REACTIVE_IGNORE, 5, 0, 0));
        assertEq(found.length, 1);
        assertEq(found[0], alice);
    }

    function test_zeroChainContractAndTopicAreExact() public {
        address alice = makeAddr("alice");
        uint256 chainId = 84532;
        address spoke = makeAddr("spoke");

        _subscribe(alice, 0, spoke, 1, 2, 3, 4);
        assertEq(system.matches(_log(0, spoke, 1, 2, 3, 4)).length, 1);
        assertEq(system.matches(_log(chainId, spoke, 1, 2, 3, 4)).length, 0);

        _subscribe(alice, chainId, address(0), 1, 2, 3, 4);
        assertEq(system.matches(_log(chainId, address(0), 1, 2, 3, 4)).length, 1);
        assertEq(system.matches(_log(chainId, spoke, 1, 2, 3, 4)).length, 0);

        _subscribe(alice, chainId, spoke, 0, 0, 0, 0);
        assertEq(system.matches(_log(chainId, spoke, 0, 0, 0, 0)).length, 1);
        assertEq(system.matches(_log(chainId, spoke, 1, 0, 0, 0)).length, 0);
    }

    function test_requestCallbackV_1_0EmitsTopic0AndRecordsRequester() public {
        address alice = makeAddr("alice");
        ISystemContract.CallbackConfiguration_V_1_0 memory config =
            _config(84532, makeAddr("baseSpoke"), 350_000, abi.encode(address(0), uint256(1)));

        vm.prank(alice);
        vm.recordLogs();
        system.requestCallbackV_1_0(config);

        _assertCallbackRequest(alice, config, abi.encode(config));

        OmniMockSystem.Callback[] memory pending = system.takePending();
        assertEq(pending.length, 1);
        _assertPending(pending[0], alice, config);
        assertEq(system.takePending().length, 0);
    }

    function test_requestCallbackDecodesV_1_0Configuration() public {
        address bob = makeAddr("bob");
        ISystemContract.CallbackConfiguration_V_1_0 memory config =
            _config(1301, makeAddr("uniSpoke"), 150_000, hex"010203");
        bytes memory encoded = abi.encode(config);

        vm.prank(bob);
        vm.recordLogs();
        system.requestCallback(ISystemContract.CallbackVersion.V_1_0, encoded);

        _assertCallbackRequest(bob, config, encoded);

        OmniMockSystem.Callback[] memory pending = system.takePending();
        assertEq(pending.length, 1);
        _assertPending(pending[0], bob, config);
    }

    function test_takePendingReturnsInOrderThenClears() public {
        address alice = makeAddr("alice");
        address bob = makeAddr("bob");
        ISystemContract.CallbackConfiguration_V_1_0 memory first =
            _config(84532, makeAddr("baseSpoke"), 350_000, abi.encode(uint256(1)));
        ISystemContract.CallbackConfiguration_V_1_0 memory second =
            _config(1301, makeAddr("uniSpoke"), 150_000, "");

        vm.prank(alice);
        system.requestCallbackV_1_0(first);
        vm.prank(bob);
        system.requestCallback(ISystemContract.CallbackVersion.V_1_0, abi.encode(second));

        OmniMockSystem.Callback[] memory pending = system.takePending();
        assertEq(pending.length, 2);
        _assertPending(pending[0], alice, first);
        _assertPending(pending[1], bob, second);
        assertEq(system.takePending().length, 0);

        vm.prank(alice);
        system.requestCallbackV_1_0(second);
        pending = system.takePending();
        assertEq(pending.length, 1);
        _assertPending(pending[0], alice, second);
    }

    function test_requestCallbackRejectsUnknownVersionAndUndecodableBytes() public {
        (bool unknownOk,) = address(system)
            .call(abi.encodeWithSelector(system.requestCallback.selector, uint8(1), bytes("")));
        assertFalse(unknownOk);
        assertEq(system.takePending().length, 0);

        vm.expectRevert();
        system.requestCallback(ISystemContract.CallbackVersion.V_1_0, hex"12");
        assertEq(system.takePending().length, 0);
    }

    function test_debtIsZeroAndValueTransfersDoNotChangeIt() public {
        address alice = makeAddr("alice");
        address bob = makeAddr("bob");
        assertEq(system.debt(alice), 0);
        assertEq(system.debt(SYSTEM_ADDRESS), 0);
        assertEq(system.debt(address(0)), 0);

        uint256 beforeBalance = SYSTEM_ADDRESS.balance;
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        system.depositTo{value: 0.4 ether}(bob);
        vm.prank(alice);
        (bool ok,) = SYSTEM_ADDRESS.call{value: 0.1 ether}("");
        assertTrue(ok);

        assertEq(SYSTEM_ADDRESS.balance, beforeBalance + 0.5 ether);
        assertEq(system.debt(alice), 0);
        assertEq(system.debt(bob), 0);
        assertEq(system.takePending().length, 0);
        assertEq(system.matches(_log(1, bob, 0, 0, 0, 0)).length, 0);
    }

    function test_abstractReactiveSubscribesAndReactSucceedsFromSystem() public {
        assertGt(SYSTEM_ADDRESS.code.length, 0);

        TinyReactive reactive = new TinyReactive();
        uint256 chainId = 84532;
        address spoke = makeAddr("spoke");
        uint256 topic0 = uint256(keccak256("OrderOpened()"));

        reactive.subscribeTo(
            chainId, spoke, topic0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );

        address[] memory subscribers = system.matches(_log(chainId, spoke, topic0, 9, 8, 7));
        assertEq(subscribers.length, 1);
        assertEq(subscribers[0], address(reactive));
        assertEq(system.matches(_log(chainId, spoke, topic0 + 1, 9, 8, 7)).length, 0);

        IReactive.LogRecord memory log_ = _log(chainId, spoke, topic0, 0, 0, 0);
        vm.prank(SYSTEM_ADDRESS);
        reactive.react(log_);
        assertEq(reactive.seenChainId(), chainId);

        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), SYSTEM_ADDRESS
            )
        );
        reactive.react(log_);
    }

    function _subscribe(
        address subscriber,
        uint256 chainId,
        address target,
        uint256 t0,
        uint256 t1,
        uint256 t2,
        uint256 t3
    ) internal {
        vm.prank(subscriber);
        system.subscribe(chainId, target, t0, t1, t2, t3);
    }

    function _unsubscribe(
        address subscriber,
        uint256 chainId,
        address target,
        uint256 t0,
        uint256 t1,
        uint256 t2,
        uint256 t3
    ) internal {
        vm.prank(subscriber);
        system.unsubscribe(chainId, target, t0, t1, t2, t3);
    }

    function _log(uint256 chainId, address target, uint256 t0, uint256 t1, uint256 t2, uint256 t3)
        internal
        pure
        returns (IReactive.LogRecord memory log_)
    {
        log_.chainId = chainId;
        log_.contractAddress = target;
        log_.topic0 = t0;
        log_.topic1 = t1;
        log_.topic2 = t2;
        log_.topic3 = t3;
    }

    function _config(uint256 chainId, address recipient, uint64 gasLimit, bytes memory payload)
        internal
        pure
        returns (ISystemContract.CallbackConfiguration_V_1_0 memory config)
    {
        config.chainId = chainId;
        config.recipient = recipient;
        config.gasLimit = gasLimit;
        config.payload = payload;
    }

    function _assertCallbackRequest(
        address sender,
        ISystemContract.CallbackConfiguration_V_1_0 memory config,
        bytes memory configuration
    ) internal {
        Vm.Log[] memory entries = vm.getRecordedLogs();
        assertEq(entries.length, 1);
        assertEq(entries[0].emitter, SYSTEM_ADDRESS);
        assertEq(entries[0].topics.length, 4);
        assertEq(entries[0].topics[0], CALLBACK_REQUEST_TOPIC);
        assertEq(
            entries[0].topics[0], keccak256("CallbackRequest(uint256,address,address,uint8,bytes)")
        );
        assertEq(entries[0].topics[1], bytes32(config.chainId));
        assertEq(entries[0].topics[2], bytes32(uint256(uint160(sender))));
        assertEq(entries[0].topics[3], bytes32(uint256(uint160(config.recipient))));

        (ISystemContract.CallbackVersion version, bytes memory encoded) =
            abi.decode(entries[0].data, (ISystemContract.CallbackVersion, bytes));
        assertEq(uint8(version), uint8(ISystemContract.CallbackVersion.V_1_0));
        assertEq(encoded, configuration);
    }

    function _assertPending(
        OmniMockSystem.Callback memory pending,
        address requester,
        ISystemContract.CallbackConfiguration_V_1_0 memory config
    ) internal pure {
        assertEq(pending.requester, requester);
        assertEq(uint8(pending.version), uint8(ISystemContract.CallbackVersion.V_1_0));
        assertEq(pending.chainId, config.chainId);
        assertEq(pending.recipient, config.recipient);
        assertEq(uint256(pending.gasLimit), uint256(config.gasLimit));
        assertEq(pending.payload, config.payload);
    }
}
