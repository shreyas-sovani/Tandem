// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AbstractPayer} from "@reactive/src/base/AbstractPayer.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {IMsClock} from "../../src/interfaces/IMsClock.sol";
import {ITandemSpoke} from "../../src/interfaces/ITandemSpoke.sol";
import {OrderLib} from "../../src/libraries/OrderLib.sol";
import {TandemSpoke} from "../../src/spoke/TandemSpoke.sol";
import {SourceStatus, TandemTypes} from "../../src/types/TandemTypes.sol";
import {MockMsClock} from "../harness/mocks/MockMsClock.sol";
import {MockToken} from "../harness/mocks/MockToken.sol";

contract MockPayable is IPayable {
    uint256 public outstanding;

    function setDebt(uint256 amount) external {
        outstanding = amount;
    }

    function debt(address) external view returns (uint256) {
        return outstanding;
    }

    receive() external payable {
        if (msg.value >= outstanding) outstanding = 0;
        else outstanding -= msg.value;
    }
}

contract RevertingMsClock is IMsClock {
    function timestampMs() external pure returns (uint64) {
        revert("clock down");
    }
}

contract SpokeUserTest is Test {
    uint256 internal constant SRC = 84532;
    uint256 internal constant DST = 1301;
    uint64 internal constant CLOCK_MS = 1_711_000_000_123;

    event PausedSet(bool paused);
    event BoundsSet(uint256 minOrder, uint256 maxOrder);
    event SupportedDstSet(uint256 indexed chainId, bool supported);
    event OwnerSet(address indexed owner);

    MockToken internal token;
    MockMsClock internal clock;
    MockPayable internal proxy;
    TandemSpoke internal spoke;
    address internal hub;
    address internal owner;
    address internal alice;
    address internal bob;
    address internal recipient;

    function setUp() public {
        hub = makeAddr("hub");
        owner = makeAddr("owner");
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        recipient = makeAddr("recipient");
        token = new MockToken();
        clock = new MockMsClock();
        proxy = new MockPayable();
        vm.chainId(SRC);
        vm.warp(1_700_000_000);
        clock.setTimestampMs(CLOCK_MS);
        spoke = new TandemSpoke(
            IPayable(payable(address(proxy))),
            hub,
            IERC20(address(token)),
            address(clock),
            TandemDefaults.SPOKE_MIN_ORDER,
            TandemDefaults.SPOKE_MAX_ORDER,
            owner
        );
        vm.prank(owner);
        spoke.setSupportedDst(DST, true);
        token.mint(alice, 1_000_000e6);
        vm.prank(alice);
        token.approve(address(spoke), type(uint256).max);
    }

    function test_constructorStorage() public view {
        assertEq(address(spoke.TOKEN()), address(token));
        assertEq(spoke.MS_CLOCK(), address(clock));
        assertEq(spoke.owner(), owner);
        assertEq(spoke.minOrder(), TandemDefaults.SPOKE_MIN_ORDER);
        assertEq(spoke.maxOrder(), TandemDefaults.SPOKE_MAX_ORDER);
        assertEq(spoke.minDeadlineBuffer(), TandemDefaults.SPOKE_MIN_DEADLINE_BUFFER);
        assertEq(spoke.minDeadlineBuffer(), 120);
        assertEq(spoke.pokeCooldown(), TandemDefaults.SPOKE_POKE_COOLDOWN);
        assertEq(spoke.pokeCooldown(), 30);
        assertFalse(spoke.paused());
        assertTrue(spoke.supportedDst(DST));
        assertFalse(spoke.supportedDst(SRC));
        assertEq(spoke._CALLBACK_SENDER(), hub);
        assertEq(address(spoke._SERVICE_PROVIDER()), address(proxy));
        assertEq(TandemTypes.MAX_POKES, 8);
    }

    function test_bridgeRevertsWhenPaused() public {
        vm.prank(owner);
        spoke.setPaused(true);
        _expectBridgeRevert(ITandemSpoke.SpokePaused.selector, DST, recipient, 1e6, 25, _deadline());
    }

    function test_bridgeRevertsWhenDestinationUnsupported() public {
        _expectBridgeRevert(
            ITandemSpoke.UnsupportedDestination.selector, 424_242, recipient, 1e6, 25, _deadline()
        );
    }

    function test_bridgeRevertsWhenDestinationIsThisChain() public {
        vm.prank(owner);
        spoke.setSupportedDst(SRC, true);
        _expectBridgeRevert(
            ITandemSpoke.UnsupportedDestination.selector, SRC, recipient, 1e6, 25, _deadline()
        );
    }

    function test_bridgeRevertsWhenAmountBelowMin() public {
        _expectBridgeRevert(
            ITandemSpoke.AmountOutOfBounds.selector,
            DST,
            recipient,
            spoke.minOrder() - 1,
            25,
            _deadline()
        );
    }

    function test_bridgeRevertsWhenAmountAboveMax() public {
        _expectBridgeRevert(
            ITandemSpoke.AmountOutOfBounds.selector,
            DST,
            recipient,
            spoke.maxOrder() + 1,
            25,
            _deadline()
        );
    }

    function test_bridgeRevertsWhenRecipientIsZero() public {
        _expectBridgeRevert(
            ITandemSpoke.ZeroAddress.selector, DST, address(0), 1e6, 25, _deadline()
        );
    }

    function test_bridgeRevertsWhenDeadlineTooSoon() public {
        uint64 tooSoon = uint64(block.timestamp + spoke.minDeadlineBuffer() - 1);
        _expectBridgeRevert(ITandemSpoke.DeadlineTooSoon.selector, DST, recipient, 1e6, 25, tooSoon);
    }

    function test_bridgeRevertsWhenMaxFeeExceedsTenThousand() public {
        _expectBridgeRevert(
            TandemSpoke.MaxFeeExceeded.selector, DST, recipient, 1e6, 10_001, _deadline()
        );
    }

    function test_bridgeAcceptsInclusiveBounds() public {
        uint256 minOrder = spoke.minOrder();
        uint256 maxOrder = spoke.maxOrder();
        uint64 deadline = _deadline();
        vm.prank(alice);
        spoke.bridge(DST, recipient, minOrder, 0, deadline);
        vm.prank(alice);
        spoke.bridge(DST, recipient, maxOrder, 10_000, deadline);
        assertEq(spoke.senderNonce(alice), 2);
        assertEq(token.balanceOf(address(spoke)), minOrder + maxOrder);
    }

    function test_bridgeEmitsOrderOpenedFieldByField() public {
        uint256 seed = 7e6;
        token.mint(address(spoke), seed);
        uint256 aliceBefore = token.balanceOf(alice);
        uint64 deadline = _deadline();
        uint256 amount = 1e6;
        uint16 maxFeeBps = 25;

        vm.recordLogs();
        vm.prank(alice);
        bytes32 id = spoke.bridge(DST, recipient, amount, maxFeeBps, deadline);

        assertEq(
            id,
            OrderLib.orderId(
                block.chainid, address(spoke), alice, 0, recipient, DST, amount, maxFeeBps, deadline
            )
        );
        assertEq(token.balanceOf(alice), aliceBefore - amount);
        assertEq(token.balanceOf(address(spoke)), seed + amount);
        assertEq(spoke.senderNonce(alice), 1);

        _assertOpenOrder(id, amount, deadline);
        _assertOrderOpenedLog(id, amount, maxFeeBps, deadline, seed + amount);
    }

    function _assertOpenOrder(bytes32 id, uint256 amount, uint64 deadline) internal view {
        (
            address sender,
            uint8 pokeCount,
            SourceStatus status,
            uint64 storedDeadline,
            uint128 storedAmount,
            uint64 lastPokeAt
        ) = spoke.sourceOrders(id);
        assertEq(sender, alice);
        assertEq(pokeCount, 0);
        assertEq(uint8(status), uint8(SourceStatus.Open));
        assertEq(storedDeadline, deadline);
        assertEq(storedAmount, amount);
        assertEq(lastPokeAt, 0);
    }

    function _assertOrderOpenedLog(
        bytes32 id,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline,
        uint256 balance
    ) internal {
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderOpened.selector);
        assertEq(log.topics.length, 4);
        assertEq(log.topics[1], id);
        assertEq(address(uint160(uint256(log.topics[2]))), alice);
        assertEq(uint256(log.topics[3]), DST);
        (
            address decodedRecipient,
            uint256 decodedAmount,
            uint16 decodedFee,
            uint64 decodedDeadline,
            uint256 decodedNonce,
            uint64 openedAtMs,
            uint256 spokeBalance
        ) = abi.decode(log.data, (address, uint256, uint16, uint64, uint256, uint64, uint256));
        assertEq(decodedRecipient, recipient);
        assertEq(decodedAmount, amount);
        assertEq(decodedFee, maxFeeBps);
        assertEq(decodedDeadline, deadline);
        assertEq(decodedNonce, 0);
        assertEq(openedAtMs, CLOCK_MS);
        assertEq(openedAtMs, clock.timestampMs());
        assertTrue(openedAtMs != uint64(block.timestamp) * 1000);
        assertEq(spokeBalance, balance);
    }

    function test_orderIdMatchesOrderLib() public {
        uint64 deadline = _deadline();
        vm.prank(alice);
        bytes32 first = spoke.bridge(DST, recipient, 1e6, 25, deadline);
        assertEq(
            first,
            OrderLib.orderId(
                block.chainid, address(spoke), alice, 0, recipient, DST, 1e6, 25, deadline
            )
        );
        vm.prank(alice);
        bytes32 second = spoke.bridge(DST, recipient, 2e6, 26, deadline);
        assertEq(
            second,
            OrderLib.orderId(
                block.chainid, address(spoke), alice, 1, recipient, DST, 2e6, 26, deadline
            )
        );
        assertTrue(first != second);
    }

    function test_orderIdMatchesFirstVector() public {
        string memory raw = vm.readFile("test/vectors/orderlib.json");
        uint256 srcChainId = vm.parseUint(vm.parseJsonString(raw, "[0].srcChainId"));
        address srcSpoke = vm.parseAddress(vm.parseJsonString(raw, "[0].srcSpoke"));
        address sender = vm.parseAddress(vm.parseJsonString(raw, "[0].sender"));
        uint256 nonce = vm.parseUint(vm.parseJsonString(raw, "[0].senderNonce"));
        address recipient_ = vm.parseAddress(vm.parseJsonString(raw, "[0].recipient"));
        uint256 dstChainId = vm.parseUint(vm.parseJsonString(raw, "[0].dstChainId"));
        uint256 amount = vm.parseUint(vm.parseJsonString(raw, "[0].amount"));
        uint16 maxFeeBps = uint16(vm.parseUint(vm.parseJsonString(raw, "[0].maxFeeBps")));
        uint64 deadline = uint64(vm.parseUint(vm.parseJsonString(raw, "[0].deadline")));
        bytes32 vectorId = vm.parseBytes32(vm.parseJsonString(raw, "[0].orderId"));

        assertEq(
            OrderLib.orderId(
                srcChainId,
                srcSpoke,
                sender,
                nonce,
                recipient_,
                dstChainId,
                amount,
                maxFeeBps,
                deadline
            ),
            vectorId
        );

        vm.etch(srcSpoke, address(spoke).code);
        for (uint256 slot; slot < 16; slot++) {
            vm.store(srcSpoke, bytes32(slot), vm.load(address(spoke), bytes32(slot)));
        }
        TandemSpoke pinned = TandemSpoke(payable(srcSpoke));
        assertEq(pinned.owner(), owner);
        assertEq(address(pinned.TOKEN()), address(token));
        assertEq(pinned.minDeadlineBuffer(), 120);
        vm.prank(owner);
        pinned.setSupportedDst(dstChainId, true);

        token.mint(sender, amount * (nonce + 1));
        vm.prank(sender);
        token.approve(srcSpoke, type(uint256).max);
        vm.chainId(srcChainId);

        bytes32 early;
        for (uint256 i; i < nonce; i++) {
            vm.prank(sender);
            bytes32 prior = pinned.bridge(dstChainId, recipient_, amount, maxFeeBps, deadline);
            if (i == 0) early = prior;
        }
        if (nonce > 0) assertTrue(early != vectorId);

        vm.prank(sender);
        bytes32 id = pinned.bridge(dstChainId, recipient_, amount, maxFeeBps, deadline);
        assertEq(id, vectorId);
        assertEq(
            id,
            OrderLib.orderId(
                srcChainId,
                srcSpoke,
                sender,
                nonce,
                recipient_,
                dstChainId,
                amount,
                maxFeeBps,
                deadline
            )
        );
        assertEq(pinned.senderNonce(sender), nonce + 1);
    }

    function test_addLiquidityRevertsWhenAmountIsZero() public {
        uint256 nonce = spoke.lpNonce(alice);
        uint256 spokeBal = token.balanceOf(address(spoke));
        uint256 aliceBal = token.balanceOf(alice);
        vm.expectRevert(ITandemSpoke.AmountOutOfBounds.selector);
        vm.prank(alice);
        spoke.addLiquidity(0);
        assertEq(spoke.lpNonce(alice), nonce);
        assertEq(token.balanceOf(address(spoke)), spokeBal);
        assertEq(token.balanceOf(alice), aliceBal);
    }

    function test_addLiquidityEmitsLiquidityAddedFieldByField() public {
        uint256 seed = 3e6;
        token.mint(address(spoke), seed);
        uint256 amount = 50e6;
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 nonce = spoke.lpNonce(alice);
        bytes32 expected = keccak256(abi.encode(block.chainid, address(spoke), alice, nonce));

        vm.recordLogs();
        vm.prank(alice);
        bytes32 depositId = spoke.addLiquidity(amount);

        assertEq(depositId, expected);
        assertEq(spoke.lpNonce(alice), nonce + 1);
        assertEq(token.balanceOf(alice), aliceBefore - amount);
        assertEq(token.balanceOf(address(spoke)), seed + amount);
        (address lp, uint128 stored) = spoke.deposits(depositId);
        assertEq(lp, alice);
        assertEq(stored, amount);

        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.LiquidityAdded.selector);
        assertEq(log.topics.length, 3);
        assertEq(log.topics[1], depositId);
        assertEq(address(uint160(uint256(log.topics[2]))), alice);
        (uint256 decodedAmount, uint256 spokeBalance) = abi.decode(log.data, (uint256, uint256));
        assertEq(decodedAmount, amount);
        assertEq(spokeBalance, seed + amount);

        uint256 nonce2 = spoke.lpNonce(alice);
        vm.prank(alice);
        bytes32 second = spoke.addLiquidity(1e6);
        assertTrue(second != depositId);
        assertEq(second, keccak256(abi.encode(block.chainid, address(spoke), alice, nonce2)));
    }

    function test_reannounceDepositRevertsWhenMissing() public {
        vm.expectRevert(ITandemSpoke.DepositNotFound.selector);
        spoke.reannounceDeposit(bytes32(uint256(1)));
    }

    function test_reannounceDepositEmitsCurrentBalanceWithoutTransfer() public {
        vm.prank(alice);
        bytes32 depositId = spoke.addLiquidity(50e6);
        uint256 aliceBal = token.balanceOf(alice);
        token.mint(address(spoke), 9e6);
        uint256 spokeBal = token.balanceOf(address(spoke));

        vm.recordLogs();
        vm.prank(bob);
        spoke.reannounceDeposit(depositId);

        assertEq(token.balanceOf(alice), aliceBal);
        assertEq(token.balanceOf(address(spoke)), spokeBal);
        assertEq(spoke.lpNonce(alice), 1);
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.LiquidityAdded.selector);
        assertEq(log.topics[1], depositId);
        assertEq(address(uint160(uint256(log.topics[2]))), alice);
        (uint256 decodedAmount, uint256 spokeBalance) = abi.decode(log.data, (uint256, uint256));
        assertEq(decodedAmount, 50e6);
        assertEq(spokeBalance, spokeBal);
    }

    function test_requestRefundEmitsRefundRequestedFieldByField() public {
        bytes32 id = _bridge(alice, 1e6);
        (,,, uint64 deadline,,) = spoke.sourceOrders(id);
        vm.warp(uint256(deadline));
        vm.expectRevert(ITandemSpoke.DeadlineNotReached.selector);
        spoke.requestRefund(id);
        assertEq(_pokeCount(id), 0);

        vm.warp(uint256(deadline) + 1);
        vm.recordLogs();
        vm.prank(bob);
        spoke.requestRefund(id);

        assertEq(_pokeCount(id), 1);
        (,, SourceStatus status,,, uint64 lastPokeAt) = spoke.sourceOrders(id);
        assertEq(lastPokeAt, block.timestamp);
        assertEq(uint8(status), uint8(SourceStatus.Open));
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.RefundRequested.selector);
        assertEq(log.topics.length, 3);
        assertEq(log.data.length, 0);
        assertEq(log.topics[1], id);
        assertEq(address(uint160(uint256(log.topics[2]))), bob);
    }

    function test_pokeEmitsOrderPokedFieldByField() public {
        bytes32 id = _bridge(alice, 1e6);
        vm.recordLogs();
        vm.prank(bob);
        spoke.poke(id);

        assertEq(_pokeCount(id), 1);
        (,, SourceStatus status,,, uint64 lastPokeAt) = spoke.sourceOrders(id);
        assertEq(lastPokeAt, block.timestamp);
        assertEq(uint8(status), uint8(SourceStatus.Open));
        assertLt(block.timestamp, _deadlineOf(id));
        Vm.Log memory log = _onlyLog(address(spoke), ITandemSpoke.OrderPoked.selector);
        assertEq(log.topics.length, 3);
        assertEq(log.data.length, 0);
        assertEq(log.topics[1], id);
        assertEq(address(uint160(uint256(log.topics[2]))), bob);
    }

    function test_refundAndPokeRevertWhenOrderMissing() public {
        bytes32 missing = bytes32(uint256(1));
        vm.expectRevert(ITandemSpoke.OrderNotFound.selector);
        spoke.requestRefund(missing);
        vm.expectRevert(ITandemSpoke.OrderNotFound.selector);
        spoke.poke(missing);
    }

    function test_pokeAndRefundShareCooldown() public {
        bytes32 id = _bridge(alice, 1e6);
        vm.warp(_deadlineOf(id) + 1);
        vm.prank(bob);
        spoke.poke(id);

        vm.expectRevert(ITandemSpoke.PokeTooSoon.selector);
        spoke.requestRefund(id);

        vm.warp(block.timestamp + spoke.pokeCooldown() - 1);
        vm.expectRevert(ITandemSpoke.PokeTooSoon.selector);
        spoke.poke(id);

        vm.warp(block.timestamp + 1);
        vm.prank(bob);
        spoke.requestRefund(id);
        assertEq(_pokeCount(id), 2);
        (,,,,, uint64 lastPokeAt) = spoke.sourceOrders(id);
        assertEq(lastPokeAt, block.timestamp);
    }

    function test_pokeBudgetIsSharedWithRequestRefund() public {
        bytes32 id = _bridge(alice, 1e6);
        vm.warp(_deadlineOf(id) + 1);
        uint256 budget = TandemTypes.MAX_POKES;
        for (uint256 i; i < budget; i++) {
            if (i % 2 == 0) spoke.requestRefund(id);
            else spoke.poke(id);
            if (i + 1 != budget) vm.warp(block.timestamp + spoke.pokeCooldown());
        }
        assertEq(_pokeCount(id), budget);
        vm.warp(block.timestamp + spoke.pokeCooldown());
        vm.expectRevert(ITandemSpoke.PokeBudgetExhausted.selector);
        spoke.poke(id);
        vm.expectRevert(ITandemSpoke.PokeBudgetExhausted.selector);
        spoke.requestRefund(id);
        assertEq(_pokeCount(id), budget);
    }

    function test_pokeAllowsRefundedAndRejectsSettled() public {
        bytes32 refunded = _bridge(alice, 1e6);
        _setStatus(refunded, SourceStatus.Refunded);
        vm.prank(bob);
        spoke.poke(refunded);
        assertEq(_pokeCount(refunded), 1);
        vm.expectRevert(ITandemSpoke.OrderNotOpen.selector);
        spoke.requestRefund(refunded);

        bytes32 settled = _bridge(alice, 2e6);
        _setStatus(settled, SourceStatus.Settled);
        vm.expectRevert(ITandemSpoke.OrderNotOpen.selector);
        spoke.poke(settled);
        vm.expectRevert(ITandemSpoke.OrderNotOpen.selector);
        spoke.requestRefund(settled);
        assertEq(_pokeCount(settled), 0);
    }

    function test_pauseBlocksBridgeAndAddLiquidityOnly() public {
        bytes32 orderId = _bridge(alice, 1e6);
        vm.prank(alice);
        bytes32 depositId = spoke.addLiquidity(5e6);

        vm.expectEmit(false, false, false, true, address(spoke));
        emit PausedSet(true);
        vm.prank(owner);
        spoke.setPaused(true);
        assertTrue(spoke.paused());

        uint64 blockedDeadline = _deadline();
        vm.expectRevert(ITandemSpoke.SpokePaused.selector);
        vm.prank(alice);
        spoke.bridge(DST, recipient, 1e6, 25, blockedDeadline);
        vm.expectRevert(ITandemSpoke.SpokePaused.selector);
        vm.prank(alice);
        spoke.addLiquidity(1);
        vm.expectRevert(ITandemSpoke.SpokePaused.selector);
        vm.prank(alice);
        spoke.addLiquidity(0);

        vm.warp(_deadlineOf(orderId) + 1);
        vm.prank(bob);
        spoke.requestRefund(orderId);
        vm.warp(block.timestamp + spoke.pokeCooldown());
        vm.prank(bob);
        spoke.poke(orderId);
        vm.prank(bob);
        spoke.reannounceDeposit(depositId);

        proxy.setDebt(1);
        vm.deal(address(spoke), 1);
        uint256 tokensBefore = token.balanceOf(address(spoke));
        vm.prank(bob);
        spoke.coverDebt();
        assertEq(address(proxy).balance, 1);
        assertEq(token.balanceOf(address(spoke)), tokensBefore);

        vm.prank(owner);
        spoke.setPaused(false);
        uint64 reopened = _deadline();
        vm.prank(alice);
        spoke.bridge(DST, recipient, 1e6, 25, reopened);
    }

    function test_openedAtMsFallsBackWhenClockIsUnset() public {
        TandemSpoke bare = _deploy(address(0));
        vm.warp(1_700_000_321);
        uint64 bareDeadline = uint64(block.timestamp + bare.minDeadlineBuffer());
        vm.recordLogs();
        vm.prank(alice);
        bare.bridge(DST, recipient, 1e6, 25, bareDeadline);
        Vm.Log memory log = _onlyLog(address(bare), ITandemSpoke.OrderOpened.selector);
        (,,,,, uint64 openedAtMs,) =
            abi.decode(log.data, (address, uint256, uint16, uint64, uint256, uint64, uint256));
        assertEq(openedAtMs, uint64(block.timestamp) * 1000);
        assertTrue(openedAtMs != CLOCK_MS);
    }

    function test_openedAtMsFallsBackWhenClockFails() public {
        RevertingMsClock bad = new RevertingMsClock();
        TandemSpoke revertingSpoke = _deploy(address(bad));
        TandemSpoke emptySpoke = _deploy(makeAddr("noCodeClock"));
        vm.warp(1_700_000_654);

        uint64 revertingDeadline = uint64(block.timestamp + revertingSpoke.minDeadlineBuffer());
        vm.recordLogs();
        vm.prank(alice);
        revertingSpoke.bridge(DST, recipient, 1e6, 25, revertingDeadline);
        Vm.Log memory revertedLog =
            _onlyLog(address(revertingSpoke), ITandemSpoke.OrderOpened.selector);
        (,,,,, uint64 revertedAt,) = abi.decode(
            revertedLog.data, (address, uint256, uint16, uint64, uint256, uint64, uint256)
        );
        assertEq(revertedAt, uint64(block.timestamp) * 1000);

        uint64 emptyDeadline = uint64(block.timestamp + emptySpoke.minDeadlineBuffer());
        vm.recordLogs();
        vm.prank(alice);
        emptySpoke.bridge(DST, recipient, 1e6, 25, emptyDeadline);
        Vm.Log memory emptyLog = _onlyLog(address(emptySpoke), ITandemSpoke.OrderOpened.selector);
        (,,,,, uint64 emptyAt,) =
            abi.decode(emptyLog.data, (address, uint256, uint16, uint64, uint256, uint64, uint256));
        assertEq(emptyAt, uint64(block.timestamp) * 1000);
    }

    function test_bridgeGasAtMost150k() public {
        uint64 deadline = _deadline();
        vm.prank(alice);
        uint256 before = gasleft();
        spoke.bridge(DST, recipient, 1e6, 25, deadline);
        uint256 used = before - gasleft();
        console2.log("bridge gas", used);
        assertLe(used, 150_000);
    }

    function test_coverDebtPaysServiceProvider() public {
        uint256 debt = 0.25 ether;
        proxy.setDebt(debt);
        vm.deal(address(spoke), 1 ether);
        token.mint(address(spoke), 4e6);
        vm.prank(owner);
        spoke.setPaused(true);

        vm.prank(bob);
        spoke.coverDebt();

        assertEq(address(proxy).balance, debt);
        assertEq(address(spoke).balance, 1 ether - debt);
        assertEq(proxy.debt(address(spoke)), 0);
        assertEq(proxy.outstanding(), 0);
        assertEq(token.balanceOf(address(spoke)), 4e6);
    }

    function test_ownerSetters() public {
        vm.expectEmit(false, false, false, true, address(spoke));
        emit BoundsSet(2e6, 9e6);
        vm.prank(owner);
        spoke.setBounds(2e6, 9e6);
        assertEq(spoke.minOrder(), 2e6);
        assertEq(spoke.maxOrder(), 9e6);

        uint256 minBefore = spoke.minOrder();
        uint256 maxBefore = spoke.maxOrder();
        vm.prank(owner);
        vm.expectRevert(ITandemSpoke.AmountOutOfBounds.selector);
        spoke.setBounds(9, 4);
        assertEq(spoke.minOrder(), minBefore);
        assertEq(spoke.maxOrder(), maxBefore);

        vm.prank(owner);
        spoke.setBounds(5e6, 5e6);
        assertEq(spoke.minOrder(), spoke.maxOrder());

        vm.expectEmit(true, false, false, true, address(spoke));
        emit SupportedDstSet(DST, false);
        vm.prank(owner);
        spoke.setSupportedDst(DST, false);
        _expectBridgeRevert(
            ITandemSpoke.UnsupportedDestination.selector, DST, recipient, 5e6, 25, _deadline()
        );
        vm.prank(owner);
        spoke.setSupportedDst(DST, true);

        vm.prank(owner);
        spoke.setMinDeadlineBuffer(10_000);
        assertEq(spoke.minDeadlineBuffer(), 10_000);
        uint64 tight = uint64(block.timestamp + 120);
        vm.expectRevert(ITandemSpoke.DeadlineTooSoon.selector);
        vm.prank(alice);
        spoke.bridge(DST, recipient, 5e6, 25, tight);
        vm.prank(owner);
        spoke.setMinDeadlineBuffer(120);

        bytes32 id = _bridge(alice, 5e6);
        vm.prank(owner);
        spoke.setPokeCooldown(1_000);
        assertEq(spoke.pokeCooldown(), 1_000);
        spoke.poke(id);
        vm.expectRevert(ITandemSpoke.PokeTooSoon.selector);
        spoke.poke(id);
        vm.warp(block.timestamp + 1_000);
        spoke.poke(id);
        assertEq(_pokeCount(id), 2);

        vm.prank(owner);
        vm.expectRevert(ITandemSpoke.ZeroAddress.selector);
        spoke.setOwner(address(0));
        assertEq(spoke.owner(), owner);

        vm.expectEmit(true, false, false, true, address(spoke));
        emit OwnerSet(bob);
        vm.prank(owner);
        spoke.setOwner(bob);
        assertEq(spoke.owner(), bob);
        vm.prank(owner);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setPaused(true);
        vm.prank(bob);
        spoke.setPaused(false);

        uint256 tokensBefore = token.balanceOf(address(spoke));
        token.mint(address(spoke), 9e6);
        vm.deal(address(spoke), 1 ether);
        address payable sink = payable(makeAddr("sink"));
        vm.prank(bob);
        spoke.withdrawNative(sink, 0.4 ether);
        assertEq(sink.balance, 0.4 ether);
        assertEq(address(spoke).balance, 0.6 ether);
        assertEq(token.balanceOf(address(spoke)), tokensBefore + 9e6);

        vm.deal(address(spoke), 1 ether);
        vm.prank(bob);
        vm.expectRevert(AbstractPayer.TransferFailed.selector);
        spoke.withdrawNative(payable(address(this)), 1 ether);
        vm.prank(bob);
        vm.expectRevert(ITandemSpoke.ZeroAddress.selector);
        spoke.withdrawNative(payable(address(0)), 1);
        assertEq(token.balanceOf(address(spoke)), tokensBefore + 9e6);
    }

    function test_settersRevertForNonOwner() public {
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setPaused(true);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setBounds(1, 2);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setSupportedDst(DST, false);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setPokeCooldown(1);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setMinDeadlineBuffer(1);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.setOwner(bob);
        vm.expectRevert(ITandemSpoke.NotOwner.selector);
        spoke.withdrawNative(payable(bob), 0);
        assertEq(spoke.owner(), owner);
        assertEq(spoke.pokeCooldown(), 30);
        assertEq(spoke.minDeadlineBuffer(), 120);
        assertTrue(spoke.supportedDst(DST));
    }

    function test_deferredFunctionsStillRevert() public {
        vm.expectRevert(TandemSpoke.NotImplemented.selector);
        spoke.requestWithdrawal(1);
        vm.expectRevert(TandemSpoke.NotImplemented.selector);
        spoke.pokeWithdrawal(bytes32(0));
        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), address(proxy)
            )
        );
        spoke.fill(address(0), bytes32(0), address(0), 0, 0);
        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), address(proxy)
            )
        );
        spoke.voidOrder(address(0), bytes32(0), 0);
        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), address(proxy)
            )
        );
        spoke.confirmOrder(address(0), bytes32(0));
        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), address(proxy)
            )
        );
        spoke.settle(address(0), bytes32(0));
        vm.expectRevert(
            abi.encodeWithSelector(
                AbstractPayer.NotAuthorized.selector, address(this), address(proxy)
            )
        );
        spoke.refund(address(0), bytes32(0), 0);
        vm.expectRevert(TandemSpoke.NotImplemented.selector);
        spoke.releaseWithdrawal(address(0), bytes32(0), address(0), 0);
    }

    function _bridge(address sender, uint256 amount) internal returns (bytes32 id) {
        uint64 deadline = _deadline();
        vm.prank(sender);
        id = spoke.bridge(DST, recipient, amount, 25, deadline);
    }

    function _deadline() internal view returns (uint64) {
        return uint64(block.timestamp + spoke.minDeadlineBuffer());
    }

    function _deadlineOf(bytes32 orderId) internal view returns (uint256 deadline) {
        (,,, uint64 stored,,) = spoke.sourceOrders(orderId);
        deadline = stored;
    }

    function _pokeCount(bytes32 orderId) internal view returns (uint8 pokeCount) {
        (, pokeCount,,,,) = spoke.sourceOrders(orderId);
    }

    function _expectBridgeRevert(
        bytes4 selector,
        uint256 dst,
        address to,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) internal {
        uint256 nonce = spoke.senderNonce(alice);
        uint256 spokeBal = token.balanceOf(address(spoke));
        vm.expectRevert(selector);
        vm.prank(alice);
        spoke.bridge(dst, to, amount, maxFeeBps, deadline);
        assertEq(spoke.senderNonce(alice), nonce);
        assertEq(token.balanceOf(address(spoke)), spokeBal);
    }

    function _deploy(address clock_) internal returns (TandemSpoke deployed) {
        deployed = new TandemSpoke(
            IPayable(payable(address(proxy))),
            hub,
            IERC20(address(token)),
            clock_,
            TandemDefaults.SPOKE_MIN_ORDER,
            TandemDefaults.SPOKE_MAX_ORDER,
            owner
        );
        vm.prank(owner);
        deployed.setSupportedDst(DST, true);
        vm.prank(alice);
        token.approve(address(deployed), type(uint256).max);
    }

    function _onlyLog(address emitter, bytes32 topic0) internal returns (Vm.Log memory found) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 hits;
        for (uint256 i; i < logs.length; i++) {
            if (
                logs[i].emitter == emitter && logs[i].topics.length > 0
                    && logs[i].topics[0] == topic0
            ) {
                found = logs[i];
                hits++;
            }
        }
        assertEq(hits, 1);
    }

    /// @dev Rewrites status inside slot 0: sender | pokeCount << 160 | status << 168 | deadline << 176.
    function _setStatus(bytes32 orderId, SourceStatus next) internal {
        (address sender, uint8 pokeCount, SourceStatus status, uint64 deadline,,) =
            spoke.sourceOrders(orderId);
        vm.record();
        spoke.sourceOrders(orderId);
        (bytes32[] memory reads,) = vm.accesses(address(spoke));
        uint256 packed = _packStatusWord(sender, pokeCount, status, deadline);
        for (uint256 i; i < reads.length; i++) {
            if (uint256(vm.load(address(spoke), reads[i])) != packed) continue;
            vm.store(
                address(spoke),
                reads[i],
                bytes32(_packStatusWord(sender, pokeCount, next, deadline))
            );
            (, uint8 storedCount, SourceStatus stored,,,) = spoke.sourceOrders(orderId);
            assertEq(storedCount, pokeCount);
            assertEq(uint8(stored), uint8(next));
            return;
        }
        revert("status word not found");
    }

    function _packStatusWord(address sender, uint8 pokeCount, SourceStatus status, uint64 deadline)
        internal
        pure
        returns (uint256)
    {
        return uint256(uint160(sender)) | (uint256(pokeCount) << 160)
            | (uint256(uint8(status)) << 168) | (uint256(deadline) << 176);
    }
}
