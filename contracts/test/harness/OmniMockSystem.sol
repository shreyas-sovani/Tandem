// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";

/// @notice Stand-in for the Reactive system contract. Tests etch this runtime code onto
///         `0x8888888888888888888888888888888888888888`.
/// @dev The live contract only emits `Subscribe` / `Unsubscribe`. This mock also stores the
///      criteria so a test can decide which reactive contracts a log would wake.
contract OmniMockSystem is ISystemContract {
    /// @notice Topic wildcard from `AbstractReactive`. Not a wildcard for chain id or contract.
    uint256 public constant REACTIVE_IGNORE =
        0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;

    struct Subscription {
        address subscriber;
        uint256 chainId;
        address contractAddress;
        uint256 topic0;
        uint256 topic1;
        uint256 topic2;
        uint256 topic3;
    }

    /// @notice One queued callback. `requester` is the `msg.sender` of the request.
    struct Callback {
        address requester;
        CallbackVersion version;
        uint256 chainId;
        address recipient;
        uint64 gasLimit;
        bytes payload;
    }

    /// @notice Mirrors `SystemContract.Subscribe`.
    event Subscribe(
        address indexed subscriber,
        uint256 indexed chainId,
        address indexed contractAddress,
        uint256 topic0,
        uint256 topic1,
        uint256 topic2,
        uint256 topic3
    );

    /// @notice Mirrors `SystemContract.Unsubscribe`. Emitted even when nothing is removed.
    event Unsubscribe(
        address indexed subscriber,
        uint256 indexed chainId,
        address indexed contractAddress,
        uint256 topic0,
        uint256 topic1,
        uint256 topic2,
        uint256 topic3
    );

    /// @notice Mirrors `SystemContract.CallbackRequest`.
    event CallbackRequest(
        uint256 indexed chainId_,
        address indexed sender_,
        address indexed recipient_,
        CallbackVersion version_,
        bytes configuration_
    );

    /// @notice Mirrors `SystemContract.InvalidCallbackVersion`.
    error InvalidCallbackVersion(CallbackVersion version_);

    Subscription[] internal _subscriptions;
    Callback[] internal _pending;

    function subscribe(
        uint256 chainId_,
        address contract_,
        uint256 topic0_,
        uint256 topic1_,
        uint256 topic2_,
        uint256 topic3_
    ) external override {
        _subscriptions.push(
            Subscription({
                subscriber: msg.sender,
                chainId: chainId_,
                contractAddress: contract_,
                topic0: topic0_,
                topic1: topic1_,
                topic2: topic2_,
                topic3: topic3_
            })
        );
        emit Subscribe(msg.sender, chainId_, contract_, topic0_, topic1_, topic2_, topic3_);
    }

    /// @dev Removes the first stored record with this caller and these six criteria. A
    ///      difference in any field, including a topic that merely matched via
    ///      `REACTIVE_IGNORE`, leaves that record in place. Missing records do not revert.
    function unsubscribe(
        uint256 chainId_,
        address contract_,
        uint256 topic0_,
        uint256 topic1_,
        uint256 topic2_,
        uint256 topic3_
    ) external override {
        uint256 length = _subscriptions.length;
        for (uint256 i = 0; i < length; ++i) {
            Subscription storage sub = _subscriptions[i];
            if (
                sub.subscriber == msg.sender && sub.chainId == chainId_
                    && sub.contractAddress == contract_ && sub.topic0 == topic0_
                    && sub.topic1 == topic1_ && sub.topic2 == topic2_ && sub.topic3 == topic3_
            ) {
                _removeAt(i);
                break;
            }
        }
        emit Unsubscribe(msg.sender, chainId_, contract_, topic0_, topic1_, topic2_, topic3_);
    }

    /// @inheritdoc ISystemContract
    function requestCallback(CallbackVersion version_, bytes memory config_) external override {
        _requestCallback(version_, config_);
    }

    /// @inheritdoc ISystemContract
    function requestCallbackV_1_0(CallbackConfiguration_V_1_0 memory config_) external override {
        _requestCallback(CallbackVersion.V_1_0, abi.encode(config_));
    }

    /// @notice Always zero. This stand-in does not track debt.
    function debt(address) external pure override returns (uint256) {
        return 0;
    }

    /// @notice Accepts native token and does not record a balance, a debt, or a callback.
    function depositTo(address) external payable {}

    receive() external payable override {}

    /// @notice Subscribers whose stored criteria equal `log_`, in insertion order.
    /// @dev A topic criterion equal to `REACTIVE_IGNORE` matches any value in that position.
    ///      Chain id and contract are compared exactly, including `0` and `address(0)`.
    ///      Each stored subscription contributes one entry, so identical duplicates repeat.
    function matches(IReactive.LogRecord calldata log_)
        external
        view
        returns (address[] memory subscribers_)
    {
        uint256 length = _subscriptions.length;
        uint256 count;
        for (uint256 i = 0; i < length; ++i) {
            if (_criterionMatches(_subscriptions[i], log_)) ++count;
        }

        subscribers_ = new address[](count);
        uint256 n;
        for (uint256 i = 0; i < length; ++i) {
            if (_criterionMatches(_subscriptions[i], log_)) {
                subscribers_[n++] = _subscriptions[i].subscriber;
            }
        }
    }

    /// @notice Returns the queued callbacks and clears the queue.
    function takePending() external returns (Callback[] memory pending_) {
        uint256 length = _pending.length;
        pending_ = new Callback[](length);
        for (uint256 i = 0; i < length; ++i) {
            pending_[i] = _pending[i];
        }
        delete _pending;
    }

    /// @dev Matches `SystemContract`: only `V_1_0` is accepted. A word outside the enum is
    ///      rejected by the ABI decoder before this body runs.
    function _requestCallback(CallbackVersion version_, bytes memory config_) internal {
        if (version_ != CallbackVersion.V_1_0) revert InvalidCallbackVersion(version_);

        CallbackConfiguration_V_1_0 memory config =
            abi.decode(config_, (CallbackConfiguration_V_1_0));
        _pending.push(
            Callback({
                requester: msg.sender,
                version: version_,
                chainId: config.chainId,
                recipient: config.recipient,
                gasLimit: config.gasLimit,
                payload: config.payload
            })
        );
        emit CallbackRequest(config.chainId, msg.sender, config.recipient, version_, config_);
    }

    function _criterionMatches(Subscription storage sub, IReactive.LogRecord calldata log_)
        internal
        view
        returns (bool)
    {
        return sub.chainId == log_.chainId && sub.contractAddress == log_.contractAddress
            && _topicMatches(sub.topic0, log_.topic0) && _topicMatches(sub.topic1, log_.topic1)
            && _topicMatches(sub.topic2, log_.topic2) && _topicMatches(sub.topic3, log_.topic3);
    }

    function _topicMatches(uint256 criterion, uint256 value) internal pure returns (bool) {
        return criterion == REACTIVE_IGNORE || criterion == value;
    }

    function _removeAt(uint256 index) internal {
        uint256 last = _subscriptions.length - 1;
        for (uint256 i = index; i < last; ++i) {
            _subscriptions[i] = _subscriptions[i + 1];
        }
        _subscriptions.pop();
    }
}
