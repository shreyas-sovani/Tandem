// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";
import {TandemDefaults} from "../config/TandemDefaults.sol";
import {IMsClock} from "../interfaces/IMsClock.sol";
import {ITandemSpoke} from "../interfaces/ITandemSpoke.sol";
import {OrderLib} from "../libraries/OrderLib.sol";
import {AckStatus, DestStatus, Reason, SourceStatus, TandemTypes} from "../types/TandemTypes.sol";

/// @notice Spoke escrow. User functions, hub callbacks, and owner setters are live.
///         Withdrawals and `pokeWithdrawal` still revert `NotImplemented()`.
contract TandemSpoke is AbstractCallback, ReentrancyGuard, ITandemSpoke {
    using SafeERC20 for IERC20;

    error NotImplemented();
    /// @dev Contract-local. `maxFeeBps` above 10_000 is not an `ITandemSpoke` error.
    error MaxFeeExceeded();

    /// @dev Packed into two slots so `bridge` stays within 150k gas.
    ///      Slot 0: sender, pokeCount, status, deadline. Slot 1: amount, lastPokeAt.
    struct SourceOrder {
        address sender;
        uint8 pokeCount;
        SourceStatus status;
        uint64 deadline;
        uint128 amount;
        uint64 lastPokeAt;
    }

    struct DestFill {
        DestStatus status;
        uint128 amountOut;
    }

    struct Deposit {
        address lp;
        uint128 amount;
    }

    /// @dev P1 withdrawal record. Unused until A-4.
    struct WithdrawalRequest {
        address lp;
        uint256 shares;
    }

    IERC20 public immutable TOKEN;
    address public immutable MS_CLOCK;

    address public owner;
    bool public paused;
    uint256 public minOrder;
    uint256 public maxOrder;
    uint32 public minDeadlineBuffer;
    uint32 public pokeCooldown;
    mapping(uint256 chainId => bool supported) public supportedDst;
    mapping(address sender => uint256 nonce) public senderNonce;
    mapping(bytes32 orderId => SourceOrder order) public sourceOrders;
    mapping(bytes32 orderId => DestFill fill) public destFills;
    mapping(address lp => uint256 nonce) public lpNonce;
    mapping(bytes32 depositId => Deposit deposit) public deposits;
    mapping(bytes32 requestId => WithdrawalRequest request) public withdrawalRequests;
    /// @dev P1: 0 none, 1 released, 2 failed (terminal).
    mapping(bytes32 requestId => uint8 status) public withdrawalStatus;
    mapping(bytes32 requestId => uint64 lastPokeAt) public withdrawalLastPokeAt;

    constructor(
        IPayable callbackProxy_,
        address hub_,
        IERC20 token_,
        address msClock_,
        uint256 minOrder_,
        uint256 maxOrder_,
        address owner_
    ) payable AbstractCallback(callbackProxy_, hub_) {
        TOKEN = token_;
        MS_CLOCK = msClock_;
        owner = owner_;
        minOrder = minOrder_;
        maxOrder = maxOrder_;
        minDeadlineBuffer = TandemDefaults.SPOKE_MIN_DEADLINE_BUFFER;
        pokeCooldown = TandemDefaults.SPOKE_POKE_COOLDOWN;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    function bridge(
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint16 maxFeeBps,
        uint64 deadline
    ) external nonReentrant returns (bytes32 orderId) {
        if (paused) revert SpokePaused();
        if (dstChainId == block.chainid || !supportedDst[dstChainId]) {
            revert UnsupportedDestination();
        }
        if (amount < minOrder || amount > maxOrder) revert AmountOutOfBounds();
        if (recipient == address(0)) revert ZeroAddress();
        if (deadline < block.timestamp + minDeadlineBuffer) revert DeadlineTooSoon();
        if (maxFeeBps > 10_000) revert MaxFeeExceeded();

        uint256 nonce = senderNonce[msg.sender]++;
        orderId = OrderLib.orderId(
            block.chainid,
            address(this),
            msg.sender,
            nonce,
            recipient,
            dstChainId,
            amount,
            maxFeeBps,
            deadline
        );
        sourceOrders[orderId] = SourceOrder({
            sender: msg.sender,
            pokeCount: 0,
            status: SourceStatus.Open,
            deadline: deadline,
            amount: uint128(amount),
            lastPokeAt: 0
        });
        TOKEN.safeTransferFrom(msg.sender, address(this), amount);
        emit OrderOpened(
            orderId,
            msg.sender,
            dstChainId,
            recipient,
            amount,
            maxFeeBps,
            deadline,
            nonce,
            _nowMs(),
            TOKEN.balanceOf(address(this))
        );
    }

    function addLiquidity(uint256 amount) external nonReentrant returns (bytes32 depositId) {
        if (paused) revert SpokePaused();
        if (amount == 0) revert AmountOutOfBounds();

        uint256 nonce = lpNonce[msg.sender]++;
        depositId = keccak256(abi.encode(block.chainid, address(this), msg.sender, nonce));
        deposits[depositId] = Deposit({lp: msg.sender, amount: uint128(amount)});
        TOKEN.safeTransferFrom(msg.sender, address(this), amount);
        emit LiquidityAdded(depositId, msg.sender, amount, TOKEN.balanceOf(address(this)));
    }

    function reannounceDeposit(bytes32 depositId) external {
        Deposit storage deposit_ = deposits[depositId];
        if (deposit_.lp == address(0)) revert DepositNotFound();
        emit LiquidityAdded(depositId, deposit_.lp, deposit_.amount, TOKEN.balanceOf(address(this)));
    }

    function requestRefund(bytes32 orderId) external {
        SourceOrder storage order = sourceOrders[orderId];
        if (order.status == SourceStatus.None) revert OrderNotFound();
        if (order.status != SourceStatus.Open) revert OrderNotOpen();
        if (block.timestamp <= order.deadline) revert DeadlineNotReached();
        _bumpPoke(order);
        emit RefundRequested(orderId, msg.sender);
    }

    function poke(bytes32 orderId) external {
        SourceOrder storage order = sourceOrders[orderId];
        if (order.status == SourceStatus.None) revert OrderNotFound();
        if (order.status != SourceStatus.Open && order.status != SourceStatus.Refunded) {
            revert OrderNotOpen();
        }
        _bumpPoke(order);
        emit OrderPoked(orderId, msg.sender);
    }

    function requestWithdrawal(uint256) external returns (bytes32) {
        revert NotImplemented();
    }

    function pokeWithdrawal(bytes32) external {
        revert NotImplemented();
    }

    function coverDebt() external {
        _coverDebt();
    }

    function fill(
        address hub_,
        bytes32 orderId,
        address recipient,
        uint256 amountOut,
        uint64 deadline
    ) external onlyServiceProvider onlyCallbackSender(hub_) {
        DestFill storage dest = destFills[orderId];
        DestStatus status = dest.status;
        if (status == DestStatus.Filled) {
            emit FillAck(orderId, uint8(AckStatus.AlreadyFilled), dest.amountOut);
            return;
        }
        if (status == DestStatus.Voided) {
            emit FillAck(orderId, uint8(AckStatus.AlreadyVoided), 0);
            return;
        }
        if (block.timestamp > deadline) {
            dest.status = DestStatus.Voided;
            emit OrderVoided(orderId, uint8(Reason.Expired));
            return;
        }
        uint256 balance = TOKEN.balanceOf(address(this));
        if (balance < amountOut) {
            dest.status = DestStatus.Voided;
            emit FillRejected(orderId, uint8(Reason.InsufficientLiquidity), balance);
            return;
        }
        // `DestFill.amountOut` is uint128. A larger value cannot be stored, so void
        // instead of reverting — callbacks revert only in the auth modifiers.
        if (amountOut > type(uint128).max) {
            dest.status = DestStatus.Voided;
            emit OrderVoided(orderId, uint8(Reason.TransferFailed));
            return;
        }
        dest.status = DestStatus.Filled;
        dest.amountOut = uint128(amountOut);
        if (!_tryTransfer(recipient, amountOut)) {
            dest.status = DestStatus.Voided;
            emit OrderVoided(orderId, uint8(Reason.TransferFailed));
            return;
        }
        emit OrderFilled(orderId, recipient, amountOut, _nowMs(), TOKEN.balanceOf(address(this)));
    }

    function voidOrder(address hub_, bytes32 orderId, uint8 reason)
        external
        onlyServiceProvider
        onlyCallbackSender(hub_)
    {
        DestFill storage dest = destFills[orderId];
        DestStatus status = dest.status;
        if (status == DestStatus.Filled) {
            emit FillAck(orderId, uint8(AckStatus.AlreadyFilled), dest.amountOut);
            return;
        }
        if (status == DestStatus.Voided) {
            emit FillAck(orderId, uint8(AckStatus.AlreadyVoided), 0);
            return;
        }
        dest.status = DestStatus.Voided;
        emit OrderVoided(orderId, reason);
    }

    function confirmOrder(address hub_, bytes32 orderId)
        external
        onlyServiceProvider
        onlyCallbackSender(hub_)
    {
        if (sourceOrders[orderId].status == SourceStatus.Open) {
            emit OrderConfirmed(orderId);
        } else {
            emit OrderConfirmFailed(orderId);
        }
    }

    function settle(address hub_, bytes32 orderId)
        external
        onlyServiceProvider
        onlyCallbackSender(hub_)
    {
        SourceOrder storage order = sourceOrders[orderId];
        if (order.status == SourceStatus.Open) order.status = SourceStatus.Settled;
    }

    /// @dev `reason` is accepted so the ABI matches the hub payload. Spoke refund events omit it.
    function refund(address hub_, bytes32 orderId, uint8)
        external
        onlyServiceProvider
        onlyCallbackSender(hub_)
    {
        SourceOrder storage order = sourceOrders[orderId];
        SourceStatus status = order.status;
        if (status == SourceStatus.None || status == SourceStatus.Settled) return;
        if (status == SourceStatus.Refunded) {
            emit OrderRefunded(orderId, order.sender, order.amount, TOKEN.balanceOf(address(this)));
            return;
        }
        order.status = SourceStatus.Refunded;
        address sender = order.sender;
        uint256 amount = order.amount;
        if (!_tryTransfer(sender, amount)) {
            order.status = SourceStatus.Open;
            emit RefundFailed(orderId);
            return;
        }
        emit OrderRefunded(orderId, sender, amount, TOKEN.balanceOf(address(this)));
    }

    function releaseWithdrawal(address, bytes32, address, uint256) external {
        revert NotImplemented();
    }

    function setPaused(bool paused_) external onlyOwner {
        paused = paused_;
        emit PausedSet(paused_);
    }

    function setBounds(uint256 minOrder_, uint256 maxOrder_) external onlyOwner {
        if (minOrder_ > maxOrder_) revert AmountOutOfBounds();
        minOrder = minOrder_;
        maxOrder = maxOrder_;
        emit BoundsSet(minOrder_, maxOrder_);
    }

    function setSupportedDst(uint256 chainId, bool supported) external onlyOwner {
        supportedDst[chainId] = supported;
        emit SupportedDstSet(chainId, supported);
    }

    function setPokeCooldown(uint32 pokeCooldown_) external onlyOwner {
        pokeCooldown = pokeCooldown_;
    }

    function setMinDeadlineBuffer(uint32 minDeadlineBuffer_) external onlyOwner {
        minDeadlineBuffer = minDeadlineBuffer_;
    }

    function setOwner(address owner_) external onlyOwner {
        if (owner_ == address(0)) revert ZeroAddress();
        owner = owner_;
        emit OwnerSet(owner_);
    }

    function withdrawNative(address payable to, uint256 amount) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    /// @dev Low-level `transfer`. Success is `success && (ret.length == 0 || abi.decode(ret, (bool)))`.
    function _tryTransfer(address to, uint256 amount) internal returns (bool) {
        (bool success, bytes memory ret) =
            address(TOKEN).call(abi.encodeCall(IERC20.transfer, (to, amount)));
        return success && (ret.length == 0 || abi.decode(ret, (bool)));
    }

    /// @dev Millisecond clock. `MS_CLOCK == 0` skips the call. A reverting or codeless clock falls back.
    ///      Uses `block.timestamp` only — never a block number.
    function _nowMs() internal view returns (uint64) {
        address clock_ = MS_CLOCK;
        // High-level calls to an account with no code revert outside `try/catch`.
        if (clock_ != address(0) && clock_.code.length > 0) {
            try IMsClock(clock_).timestampMs() returns (uint64 timestampMs_) {
                return timestampMs_;
            } catch {}
        }
        return uint64(block.timestamp) * 1000;
    }

    /// @dev Shared by `poke` and `requestRefund`. Budget is `TandemTypes.MAX_POKES`.
    function _bumpPoke(SourceOrder storage order) internal {
        if (block.timestamp < uint256(order.lastPokeAt) + pokeCooldown) revert PokeTooSoon();
        if (order.pokeCount >= TandemTypes.MAX_POKES) revert PokeBudgetExhausted();
        order.lastPokeAt = uint64(block.timestamp);
        unchecked {
            order.pokeCount += 1;
        }
    }
}
