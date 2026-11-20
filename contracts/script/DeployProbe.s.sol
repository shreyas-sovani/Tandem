// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {ProbeCallback} from "../src/spike/ProbeCallback.sol";
import {ProbeOrigin} from "../src/spike/ProbeOrigin.sol";
import {ProbeReactive} from "../src/spike/ProbeReactive.sol";

/// @notice SPK-1 deploy steps. Set `PROBE_STEP` to one of:
///         `reactive` (Lasna, value 2 ether), `origin` (Base Sepolia),
///         `subscribe` (Lasna; `PROBE_REACTIVE` + `PROBE_ORIGIN`),
///         `callback` (Base Sepolia; `PROBE_REACTIVE`),
///         `wire` (Lasna; `PROBE_REACTIVE` + `PROBE_CALLBACK`).
/// @dev The key is read from `DEPLOYER_PRIVATE_KEY` and is never logged.
contract DeployProbe is Script {
    error MissingEnv(string key);
    error WrongChain(uint256 chainId, uint256 expected);
    error ZeroAddress(string key);

    uint256 internal constant LASNA_CHAIN_ID = 5318007;
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;
    uint256 internal constant REACTIVE_FUNDING = 2 ether;

    function run() external {
        uint256 key = _deployerKey();
        address sender = vm.addr(key);
        if (sender != 0xFeAf5C921996FC53f4DEf35e181E766e6D74690A) revert("deployer");
        bytes32 step = keccak256(bytes(vm.envString("PROBE_STEP")));

        if (step == keccak256("reactive")) {
            _reactive(key, sender);
        } else if (step == keccak256("origin")) {
            _origin(key, sender);
        } else if (step == keccak256("subscribe")) {
            _subscribe(key, sender);
        } else if (step == keccak256("callback")) {
            _callback(key, sender);
        } else if (step == keccak256("wire")) {
            _wire(key, sender);
        } else {
            revert MissingEnv("PROBE_STEP");
        }
    }

    function _reactive(uint256 key, address sender) internal {
        if (block.chainid != LASNA_CHAIN_ID) revert WrongChain(block.chainid, LASNA_CHAIN_ID);
        vm.startBroadcast(key);
        ProbeReactive reactive = new ProbeReactive{value: REACTIVE_FUNDING}(address(0));
        vm.stopBroadcast();
        console2.log("step", "reactive");
        console2.log("deployer", sender);
        console2.log("ProbeReactive", address(reactive));
        console2.log("balance", address(reactive).balance);
        console2.log("chainId", block.chainid);
    }

    function _origin(uint256 key, address sender) internal {
        if (block.chainid != BASE_SEPOLIA_CHAIN_ID) {
            revert WrongChain(block.chainid, BASE_SEPOLIA_CHAIN_ID);
        }
        vm.startBroadcast(key);
        ProbeOrigin origin = new ProbeOrigin();
        vm.stopBroadcast();
        console2.log("step", "origin");
        console2.log("deployer", sender);
        console2.log("ProbeOrigin", address(origin));
        console2.log("clockCallOk", origin.clockCallOk() ? uint256(1) : uint256(0));
        console2.log("clockDecoded", origin.clockDecoded() ? uint256(1) : uint256(0));
        console2.log("clockMs", origin.clockMs());
        console2.log("clockCodeSize", origin.clockCodeSize());
        console2.log("clockReturnLen", origin.clockReturnData().length);
        console2.log("chainId", block.chainid);
    }

    function _subscribe(uint256 key, address sender) internal {
        if (block.chainid != LASNA_CHAIN_ID) revert WrongChain(block.chainid, LASNA_CHAIN_ID);
        address reactiveAddr = _envAddress("PROBE_REACTIVE");
        address originAddr = _envAddress("PROBE_ORIGIN");
        vm.startBroadcast(key);
        ProbeReactive(payable(reactiveAddr)).subscribe(originAddr);
        vm.stopBroadcast();
        console2.log("step", "subscribe");
        console2.log("deployer", sender);
        console2.log("ProbeReactive", reactiveAddr);
        console2.log("ProbeOrigin", originAddr);
        console2.log("originStored", ProbeReactive(payable(reactiveAddr)).origin());
        console2.log("chainId", block.chainid);
    }

    function _callback(uint256 key, address sender) internal {
        if (block.chainid != BASE_SEPOLIA_CHAIN_ID) {
            revert WrongChain(block.chainid, BASE_SEPOLIA_CHAIN_ID);
        }
        address reactiveAddr = _envAddress("PROBE_REACTIVE");
        vm.startBroadcast(key);
        ProbeCallback callback = new ProbeCallback(reactiveAddr);
        vm.stopBroadcast();
        console2.log("step", "callback");
        console2.log("deployer", sender);
        console2.log("ProbeCallback", address(callback));
        console2.log("callbackSender", callback._CALLBACK_SENDER());
        console2.log("chainId", block.chainid);
    }

    function _wire(uint256 key, address sender) internal {
        if (block.chainid != LASNA_CHAIN_ID) revert WrongChain(block.chainid, LASNA_CHAIN_ID);
        address reactiveAddr = _envAddress("PROBE_REACTIVE");
        address callbackAddr = _envAddress("PROBE_CALLBACK");
        vm.startBroadcast(key);
        ProbeReactive(payable(reactiveAddr)).setCallback(callbackAddr);
        vm.stopBroadcast();
        console2.log("step", "wire");
        console2.log("deployer", sender);
        console2.log("ProbeReactive", reactiveAddr);
        console2.log("callbackStored", ProbeReactive(payable(reactiveAddr)).callback());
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
