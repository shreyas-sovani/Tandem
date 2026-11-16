// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {TandemConfig} from "./Config.s.sol";
import {TandemSpoke} from "../src/spoke/TandemSpoke.sol";

/// @notice PRD §16.3 step 4. Base allows 1301. Unichain allows 84532.
contract ConfigureSpoke is TandemConfig {
    function run() external {
        uint256 dst = peerChainId();
        TandemSpoke spoke = TandemSpoke(payable(_envAddress("SPOKE")));
        _requireOwner("SPOKE", spoke.owner());
        uint256 key = deployerKey();
        vm.startBroadcast(key);
        spoke.setSupportedDst(dst, true);
        vm.stopBroadcast();
        _logAddress("SPOKE", address(spoke));
        _logUint("supportedDst", dst);
        _logUint("chainId", block.chainid);
    }
}
