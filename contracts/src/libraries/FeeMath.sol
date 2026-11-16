// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {HubParams} from "../types/TandemTypes.sol";

/// @notice Dynamic bridge fee (PRD §11.5.6). Divisions round down. No floating point.
library FeeMath {
    uint256 internal constant BPS = 10_000;

    /// @dev Held in memory so the legacy codegen stays within its stack limit.
    struct Working {
        uint256 targetDst;
        uint256 targetSrc;
        uint256 dstAfter;
        uint256 ratioDst;
        uint256 ratioSrc;
        uint256 surcharge;
        uint256 rebate;
        uint256 unclamped;
    }

    /// @dev `totalAssets == 0` is not fillable and returns `(0, 0, 0)`.
    function quoteFee(
        uint256 amount,
        uint256 totalAssets,
        uint16 weightSrcBps,
        uint16 weightDstBps,
        uint256 availableSrc,
        uint256 availableDst,
        HubParams memory params
    ) internal pure returns (uint16 feeBps, uint256 fee, uint256 amountOut) {
        if (totalAssets == 0) return (0, 0, 0);

        Working memory w;
        w.targetDst = totalAssets * uint256(weightDstBps) / BPS;
        w.targetSrc = totalAssets * uint256(weightSrcBps) / BPS;
        w.dstAfter = availableDst > amount ? availableDst - amount : 0;

        if (w.targetDst == 0) w.ratioDst = BPS;
        else if (w.targetDst <= w.dstAfter) w.ratioDst = 0;
        else w.ratioDst = (w.targetDst - w.dstAfter) * BPS / w.targetDst;
        if (w.ratioDst > BPS) w.ratioDst = BPS;

        if (w.targetSrc == 0 || w.targetSrc <= availableSrc) w.ratioSrc = 0;
        else w.ratioSrc = (w.targetSrc - availableSrc) * BPS / w.targetSrc;
        if (w.ratioSrc > BPS) w.ratioSrc = BPS;

        w.surcharge = uint256(params.imbalanceSlopeBps) * w.ratioDst / BPS;
        w.rebate = uint256(params.rebateBps) * w.ratioSrc / BPS;
        w.unclamped = uint256(params.baseFeeBps) + w.surcharge;
        if (w.rebate >= w.unclamped) w.unclamped = 0;
        else w.unclamped = w.unclamped - w.rebate;

        if (w.unclamped < uint256(params.minFeeBps)) feeBps = params.minFeeBps;
        else if (w.unclamped > uint256(params.maxFeeBpsCap)) feeBps = params.maxFeeBpsCap;
        else feeBps = uint16(w.unclamped);

        fee = amount * uint256(feeBps) / BPS + uint256(params.flatFee);
        amountOut = amount > fee ? amount - fee : 0;
    }
}
