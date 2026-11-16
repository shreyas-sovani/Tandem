// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {TandemConfig} from "./Config.s.sol";
import {TandemHub} from "../src/hub/TandemHub.sol";

/// @notice PRD §16.3 step 2. Payable deploy; value is `HUB_FUNDING_WEI`.
/// @dev Value sits on the hub balance. `AbstractPayer.pay` forwards it when `SYSTEM` charges.
///      This is not `SYSTEM.depositTo` (economy.mdx: deployment value needs a payable constructor).
contract DeployHub is TandemConfig {
    function run() external {
        requireLasna();
        uint256 key = deployerKey();
        uint256 funding = hubFundingWei();
        address owner_ = vm.addr(key);
        vm.startBroadcast(key);
        TandemHub hub = new TandemHub{value: funding}(owner_, hubParams());
        if (address(hub).balance != funding) revert InvalidEnv("HUB_FUNDING_WEI");
        if (hub.owner() != owner_) revert AccountMismatch("HUB", owner_, hub.owner());
        vm.stopBroadcast();
        _logAddress("HUB", address(hub));
        _logAddress("owner", owner_);
        _logUint("hubFundingWei", funding);
        _logUint("chainId", block.chainid);
    }
}
