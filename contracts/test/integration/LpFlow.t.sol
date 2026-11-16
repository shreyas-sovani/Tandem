// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ITandemHub} from "../../src/interfaces/ITandemHub.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {ShareMath} from "../../src/libraries/ShareMath.sol";
import {OrderStatus, Reason} from "../../src/types/TandemTypes.sol";
import {OmniMockSystem} from "../harness/OmniMockSystem.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §15.2 LpFlow. Share mint and withdrawals are unfinished and may fail.
contract LpFlow is HubWorld {
    function test_depositsOnBothChains_mintShares() public {
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).poolBalance, SEED, "base pool");
        assertEq(tandemHub.chainLedger(UNI_SEPOLIA).poolBalance, SEED, "uni pool");
        assertEq(tandemHub.totalAssets(), SEED * 2, "assets");
        assertTrue(tandemHub.depositCredited(baseDepositId), "base deposit");
        assertTrue(tandemHub.depositCredited(uniDepositId), "uni deposit");

        uint256 first = ShareMath.toShares(SEED, 0, 0);
        uint256 second = ShareMath.toShares(SEED, first, SEED);
        assertEq(tandemHub.sharesOf(lpBase), first, "base shares");
        assertEq(tandemHub.sharesOf(lpUni), second, "uni shares");
        assertEq(tandemHub.totalShares(), first + second, "supply");
        assertEq(tandemHub.previewDeposit(SEED), ShareMath.toShares(SEED, first + second, SEED * 2));
    }

    function test_reannounceDeposit_duplicateLiquidityAddedCreditedOnce() public {
        uint256 assets = tandemHub.totalAssets();
        uint256 shares = tandemHub.totalShares();
        uint256 pool = tandemHub.chainLedger(BASE_SEPOLIA).poolBalance;
        uint256 lpShares = tandemHub.sharesOf(lpBase);

        onChain(BASE_SEPOLIA);
        spokeBase.reannounceDeposit(baseDepositId);
        _pump();
        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.LiquidityAdded.selector,
                baseDepositId,
                uint256(uint160(lpBase)),
                abi.encode(SEED, pool)
            )
        );

        assertEq(tandemHub.totalAssets(), assets, "assets");
        assertEq(tandemHub.totalShares(), shares, "shares");
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).poolBalance, pool, "pool");
        assertEq(tandemHub.sharesOf(lpBase), lpShares, "lp");
        assertTrue(tandemHub.depositCredited(baseDepositId));
    }

    function test_sharePriceRisesAfterFees() public {
        uint256 amount = uint256(tandemHub.params().instantCap);
        uint256 assetsBefore = tandemHub.totalAssets();
        uint256 supplyBefore = tandemHub.totalShares();

        bytes32 id = userBridge(BASE_SEPOLIA, alice, UNI_SEPOLIA, bob, amount, 100, _deadline());
        _pump();
        assertEq(uint8(_status(id)), uint8(OrderStatus.Filled), "fill");

        uint256 assetsAfter = tandemHub.totalAssets();
        uint256 supplyAfter = tandemHub.totalShares();
        assertGt(assetsAfter, assetsBefore, "fee stays in the pool");
        assertEq(supplyAfter, supplyBefore, "fills do not mint");
        assertGt(supplyBefore, 0, "lps hold shares");
        assertGt(
            assetsAfter * 1e18 / supplyAfter, assetsBefore * 1e18 / supplyBefore, "share price"
        );
    }

    function test_p1_withdrawalApprovedReleasedAndExcludedFromTotalAssets() public {
        uint256 shares = tandemHub.sharesOf(lpBase);
        assertGt(shares, 0, "shares");
        uint256 assetsBefore = tandemHub.totalAssets();
        uint256 amount = ShareMath.toAssets(shares, tandemHub.totalShares(), assetsBefore);
        bytes32 requestId = keccak256("wd-approve");

        _requestWithdrawal(BASE_SEPOLIA, requestId, lpBase, shares);
        ITandemHub.PendingWithdrawal memory pending = tandemHub.withdrawals(requestId);
        assertEq(pending.status, 1, "approved");
        assertEq(pending.lp, lpBase);
        assertEq(pending.chainId, BASE_SEPOLIA);
        assertEq(pending.shares, shares);
        assertEq(pending.amount, amount);
        assertEq(tandemHub.sharesOf(lpBase), 0, "burned");
        assertEq(tandemHub.pendingWithdrawalAssets(), amount, "pending");
        assertEq(tandemHub.totalAssets(), assetsBefore - amount, "excluded");
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).reserved, amount);

        uint256 pools = tandemHub.chainLedger(BASE_SEPOLIA).poolBalance
            + tandemHub.chainLedger(UNI_SEPOLIA).poolBalance;
        assertEq(tandemHub.totalAssets(), pools - tandemHub.pendingWithdrawalAssets(), "identity");

        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.WithdrawalReleased.selector,
                requestId,
                uint256(uint160(lpBase)),
                abi.encode(amount, uint256(0))
            )
        );
        assertEq(tandemHub.withdrawals(requestId).status, 2, "released");
        assertEq(tandemHub.pendingWithdrawalAssets(), 0);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).poolBalance, SEED - amount);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).reserved, 0);
    }

    function test_p1_withdrawalDeniedWhenSharesExceedBalance() public {
        uint256 before = tandemHub.sharesOf(lpBase);
        bytes32 requestId = keccak256("wd-exceed");
        _requestWithdrawal(BASE_SEPOLIA, requestId, lpBase, before + 1);

        assertEq(tandemHub.withdrawals(requestId).status, 3, "denied");
        assertEq(tandemHub.sharesOf(lpBase), before, "shares stay");
        assertEq(tandemHub.pendingWithdrawalAssets(), 0);
        assertEq(_takePending().length, 0);
    }

    function test_p1_withdrawalDeniedWhenPaused() public {
        uint256 shares = tandemHub.sharesOf(lpBase);
        assertGt(shares, 0, "shares");
        _pauseViaUnexpectedFill();

        bytes32 requestId = keccak256("wd-paused");
        _requestWithdrawal(BASE_SEPOLIA, requestId, lpBase, shares);
        assertEq(tandemHub.withdrawals(requestId).status, 3, "denied");
        assertEq(tandemHub.sharesOf(lpBase), shares, "not burned");
        assertEq(tandemHub.pendingWithdrawalAssets(), 0);
    }

    function test_p1_withdrawalDeniedWhenChainIsShort() public {
        assertGt(tandemHub.sharesOf(lpBase), 0, "shares");
        lpDeposit(BASE_SEPOLIA, lpBase, SEED);
        _pump();
        uint256 owned = tandemHub.sharesOf(lpBase);
        bytes32 requestId = keccak256("wd-short");
        _requestWithdrawal(UNI_SEPOLIA, requestId, lpBase, owned);

        assertEq(tandemHub.withdrawals(requestId).status, 3, "denied");
        assertEq(tandemHub.sharesOf(lpBase), owned, "not burned");
        assertEq(tandemHub.pendingWithdrawalAssets(), 0);
    }

    function test_p1_withdrawalFailedRemintsAtPreReleasePrice() public {
        uint256 shares = tandemHub.sharesOf(lpBase);
        assertGt(shares, 0, "shares");
        bytes32 requestId = keccak256("wd-fail");
        _requestWithdrawal(BASE_SEPOLIA, requestId, lpBase, shares);
        assertEq(tandemHub.withdrawals(requestId).status, 1, "approved");

        uint256 amount = tandemHub.withdrawals(requestId).amount;
        uint256 supply = tandemHub.totalShares();
        uint256 assets = tandemHub.totalAssets();
        uint256 remint = ShareMath.toShares(amount, supply, assets);
        uint256 lpBefore = tandemHub.sharesOf(lpBase);

        vm.expectEmit(true, true, false, true, address(tandemHub));
        emit ITandemHub.WithdrawalDenied(requestId, lpBase, uint8(Reason.TransferFailed));
        _react(
            _dataRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                ITandemSpoke.WithdrawalFailed.selector,
                requestId,
                uint256(uint160(lpBase)),
                abi.encode(amount)
            )
        );

        assertEq(tandemHub.withdrawals(requestId).status, 3, "failed");
        assertEq(tandemHub.sharesOf(lpBase), lpBefore + remint, "remint");
        assertEq(tandemHub.totalShares(), supply + remint, "supply");
        assertEq(tandemHub.pendingWithdrawalAssets(), 0);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).reserved, 0);
        assertEq(tandemHub.chainLedger(BASE_SEPOLIA).poolBalance, SEED, "pool unchanged");
    }

    function test_p1_duplicateWithdrawalIgnored() public {
        uint256 before = tandemHub.sharesOf(lpBase);
        bytes32 requestId = keccak256("wd-dup");
        _requestWithdrawal(BASE_SEPOLIA, requestId, lpBase, before + 1);
        assertEq(tandemHub.withdrawals(requestId).status, 3, "first");

        uint256 assets = tandemHub.totalAssets();
        _requestWithdrawal(BASE_SEPOLIA, requestId, lpBase, before + 1);
        assertEq(tandemHub.withdrawals(requestId).status, 3, "duplicate");
        assertEq(tandemHub.sharesOf(lpBase), before);
        assertEq(tandemHub.totalAssets(), assets);
        assertEq(tandemHub.pendingWithdrawalAssets(), 0);
    }

    function test_p1_pokeWithdrawalResendsRelease() public {
        uint256 shares = tandemHub.sharesOf(lpBase);
        assertGt(shares, 0, "shares");
        bytes32 requestId = keccak256("wd-poke");
        _requestWithdrawal(BASE_SEPOLIA, requestId, lpBase, shares);
        assertEq(tandemHub.withdrawals(requestId).status, 1, "approved");
        _takePending();

        warp(block.timestamp + 30);
        _requestWithdrawal(BASE_SEPOLIA, requestId, lpBase, shares);
        assertEq(tandemHub.withdrawals(requestId).status, 1, "still approved");
        assertEq(tandemHub.withdrawals(requestId).lastActionAt, uint64(block.timestamp), "bumped");

        uint256 amount = tandemHub.withdrawals(requestId).amount;
        OmniMockSystem.Callback[] memory sent = _takePending();
        assertEq(sent.length, 1, "resent");
        assertEq(
            sent[0].payload,
            abi.encodeCall(ITandemSpoke.releaseWithdrawal, (address(0), requestId, lpBase, amount))
        );
    }

    function test_p1_spokeRequestWithdrawalAndPoke() public {
        uint256 shares = tandemHub.sharesOf(lpBase);
        onChain(BASE_SEPOLIA);
        vm.prank(lpBase);
        bytes32 requestId = spokeBase.requestWithdrawal(shares);
        _pump();
        assertEq(tandemHub.withdrawals(requestId).status, 1, "approved");

        warp(block.timestamp + 30);
        onChain(BASE_SEPOLIA);
        vm.prank(lpBase);
        spokeBase.pokeWithdrawal(requestId);
        _pump();
        assertEq(tandemHub.withdrawals(requestId).status, 1, "resent");
        assertEq(tandemHub.withdrawals(requestId).lastActionAt, uint64(block.timestamp));
    }

    function _requestWithdrawal(uint256 chainId, bytes32 requestId, address lp, uint256 shares)
        internal
    {
        _react(
            _dataRecord(
                chainId,
                chainId == BASE_SEPOLIA ? address(spokeBase) : address(spokeUni),
                ITandemSpoke.WithdrawalRequested.selector,
                requestId,
                uint256(uint160(lp)),
                abi.encode(shares)
            )
        );
    }
}
