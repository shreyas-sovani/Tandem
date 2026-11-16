// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {console2} from "forge-std/console2.sol";
import {Script} from "forge-std/Script.sol";
import {TandemDefaults} from "../src/config/TandemDefaults.sol";
import {HubParams} from "../src/types/TandemTypes.sol";

/// @title Shared deployment config for PRD §16.3.
/// @notice Reads env, checks the §10.1 address pins, and exposes `TandemDefaults`.
///         A missing variable reverts `MissingEnv`. There is no default deployer key.
/// @dev §16.3 step 5 is not a script. Fund each spoke with
///      `cast send <proxy> "depositTo(address)" <spoke> --value <SPOKE_CALLBACK_RESERVE_WEI>wei`.
///      `depositTo` credits proxy reserves (economy.mdx). Constructor value does not.
abstract contract TandemConfig is Script {
    error MissingEnv(string key);
    error InvalidEnv(string key);
    error PinMismatch(string key, address expected, address actual);
    error AccountMismatch(string key, address expected, address actual);
    error NotLasna(uint256 chainId);
    error NotSpokeChain(uint256 chainId);

    uint256 internal constant LASNA_CHAIN_ID = 5318007;
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;
    uint256 internal constant UNICHAIN_SEPOLIA_CHAIN_ID = 1301;

    address internal constant BASE_SEPOLIA_CALLBACK_PROXY =
        0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address internal constant UNICHAIN_SEPOLIA_CALLBACK_PROXY =
        0x775c9B990ADe401060B78D0e98684eEf8d2466C1;
    address internal constant BASE_SEPOLIA_MS_CLOCK = 0x4200000000000000000000000000000000000030;
    address internal constant UNICHAIN_SEPOLIA_MS_CLOCK = address(0);

    /// @dev PRD §16.3 step 6. The two active weights sum to `TandemTypes.BPS`.
    uint16 internal constant SPOKE_WEIGHT_BPS = 5000;

    /// @notice Preflight for the static env in `.env.example`. Does not broadcast or print the key.
    function _preflight() internal view {
        requirePinnedAddresses();
        address owner_ = deployer();
        HubParams memory params = hubParams();
        _logAddress("deployer", owner_);
        _logUint("hubFundingWei", hubFundingWei());
        _logUint("spokeCallbackReserveWei", spokeCallbackReserveWei());
        _logUint("tusdSeedPerChain", tusdSeedPerChain());
        _logUint("faucetAmount", faucetAmount());
        _logUint("faucetCooldown", faucetCooldown());
        _logUint("spokeMinOrder", spokeMinOrder());
        _logUint("spokeMaxOrder", spokeMaxOrder());
        _logUint("minOrder", params.minOrder);
        _logUint("maxOrder", params.maxOrder);
        _logUint("instantCap", params.instantCap);
        _logUint("lasnaChainId", LASNA_CHAIN_ID);
        _logUint("baseChainId", BASE_SEPOLIA_CHAIN_ID);
        _logUint("uniChainId", UNICHAIN_SEPOLIA_CHAIN_ID);
        _logAddress("baseCallbackProxy", BASE_SEPOLIA_CALLBACK_PROXY);
        _logAddress("uniCallbackProxy", UNICHAIN_SEPOLIA_CALLBACK_PROXY);
        _logAddress("baseMsClock", BASE_SEPOLIA_MS_CLOCK);
    }

    /// @dev The key is never logged.
    function deployerKey() internal view returns (uint256 key) {
        key = _envUint("DEPLOYER_PRIVATE_KEY");
        if (key == 0) revert InvalidEnv("DEPLOYER_PRIVATE_KEY");
    }

    function deployer() internal view returns (address) {
        return vm.addr(deployerKey());
    }

    function hubFundingWei() internal view returns (uint256 value) {
        value = _envUint("HUB_FUNDING_WEI");
        if (value == 0) revert InvalidEnv("HUB_FUNDING_WEI");
    }

    function spokeCallbackReserveWei() internal view returns (uint256 value) {
        value = _envUint("SPOKE_CALLBACK_RESERVE_WEI");
        if (value == 0) revert InvalidEnv("SPOKE_CALLBACK_RESERVE_WEI");
    }

    function tusdSeedPerChain() internal view returns (uint256 value) {
        value = _envUint("TUSD_SEED_PER_CHAIN");
        if (value == 0) revert InvalidEnv("TUSD_SEED_PER_CHAIN");
    }

    function hubParams() internal pure returns (HubParams memory) {
        return TandemDefaults.hubParams();
    }

    function faucetAmount() internal pure returns (uint256) {
        return TandemDefaults.FAUCET_AMOUNT;
    }

    function faucetCooldown() internal pure returns (uint256) {
        return TandemDefaults.FAUCET_COOLDOWN;
    }

    function spokeMinOrder() internal pure returns (uint256) {
        return TandemDefaults.SPOKE_MIN_ORDER;
    }

    function spokeMaxOrder() internal pure returns (uint256) {
        return TandemDefaults.SPOKE_MAX_ORDER;
    }

    function requirePinnedAddresses() internal view {
        _envAddressPinned("BASE_SEPOLIA_CALLBACK_PROXY", BASE_SEPOLIA_CALLBACK_PROXY);
        _envAddressPinned("UNICHAIN_SEPOLIA_CALLBACK_PROXY", UNICHAIN_SEPOLIA_CALLBACK_PROXY);
        _envAddressPinned("BASE_SEPOLIA_MS_CLOCK", BASE_SEPOLIA_MS_CLOCK);
    }

    function requireSpokePins() internal view {
        if (_spokeChain() == BASE_SEPOLIA_CHAIN_ID) {
            _envAddressPinned("BASE_SEPOLIA_CALLBACK_PROXY", BASE_SEPOLIA_CALLBACK_PROXY);
            _envAddressPinned("BASE_SEPOLIA_MS_CLOCK", BASE_SEPOLIA_MS_CLOCK);
            return;
        }
        _envAddressPinned("UNICHAIN_SEPOLIA_CALLBACK_PROXY", UNICHAIN_SEPOLIA_CALLBACK_PROXY);
    }

    function callbackProxy() internal view returns (address) {
        if (_spokeChain() == BASE_SEPOLIA_CHAIN_ID) return BASE_SEPOLIA_CALLBACK_PROXY;
        return UNICHAIN_SEPOLIA_CALLBACK_PROXY;
    }

    function msClock() internal view returns (address) {
        if (_spokeChain() == BASE_SEPOLIA_CHAIN_ID) return BASE_SEPOLIA_MS_CLOCK;
        return UNICHAIN_SEPOLIA_MS_CLOCK;
    }

    function peerChainId() internal view returns (uint256) {
        if (_spokeChain() == BASE_SEPOLIA_CHAIN_ID) return UNICHAIN_SEPOLIA_CHAIN_ID;
        return BASE_SEPOLIA_CHAIN_ID;
    }

    function requireLasna() internal view {
        if (block.chainid != LASNA_CHAIN_ID) revert NotLasna(block.chainid);
    }

    function _requireOwner(string memory key, address accountOwner) internal view {
        address expected = deployer();
        if (accountOwner != expected) revert AccountMismatch(key, expected, accountOwner);
    }

    function _spokeChain() internal view returns (uint256 chainId) {
        chainId = block.chainid;
        if (chainId != BASE_SEPOLIA_CHAIN_ID && chainId != UNICHAIN_SEPOLIA_CHAIN_ID) {
            revert NotSpokeChain(chainId);
        }
    }

    function _envUint(string memory key) internal view returns (uint256) {
        if (!vm.envExists(key)) revert MissingEnv(key);
        return vm.envUint(key);
    }

    function _envAddress(string memory key) internal view returns (address value) {
        if (!vm.envExists(key)) revert MissingEnv(key);
        value = vm.envAddress(key);
        if (value == address(0)) revert InvalidEnv(key);
    }

    function _envAddressPinned(string memory key, address pinned)
        internal
        view
        returns (address value)
    {
        value = _envAddress(key);
        if (value != pinned) revert PinMismatch(key, pinned, value);
    }

    function _envString(string memory key) internal view returns (string memory value) {
        if (!vm.envExists(key)) revert MissingEnv(key);
        value = vm.envString(key);
        if (bytes(value).length == 0) revert InvalidEnv(key);
    }

    function _envBytes32(string memory key) internal view returns (bytes32 value) {
        if (!vm.envExists(key)) revert MissingEnv(key);
        value = vm.envBytes32(key);
        if (value == bytes32(0)) revert InvalidEnv(key);
    }

    function _log(string memory value) internal pure {
        console2.log(value);
    }

    function _logAddress(string memory key, address value) internal pure {
        console2.log(key, value);
    }

    function _logUint(string memory key, uint256 value) internal pure {
        console2.log(key, value);
    }

    function _logBytes32(string memory key, bytes32 value) internal pure {
        console2.log(key, vm.toString(value));
    }
}

/// @notice Checks env and prints the non-secret config. Does not deploy.
contract Config is TandemConfig {
    function run() external view {
        _preflight();
    }
}
