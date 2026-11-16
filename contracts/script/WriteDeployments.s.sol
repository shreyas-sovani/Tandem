// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {TandemConfig} from "./Config.s.sol";
import {TandemHub} from "../src/hub/TandemHub.sol";
import {HubParams} from "../src/types/TandemTypes.sol";

/// @notice Prints deployments JSON for `packages/sdk/src/deployments.ts` (`version` 1).
/// @dev `DEPLOYMENTS_OUT` is optional. Allowed: an `out-ops` path with no `..` and not named
///      `testnet.json`, or exactly `../deployments/testnet.json` (D-4). `foundry.toml` must grant
///      the write. This task does not create `deployments/testnet.json`.
contract WriteDeployments is TandemConfig {
    error RefusingDeploymentsPath(string path);

    function run() external {
        requirePinnedAddresses();
        address hub = _envAddress("HUB");
        address owner_ = _envAddress("HUB_OWNER");
        if (hub.code.length != 0 && TandemHub(payable(hub)).owner() != owner_) {
            revert AccountMismatch("HUB_OWNER", TandemHub(payable(hub)).owner(), owner_);
        }
        string memory json = _json();
        _log(json);
        _maybeWrite(json);
    }

    function _json() internal view returns (string memory) {
        return string.concat(_header(), _spokesJson(), _footer());
    }

    function _header() internal view returns (string memory) {
        string memory asset = string.concat(
            '{"symbol":"tUSDC","decimals":6,',
            _u("faucetAmount", faucetAmount()),
            ',"faucetCooldownSec":',
            vm.toString(faucetCooldown()),
            "}"
        );
        return string.concat(
            '{"version":1,"network":"testnet","asset":', asset, ',"hub":', _hubJson(), ","
        );
    }

    function _hubJson() internal view returns (string memory) {
        return string.concat(
            '{"chainId":',
            vm.toString(LASNA_CHAIN_ID),
            ",",
            _q("address", vm.toString(_envAddress("HUB"))),
            ",",
            _q("deployTx", vm.toString(_envBytes32("HUB_DEPLOY_TX"))),
            ',"deployBlock":',
            vm.toString(_envUint("HUB_DEPLOY_BLOCK")),
            ",",
            _q("owner", vm.toString(_envAddress("HUB_OWNER"))),
            "}"
        );
    }

    function _spokesJson() internal view returns (string memory) {
        string memory baseSpoke = _spokeJson(
            _envAddress("BASE_SPOKE"),
            _envAddress("BASE_TUSD"),
            BASE_SEPOLIA_CALLBACK_PROXY,
            BASE_SEPOLIA_MS_CLOCK,
            _envBytes32("BASE_SPOKE_DEPLOY_TX"),
            _envUint("BASE_SPOKE_DEPLOY_BLOCK")
        );
        string memory uniSpoke = _spokeJson(
            _envAddress("UNI_SPOKE"),
            _envAddress("UNI_TUSD"),
            UNICHAIN_SEPOLIA_CALLBACK_PROXY,
            UNICHAIN_SEPOLIA_MS_CLOCK,
            _envBytes32("UNI_SPOKE_DEPLOY_TX"),
            _envUint("UNI_SPOKE_DEPLOY_BLOCK")
        );
        return string.concat('"spokes":{"84532":', baseSpoke, ',"1301":', uniSpoke, "}");
    }

    function _footer() internal view returns (string memory) {
        return string.concat(
            ',"web":{',
            _q("url", _envUrl("WEB_URL")),
            '},"hubParams":',
            _paramsJson(),
            ",",
            _q("deployedAt", _envTimestamp("DEPLOYED_AT")),
            ",",
            _q("gitCommit", _envPlain("GIT_COMMIT")),
            "}"
        );
    }

    function _paramsJson() internal pure returns (string memory) {
        HubParams memory p = hubParams();
        string memory left = string.concat(
            "{",
            _u("minOrder", p.minOrder),
            ",",
            _u("maxOrder", p.maxOrder),
            ",",
            _u("instantCap", p.instantCap),
            ",",
            _u("flatFee", p.flatFee),
            ",",
            _u("baseFeeBps", p.baseFeeBps),
            ",",
            _u("imbalanceSlopeBps", p.imbalanceSlopeBps),
            ",",
            _u("rebateBps", p.rebateBps),
            ",",
            _u("minFeeBps", p.minFeeBps),
            ",",
            _u("maxFeeBpsCap", p.maxFeeBpsCap),
            ",",
            _u("minDeadlineBuffer", p.minDeadlineBuffer)
        );
        return string.concat(
            left,
            ",",
            _u("retryAfter", p.retryAfter),
            ",",
            _u("maxDrainPerReact", p.maxDrainPerReact),
            ",",
            _u("cronSweepBatch", p.cronSweepBatch),
            ",",
            _u("gasFill", p.gasFill),
            ",",
            _u("gasVoid", p.gasVoid),
            ",",
            _u("gasConfirm", p.gasConfirm),
            ",",
            _u("gasRefund", p.gasRefund),
            ",",
            _u("gasRelease", p.gasRelease),
            ",",
            _u("gasSettle", p.gasSettle),
            "}"
        );
    }

    function _spokeJson(
        address spoke,
        address token,
        address proxy,
        address clock,
        bytes32 deployTx,
        uint256 deployBlock
    ) internal pure returns (string memory) {
        return string.concat(
            "{",
            _q("address", vm.toString(spoke)),
            ",",
            _q("token", vm.toString(token)),
            ",",
            _q("callbackProxy", vm.toString(proxy)),
            ",",
            _q("msClock", vm.toString(clock)),
            ",",
            _q("deployTx", vm.toString(deployTx)),
            ',"deployBlock":',
            vm.toString(deployBlock),
            "}"
        );
    }

    function _maybeWrite(string memory json) internal {
        if (!vm.envExists("DEPLOYMENTS_OUT")) return;
        string memory path = vm.envString("DEPLOYMENTS_OUT");
        if (!_allowedOut(path)) revert RefusingDeploymentsPath(path);
        vm.writeFile(path, string.concat(json, "\n"));
        _log(string.concat("wrote ", path));
    }

    /// @dev `out-ops` is the skeleton sample dir. The D-4 path is the only other target.
    function _allowedOut(string memory path) internal pure returns (bool) {
        if (bytes(path).length == 0) return false;
        if (_eq(path, "../deployments/testnet.json")) return true;
        if (_contains(path, "..") || _endsWith(path, "testnet.json")) return false;
        return _contains(path, "out-ops");
    }

    function _eq(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }

    function _envPlain(string memory key) internal view returns (string memory value) {
        value = _envString(key);
        _rejectSpecial(key, value);
    }

    function _envUrl(string memory key) internal view returns (string memory value) {
        value = _envPlain(key);
        bool https = _startsWith(value, "https://");
        bool http = _startsWith(value, "http://");
        if (!https && !http) revert InvalidEnv(key);
        bytes memory data = bytes(value);
        uint256 start = https ? 8 : 7;
        if (data.length < start + 3) revert InvalidEnv(key);
        bool dot;
        for (uint256 i = start; i < data.length; ++i) {
            if (data[i] == ".") dot = true;
        }
        if (!dot) revert InvalidEnv(key);
    }

    function _envTimestamp(string memory key) internal view returns (string memory value) {
        value = _envPlain(key);
        bytes memory b = bytes(value);
        if (b.length < 20) revert InvalidEnv(key);
        if (b[4] != "-" || b[7] != "-" || b[10] != "T" || b[13] != ":" || b[16] != ":") {
            revert InvalidEnv(key);
        }
        for (uint256 i; i < 19; ++i) {
            if (i == 4 || i == 7 || i == 10 || i == 13 || i == 16) continue;
            if (b[i] < "0" || b[i] > "9") revert InvalidEnv(key);
        }
        if (b[19] == "Z") {
            if (b.length != 20) revert InvalidEnv(key);
            return value;
        }
        if (b[19] == ".") {
            if (b.length < 22 || b[b.length - 1] != "Z") revert InvalidEnv(key);
            for (uint256 i = 20; i < b.length - 1; ++i) {
                if (b[i] < "0" || b[i] > "9") revert InvalidEnv(key);
            }
            return value;
        }
        if (b.length != 25 || (b[19] != "+" && b[19] != "-") || b[22] != ":") {
            revert InvalidEnv(key);
        }
        if (!_digit(b[20]) || !_digit(b[21]) || !_digit(b[23]) || !_digit(b[24])) {
            revert InvalidEnv(key);
        }
    }

    function _q(string memory key, string memory value) internal pure returns (string memory) {
        return string.concat('"', key, '":"', value, '"');
    }

    function _u(string memory key, uint256 value) internal pure returns (string memory) {
        return string.concat('"', key, '":"', vm.toString(value), '"');
    }

    function _rejectSpecial(string memory key, string memory value) internal pure {
        bytes memory data = bytes(value);
        for (uint256 i; i < data.length; ++i) {
            uint8 c = uint8(data[i]);
            if (c <= 0x20 || c == 0x22 || c == 0x5c) revert InvalidEnv(key);
        }
    }

    function _startsWith(string memory value, string memory prefix) internal pure returns (bool) {
        bytes memory v = bytes(value);
        bytes memory p = bytes(prefix);
        if (v.length < p.length) return false;
        for (uint256 i; i < p.length; ++i) {
            if (v[i] != p[i]) return false;
        }
        return true;
    }

    function _endsWith(string memory value, string memory suffix) internal pure returns (bool) {
        bytes memory v = bytes(value);
        bytes memory s = bytes(suffix);
        if (v.length < s.length) return false;
        uint256 offset = v.length - s.length;
        for (uint256 i; i < s.length; ++i) {
            if (v[offset + i] != s[i]) return false;
        }
        return true;
    }

    function _contains(string memory haystack, string memory needle) internal pure returns (bool) {
        bytes memory h = bytes(haystack);
        bytes memory n = bytes(needle);
        if (n.length == 0 || h.length < n.length) return false;
        uint256 last = h.length - n.length;
        for (uint256 i; i <= last; ++i) {
            bool same = true;
            for (uint256 j; j < n.length; ++j) {
                if (h[i + j] != n[j]) {
                    same = false;
                    break;
                }
            }
            if (same) return true;
        }
        return false;
    }

    function _digit(bytes1 c) internal pure returns (bool) {
        return c >= "0" && c <= "9";
    }
}
