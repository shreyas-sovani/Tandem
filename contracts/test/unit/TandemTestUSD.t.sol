// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {TandemDefaults} from "../../src/config/TandemDefaults.sol";
import {TandemTestUSD} from "../../src/token/TandemTestUSD.sol";

contract TandemTestUSDTest is Test, IERC20Errors {
    uint256 internal constant ALICE_KEY = 0xA11CE;
    bytes32 internal constant PERMIT_TYPEHASH = keccak256(
        "Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)"
    );

    event Transfer(address indexed from, address indexed to, uint256 value);
    event FaucetClaimed(address indexed to, uint256 amount);

    address internal alice;
    address internal owner;
    address internal bob;
    TandemTestUSD internal token;

    function setUp() public {
        alice = vm.addr(ALICE_KEY);
        owner = makeAddr("owner");
        bob = makeAddr("bob");
        token =
            new TandemTestUSD(owner, TandemDefaults.FAUCET_AMOUNT, TandemDefaults.FAUCET_COOLDOWN);
    }

    function test_decimalsNameAndSymbol() public view {
        assertEq(token.decimals(), 6);
        assertEq(token.name(), "Tandem Test USD");
        assertEq(token.symbol(), "tUSDC");
        assertEq(token.owner(), owner);
        assertEq(token.FAUCET_AMOUNT(), TandemDefaults.FAUCET_AMOUNT);
        assertEq(token.FAUCET_COOLDOWN(), TandemDefaults.FAUCET_COOLDOWN);
        assertEq(TandemDefaults.FAUCET_AMOUNT, 100e6);
        assertEq(TandemDefaults.FAUCET_COOLDOWN, 1 hours);
    }

    function test_firstFaucetMintsAmountWhenLastClaimIsZero() public {
        assertEq(token.lastClaim(alice), 0);
        vm.warp(TandemDefaults.FAUCET_COOLDOWN - 1);

        vm.expectEmit(true, true, true, true, address(token));
        emit Transfer(address(0), alice, TandemDefaults.FAUCET_AMOUNT);
        vm.expectEmit(true, false, false, true, address(token));
        emit FaucetClaimed(alice, TandemDefaults.FAUCET_AMOUNT);

        vm.prank(alice);
        token.faucet();

        assertEq(token.balanceOf(alice), TandemDefaults.FAUCET_AMOUNT);
        assertEq(token.totalSupply(), TandemDefaults.FAUCET_AMOUNT);
        assertEq(token.lastClaim(alice), TandemDefaults.FAUCET_COOLDOWN - 1);
    }

    function test_faucetTooEarlyRevertsWithAvailableAt() public {
        uint256 claimedAt = 1_700_000_000;
        vm.warp(claimedAt);
        vm.prank(alice);
        token.faucet();

        uint256 availableAt = claimedAt + TandemDefaults.FAUCET_COOLDOWN;
        vm.warp(availableAt - 1);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(TandemTestUSD.FaucetCooldown.selector, availableAt));
        token.faucet();

        assertEq(token.balanceOf(alice), TandemDefaults.FAUCET_AMOUNT);
        assertEq(token.lastClaim(alice), claimedAt);
    }

    function test_faucetSucceedsExactlyAtCooldown() public {
        uint256 claimedAt = 1_700_000_000;
        vm.warp(claimedAt);
        vm.prank(alice);
        token.faucet();

        uint256 availableAt = claimedAt + token.FAUCET_COOLDOWN();
        vm.warp(availableAt);
        vm.prank(alice);
        token.faucet();

        assertEq(token.balanceOf(alice), TandemDefaults.FAUCET_AMOUNT * 2);
        assertEq(token.lastClaim(alice), availableAt);
    }

    function test_faucetCooldownIsPerAddress() public {
        vm.warp(1_700_000_000);
        vm.prank(alice);
        token.faucet();

        vm.prank(bob);
        token.faucet();
        assertEq(token.balanceOf(bob), TandemDefaults.FAUCET_AMOUNT);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                TandemTestUSD.FaucetCooldown.selector,
                1_700_000_000 + TandemDefaults.FAUCET_COOLDOWN
            )
        );
        token.faucet();
    }

    function test_mintAccessDoesNotMoveHolderBalance() public {
        vm.prank(alice);
        token.faucet();
        uint256 held = token.balanceOf(alice);
        uint256 supply = token.totalSupply();

        vm.prank(bob);
        vm.expectRevert(TandemTestUSD.NotOwner.selector);
        token.mint(bob, 1);
        assertEq(token.balanceOf(alice), held);
        assertEq(token.balanceOf(bob), 0);
        assertEq(token.totalSupply(), supply);

        vm.prank(owner);
        token.mint(bob, 5e6);
        assertEq(token.balanceOf(bob), 5e6);
        assertEq(token.balanceOf(alice), held);
        assertEq(token.totalSupply(), supply + 5e6);

        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, owner, 0, 1)
        );
        token.transferFrom(alice, bob, 1);
        assertEq(token.balanceOf(alice), held);
        assertEq(token.balanceOf(bob), 5e6);
    }

    function test_constructorStoresNonDefaultFaucetParameters() public {
        uint256 amount = 7e6;
        uint256 cooldown = 90;
        TandemTestUSD custom = new TandemTestUSD(bob, amount, cooldown);
        assertEq(custom.owner(), bob);
        assertEq(custom.FAUCET_AMOUNT(), amount);
        assertEq(custom.FAUCET_COOLDOWN(), cooldown);
        assertEq(custom.decimals(), 6);

        uint256 claimedAt = 5_000;
        vm.warp(claimedAt);
        vm.prank(alice);
        custom.faucet();
        assertEq(custom.balanceOf(alice), amount);

        vm.warp(claimedAt + cooldown - 1);
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(TandemTestUSD.FaucetCooldown.selector, claimedAt + cooldown)
        );
        custom.faucet();

        vm.warp(claimedAt + cooldown);
        vm.prank(alice);
        custom.faucet();
        assertEq(custom.balanceOf(alice), amount * 2);

        vm.prank(owner);
        vm.expectRevert(TandemTestUSD.NotOwner.selector);
        custom.mint(owner, 1);

        uint256 held = custom.balanceOf(alice);
        vm.prank(bob);
        custom.mint(bob, 3);
        assertEq(custom.balanceOf(bob), 3);
        assertEq(custom.balanceOf(alice), held);
    }

    function test_permitSignatureSetsAllowance() public {
        vm.prank(alice);
        token.faucet();

        uint256 value = 40e6;
        uint256 nonce = token.nonces(alice);
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 digest = _permitDigest(alice, bob, value, nonce, deadline);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ALICE_KEY, digest);

        token.permit(alice, bob, value, deadline, v, r, s);

        assertEq(token.allowance(alice, bob), value);
        assertEq(token.nonces(alice), nonce + 1);

        vm.prank(bob);
        assertTrue(token.transferFrom(alice, bob, value));
        assertEq(token.balanceOf(bob), value);
        assertEq(token.balanceOf(alice), TandemDefaults.FAUCET_AMOUNT - value);
        assertEq(token.allowance(alice, bob), 0);
    }

    function _permitDigest(
        address owner_,
        address spender,
        uint256 value,
        uint256 nonce,
        uint256 deadline
    ) internal view returns (bytes32) {
        bytes32 structHash = keccak256(
            abi.encode(PERMIT_TYPEHASH, owner_, spender, value, nonce, deadline)
        );
        return keccak256(abi.encodePacked(hex"1901", token.DOMAIN_SEPARATOR(), structHash));
    }
}
