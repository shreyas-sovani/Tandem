// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {TandemConfig} from "./Config.s.sol";
import {TandemTestUSD} from "../src/token/TandemTestUSD.sol";

/// @notice PRD §16.3 step 1b. Deploys `TandemTestUSD` on the current spoke chain.
contract DeployToken is TandemConfig {
    function run() external {
        _spokeChain();
        uint256 key = deployerKey();
        address owner_ = vm.addr(key);
        vm.startBroadcast(key);
        TandemTestUSD token = new TandemTestUSD(owner_, faucetAmount(), faucetCooldown());
        vm.stopBroadcast();
        _logAddress("TUSD", address(token));
        _logAddress("owner", owner_);
        _logUint("chainId", block.chainid);
    }
}
