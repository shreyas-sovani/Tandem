// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IMsClock} from "../interfaces/IMsClock.sol";

/// @notice SPK-1 origin on Base Sepolia. `ping` is the subscribed event.
///         The constructor calls BaseTime `timestampMs()` and stores the result (PRD T1).
contract ProbeOrigin {
    /// @dev BaseTime predeploy. Selector `timestampMs()` is `0x5745a677`.
    address public constant MS_CLOCK = 0x4200000000000000000000000000000000000030;

    event Ping(uint256 indexed nonce);
    event HeavyPing(uint256 indexed nonce);

    /// @notice `staticcall` to `timestampMs()` returned success.
    bool public clockCallOk;
    /// @notice Return data decoded as the `uint64` from `IMsClock.timestampMs`.
    bool public clockDecoded;
    uint64 public clockMs;
    /// @notice Return data on success, or the revert payload when the call failed.
    bytes public clockReturnData;
    uint256 public clockCodeSize;
    bytes4 public clockSelector;

    constructor() {
        _probeClock();
    }

    function ping(uint256 nonce) external {
        emit Ping(nonce);
    }

    /// @dev Second event. The reactive contract requests this callback with gas limit 100000 once.
    function heavyPing(uint256 nonce) external {
        emit HeavyPing(nonce);
    }

    /// @notice Repeat the clock read. A later call overwrites the stored result.
    function probeClock() external {
        _probeClock();
    }

    /// @dev Low-level `staticcall` so a revert or an empty account is stored instead of bubbling.
    ///      High-level calls to an account with no code revert outside `try/catch`.
    function _probeClock() internal {
        bytes4 selector = IMsClock.timestampMs.selector;
        clockSelector = selector;
        clockCodeSize = MS_CLOCK.code.length;
        (bool ok, bytes memory ret) = MS_CLOCK.staticcall(abi.encodeWithSelector(selector));
        clockCallOk = ok;
        clockReturnData = ret;
        if (ok && ret.length >= 32) {
            clockDecoded = true;
            clockMs = abi.decode(ret, (uint64));
        } else {
            clockDecoded = false;
            clockMs = 0;
        }
    }
}
