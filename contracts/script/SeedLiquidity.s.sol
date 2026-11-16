// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {TandemConfig} from "./Config.s.sol";
import {TandemSpoke} from "../src/spoke/TandemSpoke.sol";
import {TandemTestUSD} from "../src/token/TandemTestUSD.sol";

/// @notice PRD §16.3 step 8. Owner `mint` plus `addLiquidity` of `TUSD_SEED_PER_CHAIN`.
/// @dev Hub LP-share mint is not this call. B-6 still leaves `previewDeposit` unimplemented.
contract SeedLiquidity is TandemConfig {
    error ApproveFailed();

    function run() external {
        _spokeChain();
        uint256 key = deployerKey();
        address owner_ = vm.addr(key);
        TandemTestUSD token = TandemTestUSD(_envAddress("TUSD"));
        TandemSpoke spoke = TandemSpoke(payable(_envAddress("SPOKE")));
        _requireOwner("TUSD", token.owner());
        _requireOwner("SPOKE", spoke.owner());
        uint256 amount = tusdSeedPerChain();
        vm.startBroadcast(key);
        token.mint(owner_, amount);
        if (!token.approve(address(spoke), amount)) revert ApproveFailed();
        bytes32 depositId = spoke.addLiquidity(amount);
        vm.stopBroadcast();
        _logUint("seeded", amount);
        _logAddress("TUSD", address(token));
        _logAddress("SPOKE", address(spoke));
        _logBytes32("depositId", depositId);
        _logUint("spokeBalance", token.balanceOf(address(spoke)));
        _logUint("chainId", block.chainid);
    }
}
