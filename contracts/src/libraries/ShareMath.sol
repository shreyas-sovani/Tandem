// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice LP share price with an ERC-4626 virtual offset (PRD §11.5.5). Divisions round down.
library ShareMath {
    uint256 internal constant VIRTUAL_SHARES = 1e6;
    uint256 internal constant VIRTUAL_ASSETS = 1;

    function toShares(uint256 assets, uint256 totalShares, uint256 totalAssets)
        internal
        pure
        returns (uint256)
    {
        return assets * (totalShares + VIRTUAL_SHARES) / (totalAssets + VIRTUAL_ASSETS);
    }

    function toAssets(uint256 shares, uint256 totalShares, uint256 totalAssets)
        internal
        pure
        returns (uint256)
    {
        return shares * (totalAssets + VIRTUAL_ASSETS) / (totalShares + VIRTUAL_SHARES);
    }
}
