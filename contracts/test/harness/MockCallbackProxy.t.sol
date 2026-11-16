// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {MockCallbackProxy} from "./MockCallbackProxy.sol";

contract CallbackProbe {
    uint256 public gasAtEntry;
    address public seenRequester;
    uint256 public seenExtra;
    address public seenCaller;
    bytes32 public rawFirstArg;
    bytes4 public seenSig;
    uint256 public calls;

    function onCallback(address requester, uint256 extra) external {
        gasAtEntry = gasleft();
        seenRequester = requester;
        seenExtra = extra;
        seenCaller = msg.sender;
        seenSig = msg.sig;
        assembly {
            sstore(rawFirstArg.slot, calldataload(4))
        }
        calls += 1;
    }
}

contract RevertingRecipient {
    error Boom();

    function onCallback(address, uint256) external pure {
        revert Boom();
    }
}

/// @dev `INVALID` consumes the whole stipend. The proxy must report that as `CallbackFailure`.
contract BurningRecipient {
    function onCallback(address, uint256) external pure {
        assembly {
            invalid()
        }
    }
}

contract MockCallbackProxyTest is Test {
    bytes32 internal constant CALLBACK_FAILURE_TOPIC =
        0xc8313f695443128e273f1edfcec40b94b7deea8dfbeafd0043290d6601d999db;

    uint64 internal constant GAS_LIMIT = 500_000;
    uint256 internal constant EXTRA = (uint256(0xff) << 248) | 42;

    MockCallbackProxy internal proxy;
    CallbackProbe internal probe;
    address internal requester;
    address internal original;

    function setUp() public {
        proxy = new MockCallbackProxy();
        probe = new CallbackProbe();
        requester = makeAddr("requester");
        original = makeAddr("original");
    }

    function test_callbackFailureTopicIsPinned() public view {
        assertEq(keccak256("CallbackFailure(address,bytes)"), CALLBACK_FAILURE_TOPIC);
        assertEq(proxy.CALLBACK_FAILURE_TOPIC(), CALLBACK_FAILURE_TOPIC);
    }

    function test_injectsRequesterEvenWhenPayloadCarriesAnotherAddress() public {
        assertEq(proxy.overhead(), 130_000);
        assertEq(proxy.debt(address(probe)), 0);
        assertTrue(original != requester);

        MockCallbackProxy.Callback memory cb = _callback(address(probe), GAS_LIMIT);
        assertEq(
            cb.payload, abi.encodeWithSelector(CallbackProbe.onCallback.selector, original, EXTRA)
        );

        vm.recordLogs();
        proxy.deliver(cb);

        assertEq(probe.calls(), 1);
        assertEq(probe.seenCaller(), address(proxy));
        assertEq(probe.seenRequester(), requester);
        assertEq(probe.seenExtra(), EXTRA);
        assertEq(bytes32(probe.seenSig()), bytes32(CallbackProbe.onCallback.selector));
        assertEq(probe.rawFirstArg(), _encodedAddress(requester));
        assertTrue(probe.rawFirstArg() != _encodedAddress(original));
        assertEq(proxy.debt(address(probe)), 0);
        assertEq(proxy.reserves(address(probe)), 0);

        uint256 forwarded = uint256(GAS_LIMIT) - 130_000;
        uint256 seen = probe.gasAtEntry();
        assertLt(seen, forwarded, "stipend above gasLimit - overhead");
        assertGt(seen, forwarded - 8_000, "stipend short of gasLimit - overhead");

        proxy.setOverhead(200_000);
        proxy.deliver(_callback(address(probe), GAS_LIMIT));
        uint256 forwardedAfter = uint256(GAS_LIMIT) - 200_000;
        uint256 seenAfter = probe.gasAtEntry();
        assertLt(seenAfter, forwardedAfter, "raised overhead did not lower the stipend");
        assertGt(seenAfter, forwardedAfter - 8_000, "raised overhead shortened the stipend");
        assertEq(seen - seenAfter, forwarded - forwardedAfter);
        assertEq(probe.calls(), 2);
        assertEq(probe.seenRequester(), requester);
        assertEq(vm.getRecordedLogs().length, 0);
    }

    function test_revertingRecipientEmitsCallbackFailure() public {
        RevertingRecipient recipient = new RevertingRecipient();
        vm.recordLogs();
        proxy.deliver(_callback(address(recipient), GAS_LIMIT));
        _assertFailure(address(recipient));
        assertEq(probe.calls(), 0);
    }

    function test_recipientThatBurnsItsStipendEmitsCallbackFailure() public {
        BurningRecipient recipient = new BurningRecipient();
        vm.recordLogs();
        proxy.deliver(_callback(address(recipient), GAS_LIMIT));
        _assertFailure(address(recipient));
    }

    function test_inDebtRevertsWithNoCallbackFailure() public {
        assertEq(proxy.debt(address(probe)), 0);

        address other = makeAddr("other");
        proxy.setDebt(other, 1);
        vm.recordLogs();
        proxy.deliver(_callback(address(probe), GAS_LIMIT));
        assertEq(probe.calls(), 1);
        assertEq(probe.seenRequester(), requester);
        assertEq(vm.getRecordedLogs().length, 0);

        proxy.setDebt(address(probe), 7);
        assertEq(proxy.debt(address(probe)), 7);
        _revertNoLogs(
            abi.encodeWithSelector(MockCallbackProxy.InDebt.selector, address(probe), uint256(7)),
            _callback(address(probe), GAS_LIMIT)
        );
        // Debt is checked before the gas stipend, and it still emits nothing.
        _revertNoLogs(
            abi.encodeWithSelector(MockCallbackProxy.InDebt.selector, address(probe), uint256(7)),
            _callback(address(probe), 1)
        );
        assertEq(probe.calls(), 1);
    }

    function test_gasLimitAtMostOverheadRevertsInsufficientGas() public {
        _revertNoLogs(
            abi.encodeWithSelector(
                MockCallbackProxy.InsufficientGas.selector, uint256(130_000), uint256(130_000)
            ),
            _callback(address(probe), 130_000)
        );
        _revertNoLogs(
            abi.encodeWithSelector(
                MockCallbackProxy.InsufficientGas.selector, uint256(129_999), uint256(130_000)
            ),
            _callback(address(probe), 129_999)
        );
        _revertNoLogs(
            abi.encodeWithSelector(
                MockCallbackProxy.InsufficientGas.selector, uint256(0), uint256(130_000)
            ),
            _callback(address(probe), 0)
        );

        proxy.setOverhead(1_000);
        _revertNoLogs(
            abi.encodeWithSelector(
                MockCallbackProxy.InsufficientGas.selector, uint256(1_000), uint256(1_000)
            ),
            _callback(address(probe), 1_000)
        );
        assertEq(probe.calls(), 0);
    }

    function test_unforwardableStipendRevertsInsufficientGas() public {
        MockCallbackProxy.Callback memory cb = _callback(address(probe), 2_000_000);
        vm.recordLogs();
        (bool ok, bytes memory ret) =
            address(proxy).call{gas: 800_000}(abi.encodeCall(MockCallbackProxy.deliver, (cb)));
        assertFalse(ok);
        assertEq(ret.length, 4 + 32 + 32);
        assertEq(bytes32(_selectorOf(ret)), bytes32(MockCallbackProxy.InsufficientGas.selector));
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(probe.calls(), 0);
    }

    function test_debtDefaultsToZeroAndDepositsCreditReserves() public {
        address lp = makeAddr("lp");
        IPayable asPayable = proxy;
        assertEq(asPayable.debt(lp), 0);
        assertEq(proxy.reserves(lp), 0);
        assertEq(proxy.debt(lp), 0);

        proxy.setDebt(lp, 40);
        vm.deal(address(this), 1 ether);
        proxy.depositTo{value: 25}(lp);
        assertEq(proxy.debt(lp), 15);
        assertEq(proxy.reserves(lp), 0);

        proxy.depositTo{value: 15}(lp);
        assertEq(proxy.debt(lp), 0);
        assertEq(proxy.reserves(lp), 0);

        proxy.depositTo{value: 60}(lp);
        assertEq(proxy.debt(lp), 0);
        assertEq(proxy.reserves(lp), 60);

        (bool ok,) = address(proxy).call{value: 9}("");
        assertTrue(ok);
        assertEq(proxy.reserves(address(this)), 9);
        assertEq(proxy.debt(address(this)), 0);
        assertEq(address(proxy).balance, 25 + 15 + 60 + 9);
    }

    function test_recipientWithoutCodeRevertsWithoutCallbackFailure() public {
        address eoa = makeAddr("eoa");
        _revertNoLogs(
            abi.encodeWithSelector(MockCallbackProxy.NotAContract.selector, eoa),
            _callback(eoa, GAS_LIMIT)
        );
    }

    function test_payloadShorterThanArgumentSlotReverts() public {
        MockCallbackProxy.Callback memory cb = _callback(address(probe), GAS_LIMIT);
        cb.payload = hex"12345678";
        _revertNoLogs(
            abi.encodeWithSelector(MockCallbackProxy.PayloadTooShort.selector, uint256(4)), cb
        );
        assertEq(probe.calls(), 0);
    }

    function _callback(address recipient, uint64 gasLimit)
        internal
        view
        returns (MockCallbackProxy.Callback memory cb)
    {
        cb.requester = requester;
        cb.version = ISystemContract.CallbackVersion.V_1_0;
        cb.chainId = 84532;
        cb.recipient = recipient;
        cb.gasLimit = gasLimit;
        cb.payload = abi.encodeWithSelector(CallbackProbe.onCallback.selector, original, EXTRA);
    }

    function _assertFailure(address target) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        assertEq(logs[0].emitter, address(proxy));
        assertEq(logs[0].topics.length, 2);
        assertEq(logs[0].topics[0], CALLBACK_FAILURE_TOPIC);
        assertEq(logs[0].topics[1], bytes32(uint256(uint160(target))));

        bytes memory payload = abi.decode(logs[0].data, (bytes));
        assertEq(payload.length, 4 + 32 + 32);
        assertEq(bytes32(_selectorOf(payload)), bytes32(CallbackProbe.onCallback.selector));
        assertEq(address(uint160(uint256(_word(payload, 4)))), requester);
        assertEq(uint256(_word(payload, 36)), EXTRA);
        assertTrue(address(uint160(uint256(_word(payload, 4)))) != original);
    }

    function _revertNoLogs(bytes memory expected, MockCallbackProxy.Callback memory cb) internal {
        vm.recordLogs();
        (bool ok, bytes memory ret) =
            address(proxy).call(abi.encodeCall(MockCallbackProxy.deliver, (cb)));
        assertFalse(ok);
        assertEq(ret, expected);
        assertEq(vm.getRecordedLogs().length, 0);
    }

    function _encodedAddress(address account) internal pure returns (bytes32 word) {
        bytes memory encoded = abi.encode(account);
        assembly {
            word := mload(add(encoded, 32))
        }
    }

    function _word(bytes memory data, uint256 offset) internal pure returns (bytes32 word) {
        assembly {
            word := mload(add(data, add(32, offset)))
        }
    }

    function _selectorOf(bytes memory data) internal pure returns (bytes4 sel) {
        assembly {
            sel := mload(add(data, 32))
        }
    }
}
