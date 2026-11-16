// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice BaseTime predeploy. `timestampMs()` selector is `0x5745a677` (PRD T1).
interface IMsClock {
    function timestampMs() external view returns (uint64);
}
