// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {TandemConfig} from "./Config.s.sol";
import {TandemHub} from "../src/hub/TandemHub.sol";

/// @notice PRD §16.3 step 9b. Calls `lockRegistry()` on the hub.
/// @dev The current hub body reverts `NotImplemented()` until B-6. This script does not catch it.
contract LockRegistry is TandemConfig {
    function run() external {
        requireLasna();
        TandemHub hub = TandemHub(payable(_envAddress("HUB")));
        _requireOwner("HUB", hub.owner());
        _logAddress("HUB", address(hub));
        uint256 key = deployerKey();
        vm.startBroadcast(key);
        hub.lockRegistry();
        vm.stopBroadcast();
    }
}
