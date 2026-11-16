// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {ChainLedger, HubParams, Order, Quote} from "../types/TandemTypes.sol";
import {ITandemHub} from "../interfaces/ITandemHub.sol";

/// @notice ABI stub. Routing and state machine land in B-2..B-9. Every body reverts.
contract TandemHub is AbstractReactive, ITandemHub {
    error NotImplemented();

    address public owner;
    bool public paused;
    bool public registryLocked;
    bool public cronSubscribed;
    mapping(address account => uint256 shares) public sharesOf;
    uint256 public totalShares;
    mapping(bytes32 depositId => bool credited) public depositCredited;
    uint256 public pendingWithdrawalAssets;

    constructor(address owner_, HubParams memory) payable {
        owner = owner_;
    }

    function react(IReactive.LogRecord calldata) external override onlySystem {
        revert NotImplemented();
    }

    function registerSpoke(uint256, address, uint16) external {
        revert NotImplemented();
    }

    function deactivateSpoke(uint256) external {
        revert NotImplemented();
    }

    function lockRegistry() external {
        revert NotImplemented();
    }

    function setWeights(uint256[] calldata, uint16[] calldata) external {
        revert NotImplemented();
    }

    function setParams(HubParams calldata) external {
        revert NotImplemented();
    }

    function setPaused(bool) external {
        revert NotImplemented();
    }

    function setRoutePaused(uint256, bool) external {
        revert NotImplemented();
    }

    function adminResend(bytes32) external {
        revert NotImplemented();
    }

    function adminResendWithdrawal(bytes32) external {
        revert NotImplemented();
    }

    function setCronEnabled(bool) external {
        revert NotImplemented();
    }

    function withdrawReact(address payable, uint256) external {
        revert NotImplemented();
    }

    function setOwner(address) external {
        revert NotImplemented();
    }

    function coverDebt() external {
        revert NotImplemented();
    }

    function withdrawals(bytes32) external pure returns (PendingWithdrawal memory) {
        revert NotImplemented();
    }

    function getOrder(bytes32) external pure returns (Order memory) {
        revert NotImplemented();
    }

    function quote(uint256, uint256, uint256) external pure returns (Quote memory) {
        revert NotImplemented();
    }

    function chainLedger(uint256) external pure returns (ChainLedger memory) {
        revert NotImplemented();
    }

    function chainIds() external pure returns (uint256[] memory) {
        revert NotImplemented();
    }

    function params() external pure returns (HubParams memory) {
        revert NotImplemented();
    }

    function totalAssets() external pure returns (uint256) {
        revert NotImplemented();
    }

    function previewDeposit(uint256) external pure returns (uint256) {
        revert NotImplemented();
    }

    function previewRedeem(uint256) external pure returns (uint256) {
        revert NotImplemented();
    }

    function queueLength(uint256) external pure returns (uint256) {
        revert NotImplemented();
    }

    function queueAt(uint256, uint256) external pure returns (bytes32) {
        revert NotImplemented();
    }

    function activeOrderCount() external pure returns (uint256) {
        revert NotImplemented();
    }

    function activeOrders(uint256, uint256) external pure returns (bytes32[] memory) {
        revert NotImplemented();
    }
}
