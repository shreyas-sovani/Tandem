// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {HubParams} from "../types/TandemTypes.sol";

/// @notice Single source for the PRD §11.2 / §11.4.1 defaults (ADR-018).
library TandemDefaults {
    uint256 internal constant SPOKE_MIN_ORDER = 1e6;
    uint256 internal constant SPOKE_MAX_ORDER = 200e6;
    uint32 internal constant SPOKE_MIN_DEADLINE_BUFFER = 120;
    uint32 internal constant SPOKE_POKE_COOLDOWN = 30;
    uint256 internal constant FAUCET_AMOUNT = 100e6;
    uint256 internal constant FAUCET_COOLDOWN = 1 hours;

    function hubParams() internal pure returns (HubParams memory params_) {
        params_.minOrder = 1e6;
        params_.maxOrder = 200e6;
        params_.instantCap = 25e6;
        params_.flatFee = 0;
        params_.baseFeeBps = 5;
        params_.imbalanceSlopeBps = 95;
        params_.rebateBps = 5;
        params_.minFeeBps = 0;
        params_.maxFeeBpsCap = 100;
        params_.minDeadlineBuffer = 60;
        params_.retryAfter = 30;
        params_.maxDrainPerReact = 3;
        params_.cronSweepBatch = 5;
        params_.gasFill = 350_000;
        params_.gasVoid = 250_000;
        params_.gasConfirm = 250_000;
        params_.gasRefund = 300_000;
        params_.gasRelease = 300_000;
        params_.gasSettle = 150_000;
    }
}
