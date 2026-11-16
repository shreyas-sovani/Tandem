// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {ShareMath} from "../../src/libraries/ShareMath.sol";

contract ShareMathTest is Test {
    function test_firstDeposit() public pure {
        assertEq(ShareMath.VIRTUAL_SHARES, 1e6);
        assertEq(ShareMath.VIRTUAL_ASSETS, 1);

        uint256 assets = 1_000e6;
        uint256 shares = ShareMath.toShares(assets, 0, 0);
        assertEq(shares, assets * 1e6);
        assertEq(ShareMath.toAssets(shares, shares, assets), assets);

        uint256 one = ShareMath.toShares(1, 0, 0);
        assertEq(one, 1e6);
        assertEq(ShareMath.toAssets(one, one, 1), 1);
    }

    function test_proportionalDeposits() public pure {
        uint256 firstAssets = 250e6;
        uint256 secondAssets = 750e6;

        uint256 firstShares = ShareMath.toShares(firstAssets, 0, 0);
        uint256 secondShares = ShareMath.toShares(secondAssets, firstShares, firstAssets);
        assertEq(firstShares, firstAssets * 1e6);
        assertEq(secondShares, secondAssets * 1e6);
        assertEq(firstShares * secondAssets, secondShares * firstAssets);

        uint256 totalShares = firstShares + secondShares;
        uint256 totalAssets = firstAssets + secondAssets;
        assertEq(ShareMath.toAssets(firstShares, totalShares, totalAssets), firstAssets);
        assertEq(ShareMath.toAssets(secondShares, totalShares, totalAssets), secondAssets);
    }

    function test_roundsDown() public pure {
        // 2e6 / 3 = 666666.666... → 666666, not the nearest 666667.
        assertEq(ShareMath.toShares(2, 0, 2), 666_666);
        // 1000001 / 2 = 500000.5 → 500000.
        assertEq(ShareMath.toShares(1, 1, 1), 500_000);
        // 11e6 / 1000003 = 10.99997... → 10, not 11.
        assertEq(ShareMath.toAssets(1e6, 3, 10), 10);
    }

    /// @dev Seed 1 asset, donate 1e6, then a 1e6 victim deposit.
    ///      A 1-share vault with no offset mints the victim 0 shares. Here the victim
    ///      redeems 999999 and the attacker redeems 500001 of the 1000001 they put in.
    function test_inflationAttackCannotStealExistingValue() public pure {
        uint256 attackerDeposit = 1;
        uint256 donation = 1_000_000;
        uint256 victimDeposit = 1_000_000;

        uint256 totalShares;
        uint256 totalAssets;

        uint256 attackerShares = ShareMath.toShares(attackerDeposit, totalShares, totalAssets);
        assertEq(attackerShares, 1e6);
        totalShares = attackerShares;
        totalAssets = attackerDeposit + donation;

        assertEq(victimDeposit / totalAssets, 0);

        uint256 victimShares = ShareMath.toShares(victimDeposit, totalShares, totalAssets);
        assertEq(victimShares, 1_999_996);
        totalShares += victimShares;
        totalAssets += victimDeposit;

        uint256 victimAssets = ShareMath.toAssets(victimShares, totalShares, totalAssets);
        uint256 attackerAssets = ShareMath.toAssets(attackerShares, totalShares, totalAssets);
        assertEq(victimAssets, 999_999);
        assertEq(attackerAssets, 500_001);
        assertLt(attackerAssets, attackerDeposit + donation);
        assertLe(victimAssets + attackerAssets, totalAssets);

        uint256 existingDeposit = 10_000e6;
        uint256 existingShares = ShareMath.toShares(existingDeposit, 0, 0);
        totalShares = existingShares;
        totalAssets = existingDeposit;

        attackerShares = ShareMath.toShares(1, totalShares, totalAssets);
        totalShares += attackerShares;
        totalAssets += 1 + 10_000e6;

        victimDeposit = 1_000e6;
        victimShares = ShareMath.toShares(victimDeposit, totalShares, totalAssets);
        assertEq(victimShares, 500_000_000_049_999);
        totalShares += victimShares;
        totalAssets += victimDeposit;

        uint256 existingAssets = ShareMath.toAssets(existingShares, totalShares, totalAssets);
        attackerAssets = ShareMath.toAssets(attackerShares, totalShares, totalAssets);
        victimAssets = ShareMath.toAssets(victimShares, totalShares, totalAssets);
        assertEq(existingAssets, 19_999_999_998);
        assertGe(existingAssets, existingDeposit);
        assertEq(attackerAssets, 1);
        assertLe(attackerAssets, 1 + 10_000e6);
        assertEq(victimAssets, 999_999_999);
        assertLe(existingAssets + attackerAssets + victimAssets, totalAssets);
    }
}
