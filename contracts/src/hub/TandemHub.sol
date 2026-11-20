// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {ITandemHub} from "../interfaces/ITandemHub.sol";
import {ITandemSpoke} from "../interfaces/ITandemSpoke.sol";
import {FeeMath} from "../libraries/FeeMath.sol";
import {ShareMath} from "../libraries/ShareMath.sol";
import {
    AckStatus,
    ChainLedger,
    HubParams,
    Order,
    OrderStatus,
    Quote,
    Reason,
    TandemTypes,
    Tier
} from "../types/TandemTypes.sol";

/// @notice Lasna hub. Instant fill, FIFO drain, the verified tier, recovery, and LP share credit are live.
///         Withdrawal release stays unfinished.
contract TandemHub is AbstractReactive, ITandemHub {
    error NotImplemented();

    /// @dev `_liveHead` returns this when the queue is non-empty but the head is still unknown.
    bytes32 internal constant _SENTINEL = bytes32(uint256(1));

    struct OpenedData {
        address sender;
        address recipient;
        uint256 amount;
        uint16 maxFeeBps;
        uint64 deadline;
        uint64 openedAtMs;
        uint256 spokeBalance;
        uint64 srcChainId;
        uint64 dstChainId;
    }

    address public owner;
    bool public paused;
    bool public registryLocked;
    bool public cronSubscribed;
    HubParams internal _params;
    uint256[] internal _chainIds;
    mapping(uint256 chainId => ChainLedger ledger) internal _ledger;
    mapping(bytes32 orderId => Order order) internal _orders;
    mapping(uint256 dst => mapping(uint256 index => bytes32 orderId)) internal _queue;
    mapping(uint256 dst => uint256 head) internal _qHead;
    mapping(uint256 dst => uint256 tail) internal _qTail;
    mapping(address account => uint256 shares) public sharesOf;
    uint256 public totalShares;
    bytes32[] internal _active;
    mapping(bytes32 orderId => uint256 index) internal _activeIndex;
    uint256 internal _sweepCursor;
    mapping(bytes32 depositId => bool credited) public depositCredited;
    mapping(bytes32 requestId => PendingWithdrawal withdrawal) internal _withdrawals;
    uint256 public pendingWithdrawalAssets;

    /// @dev `params_` replaces `TandemDefaults.hubParams()`. Deployers pass one or the other.
    constructor(address owner_, HubParams memory params_) payable {
        owner = owner_;
        _params = params_;
    }

    function react(IReactive.LogRecord calldata log_) external override onlySystem {
        if (
            log_.chainId == block.chainid && log_.contractAddress == TandemTypes.CRON_SOURCE
                && log_.topic0 == TandemTypes.CRON100_TOPIC_0
        ) {
            _onCron();
            return;
        }

        ChainLedger storage ledger = _ledger[log_.chainId];
        if (!ledger.active || ledger.spoke != log_.contractAddress) return;

        (bool known, bool observe, uint256 spokeBalance) = _route(log_);
        if (!known || !observe) return;
        _observeBalance(log_.chainId, spokeBalance, log_.blockNumber, log_.logIndex);
    }

    function registerSpoke(uint256 chainId, address spoke, uint16 weightBps) external onlyOwner {
        if (registryLocked) revert RegistryLocked();
        if (chainId == block.chainid || spoke == address(0)) revert UnknownChain();

        ChainLedger storage ledger = _ledger[chainId];
        if (ledger.active) revert AlreadyRegistered();

        bool known = _knownChain(chainId);
        if (known && (ledger.poolBalance != 0 || ledger.reserved != 0 || ledger.escrow != 0)) {
            revert AlreadyRegistered();
        }
        if (!known) {
            if (_chainIds.length >= TandemTypes.MAX_CHAINS) revert InvalidParams();
            _chainIds.push(chainId);
        }

        ledger.spoke = spoke;
        ledger.active = true;
        ledger.weightBps = weightBps;
        SYSTEM.subscribe(
            chainId, spoke, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
        emit SpokeRegistered(chainId, spoke, weightBps);
    }

    function deactivateSpoke(uint256 chainId) external onlyOwner {
        if (registryLocked) revert RegistryLocked();
        ChainLedger storage ledger = _ledger[chainId];
        address spoke = ledger.spoke;
        if (spoke == address(0)) revert UnknownChain();
        SYSTEM.unsubscribe(
            chainId, spoke, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
        ledger.active = false;
        emit SpokeDeactivated(chainId);
    }

    function lockRegistry() external onlyOwner {
        registryLocked = true;
        emit RegistryLockedSet();
    }

    function setWeights(uint256[] calldata chainIds_, uint16[] calldata weightsBps)
        external
        onlyOwner
    {
        uint256 n = chainIds_.length;
        if (n != weightsBps.length) revert WeightsInvalid();
        uint256 sum;
        for (uint256 i; i < n; ++i) {
            sum += weightsBps[i];
        }
        if (sum != 10_000) revert WeightsInvalid();
        for (uint256 i; i < n; ++i) {
            _ledger[chainIds_[i]].weightBps = weightsBps[i];
        }
    }

    function setParams(HubParams calldata params_) external onlyOwner {
        if (
            params_.minOrder > params_.instantCap || params_.instantCap > params_.maxOrder
                || params_.minFeeBps > params_.maxFeeBpsCap || params_.maxFeeBpsCap > 10_000
                || params_.gasFill < 100_000 || params_.gasVoid < 100_000
                || params_.gasConfirm < 100_000 || params_.gasRefund < 100_000
                || params_.gasRelease < 100_000 || params_.gasSettle < 100_000
                || params_.maxDrainPerReact == 0 || params_.maxDrainPerReact > 10
        ) revert InvalidParams();
        _params = params_;
        emit ParamsSet();
    }

    function setPaused(bool paused_) external onlyOwner {
        paused = paused_;
        emit HubPausedSet(paused_);
        if (!paused_) {
            uint256 n = _chainIds.length;
            for (uint256 i; i < n; ++i) {
                _drainQueue(_chainIds[i]);
            }
        }
    }

    function setRoutePaused(uint256 chainId, bool paused_) external onlyOwner {
        ChainLedger storage ledger = _ledger[chainId];
        ledger.paused = paused_;
        emit RoutePaused(chainId, paused_, uint8(Reason.None));
        if (!paused_) _drainQueue(chainId);
    }

    /// @dev H10 / H10c with no `retryAfter` guard. Does not drain a queued order (that is H10b).
    function adminResend(bytes32 orderId) external onlyOwner {
        Order storage order = _orders[orderId];
        if (order.status == OrderStatus.Filled) {
            _requestSettle(order.srcChainId, _ledger[order.srcChainId].spoke, orderId);
            return;
        }
        _resendStage(orderId);
    }

    /// @dev Owner-only. Release, deny, and remint stay unimplemented.
    function adminResendWithdrawal(bytes32) external onlyOwner {
        revert NotImplemented();
    }

    function setCronEnabled(bool) external pure {
        revert NotImplemented();
    }

    function withdrawReact(address payable to, uint256 amount) external onlyOwner {
        uint256 balance = address(this).balance;
        if (amount > balance || balance - amount < 1 ether) revert InvalidParams();
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert InvalidParams();
    }

    function setOwner(address owner_) external onlyOwner {
        owner = owner_;
        emit OwnerSet(owner_);
    }

    /// @dev Anyone may settle system debt from this contract's balance. Zero debt pays nothing.
    function coverDebt() external {
        _coverDebt();
    }

    function withdrawals(bytes32 requestId) external view returns (PendingWithdrawal memory) {
        return _withdrawals[requestId];
    }

    function getOrder(bytes32 orderId) external view returns (Order memory) {
        return _orders[orderId];
    }

    function quote(uint256 srcChainId, uint256 dstChainId, uint256 amount)
        external
        view
        returns (Quote memory q)
    {
        uint256 assets = totalAssets();
        uint256 destinationAvailable = _available(dstChainId);
        (q.feeBps, q.fee, q.amountOut) = FeeMath.quoteFee(
            amount,
            assets,
            _ledger[srcChainId].weightBps,
            _ledger[dstChainId].weightBps,
            _available(srcChainId),
            destinationAvailable,
            _params
        );
        q.tier = amount > _params.instantCap ? Tier.Verified : Tier.Instant;
        q.queueLength = _queueLength(dstChainId);
        q.destinationAvailable = destinationAvailable;
        bool routeOpen = !paused && _ledger[srcChainId].active && _ledger[dstChainId].active
            && !_ledger[dstChainId].paused && srcChainId != dstChainId && _weightsValid()
            && assets != 0;
        q.fillableNow = routeOpen && q.queueLength == 0 && q.amountOut != 0
            && destinationAvailable >= q.amountOut;
    }

    function chainLedger(uint256 chainId) external view returns (ChainLedger memory) {
        return _ledger[chainId];
    }

    function chainIds() external view returns (uint256[] memory) {
        return _chainIds;
    }

    function params() external view returns (HubParams memory) {
        return _params;
    }

    function totalAssets() public view returns (uint256) {
        uint256 sum;
        uint256 n = _chainIds.length;
        for (uint256 i; i < n; ++i) {
            sum += _ledger[_chainIds[i]].poolBalance;
        }
        return sum - pendingWithdrawalAssets;
    }

    function previewDeposit(uint256 assets) external view returns (uint256) {
        return ShareMath.toShares(assets, totalShares, totalAssets());
    }

    function previewRedeem(uint256 shares) external view returns (uint256) {
        return ShareMath.toAssets(shares, totalShares, totalAssets());
    }

    function queueLength(uint256 dstChainId) external view returns (uint256) {
        return _queueLength(dstChainId);
    }

    function queueAt(uint256 dstChainId, uint256 index) external view returns (bytes32) {
        return _queue[dstChainId][_qHead[dstChainId] + index];
    }

    function activeOrderCount() external view returns (uint256) {
        return _active.length;
    }

    function activeOrders(uint256 offset, uint256 limit)
        external
        view
        returns (bytes32[] memory ids)
    {
        uint256 length = _active.length;
        if (offset >= length || limit == 0) return ids;
        uint256 count = length - offset;
        if (count > limit) count = limit;
        ids = new bytes32[](count);
        for (uint256 i; i < count; ++i) {
            ids[i] = _active[offset + i];
        }
    }

    function _route(IReactive.LogRecord calldata log_)
        internal
        returns (bool known, bool observe, uint256 spokeBalance)
    {
        uint256 topic0 = log_.topic0;
        if (topic0 == uint256(ITandemSpoke.OrderOpened.selector)) return _onOrderOpened(log_);
        if (topic0 == uint256(ITandemSpoke.OrderFilled.selector)) return _onFilled(log_);
        if (topic0 == uint256(ITandemSpoke.OrderConfirmed.selector)) {
            _onConfirmed(bytes32(log_.topic1));
            return (true, false, 0);
        }
        if (topic0 == uint256(ITandemSpoke.OrderConfirmFailed.selector)) {
            _onConfirmFailed(bytes32(log_.topic1));
            return (true, false, 0);
        }
        if (topic0 == uint256(ITandemSpoke.FillRejected.selector)) {
            _onFillRejected(bytes32(log_.topic1));
            return _observedTail(log_.data);
        }
        if (topic0 == uint256(ITandemSpoke.OrderVoided.selector)) {
            _onVoided(bytes32(log_.topic1), log_.data);
            return (true, false, 0);
        }
        if (topic0 == uint256(ITandemSpoke.FillAck.selector)) {
            _onAck(bytes32(log_.topic1), log_.data);
            return (true, false, 0);
        }
        if (topic0 == uint256(ITandemSpoke.OrderRefunded.selector)) {
            _onRefunded(log_);
            return _observedTail(log_.data);
        }
        if (topic0 == uint256(ITandemSpoke.RefundFailed.selector)) return (true, false, 0);
        if (topic0 == uint256(ITandemSpoke.RefundRequested.selector)) {
            _onRefundRequested(bytes32(log_.topic1), log_.chainId);
            return (true, false, 0);
        }
        if (topic0 == uint256(ITandemSpoke.OrderPoked.selector)) {
            _onPoked(bytes32(log_.topic1));
            return (true, false, 0);
        }
        if (topic0 == uint256(ITandemSpoke.LiquidityAdded.selector)) {
            _onLiquidityAdded(log_);
            return _observedTail(log_.data);
        }
        if (topic0 == uint256(ITandemSpoke.WithdrawalRequested.selector)) {
            _onWithdrawalRequested(bytes32(log_.topic1));
            return (true, false, 0);
        }
        if (topic0 == uint256(ITandemSpoke.WithdrawalReleased.selector)) {
            _onWithdrawalReleased(bytes32(log_.topic1));
            return _observedTail(log_.data);
        }
        if (topic0 == uint256(ITandemSpoke.WithdrawalFailed.selector)) {
            _onWithdrawalFailed(bytes32(log_.topic1));
            return (true, false, 0);
        }
        return (false, false, 0);
    }

    function _onOrderOpened(IReactive.LogRecord calldata log_)
        internal
        returns (bool known, bool observe, uint256 spokeBalance)
    {
        // LOG4. A different topic count is not an OrderOpened delivery.
        if (log_.opCode != 4 || log_.data.length < 224) return (true, false, 0);

        (bool ok, OpenedData memory opened) = _readOpened(log_);
        if (!ok) return (true, true, _tail(log_.data));

        bytes32 id = bytes32(log_.topic1);
        if (_orders[id].status != OrderStatus.None) return (true, true, opened.spokeBalance);

        _acceptOpened(id, log_.txHash, opened);
        return (true, true, opened.spokeBalance);
    }

    /// @dev H1, then H1a / H1b / H1c. Amounts that do not fit `uint128` still refund.
    function _acceptOpened(bytes32 id, uint256 txHash, OpenedData memory opened) internal {
        Tier tier = opened.amount > _params.instantCap ? Tier.Verified : Tier.Instant;
        uint128 storedAmount =
            opened.amount > type(uint128).max ? type(uint128).max : uint128(opened.amount);
        _writeOrder(id, txHash, opened, storedAmount, tier);
        if (opened.amount <= type(uint128).max) {
            _ledger[opened.srcChainId].escrow += opened.amount;
        }
        _addActive(id);
        emit OrderAccepted(
            id, opened.srcChainId, opened.dstChainId, uint8(tier), opened.amount, txHash
        );

        Reason reason =
            _rejectReason(opened.srcChainId, opened.dstChainId, opened.amount, opened.deadline);
        if (reason != Reason.None) {
            _requestRefund(id, reason);
            return;
        }
        if (tier == Tier.Verified) {
            _requestConfirm(id);
            return;
        }
        _tryFillOrQueue(id, false);
    }

    function _onFilled(IReactive.LogRecord calldata log_)
        internal
        returns (bool known, bool observe, uint256 spokeBalance)
    {
        if (log_.data.length < 96) return (true, false, 0);
        (, uint256 filledWord, uint256 balance) = abi.decode(log_.data, (uint256, uint256, uint256));
        bytes32 id = bytes32(log_.topic1);
        OrderStatus status = _orders[id].status;
        if (status == OrderStatus.FillPending || status == OrderStatus.VoidPending) {
            uint64 filledAtMs = filledWord > type(uint64).max ? 0 : uint64(filledWord);
            _finalizeFilled(id, log_.txHash, filledAtMs);
        } else if (status != OrderStatus.Filled) {
            emit InvariantAlarm(id, 1);
            paused = true;
            emit HubPausedSet(true);
        }
        return (true, true, balance);
    }

    function _tryFillOrQueue(bytes32 id, bool fromQueue) internal {
        uint256 dst = _orders[id].dstChainId;
        uint256 src = _orders[id].srcChainId;
        // Same short-circuit as `paused || routePaused || !weights || totalAssets() == 0`.
        // The pool sum is reused for the quote. Subtract only after weights are valid so an
        // underflow reverts on that branch alone, matching `totalAssets()`.
        if (paused || _ledger[dst].paused) {
            if (!fromQueue) _queueNew(id, dst);
            return;
        }
        (uint256 balanceSum, uint256 weightSum) = _balanceAndWeightSums();
        if (weightSum != 10_000) {
            if (!fromQueue) _queueNew(id, dst);
            return;
        }
        uint256 assets = balanceSum - pendingWithdrawalAssets;
        if (assets == 0) {
            if (!fromQueue) _queueNew(id, dst);
            return;
        }
        if (!fromQueue && _liveHead(dst) != bytes32(0)) {
            _queueNew(id, dst);
            return;
        }

        uint256 availableSrc = _available(src);
        uint256 availableDst = _available(dst);
        (uint16 feeBps,, uint256 amountOut) =
            _priced(src, dst, _orders[id].amount, assets, availableSrc, availableDst);
        if (amountOut == 0 || feeBps > _orders[id].maxFeeBps) {
            if (fromQueue) _popHead(dst);
            _requestRefund(id, Reason.FeeTooHigh);
            return;
        }
        if (availableDst < amountOut) {
            if (!fromQueue) _queueNew(id, dst);
            return;
        }
        if (fromQueue) _popHead(dst);

        Order storage order = _orders[id];
        order.feeBps = feeBps;
        order.amountOut = uint128(amountOut);
        _reserve(id);
        _requestFill(id);
    }

    function _finalizeFilled(bytes32 id, uint256 txHash, uint64 filledAtMs) internal {
        _releaseReservation(id);
        Order storage order = _orders[id];
        uint256 dst = order.dstChainId;
        uint256 src = order.srcChainId;
        uint256 amountOut = order.amountOut;
        uint256 amount = order.amount;
        _ledger[dst].poolBalance -= amountOut;
        ChainLedger storage srcLedger = _ledger[src];
        srcLedger.escrow -= amount;
        srcLedger.poolBalance += amount;
        order.fillTxHash = txHash;
        order.filledAtMs = filledAtMs;
        order.completedAt = uint64(block.timestamp);
        order.status = OrderStatus.Filled;
        _removeActive(id);
        emit OrderFillObserved(id, txHash, filledAtMs);
        _requestSettle(src, srcLedger.spoke, id);
        _drainQueue(src);
    }

    /// @dev H5 / H6 / H7b. Reservation ends here; the refund is the destination-final non-fill.
    function _finalizeVoided(bytes32 id, Reason reason) internal {
        uint256 dst = _orders[id].dstChainId;
        _releaseReservation(id);
        _requestRefund(id, reason);
        _drainQueue(dst);
    }

    /// @dev First fill and H10 resend. Attempts saturate at 255. Does not reserve.
    function _requestFill(bytes32 id) internal {
        Order storage order = _orders[id];
        if (order.attempts < 255) order.attempts += 1;
        order.lastActionAt = uint64(block.timestamp);
        order.status = OrderStatus.FillPending;
        emit FillRequested(id, order.amountOut, order.feeBps, order.attempts);
        _callback(
            order.dstChainId,
            _ledger[order.dstChainId].spoke,
            _params.gasFill,
            abi.encodeWithSelector(
                ITandemSpoke.fill.selector,
                address(0),
                id,
                order.recipient,
                uint256(order.amountOut),
                order.deadline
            )
        );
    }

    function _requestVoid(bytes32 id, Reason reason) internal {
        Order storage order = _orders[id];
        order.reason = reason;
        order.lastActionAt = uint64(block.timestamp);
        order.status = OrderStatus.VoidPending;
        emit VoidRequested(id, uint8(reason));
        _callback(
            order.dstChainId,
            _ledger[order.dstChainId].spoke,
            _params.gasVoid,
            abi.encodeWithSelector(ITandemSpoke.voidOrder.selector, address(0), id, uint8(reason))
        );
    }

    function _requestRefund(bytes32 id, Reason reason) internal {
        Order storage order = _orders[id];
        order.reason = reason;
        order.lastActionAt = uint64(block.timestamp);
        order.status = OrderStatus.RefundPending;
        emit RefundIssued(id, uint8(reason));
        _callback(
            order.srcChainId,
            _ledger[order.srcChainId].spoke,
            _params.gasRefund,
            abi.encodeWithSelector(ITandemSpoke.refund.selector, address(0), id, uint8(reason))
        );
    }

    function _requestSettle(uint256 src, address spoke, bytes32 id) internal {
        _callback(
            src,
            spoke,
            _params.gasSettle,
            abi.encodeWithSelector(ITandemSpoke.settle.selector, address(0), id)
        );
    }

    /// @dev H1b. Source re-confirmation. `attempts` stays 0 until a later fill.
    function _requestConfirm(bytes32 id) internal {
        Order storage order = _orders[id];
        order.lastActionAt = uint64(block.timestamp);
        order.status = OrderStatus.AwaitingConfirm;
        emit ConfirmRequested(id);
        _callback(
            order.srcChainId,
            _ledger[order.srcChainId].spoke,
            _params.gasConfirm,
            abi.encodeWithSelector(ITandemSpoke.confirmOrder.selector, address(0), id)
        );
    }

    function _reserve(bytes32 id) internal {
        Order storage order = _orders[id];
        if (order.reservationActive) return;
        _ledger[order.dstChainId].reserved += order.amountOut;
        order.reservationActive = true;
    }

    function _releaseReservation(bytes32 id) internal {
        Order storage order = _orders[id];
        if (!order.reservationActive) return;
        _ledger[order.dstChainId].reserved -= order.amountOut;
        order.reservationActive = false;
    }

    /// @dev PRD §11.5.4. Tombstone pops inside `_liveHead` do not count toward the bound.
    function _drainQueue(uint256 dst) internal {
        uint8 served;
        uint8 maxDrain = _params.maxDrainPerReact;
        while (served < maxDrain) {
            bytes32 head = _liveHead(dst);
            if (head == bytes32(0) || head == _SENTINEL) break;
            if (block.timestamp > _orders[head].deadline) {
                _popHead(dst);
                _requestRefund(head, Reason.Expired);
                unchecked {
                    ++served;
                }
                continue;
            }
            _tryFillOrQueue(head, true);
            if (_orders[head].status == OrderStatus.Queued) break;
            unchecked {
                ++served;
            }
        }
    }

    function _queueNew(bytes32 id, uint256 dst) internal {
        uint256 tail = _qTail[dst];
        _queue[dst][tail] = id;
        _qTail[dst] = tail + 1;
        _orders[id].status = OrderStatus.Queued;
        emit OrderQueued(id, dst, _qTail[dst] - _qHead[dst]);
    }

    function _popHead(uint256 dst) internal {
        uint256 head = _qHead[dst];
        delete _queue[dst][head];
        _qHead[dst] = head + 1;
    }

    function _removeFromQueue(bytes32 id) internal {
        uint256 dst = _orders[id].dstChainId;
        if (_qHead[dst] != _qTail[dst] && _queue[dst][_qHead[dst]] == id) {
            _popHead(dst);
        }
    }

    function _liveHead(uint256 dst) internal returns (bytes32) {
        uint256 popped;
        while (popped < 16) {
            if (_qHead[dst] == _qTail[dst]) return bytes32(0);
            bytes32 head = _queue[dst][_qHead[dst]];
            if (_orders[head].status == OrderStatus.Queued) return head;
            _popHead(dst);
            unchecked {
                ++popped;
            }
        }
        if (_qHead[dst] == _qTail[dst]) return bytes32(0);
        bytes32 nextHead = _queue[dst][_qHead[dst]];
        if (_orders[nextHead].status == OrderStatus.Queued) return nextHead;
        return _SENTINEL;
    }

    /// @dev One walk of `_chainIds`. Weights count active ledgers only; balances count every
    ///      registered chain, matching `_weightsValid` and `totalAssets`.
    function _balanceAndWeightSums() internal view returns (uint256 balanceSum, uint256 weightSum) {
        uint256 n = _chainIds.length;
        for (uint256 i; i < n; ++i) {
            ChainLedger storage ledger = _ledger[_chainIds[i]];
            if (ledger.active) weightSum += ledger.weightBps;
            balanceSum += ledger.poolBalance;
        }
    }

    function _priced(
        uint256 src,
        uint256 dst,
        uint256 amount,
        uint256 assets,
        uint256 availableSrc,
        uint256 availableDst
    ) internal view returns (uint16 feeBps, uint256 fee, uint256 amountOut) {
        return FeeMath.quoteFee(
            amount,
            assets,
            _ledger[src].weightBps,
            _ledger[dst].weightBps,
            availableSrc,
            availableDst,
            _feeParams()
        );
    }

    /// @dev `quoteFee` reads the fee fields only. A full `_params` copy also cold-loads the
    ///      unused gas-limit slots (`gasRelease`, `gasSettle`).
    function _feeParams() internal view returns (HubParams memory feeParams) {
        feeParams.flatFee = _params.flatFee;
        feeParams.baseFeeBps = _params.baseFeeBps;
        feeParams.imbalanceSlopeBps = _params.imbalanceSlopeBps;
        feeParams.rebateBps = _params.rebateBps;
        feeParams.minFeeBps = _params.minFeeBps;
        feeParams.maxFeeBpsCap = _params.maxFeeBpsCap;
    }

    function _available(uint256 chainId) internal view returns (uint256) {
        ChainLedger storage ledger = _ledger[chainId];
        return ledger.poolBalance - ledger.reserved;
    }

    function _weightsValid() internal view returns (bool) {
        uint256 sum;
        uint256 n = _chainIds.length;
        for (uint256 i; i < n; ++i) {
            ChainLedger storage ledger = _ledger[_chainIds[i]];
            if (ledger.active) sum += ledger.weightBps;
        }
        return sum == 10_000;
    }

    function _queueLength(uint256 dst) internal view returns (uint256) {
        return _qTail[dst] - _qHead[dst];
    }

    function _rejectReason(uint256 src, uint256 dst, uint256 amount, uint64 deadline)
        internal
        view
        returns (Reason)
    {
        if (paused) return Reason.HubPaused;
        if (!_ledger[dst].active || dst == src) return Reason.InvalidRoute;
        if (amount < _params.minOrder || amount > _params.maxOrder) {
            return Reason.AmountOutOfBounds;
        }
        if (uint256(deadline) < block.timestamp + uint256(_params.minDeadlineBuffer)) {
            return Reason.DeadlineTooSoon;
        }
        return Reason.None;
    }

    /// @dev Advisory only. A cursor that is not strictly newer is ignored, and this never reverts.
    function _observeBalance(
        uint256 chainId,
        uint256 spokeBalance,
        uint256 blockNumber,
        uint256 logIndex
    ) internal {
        ChainLedger storage ledger = _ledger[chainId];
        uint64 storedBlock = ledger.lastObservedBlock;
        uint32 storedIndex = ledger.lastObservedLogIndex;
        if (blockNumber < storedBlock || (blockNumber == storedBlock && logIndex <= storedIndex)) {
            return;
        }
        if (blockNumber > type(uint64).max || logIndex > type(uint32).max) return;
        ledger.lastObservedBlock = uint64(blockNumber);
        ledger.lastObservedLogIndex = uint32(logIndex);
        ledger.lastObservedBalance = spokeBalance;
        uint256 expected = ledger.poolBalance + ledger.escrow;
        if (spokeBalance < expected) emit DriftObserved(chainId, expected, spokeBalance);
    }

    function _writeOrder(
        bytes32 id,
        uint256 txHash,
        OpenedData memory opened,
        uint128 amount,
        Tier tier
    ) internal {
        Order storage order = _orders[id];
        order.srcChainId = opened.srcChainId;
        order.dstChainId = opened.dstChainId;
        order.tier = tier;
        order.maxFeeBps = opened.maxFeeBps;
        order.sender = opened.sender;
        order.recipient = opened.recipient;
        order.amount = amount;
        order.deadline = opened.deadline;
        order.openedAtMs = opened.openedAtMs;
        order.acceptedAt = uint64(block.timestamp);
        order.openTxHash = txHash;
    }

    function _readOpened(IReactive.LogRecord calldata log_)
        internal
        pure
        returns (bool ok, OpenedData memory opened)
    {
        if (log_.chainId > type(uint64).max || log_.topic3 > type(uint64).max) {
            return (false, opened);
        }
        (
            uint256 recipientWord,
            uint256 amount,
            uint256 feeWord,
            uint256 deadlineWord,,
            uint256 openedWord,
            uint256 spokeBalance
        ) = abi.decode(log_.data, (uint256, uint256, uint256, uint256, uint256, uint256, uint256));
        if (
            feeWord > type(uint16).max || deadlineWord > type(uint64).max
                || openedWord > type(uint64).max
        ) {
            return (false, opened);
        }
        opened.sender = address(uint160(log_.topic2));
        opened.recipient = address(uint160(recipientWord));
        opened.amount = amount;
        opened.maxFeeBps = uint16(feeWord);
        opened.deadline = uint64(deadlineWord);
        opened.openedAtMs = uint64(openedWord);
        opened.spokeBalance = spokeBalance;
        opened.srcChainId = uint64(log_.chainId);
        opened.dstChainId = uint64(log_.topic3);
        ok = true;
    }

    function _addActive(bytes32 id) internal {
        _active.push(id);
        _activeIndex[id] = _active.length;
    }

    function _removeActive(bytes32 id) internal {
        uint256 index = _activeIndex[id];
        if (index == 0) return;
        uint256 last = _active.length;
        if (index != last) {
            bytes32 moved = _active[last - 1];
            _active[index - 1] = moved;
            _activeIndex[moved] = index;
        }
        _active.pop();
        delete _activeIndex[id];
    }

    function _knownChain(uint256 chainId) internal view returns (bool) {
        uint256 n = _chainIds.length;
        for (uint256 i; i < n; ++i) {
            if (_chainIds[i] == chainId) return true;
        }
        return false;
    }

    function _callback(uint256 chainId, address to, uint64 gasLimit, bytes memory payload)
        internal
    {
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: chainId, recipient: to, gasLimit: gasLimit, payload: payload
            })
        );
    }

    function _observedTail(bytes calldata data)
        internal
        pure
        returns (bool known, bool observe, uint256 spokeBalance)
    {
        if (data.length < 32) return (true, false, 0);
        return (true, true, _tail(data));
    }

    function _tail(bytes calldata data) internal pure returns (uint256 word) {
        word = abi.decode(data[data.length - 32:], (uint256));
    }

    /// @dev H2. R-2: ignore anything that is not still awaiting confirmation.
    function _onConfirmed(bytes32 id) internal {
        if (_orders[id].status != OrderStatus.AwaitingConfirm) return;
        _tryFillOrQueue(id, false);
    }

    /// @dev H3. The source spoke no longer has this order open, so the escrow is not canonical.
    function _onConfirmFailed(bytes32 id) internal {
        Order storage order = _orders[id];
        if (order.status != OrderStatus.AwaitingConfirm) return;
        _ledger[order.srcChainId].escrow -= order.amount;
        order.completedAt = uint64(block.timestamp);
        _removeActive(id);
        emit OrderOrphaned(id);
        order.status = OrderStatus.Orphaned;
    }

    /// @dev H5. Event reason is ignored; a destination rejection is terminal insufficient liquidity.
    function _onFillRejected(bytes32 id) internal {
        Order storage order = _orders[id];
        OrderStatus status = order.status;
        if (status != OrderStatus.FillPending && status != OrderStatus.VoidPending) return;
        uint256 dst = order.dstChainId;
        _ledger[dst].paused = true;
        emit RoutePaused(dst, true, uint8(Reason.InsufficientLiquidity));
        _finalizeVoided(id, Reason.InsufficientLiquidity);
    }

    /// @dev H6. `data` is `(uint8 reason)`. A short or out-of-range word is a no-op.
    function _onVoided(bytes32 id, bytes calldata data) internal {
        OrderStatus status = _orders[id].status;
        if (status != OrderStatus.FillPending && status != OrderStatus.VoidPending) return;
        (bool ok, Reason reason) = _decodedReason(data);
        if (!ok) return;
        _finalizeVoided(id, reason);
    }

    /// @dev H7 / H7b. `data` is `(uint8 status, uint256 amountOut)`. Other statuses are ignored.
    function _onAck(bytes32 id, bytes calldata data) internal {
        Order storage order = _orders[id];
        OrderStatus status = order.status;
        if (status != OrderStatus.FillPending && status != OrderStatus.VoidPending) return;
        if (data.length < 64) return;
        uint256 ack = _word(data);
        if (ack == uint256(AckStatus.AlreadyFilled)) {
            _finalizeFilled(id, 0, 0);
        } else if (ack == uint256(AckStatus.AlreadyVoided)) {
            Reason reason = order.reason == Reason.None ? Reason.Expired : order.reason;
            _finalizeVoided(id, reason);
        }
    }

    /// @dev H8. Completes a RefundPending order when the source spoke reports refunded.
    function _onRefunded(IReactive.LogRecord calldata log_) internal {
        bytes32 id = bytes32(log_.topic1);
        Order storage order = _orders[id];
        if (order.status != OrderStatus.RefundPending) return;
        if (!order.unescrowed) {
            _ledger[order.srcChainId].escrow -= order.amount;
        } else if (order.amount == 0 && log_.data.length >= 64) {
            (uint256 amountWord,) = abi.decode(log_.data, (uint256, uint256));
            if (amountWord <= type(uint128).max) order.amount = uint128(amountWord);
        }
        order.refundTxHash = log_.txHash;
        order.completedAt = uint64(block.timestamp);
        order.status = OrderStatus.Refunded;
        _removeActive(id);
        emit OrderRefundObserved(id, log_.txHash);
    }

    /// @dev H9 / H9b / H9c / H9d, and H12 when the hub never saw the order.
    function _onRefundRequested(bytes32 id, uint256 srcChainId) internal {
        Order storage order = _orders[id];
        OrderStatus status = order.status;
        if (status == OrderStatus.None) {
            _openRefundStub(id, srcChainId);
            return;
        }
        if (status == OrderStatus.Queued) {
            _removeFromQueue(id);
            _requestRefund(id, Reason.UserRequested);
            return;
        }
        if (!_retryElapsed(order)) return;
        if (status == OrderStatus.FillPending) {
            _requestVoid(id, Reason.Expired);
            return;
        }
        if (status == OrderStatus.AwaitingConfirm) {
            _requestRefund(id, Reason.UserRequested);
            return;
        }
        if (status == OrderStatus.VoidPending || status == OrderStatus.RefundPending) {
            _resendStage(id);
        }
    }

    /// @dev H10b has no staleness guard. H10c neither. H10 resends only after `retryAfter`.
    function _onPoked(bytes32 id) internal {
        Order storage order = _orders[id];
        OrderStatus status = order.status;
        if (status == OrderStatus.Queued) {
            _drainQueue(order.dstChainId);
            return;
        }
        if (status == OrderStatus.Filled) {
            _requestSettle(order.srcChainId, _ledger[order.srcChainId].spoke, id);
            return;
        }
        if (!_retryElapsed(order)) return;
        _resendStage(id);
    }

    /// @dev H12. No escrow and no fill. A later `OrderOpened` is H1′ because status is not None.
    function _openRefundStub(bytes32 id, uint256 srcChainId) internal {
        if (srcChainId > type(uint64).max) return;
        Order storage order = _orders[id];
        order.srcChainId = uint64(srcChainId);
        order.status = OrderStatus.RefundPending;
        order.unescrowed = true;
        order.reason = Reason.UserRequested;
        order.acceptedAt = uint64(block.timestamp);
        _addActive(id);
        _requestRefund(id, Reason.UserRequested);
    }

    /// @dev Re-sends the current stage. Fill resend does not take a new reservation.
    function _resendStage(bytes32 id) internal {
        OrderStatus status = _orders[id].status;
        if (status == OrderStatus.AwaitingConfirm) {
            _requestConfirm(id);
        } else if (status == OrderStatus.FillPending) {
            _requestFill(id);
        } else if (status == OrderStatus.VoidPending) {
            _requestVoid(id, _orders[id].reason);
        } else if (status == OrderStatus.RefundPending) {
            _requestRefund(id, _orders[id].reason);
        }
    }

    function _retryElapsed(Order storage order) internal view returns (bool) {
        return block.timestamp >= uint256(order.lastActionAt) + uint256(_params.retryAfter);
    }

    function _decodedReason(bytes calldata data) internal pure returns (bool ok, Reason reason) {
        if (data.length < 32) return (false, Reason.None);
        uint256 word = _word(data);
        if (word > uint256(type(Reason).max)) return (false, Reason.None);
        ok = true;
        reason = Reason(uint8(word));
    }

    function _word(bytes calldata data) internal pure returns (uint256 word) {
        word = abi.decode(data[:32], (uint256));
    }

    /// @dev `totalAssets()` is read before `poolBalance` moves, so the first seed prices at (0, 0).
    function _onLiquidityAdded(IReactive.LogRecord calldata log_) internal {
        if (log_.data.length < 64) return;
        bytes32 depositId = bytes32(log_.topic1);
        if (depositCredited[depositId]) return;
        (uint256 amount,) = abi.decode(log_.data, (uint256, uint256));
        depositCredited[depositId] = true;
        address lp = address(uint160(log_.topic2));
        uint256 shares = ShareMath.toShares(amount, totalShares, totalAssets());
        sharesOf[lp] += shares;
        totalShares += shares;
        _ledger[log_.chainId].poolBalance += amount;
        emit LiquidityCredited(lp, log_.chainId, amount, shares);
        _drainQueue(log_.chainId);
    }

    function _onWithdrawalRequested(bytes32) internal {}

    function _onWithdrawalReleased(bytes32) internal {}

    function _onWithdrawalFailed(bytes32) internal {}

    /// @dev H11 Queued-expired slice for QueueFlow. Full stale-stage sweep is B-8 / B-5.
    function _onCron() internal {
        uint256 n = _active.length;
        if (n == 0) return;
        uint256 batch = _params.cronSweepBatch;
        uint256 cursor = _sweepCursor;
        for (uint256 i; i < batch && i < n; ++i) {
            bytes32 id = _active[(cursor + i) % n];
            Order storage order = _orders[id];
            if (order.status == OrderStatus.Queued && block.timestamp > order.deadline) {
                _removeFromQueue(id);
                _requestRefund(id, Reason.Expired);
            }
        }
        _sweepCursor = (cursor + batch) % n;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }
}
