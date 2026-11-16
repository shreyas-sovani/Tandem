// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Vm.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {TandemHub} from "../../src/hub/TandemHub.sol";
import {ITandemHub} from "../../src/interfaces/ITandemHub.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {ShareMath} from "../../src/libraries/ShareMath.sol";
import {HubParams, OrderStatus, Quote} from "../../src/types/TandemTypes.sol";
import {HubWorld} from "../HubWorld.sol";

/// @notice PRD §15.2 HubAdmin and the §11.5.7 owner surface.
contract HubAdmin is HubWorld {
    function test_registerSpoke_nonOwnerReverts() public {
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.registerSpoke(10, makeAddr("x"), 0);
    }

    function test_registerSpoke_rejectsLasnaZeroAndDuplicate() public {
        vm.expectRevert(ITandemHub.UnknownChain.selector);
        tandemHub.registerSpoke(block.chainid, makeAddr("lasna"), 1);

        vm.expectRevert(ITandemHub.UnknownChain.selector);
        tandemHub.registerSpoke(10, address(0), 1);

        vm.expectRevert(ITandemHub.AlreadyRegistered.selector);
        tandemHub.registerSpoke(BASE_SEPOLIA, address(spokeBase), 5000);
    }

    function test_registerSpoke_capsChainsAtFour() public {
        tandemHub.registerSpoke(100, makeAddr("c3"), 0);
        tandemHub.registerSpoke(101, makeAddr("c4"), 0);
        assertEq(tandemHub.chainIds().length, 4);
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.registerSpoke(102, makeAddr("c5"), 0);
    }

    function test_registerSpoke_subscribesWildcardTopics() public {
        _assertWildcard(BASE_SEPOLIA, address(spokeBase));
        _assertWildcard(UNI_SEPOLIA, address(spokeUni));
    }

    function test_deactivateSpoke_unsubscribesIdenticalArgs() public {
        address extra = makeAddr("extra");
        vm.recordLogs();
        tandemHub.registerSpoke(424_242, extra, 0);
        Vm.Log memory subscribed = _systemLog(
            keccak256("Subscribe(address,uint256,address,uint256,uint256,uint256,uint256)")
        );
        (uint256 t0, uint256 t1, uint256 t2, uint256 t3) =
            abi.decode(subscribed.data, (uint256, uint256, uint256, uint256));
        assertEq(t0, REACTIVE_IGNORE);
        assertEq(t1, REACTIVE_IGNORE);
        assertEq(t2, REACTIVE_IGNORE);
        assertEq(t3, REACTIVE_IGNORE);
        assertEq(uint256(subscribed.topics[2]), 424_242);
        assertEq(address(uint160(uint256(subscribed.topics[3]))), extra);

        vm.recordLogs();
        tandemHub.deactivateSpoke(424_242);
        Vm.Log memory removed = _systemLog(
            keccak256("Unsubscribe(address,uint256,address,uint256,uint256,uint256,uint256)")
        );
        assertEq(removed.topics[2], subscribed.topics[2]);
        assertEq(removed.topics[3], subscribed.topics[3]);
        assertEq(removed.data, subscribed.data);
        assertFalse(tandemHub.chainLedger(424_242).active);
        assertEq(_subscribers(424_242, extra).length, 0);
        assertEq(_subscribers(BASE_SEPOLIA, address(spokeBase)).length, 1);

        tandemHub.registerSpoke(424_242, extra, 0);
        assertTrue(tandemHub.chainLedger(424_242).active);
        tandemHub.deactivateSpoke(424_242);

        tandemHub.deactivateSpoke(BASE_SEPOLIA);
        assertFalse(tandemHub.chainLedger(BASE_SEPOLIA).active);
        vm.expectRevert(ITandemHub.AlreadyRegistered.selector);
        tandemHub.registerSpoke(BASE_SEPOLIA, address(spokeBase), 5000);
    }

    function test_lockRegistry_blocksRegisterAndDeactivate() public {
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.lockRegistry();

        vm.expectEmit(false, false, false, true, address(tandemHub));
        emit ITandemHub.RegistryLockedSet();
        tandemHub.lockRegistry();
        assertTrue(tandemHub.registryLocked());

        vm.expectRevert(ITandemHub.RegistryLocked.selector);
        tandemHub.registerSpoke(77, makeAddr("after-lock"), 0);
        vm.expectRevert(ITandemHub.RegistryLocked.selector);
        tandemHub.deactivateSpoke(BASE_SEPOLIA);
    }

    function test_invalidWeights_queueOrdersAndQuoteNotFillable() public {
        TandemHub custom = new TandemHub(address(this), TandemDefaults.hubParams());
        custom.registerSpoke(BASE_SEPOLIA, address(spokeBase), 4000);
        custom.registerSpoke(UNI_SEPOLIA, address(spokeUni), 4000);
        _credit(custom, BASE_SEPOLIA, address(spokeBase), lpBase, SEED);
        _credit(custom, UNI_SEPOLIA, address(spokeUni), lpUni, SEED);

        Quote memory quote_ = custom.quote(BASE_SEPOLIA, UNI_SEPOLIA, 10e6);
        assertGt(quote_.amountOut, 0);
        assertFalse(quote_.fillableNow, "weights");

        bytes32 id = keccak256("weighted");
        _reactOn(
            custom,
            _openedRecord(
                BASE_SEPOLIA,
                address(spokeBase),
                id,
                alice,
                UNI_SEPOLIA,
                bob,
                10e6,
                100,
                _deadline()
            )
        );
        assertEq(uint8(custom.getOrder(id).status), uint8(OrderStatus.Queued), "queued");
        assertEq(custom.getOrder(id).attempts, 0);
        assertFalse(custom.getOrder(id).reservationActive);
    }

    function test_setWeights_updatesLedgers() public {
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.setWeights(new uint256[](0), new uint16[](0));

        (uint256[] memory chains, uint16[] memory weights) = _pair(7000, 3000);
        tandemHub.setWeights(chains, weights);
        assertEq(uint256(tandemHub.chainLedger(BASE_SEPOLIA).weightBps), 7000);
        assertEq(uint256(tandemHub.chainLedger(UNI_SEPOLIA).weightBps), 3000);
        assertTrue(tandemHub.quote(BASE_SEPOLIA, UNI_SEPOLIA, 1e6).fillableNow);
    }

    function test_setWeights_rejectsSumOtherThan10000() public {
        (uint256[] memory chains, uint16[] memory weights) = _pair(7000, 2000);
        vm.expectRevert(ITandemHub.WeightsInvalid.selector);
        tandemHub.setWeights(chains, weights);
        assertEq(uint256(tandemHub.chainLedger(BASE_SEPOLIA).weightBps), 5000);
    }

    function test_setParams_rejectsInvalid() public {
        HubParams memory base = tandemHub.params();

        HubParams memory p = base;
        p.minOrder = uint128(uint256(p.instantCap) + 1);
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.maxOrder = uint128(uint256(p.instantCap) - 1);
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.minFeeBps = 101;
        p.maxFeeBpsCap = 100;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.maxFeeBpsCap = 10_001;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.gasFill = 99_999;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.gasVoid = 99_999;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.gasConfirm = 99_999;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.gasRefund = 99_999;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.gasRelease = 99_999;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.gasSettle = 99_999;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.maxDrainPerReact = 0;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);

        p = base;
        p.maxDrainPerReact = 11;
        vm.expectRevert(ITandemHub.InvalidParams.selector);
        tandemHub.setParams(p);
    }

    function test_setParams_acceptsBounds() public {
        HubParams memory current = tandemHub.params();
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.setParams(current);

        HubParams memory p = tandemHub.params();
        p.minOrder = 2e6;
        p.instantCap = 10e6;
        p.maxOrder = 50e6;
        p.minFeeBps = 1;
        p.maxFeeBpsCap = 10_000;
        p.gasFill = 100_000;
        p.gasVoid = 100_000;
        p.gasConfirm = 100_000;
        p.gasRefund = 100_000;
        p.gasRelease = 100_000;
        p.gasSettle = 100_000;
        p.maxDrainPerReact = 10;

        vm.expectEmit(false, false, false, true, address(tandemHub));
        emit ITandemHub.ParamsSet();
        tandemHub.setParams(p);

        HubParams memory stored = tandemHub.params();
        assertEq(stored.minOrder, 2e6);
        assertEq(stored.instantCap, 10e6);
        assertEq(stored.maxOrder, 50e6);
        assertEq(uint256(stored.minFeeBps), 1);
        assertEq(uint256(stored.maxFeeBpsCap), 10_000);
        assertEq(stored.gasSettle, 100_000);
        assertEq(uint256(stored.maxDrainPerReact), 10);

        p.maxDrainPerReact = 1;
        tandemHub.setParams(p);
        assertEq(uint256(tandemHub.params().maxDrainPerReact), 1);
    }

    function test_withdrawReact_leavesAtLeastOneEther() public {
        vm.deal(address(tandemHub), 3 ether);
        address payable to = payable(makeAddr("treasury"));

        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.withdrawReact(to, 1 ether);

        tandemHub.withdrawReact(to, 2 ether);
        assertEq(address(tandemHub).balance, 1 ether);
        assertEq(to.balance, 2 ether);

        vm.expectRevert();
        tandemHub.withdrawReact(to, 1);
        assertGe(address(tandemHub).balance, 1 ether);
    }

    function test_setPaused_onlyOwnerTogglesAndDrains() public {
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.setPaused(true);

        vm.expectEmit(false, false, false, true, address(tandemHub));
        emit ITandemHub.HubPausedSet(true);
        tandemHub.setPaused(true);
        assertTrue(tandemHub.paused());

        vm.expectEmit(false, false, false, true, address(tandemHub));
        emit ITandemHub.HubPausedSet(false);
        tandemHub.setPaused(false);
        assertFalse(tandemHub.paused());
    }

    function test_setRoutePaused_onlyOwnerTogglesAndUnpauseDrains() public {
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.setRoutePaused(UNI_SEPOLIA, true);

        tandemHub.setRoutePaused(UNI_SEPOLIA, true);
        assertTrue(tandemHub.chainLedger(UNI_SEPOLIA).paused);
        tandemHub.setRoutePaused(UNI_SEPOLIA, false);
        assertFalse(tandemHub.chainLedger(UNI_SEPOLIA).paused);
    }

    function test_setOwner_transfersControl() public {
        address next = makeAddr("next");
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.setOwner(next);

        vm.expectEmit(true, false, false, true, address(tandemHub));
        emit ITandemHub.OwnerSet(next);
        tandemHub.setOwner(next);
        assertEq(tandemHub.owner(), next);

        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.setPaused(false);
        vm.prank(next);
        tandemHub.setPaused(true);
        assertTrue(tandemHub.paused());
    }

    function test_adminResend_onlyOwner() public {
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.adminResend(bytes32(uint256(1)));

        vm.prank(makeAddr("stranger"));
        vm.expectRevert(ITandemHub.NotOwner.selector);
        tandemHub.adminResendWithdrawal(bytes32(uint256(1)));
    }

    function test_coverDebt_anyoneMayCall() public {
        vm.prank(makeAddr("anyone"));
        tandemHub.coverDebt();
    }

    function test_views_liveSurface() public view {
        tandemHub.getOrder(bytes32(0));
        Quote memory quote_ = tandemHub.quote(BASE_SEPOLIA, UNI_SEPOLIA, 1e6);
        assertTrue(quote_.fillableNow);
        assertGt(quote_.amountOut, 0);
        tandemHub.chainLedger(BASE_SEPOLIA);
        assertEq(tandemHub.chainIds().length, 2);
        assertEq(tandemHub.chainIds()[0], BASE_SEPOLIA);
        assertEq(tandemHub.chainIds()[1], UNI_SEPOLIA);
        tandemHub.params();
        assertEq(tandemHub.totalAssets(), SEED * 2);
        tandemHub.totalShares();
        tandemHub.sharesOf(lpBase);
        tandemHub.queueLength(UNI_SEPOLIA);
        tandemHub.queueAt(UNI_SEPOLIA, 0);
        tandemHub.activeOrderCount();
        tandemHub.activeOrders(0, 10);
        tandemHub.withdrawals(bytes32(0));
        tandemHub.pendingWithdrawalAssets();
        tandemHub.depositCredited(baseDepositId);
        assertTrue(tandemHub.depositCredited(baseDepositId));
        assertEq(tandemHub.owner(), address(this));
        assertFalse(tandemHub.paused());
        assertFalse(tandemHub.registryLocked());
        assertFalse(tandemHub.cronSubscribed());
    }

    function test_previewDepositAndRedeemMatchShareMath() public view {
        uint256 assets = 10e6;
        uint256 supply = tandemHub.totalShares();
        uint256 total = tandemHub.totalAssets();
        assertEq(tandemHub.previewDeposit(assets), ShareMath.toShares(assets, supply, total));
        uint256 shares = supply == 0 ? 1 : supply;
        assertEq(tandemHub.previewRedeem(shares), ShareMath.toAssets(shares, supply, total));
    }

    function _pair(uint16 baseWeight, uint16 uniWeight)
        internal
        pure
        returns (uint256[] memory chains, uint16[] memory weights)
    {
        chains = new uint256[](2);
        weights = new uint16[](2);
        chains[0] = BASE_SEPOLIA;
        chains[1] = UNI_SEPOLIA;
        weights[0] = baseWeight;
        weights[1] = uniWeight;
    }

    function _assertWildcard(uint256 chainId, address spoke) internal view {
        assertEq(_subscribers(chainId, spoke).length, 1);
        assertEq(_subscribers(chainId, spoke)[0], address(tandemHub));
    }

    function _subscribers(uint256 chainId, address spoke) internal view returns (address[] memory) {
        IReactive.LogRecord memory rec;
        rec.chainId = chainId;
        rec.contractAddress = spoke;
        rec.topic0 = 1;
        rec.topic1 = 2;
        rec.topic2 = 3;
        rec.topic3 = 4;
        return system.matches(rec);
    }

    function _credit(TandemHub target, uint256 chainId, address spoke, address lp, uint256 amount)
        internal
    {
        bytes32 depositId = keccak256(abi.encode("admin-credit", chainId, lp));
        _reactOn(
            target,
            _dataRecord(
                chainId,
                spoke,
                ITandemSpoke.LiquidityAdded.selector,
                depositId,
                uint256(uint160(lp)),
                abi.encode(amount, amount)
            )
        );
    }

    function _systemLog(bytes32 topic0) internal returns (Vm.Log memory found) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (
                logs[i].emitter == SYSTEM_ADDRESS && logs[i].topics.length > 0
                    && logs[i].topics[0] == topic0
            ) {
                return logs[i];
            }
        }
        revert("missing system log");
    }
}
