// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {TandemDefaults} from "../config/TandemDefaults.sol";
import {ITandemSpoke} from "../interfaces/ITandemSpoke.sol";

/// @notice ABI stub. User, callback, and admin behaviour lands in A-1..A-5. Every body reverts.
contract TandemSpoke is AbstractCallback, ReentrancyGuard, ITandemSpoke {
    error NotImplemented();

    IERC20 public immutable TOKEN;
    address public immutable MS_CLOCK;
    address public owner;
    bool public paused;
    uint256 public minOrder;
    uint256 public maxOrder;
    uint32 public minDeadlineBuffer;
    uint32 public pokeCooldown;
    mapping(uint256 chainId => bool supported) public supportedDst;

    constructor(
        IPayable callbackProxy_,
        address hub_,
        IERC20 token_,
        address msClock_,
        uint256 minOrder_,
        uint256 maxOrder_,
        address owner_
    ) AbstractCallback(callbackProxy_, hub_) {
        TOKEN = token_;
        MS_CLOCK = msClock_;
        owner = owner_;
        minOrder = minOrder_;
        maxOrder = maxOrder_;
        minDeadlineBuffer = TandemDefaults.SPOKE_MIN_DEADLINE_BUFFER;
        pokeCooldown = TandemDefaults.SPOKE_POKE_COOLDOWN;
    }

    function bridge(uint256, address, uint256, uint16, uint64)
        external
        nonReentrant
        returns (bytes32)
    {
        revert NotImplemented();
    }

    function addLiquidity(uint256) external nonReentrant returns (bytes32) {
        revert NotImplemented();
    }

    function reannounceDeposit(bytes32) external {
        revert NotImplemented();
    }

    function requestRefund(bytes32) external {
        revert NotImplemented();
    }

    function poke(bytes32) external {
        revert NotImplemented();
    }

    function requestWithdrawal(uint256) external returns (bytes32) {
        revert NotImplemented();
    }

    function pokeWithdrawal(bytes32) external {
        revert NotImplemented();
    }

    function coverDebt() external {
        revert NotImplemented();
    }

    function fill(address, bytes32, address, uint256, uint64) external {
        revert NotImplemented();
    }

    function voidOrder(address, bytes32, uint8) external {
        revert NotImplemented();
    }

    function confirmOrder(address, bytes32) external {
        revert NotImplemented();
    }

    function settle(address, bytes32) external {
        revert NotImplemented();
    }

    function refund(address, bytes32, uint8) external {
        revert NotImplemented();
    }

    function releaseWithdrawal(address, bytes32, address, uint256) external {
        revert NotImplemented();
    }

    function setPaused(bool) external {
        revert NotImplemented();
    }

    function setBounds(uint256, uint256) external {
        revert NotImplemented();
    }

    function setSupportedDst(uint256, bool) external {
        revert NotImplemented();
    }

    function setPokeCooldown(uint32) external {
        revert NotImplemented();
    }

    function setMinDeadlineBuffer(uint32) external {
        revert NotImplemented();
    }

    function setOwner(address) external {
        revert NotImplemented();
    }

    function withdrawNative(address payable, uint256) external {
        revert NotImplemented();
    }
}
