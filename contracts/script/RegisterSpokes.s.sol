// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {TandemConfig} from "./Config.s.sol";
import {TandemHub} from "../src/hub/TandemHub.sol";

/// @notice PRD §16.3 step 6. Registers Base Sepolia and Unichain Sepolia at 5000 bps each.
contract RegisterSpokes is TandemConfig {
    function run() external {
        requireLasna();
        TandemHub hub = TandemHub(payable(_envAddress("HUB")));
        address baseSpoke = _envAddress("BASE_SPOKE");
        address uniSpoke = _envAddress("UNI_SPOKE");
        _requireOwner("HUB", hub.owner());
        uint256 key = deployerKey();
        vm.startBroadcast(key);
        hub.registerSpoke(BASE_SEPOLIA_CHAIN_ID, baseSpoke, SPOKE_WEIGHT_BPS);
        hub.registerSpoke(UNICHAIN_SEPOLIA_CHAIN_ID, uniSpoke, SPOKE_WEIGHT_BPS);
        vm.stopBroadcast();
        _logAddress("HUB", address(hub));
        _logAddress("BASE_SPOKE", baseSpoke);
        _logAddress("UNI_SPOKE", uniSpoke);
        _logUint("weightBps", SPOKE_WEIGHT_BPS);
    }
}
