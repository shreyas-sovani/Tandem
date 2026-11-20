// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";

/// @notice SPK-3 reactive contract on Lasna. Deploy with no value so the first `react` can open a debt.
/// @dev Records every delivered `Probe` in arrival order. No callback. Not the Tandem hub.
contract DebtProbeReactive is AbstractReactive {
    error NotOwner(address caller);
    error OriginUnset();

    uint256 public constant BASE_SEPOLIA = 84532;

    uint256 internal constant PROBE_TOPIC0 = uint256(keccak256("Probe(uint256)"));

    struct Delivery {
        uint256 nonce;
        uint256 originBlock;
        uint256 logIndex;
        uint256 originTxHash;
    }

    address public owner;
    address public origin;
    Delivery[] public deliveries;

    /// @param seq Arrival order on this contract, starting at 0.
    event Delivered(
        uint256 indexed nonce,
        uint256 indexed seq,
        uint256 originBlock,
        uint256 logIndex,
        uint256 originTxHash
    );

    /// @param origin_ Origin to subscribe in this transaction. `address(0)` skips `subscribe`.
    constructor(address origin_) payable {
        owner = msg.sender;
        if (origin_ != address(0)) {
            _subscribe(origin_);
        }
    }

    function deliveryCount() external view returns (uint256) {
        return deliveries.length;
    }

    /// @notice Subscribe after deployment when the origin address was not known in the constructor.
    function subscribe(address origin_) external onlyOwner {
        if (origin_ == address(0)) revert OriginUnset();
        _subscribe(origin_);
    }

    function react(IReactive.LogRecord calldata log_) external override onlySystem {
        if (log_.chainId != BASE_SEPOLIA || log_.contractAddress != origin) return;
        if (log_.topic0 != PROBE_TOPIC0) return;

        uint256 seq = deliveries.length;
        deliveries.push(
            Delivery({
                nonce: log_.topic1,
                originBlock: log_.blockNumber,
                logIndex: log_.logIndex,
                originTxHash: log_.txHash
            })
        );
        emit Delivered(log_.topic1, seq, log_.blockNumber, log_.logIndex, log_.txHash);
    }

    function _subscribe(address origin_) internal {
        origin = origin_;
        SYSTEM.subscribe(
            BASE_SEPOLIA, origin_, PROBE_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
    }

    modifier onlyOwner() {
        _onlyOwner();
        _;
    }

    function _onlyOwner() internal view {
        if (msg.sender != owner) revert NotOwner(msg.sender);
    }
}
