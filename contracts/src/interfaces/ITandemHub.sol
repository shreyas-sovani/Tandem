// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ChainLedger, HubParams, Order, Quote} from "../types/TandemTypes.sol";

interface ITandemHub {
    struct PendingWithdrawal {
        address lp;
        uint64 chainId;
        uint8 status;
        uint64 lastActionAt;
        uint256 shares;
        uint256 amount;
    }

    event OrderAccepted(
        bytes32 indexed orderId,
        uint256 indexed srcChainId,
        uint256 indexed dstChainId,
        uint8 tier,
        uint256 amount,
        uint256 openTxHash
    );
    event ConfirmRequested(bytes32 indexed orderId);
    event FillRequested(bytes32 indexed orderId, uint256 amountOut, uint16 feeBps, uint8 attempt);
    event OrderQueued(bytes32 indexed orderId, uint256 indexed dstChainId, uint256 queueLength);
    event OrderFillObserved(bytes32 indexed orderId, uint256 fillTxHash, uint64 filledAtMs);
    event VoidRequested(bytes32 indexed orderId, uint8 reason);
    event RefundIssued(bytes32 indexed orderId, uint8 reason);
    event OrderRefundObserved(bytes32 indexed orderId, uint256 refundTxHash);
    event OrderOrphaned(bytes32 indexed orderId);
    event LiquidityCredited(
        address indexed lp, uint256 indexed chainId, uint256 amount, uint256 sharesMinted
    );
    event WithdrawalApproved(
        bytes32 indexed requestId,
        address indexed lp,
        uint256 indexed chainId,
        uint256 shares,
        uint256 amount
    );
    event WithdrawalDenied(bytes32 indexed requestId, address indexed lp, uint8 reason);
    event WithdrawalObserved(bytes32 indexed requestId, uint256 amount);
    event DriftObserved(uint256 indexed chainId, uint256 expected, uint256 observed);
    event RoutePaused(uint256 indexed chainId, bool paused, uint8 reason);
    event HubPausedSet(bool paused);
    event CronSubscription(bool active);
    event InvariantAlarm(bytes32 indexed orderId, uint8 code);
    event SpokeRegistered(uint256 indexed chainId, address spoke, uint16 weightBps);
    event SpokeDeactivated(uint256 indexed chainId);
    event RegistryLockedSet();
    event ParamsSet();
    event OwnerSet(address indexed owner);

    error NotOwner();
    error InvalidParams();
    error UnknownChain();
    error AlreadyRegistered();
    error WeightsInvalid();
    error RegistryLocked();

    function owner() external view returns (address);
    function paused() external view returns (bool);
    function registryLocked() external view returns (bool);
    function cronSubscribed() external view returns (bool);
    function sharesOf(address account) external view returns (uint256);
    function totalShares() external view returns (uint256);
    function depositCredited(bytes32 depositId) external view returns (bool);
    function withdrawals(bytes32 requestId) external view returns (PendingWithdrawal memory);
    function pendingWithdrawalAssets() external view returns (uint256);

    function registerSpoke(uint256 chainId, address spoke, uint16 weightBps) external;
    function deactivateSpoke(uint256 chainId) external;
    function lockRegistry() external;
    function setWeights(uint256[] calldata chainIds, uint16[] calldata weightsBps) external;
    function setParams(HubParams calldata params_) external;
    function setPaused(bool paused_) external;
    function setRoutePaused(uint256 chainId, bool paused_) external;
    function adminResend(bytes32 orderId) external;
    function adminResendWithdrawal(bytes32 requestId) external;
    function setCronEnabled(bool enabled) external;
    function withdrawReact(address payable to, uint256 amount) external;
    function setOwner(address owner_) external;
    function coverDebt() external;

    function getOrder(bytes32 orderId) external view returns (Order memory);
    function quote(uint256 srcChainId, uint256 dstChainId, uint256 amount)
        external
        view
        returns (Quote memory);
    function chainLedger(uint256 chainId) external view returns (ChainLedger memory);
    function chainIds() external view returns (uint256[] memory);
    function params() external view returns (HubParams memory);
    function totalAssets() external view returns (uint256);
    function previewDeposit(uint256 assets) external view returns (uint256);
    function previewRedeem(uint256 shares) external view returns (uint256);
    function queueLength(uint256 dstChainId) external view returns (uint256);
    function queueAt(uint256 dstChainId, uint256 index) external view returns (bytes32);
    function activeOrderCount() external view returns (uint256);
    function activeOrders(uint256 offset, uint256 limit) external view returns (bytes32[] memory);
}
