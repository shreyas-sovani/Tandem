// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IMsClock} from "../../src/interfaces/IMsClock.sol";
import {MockMsClock} from "./mocks/MockMsClock.sol";
import {MockToken} from "./mocks/MockToken.sol";

/// @dev Forwards token calls without catching reverts.
contract TransferCaller {
    function transfer(IERC20 token, address to, uint256 amount) external returns (bool) {
        return token.transfer(to, amount);
    }

    function transferFrom(IERC20 token, address from, address to, uint256 amount)
        external
        returns (bool)
    {
        return token.transferFrom(from, to, amount);
    }
}

contract MocksTest is Test {
    uint256 internal constant START = 1_000_000;
    uint256 internal constant ALLOWANCE = 400_000;
    uint256 internal constant AMOUNT = 100_000;

    MockToken internal token;
    MockMsClock internal clock;
    TransferCaller internal caller;
    address internal alice;
    address internal bob;
    address internal spender;

    function setUp() public {
        token = new MockToken();
        clock = new MockMsClock();
        caller = new TransferCaller();
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        spender = makeAddr("spender");
        token.mint(alice, START);
        vm.prank(alice);
        assertTrue(token.approve(spender, ALLOWANCE));
    }

    function test_metadataAndMint() public {
        assertEq(token.name(), "Mock USD");
        assertEq(token.symbol(), "mUSD");
        assertEq(token.decimals(), 6);
        assertEq(uint256(token.transferMode()), uint256(MockToken.TransferMode.Success));

        address carol = makeAddr("carol");
        token.mint(carol, 5);
        assertEq(token.balanceOf(carol), 5);
        assertEq(token.totalSupply(), START + 5);
    }

    function test_successTransferMovesBalances() public {
        vm.prank(alice);
        assertTrue(token.transfer(bob, AMOUNT));

        assertEq(token.balanceOf(alice), START - AMOUNT);
        assertEq(token.balanceOf(bob), AMOUNT);
        assertEq(token.allowance(alice, spender), ALLOWANCE);
        assertEq(token.totalSupply(), START);
    }

    function test_successTransferFromMovesBalances() public {
        vm.prank(spender);
        assertTrue(token.transferFrom(alice, bob, AMOUNT));

        assertEq(token.balanceOf(alice), START - AMOUNT);
        assertEq(token.balanceOf(bob), AMOUNT);
        assertEq(token.allowance(alice, spender), ALLOWANCE - AMOUNT);
        assertEq(token.totalSupply(), START);
    }

    function test_returnFalseTransferDoesNotMoveBalances() public {
        token.setTransferMode(MockToken.TransferMode.ReturnFalse);

        vm.prank(alice);
        assertFalse(token.transfer(bob, AMOUNT));

        vm.prank(alice);
        (bool success, bytes memory ret) =
            address(token).call(abi.encodeCall(token.transfer, (bob, AMOUNT)));
        assertTrue(success);
        assertEq(ret, abi.encode(false));
        assertFalse(_tryOk(success, ret));
        _assertUnmoved();
    }

    function test_returnFalseTransferFromDoesNotMoveBalances() public {
        token.setTransferMode(MockToken.TransferMode.ReturnFalse);

        vm.prank(spender);
        assertFalse(token.transferFrom(alice, bob, AMOUNT));

        vm.prank(spender);
        (bool success, bytes memory ret) =
            address(token).call(abi.encodeCall(token.transferFrom, (alice, bob, AMOUNT)));
        assertTrue(success);
        assertEq(ret, abi.encode(false));
        assertFalse(_tryOk(success, ret));
        _assertUnmoved();
    }

    function test_revertTransferBubbles() public {
        token.setTransferMode(MockToken.TransferMode.Revert);

        vm.prank(alice);
        vm.expectRevert(MockToken.MockTransferReverted.selector);
        token.transfer(bob, AMOUNT);

        vm.expectRevert(MockToken.MockTransferReverted.selector);
        caller.transfer(token, bob, AMOUNT);

        vm.prank(alice);
        (bool success, bytes memory ret) =
            address(token).call(abi.encodeCall(token.transfer, (bob, AMOUNT)));
        assertFalse(success);
        assertEq(ret, abi.encodeWithSelector(MockToken.MockTransferReverted.selector));
        assertFalse(_tryOk(success, ret));
        _assertUnmoved();
    }

    function test_revertTransferFromBubbles() public {
        token.setTransferMode(MockToken.TransferMode.Revert);

        vm.prank(spender);
        vm.expectRevert(MockToken.MockTransferReverted.selector);
        token.transferFrom(alice, bob, AMOUNT);

        vm.expectRevert(MockToken.MockTransferReverted.selector);
        caller.transferFrom(token, alice, bob, AMOUNT);

        vm.prank(spender);
        (bool success, bytes memory ret) =
            address(token).call(abi.encodeCall(token.transferFrom, (alice, bob, AMOUNT)));
        assertFalse(success);
        assertEq(ret, abi.encodeWithSelector(MockToken.MockTransferReverted.selector));
        assertFalse(_tryOk(success, ret));
        _assertUnmoved();
    }

    function test_clockReturnsTheValueThatWasSet() public {
        IMsClock asClock = clock;
        assertEq(asClock.timestampMs(), 0);

        uint64 first = 1_763_340_000_123;
        clock.setTimestampMs(first);
        assertEq(clock.timestampMs(), first);
        assertEq(asClock.timestampMs(), first);

        clock.setTimestampMs(type(uint64).max);
        assertEq(asClock.timestampMs(), type(uint64).max);
    }

    /// @dev PRD §11.4.4 predicate: `success && (ret.length == 0 || abi.decode(ret, (bool)))`.
    function _tryOk(bool success, bytes memory ret) internal pure returns (bool) {
        return success && (ret.length == 0 || abi.decode(ret, (bool)));
    }

    function _assertUnmoved() internal view {
        assertEq(token.balanceOf(alice), START);
        assertEq(token.balanceOf(bob), 0);
        assertEq(token.allowance(alice, spender), ALLOWANCE);
        assertEq(token.totalSupply(), START);
    }
}
