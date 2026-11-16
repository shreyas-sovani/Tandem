// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IMsClock} from "../../../src/interfaces/IMsClock.sol";

/// @notice Test-only millisecond clock. Never deploy.
contract MockMsClock is IMsClock {
    uint64 public override timestampMs;

    function setTimestampMs(uint64 next) external {
        timestampMs = next;
    }
}
