// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";

interface IProbeCallback {
    function onPing(address sender, uint256 nonce) external;
    function onHeavy(address sender, uint256 nonce) external;
}

/// @notice SPK-1 reactive contract on Lasna. Deploy with value (lREACT) so `pay` can cover debt.
/// @dev Subscribe needs the origin address. Pass it to the constructor, or call `subscribe` later.
contract ProbeReactive is AbstractReactive {
    error NotOwner(address caller);
    error OriginUnset();
    error CallbackUnset();

    uint256 public constant BASE_SEPOLIA = 84532;
    uint64 public constant NORMAL_GAS = 250_000;
    uint64 public constant HEAVY_GAS = 100_000;

    uint256 internal constant PING_TOPIC0 = uint256(keccak256("Ping(uint256)"));
    uint256 internal constant HEAVY_TOPIC0 = uint256(keccak256("HeavyPing(uint256)"));

    address public owner;
    address public origin;
    address public callback;
    mapping(uint256 nonce => bool seen) public seenNonce;
    bool public heavySent;
    uint256 public reactCount;

    event Reacted(uint256 indexed nonce, uint64 gasLimit);

    /// @param origin_ Origin to subscribe in this transaction. `address(0)` skips `subscribe`.
    constructor(address origin_) payable {
        owner = msg.sender;
        if (origin_ != address(0)) {
            _subscribe(origin_);
        }
    }

    /// @notice Second Lasna transaction when the origin is deployed after this contract.
    ///         Also subscribes `HeavyPing` so the 100000-gas probe is delivered through `react`.
    function subscribe(address origin_) external onlyOwner {
        if (origin_ == address(0)) revert OriginUnset();
        _subscribe(origin_);
    }

    function setCallback(address callback_) external onlyOwner {
        if (callback_ == address(0)) revert CallbackUnset();
        callback = callback_;
    }

    function react(IReactive.LogRecord calldata log_) external override onlySystem {
        if (log_.chainId != BASE_SEPOLIA || log_.contractAddress != origin) return;
        if (callback == address(0)) return;

        uint256 nonce = log_.topic1;
        if (log_.topic0 == PING_TOPIC0) {
            if (seenNonce[nonce]) return;
            seenNonce[nonce] = true;
            _request(nonce, NORMAL_GAS, IProbeCallback.onPing.selector);
        } else if (log_.topic0 == HEAVY_TOPIC0) {
            if (heavySent) return;
            heavySent = true;
            _request(nonce, HEAVY_GAS, IProbeCallback.onHeavy.selector);
        }
    }

    function _subscribe(address origin_) internal {
        origin = origin_;
        SYSTEM.subscribe(
            BASE_SEPOLIA, origin_, PING_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
        SYSTEM.subscribe(
            BASE_SEPOLIA, origin_, HEAVY_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
    }

    /// @dev First payload word is `address(0)`. The callback proxy overwrites it with this contract.
    function _request(uint256 nonce, uint64 gasLimit, bytes4 selector) internal {
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: BASE_SEPOLIA,
                recipient: callback,
                gasLimit: gasLimit,
                payload: abi.encodeWithSelector(selector, address(0), nonce)
            })
        );
        reactCount += 1;
        emit Reacted(nonce, gasLimit);
    }

    modifier onlyOwner() {
        _onlyOwner();
        _;
    }

    function _onlyOwner() internal view {
        if (msg.sender != owner) revert NotOwner(msg.sender);
    }
}
