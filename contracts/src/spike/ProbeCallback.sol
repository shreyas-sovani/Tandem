// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";

/// @notice SPK-1 callback on Base Sepolia. The proxy is the service provider; `reactive_` is the sender.
contract ProbeCallback is AbstractCallback {
    address public constant BASE_SEPOLIA_CALLBACK_PROXY =
        0x476F44b11F5C942c58f4c8E3d0300E5710743585;

    /// @dev One slot. The Base proxy forwards `gasleft() - 130_000` inside a 250_000-gas
    ///      destination tx, so several cold `SSTORE`s revert and surface as `CallbackFailure`.
    struct Arrival {
        bool seen;
        uint64 blockNumber;
        uint64 timestamp;
    }

    mapping(uint256 nonce => Arrival arrival) public arrivals;

    bool public heavySeen;
    uint64 public heavyBlockNumber;
    uint64 public heavyTimestamp;
    uint256 public heavyNonce;

    event Landed(uint256 indexed nonce, uint256 blockNumber, uint256 timestamp);
    event HeavyLanded(uint256 indexed nonce, uint256 blockNumber, uint256 timestamp);

    constructor(address reactive_)
        AbstractCallback(IPayable(payable(BASE_SEPOLIA_CALLBACK_PROXY)), reactive_)
    {}

    function onPing(address sender, uint256 nonce)
        external
        onlyServiceProvider
        onlyCallbackSender(sender)
    {
        if (arrivals[nonce].seen) return;
        arrivals[nonce] = Arrival({
            seen: true,
            // casting to 'uint64' is safe because Base block numbers and unix seconds fit
            // forge-lint: disable-next-line(unsafe-typecast)
            blockNumber: uint64(block.number),
            // forge-lint: disable-next-line(unsafe-typecast)
            timestamp: uint64(block.timestamp)
        });
        emit Landed(nonce, block.number, block.timestamp);
    }

    /// @dev No `try/catch`. Gas limit 100000 either lands here or the proxy surfaces the failure.
    function onHeavy(address sender, uint256 nonce)
        external
        onlyServiceProvider
        onlyCallbackSender(sender)
    {
        heavySeen = true;
        heavyNonce = nonce;
        // casting to 'uint64' is safe because Base block numbers and unix seconds fit
        // forge-lint: disable-next-line(unsafe-typecast)
        heavyBlockNumber = uint64(block.number);
        // forge-lint: disable-next-line(unsafe-typecast)
        heavyTimestamp = uint64(block.timestamp);
        emit HeavyLanded(nonce, block.number, block.timestamp);
    }
}
