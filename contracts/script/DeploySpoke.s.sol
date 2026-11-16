// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {TandemConfig} from "./Config.s.sol";
import {TandemSpoke} from "../src/spoke/TandemSpoke.sol";
import {TandemTestUSD} from "../src/token/TandemTestUSD.sol";

/// @notice PRD §16.3 step 3. Pins the callback proxy and ms clock for the current chain.
/// @dev No deployment value. Step 5 funds reserves with the proxy's `depositTo`.
contract DeploySpoke is TandemConfig {
    function run() external {
        requireSpokePins();
        uint256 key = deployerKey();
        address owner_ = vm.addr(key);
        address hub = _envAddress("HUB");
        address tusd = _envAddress("TUSD");
        _requireOwner("TUSD", TandemTestUSD(tusd).owner());
        address proxy = callbackProxy();
        address clock = msClock();
        vm.startBroadcast(key);
        TandemSpoke spoke = new TandemSpoke(
            IPayable(payable(proxy)),
            hub,
            IERC20(tusd),
            clock,
            spokeMinOrder(),
            spokeMaxOrder(),
            owner_
        );
        if (spoke.owner() != owner_) revert AccountMismatch("SPOKE", owner_, spoke.owner());
        vm.stopBroadcast();
        _logAddress("SPOKE", address(spoke));
        _logAddress("HUB", hub);
        _logAddress("TUSD", tusd);
        _logAddress("callbackProxy", proxy);
        _logAddress("msClock", clock);
        _logUint("chainId", block.chainid);
    }
}
