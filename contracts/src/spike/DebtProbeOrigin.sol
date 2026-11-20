// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice SPK-3 origin on Base Sepolia. `Probe` is the only event the paired reactive subscribes to.
/// @dev Fresh contract. This is not the SPK-1 origin and it is not a Tandem spoke.
contract DebtProbeOrigin {
    error NotOwner(address caller);

    event Probe(uint256 indexed nonce);

    address public owner;

    constructor() {
        owner = msg.sender;
    }

    /// @notice One `Probe` in this transaction.
    function emitOne(uint256 nonce) external onlyOwner {
        emit Probe(nonce);
    }

    /// @notice `count` `Probe` events in this transaction, nonces `startNonce .. startNonce + count - 1`.
    function emitMany(uint256 startNonce, uint256 count) external onlyOwner {
        for (uint256 i = 0; i < count; ++i) {
            emit Probe(startNonce + i);
        }
    }

    modifier onlyOwner() {
        _onlyOwner();
        _;
    }

    function _onlyOwner() internal view {
        if (msg.sender != owner) revert NotOwner(msg.sender);
    }
}
