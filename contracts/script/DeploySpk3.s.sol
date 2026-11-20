// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {DebtProbeOrigin} from "../src/spike/DebtProbeOrigin.sol";
import {DebtProbeReactive} from "../src/spike/DebtProbeReactive.sol";

/// @notice SPK-3 deploy steps. Set `SPK3_STEP` to `origin` (Base Sepolia) or `reactive`
///         (Lasna, value 0, `SPK3_ORIGIN` subscribed in the constructor).
/// @dev The key is read from `DEPLOYER_PRIVATE_KEY` and is never logged. This script does not
///      fund the reactive contract and does not call the Tandem hub.
contract DeploySpk3 is Script {
    error MissingEnv(string key);
    error WrongChain(uint256 chainId, uint256 expected);
    error ZeroAddress(string key);

    uint256 internal constant LASNA_CHAIN_ID = 5318007;
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;

    function run() external {
        uint256 key = _deployerKey();
        address sender = vm.addr(key);
        if (sender != 0xFeAf5C921996FC53f4DEf35e181E766e6D74690A) revert("deployer");
        bytes32 step = keccak256(bytes(vm.envString("SPK3_STEP")));

        if (step == keccak256("origin")) {
            _origin(key, sender);
        } else if (step == keccak256("reactive")) {
            _reactive(key, sender);
        } else {
            revert MissingEnv("SPK3_STEP");
        }
    }

    function _origin(uint256 key, address sender) internal {
        if (block.chainid != BASE_SEPOLIA_CHAIN_ID) {
            revert WrongChain(block.chainid, BASE_SEPOLIA_CHAIN_ID);
        }
        vm.startBroadcast(key);
        DebtProbeOrigin origin = new DebtProbeOrigin();
        vm.stopBroadcast();
        console2.log("step", "origin");
        console2.log("deployer", sender);
        console2.log("DebtProbeOrigin", address(origin));
        console2.log("chainId", block.chainid);
    }

    function _reactive(uint256 key, address sender) internal {
        if (block.chainid != LASNA_CHAIN_ID) revert WrongChain(block.chainid, LASNA_CHAIN_ID);
        address originAddr = _envAddress("SPK3_ORIGIN");
        vm.startBroadcast(key);
        DebtProbeReactive reactive = new DebtProbeReactive(originAddr);
        vm.stopBroadcast();
        console2.log("step", "reactive");
        console2.log("deployer", sender);
        console2.log("DebtProbeReactive", address(reactive));
        console2.log("originStored", reactive.origin());
        console2.log("balance", address(reactive).balance);
        console2.log("chainId", block.chainid);
    }

    /// @dev Accepts a 32-byte hex key with or without a `0x` prefix. The key is never logged.
    function _deployerKey() internal view returns (uint256 key) {
        string memory raw = vm.envString("DEPLOYER_PRIVATE_KEY");
        bytes memory b = bytes(raw);
        if (b.length < 2 || b[0] != "0" || (b[1] != "x" && b[1] != "X")) {
            raw = string.concat("0x", raw);
        }
        key = uint256(vm.parseBytes32(raw));
        if (key == 0) revert MissingEnv("DEPLOYER_PRIVATE_KEY");
    }

    function _envAddress(string memory name) internal view returns (address value) {
        value = vm.envOr(name, address(0));
        if (value == address(0)) revert ZeroAddress(name);
    }
}
