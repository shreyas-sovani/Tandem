// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface ITandemSpoke {
    event OrderOpened(
        bytes32 indexed orderId,
        address indexed sender,
        uint256 indexed dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline,
        uint256 senderNonce,
        uint64 openedAtMs,
        uint256 spokeBalance
    );
    event OrderConfirmed(bytes32 indexed orderId);
    event OrderConfirmFailed(bytes32 indexed orderId);
    event RefundRequested(bytes32 indexed orderId, address indexed caller);
    event OrderPoked(bytes32 indexed orderId, address indexed caller);
    event OrderRefunded(
        bytes32 indexed orderId, address indexed sender, uint256 amount, uint256 spokeBalance
    );
    event RefundFailed(bytes32 indexed orderId);
    event OrderFilled(
        bytes32 indexed orderId,
        address indexed recipient,
        uint256 amountOut,
        uint64 filledAtMs,
        uint256 spokeBalance
    );
    event FillRejected(bytes32 indexed orderId, uint8 reason, uint256 spokeBalance);
    event OrderVoided(bytes32 indexed orderId, uint8 reason);
    event FillAck(bytes32 indexed orderId, uint8 status, uint256 amountOut);
    event LiquidityAdded(
        bytes32 indexed depositId, address indexed lp, uint256 amount, uint256 spokeBalance
    );
    event WithdrawalRequested(bytes32 indexed requestId, address indexed lp, uint256 shares);
    event WithdrawalReleased(
        bytes32 indexed requestId, address indexed lp, uint256 amount, uint256 spokeBalance
    );
    event WithdrawalFailed(bytes32 indexed requestId, address indexed lp, uint256 amount);
    event PausedSet(bool paused);
    event BoundsSet(uint256 minOrder, uint256 maxOrder);
    event SupportedDstSet(uint256 indexed chainId, bool supported);
    event OwnerSet(address indexed owner);

    error NotOwner();
    error SpokePaused();
    error AmountOutOfBounds();
    error UnsupportedDestination();
    error DeadlineTooSoon();
    error ZeroAddress();
    error OrderNotFound();
    error OrderNotOpen();
    error DeadlineNotReached();
    error PokeTooSoon();
    error PokeBudgetExhausted();
    error DepositNotFound();

    function TOKEN() external view returns (IERC20);
    function MS_CLOCK() external view returns (address);
    function owner() external view returns (address);
    function paused() external view returns (bool);
    function minOrder() external view returns (uint256);
    function maxOrder() external view returns (uint256);
    function minDeadlineBuffer() external view returns (uint32);
    function pokeCooldown() external view returns (uint32);
    function supportedDst(uint256 chainId) external view returns (bool);

    function bridge(
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) external returns (bytes32 orderId);
    function addLiquidity(uint256 amount) external returns (bytes32 depositId);
    function reannounceDeposit(bytes32 depositId) external;
    function requestRefund(bytes32 orderId) external;
    function poke(bytes32 orderId) external;
    function requestWithdrawal(uint256 shares) external returns (bytes32 requestId);
    function pokeWithdrawal(bytes32 requestId) external;
    function coverDebt() external;

    function fill(
        address hub_,
        bytes32 orderId,
        address recipient,
        uint256 amountOut,
        uint64 deadline
    ) external;
    function voidOrder(address hub_, bytes32 orderId, uint8 reason) external;
    function confirmOrder(address hub_, bytes32 orderId) external;
    function settle(address hub_, bytes32 orderId) external;
    function refund(address hub_, bytes32 orderId, uint8 reason) external;
    function releaseWithdrawal(address hub_, bytes32 requestId, address lp, uint256 amount) external;

    function setPaused(bool paused_) external;
    function setBounds(uint256 minOrder_, uint256 maxOrder_) external;
    function setSupportedDst(uint256 chainId, bool supported) external;
    function setPokeCooldown(uint32 pokeCooldown_) external;
    function setMinDeadlineBuffer(uint32 minDeadlineBuffer_) external;
    function setOwner(address owner_) external;
    function withdrawNative(address payable to, uint256 amount) external;
}
