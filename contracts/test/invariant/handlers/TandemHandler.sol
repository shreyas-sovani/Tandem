// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {OrderLib} from "../../../src/libraries/OrderLib.sol";
import {TandemSpoke} from "../../../src/spoke/TandemSpoke.sol";
import {MockToken} from "../../harness/mocks/MockToken.sol";
import {
    ChainLedger,
    DestStatus,
    HubParams,
    OrderStatus,
    SourceStatus,
    TandemTypes
} from "../../../src/types/TandemTypes.sol";
import {HubWorld} from "../../HubWorld.sol";

/// @notice Foundry handler for PRD §15.2 `TandemInvariant`.
/// @dev Actions are the only fuzz targets. Ghosts record transitions that finish inside one
///      `pump` step. `checkAll` is the invariant: safety on the dirty state, then heal
///      (poke / reannounce / requestRefund) and require every order terminal plus H-INV-4.
contract TandemHandler is HubWorld {
    uint8 internal constant CODE_DOUBLE_PAY = 1;
    uint8 internal constant CODE_DEST = 2;
    uint8 internal constant CODE_SOURCE = 3;
    uint8 internal constant CODE_RESERVE = 4;
    uint8 internal constant CODE_QUEUED = 5;
    uint8 internal constant CODE_RESERVED_POOL = 6;
    uint8 internal constant CODE_REACT = 7;
    uint8 internal constant CODE_GAS = 8;
    uint8 internal constant CODE_PRICE = 9;
    uint8 internal constant CODE_DEPOSIT = 10;
    uint8 internal constant CODE_CONSERVATION = 11;
    uint8 internal constant CODE_ORDER_ID = 12;
    uint8 internal constant CODE_POKE = 13;

    uint256 internal constant ACTION_STEPS = 6;
    uint256 internal constant HEAL_STEPS = 8;
    uint256 internal constant POKE_RESERVE = 3;

    struct Tracked {
        bytes32 id;
        uint256 src;
        uint256 dst;
        address sender;
        address recipient;
        uint256 amount;
        uint16 maxFeeBps;
        uint64 deadline;
        uint256 nonce;
    }

    struct Dep {
        bytes32 id;
        uint256 chainId;
        uint256 amount;
    }

    error InvariantBroken(uint8 code, bytes32 id, bytes reason);
    error NotTerminal(bytes32 id, uint8 hubStatus, uint8 sourceStatus, uint8 destStatus);
    error HubLedgerMismatch(uint256 chainId, uint256 poolPlusEscrow, uint256 spokeBalance);

    address public carol;
    address[] internal actors;

    Tracked[] internal tracked;
    Dep[] internal deps;

    mapping(bytes32 => bool) public seenOrder;
    mapping(bytes32 => bool) public depositSeen;
    mapping(bytes32 => bool) public wasCredited;
    mapping(bytes32 => uint8) public reserveCount;
    mapping(bytes32 => uint8) public releaseCount;
    mapping(bytes32 => bool) internal wasReserved;
    mapping(bytes32 => DestStatus) internal lastDest;
    mapping(bytes32 => bool) internal destSeen;
    mapping(bytes32 => SourceStatus) internal lastSource;
    mapping(bytes32 => bool) internal sourceSeen;
    mapping(bytes32 => uint8) internal refundsSeen;
    mapping(bytes32 => uint8) internal lastPokeCount;
    mapping(bytes32 => bool) internal pokeSeen;
    mapping(uint256 => uint256) internal expectedSpoke;
    mapping(address => uint256) internal lastLpShares;

    bool internal ready;
    bool internal priceReady;
    bool internal sharesReady;
    uint256 internal lastAssets;
    uint256 internal lastShares;

    bool public broken;
    uint8 public brokenCode;
    bytes32 public brokenId;
    bool public reactFailed;
    bytes public lastReactError;

    function setUp() public override {
        super.setUp();
        carol = makeAddr("carol");
        vm.label(carol, "carol");
        actors.push(alice);
        actors.push(bob);
        actors.push(carol);

        if (baseDepositId != bytes32(0)) {
            deps.push(Dep(baseDepositId, BASE_SEPOLIA, SEED));
            depositSeen[baseDepositId] = true;
        }
        if (uniDepositId != bytes32(0)) {
            deps.push(Dep(uniDepositId, UNI_SEPOLIA, SEED));
            depositSeen[uniDepositId] = true;
        }

        expectedSpoke[BASE_SEPOLIA] = baseToken.balanceOf(address(spokeBase));
        expectedSpoke[UNI_SEPOLIA] = uniToken.balanceOf(address(spokeUni));
        ready = true;
        _syncGhosts();
        if (broken || reactFailed) revert InvariantBroken(brokenCode, brokenId, lastReactError);
        maxSteps = 8;
    }

    function act_bridge(uint256 routeSeed, uint256 amountSeed, uint256 feeSeed, uint256 policySeed)
        external
    {
        _openOrder(routeSeed, amountSeed, feeSeed);
        if (routeSeed % 5 == 0) {
            _openOrder(routeSeed >> 3, amountSeed >> 1, feeSeed >> 1);
        }
        _pumpRandom(policySeed);
    }

    function act_addLiquidity(uint256 amountSeed, uint256 chainSeed, uint256 policySeed) external {
        uint256 chainId = chainSeed % 2 == 0 ? BASE_SEPOLIA : UNI_SEPOLIA;
        address lp =
            chainSeed % 5 == 0 ? _actor(chainSeed) : (chainId == BASE_SEPOLIA ? lpBase : lpUni);
        uint256 amount = bound(amountSeed, 1e6, 50e6);
        bytes32 id = lpDeposit(chainId, lp, amount);
        if (depositSeen[id]) {
            _fail(CODE_DEPOSIT, id);
        } else {
            depositSeen[id] = true;
            deps.push(Dep(id, chainId, amount));
            expectedSpoke[chainId] += amount;
        }
        _pumpRandom(policySeed);
    }

    function act_reannounceDeposit(uint256 indexSeed, uint256 policySeed) external {
        if (deps.length == 0) return;
        Dep memory dep = deps[indexSeed % deps.length];
        onChain(dep.chainId);
        try _spoke(dep.chainId).reannounceDeposit(dep.id) {} catch {}
        _pumpRandom(policySeed);
    }

    function act_requestRefund(uint256 indexSeed, uint256 timeSeed, uint256 policySeed) external {
        if (tracked.length == 0) return;
        Tracked memory order = tracked[indexSeed % tracked.length];
        (address sender, uint8 pokes, SourceStatus status, uint64 deadline,, uint64 lastPoke) =
            _spoke(order.src).sourceOrders(order.id);
        if (status != SourceStatus.Open || pokes >= POKE_RESERVE) return;
        if (block.timestamp <= deadline) {
            if (timeSeed % 2 == 0) warp(uint256(deadline) + 1);
            else return;
        }
        if (block.timestamp < uint256(lastPoke) + 30) warp(uint256(lastPoke) + 30);
        onChain(order.src);
        vm.prank(sender);
        try _spoke(order.src).requestRefund(order.id) {} catch {}
        _pumpRandom(policySeed);
    }

    function act_poke(uint256 indexSeed, uint256 timeSeed, uint256 policySeed) external {
        if (tracked.length == 0) return;
        Tracked memory order = tracked[indexSeed % tracked.length];
        (address sender, uint8 pokes, SourceStatus status,,, uint64 lastPoke) =
            _spoke(order.src).sourceOrders(order.id);
        if (status != SourceStatus.Open && status != SourceStatus.Refunded) return;
        if (pokes >= POKE_RESERVE) return;
        if (block.timestamp < uint256(lastPoke) + 30) {
            if (timeSeed % 2 == 0) warp(uint256(lastPoke) + 30);
            else return;
        }
        onChain(order.src);
        vm.prank(sender);
        try _spoke(order.src).poke(order.id) {} catch {}
        _pumpRandom(policySeed);
    }

    function act_warp(uint256 timeSeed) external {
        warp(block.timestamp + bound(timeSeed, 1, 2 days));
    }

    function act_pump(uint256 policySeed) external {
        _pumpRandom(policySeed);
    }

    /// @dev User-level heal: flush pending mail, then poke, reannounce, and requestRefund.
    function act_heal(uint256) external {
        _recover();
    }

    /// @notice Continuous invariants, then heal, then H-INV-4 and terminal orders.
    function checkAll() external {
        _syncGhosts();
        if (broken || reactFailed) revert InvariantBroken(brokenCode, brokenId, lastReactError);
        _recover();
        _syncGhosts();
        if (broken || reactFailed) revert InvariantBroken(brokenCode, brokenId, lastReactError);
        _assertTerminal();
        _assertH4();
    }

    function _openOrder(uint256 routeSeed, uint256 amountSeed, uint256 feeSeed) internal {
        uint256 src = routeSeed % 2 == 0 ? BASE_SEPOLIA : UNI_SEPOLIA;
        _commitOpen(
            src,
            src == BASE_SEPOLIA ? UNI_SEPOLIA : BASE_SEPOLIA,
            _actor(routeSeed >> 8),
            _actor(routeSeed >> 16),
            _amount(routeSeed, amountSeed),
            feeSeed % 2 == 0 ? uint16(100) : uint16(feeSeed % 10_001),
            uint64(block.timestamp + 120 + (feeSeed % 1 days))
        );
    }

    function _commitOpen(
        uint256 src,
        uint256 dst,
        address sender,
        address recipient,
        uint256 amount,
        uint16 maxFee,
        uint64 deadline
    ) internal {
        uint256 nonce = _spoke(src).senderNonce(sender);
        bytes32 id = userBridge(src, sender, dst, recipient, amount, maxFee, deadline);
        if (
            id
                    != _expectedId(
                        src,
                        address(_spoke(src)),
                        sender,
                        nonce,
                        recipient,
                        dst,
                        amount,
                        maxFee,
                        deadline
                    ) || seenOrder[id]
        ) {
            _fail(CODE_ORDER_ID, id);
        }
        if (seenOrder[id]) return;
        seenOrder[id] = true;
        tracked.push(
            Tracked({
                id: id,
                src: src,
                dst: dst,
                sender: sender,
                recipient: recipient,
                amount: amount,
                maxFeeBps: maxFee,
                deadline: deadline,
                nonce: nonce
            })
        );
        expectedSpoke[src] += amount;
    }

    function _expectedId(
        uint256 src,
        address spoke,
        address sender,
        uint256 nonce,
        address recipient,
        uint256 dst,
        uint256 amount,
        uint16 maxFee,
        uint64 deadline
    ) internal pure returns (bytes32) {
        return OrderLib.orderId(src, spoke, sender, nonce, recipient, dst, amount, maxFee, deadline);
    }

    function _amount(uint256 routeSeed, uint256 amountSeed) internal view returns (uint256) {
        HubParams memory params_ = tandemHub.params();
        uint256 tier = routeSeed % 3;
        if (tier == 0) return bound(amountSeed, params_.minOrder, params_.instantCap);
        if (tier == 1) {
            return bound(amountSeed, uint256(params_.instantCap) + 1, params_.maxOrder);
        }
        return bound(amountSeed, params_.minOrder, params_.maxOrder);
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function _pumpRandom(uint256 seed) internal {
        (DeliveryPolicy memory events, DeliveryPolicy memory callbacks) = _policies(seed);
        _pumpObserved(events, callbacks, ACTION_STEPS);
        _clearDrops();
    }

    function _policies(uint256 seed)
        internal
        returns (DeliveryPolicy memory events, DeliveryPolicy memory callbacks)
    {
        events = _policy(seed);
        callbacks = _policy(seed >> 128);
        if (events.mode == Mode.Drop || callbacks.mode == Mode.Drop) _armDrops(seed);
        else _clearDrops();
    }

    function _policy(uint256 seed) internal pure returns (DeliveryPolicy memory policy) {
        uint256 kind = seed % 5;
        if (kind == 0) return fifo();
        if (kind == 1) return shuffle(seed);
        if (kind == 2) return duplicate(1 + (seed % 4000), seed);
        if (kind == 3) return drop();
        return delay(1);
    }

    function _armDrops(uint256 seed) internal {
        dropFill = seed & 1 == 1;
        dropSettle = seed & 2 == 2;
        dropRefund = seed & 4 == 4;
        dropConfirm = seed & 8 == 8;
        dropVoid = seed & 16 == 16;
        dropOrderOpened = seed & 32 == 32;
        dropOrderFilled = seed & 64 == 64;
        dropOrderRefunded = seed & 128 == 128;
        dropOrderVoided = seed & 256 == 256;
        dropFillRejected = seed & 512 == 512;
        if (
            !dropFill && !dropSettle && !dropRefund && !dropConfirm && !dropVoid && !dropOrderOpened
                && !dropOrderFilled && !dropOrderRefunded && !dropOrderVoided && !dropFillRejected
        ) {
            dropFill = true;
        }
    }

    function _clearDrops() internal {
        dropFill = false;
        dropSettle = false;
        dropRefund = false;
        dropConfirm = false;
        dropVoid = false;
        dropOrderOpened = false;
        dropOrderFilled = false;
        dropOrderRefunded = false;
        dropOrderVoided = false;
        dropFillRejected = false;
    }

    function _pumpObserved(
        DeliveryPolicy memory events,
        DeliveryPolicy memory callbacks,
        uint256 steps
    ) internal {
        uint256 previous = maxSteps;
        maxSteps = 1;
        for (uint256 i; i < steps; ++i) {
            try this.pump(events, callbacks) {}
            catch (bytes memory reason) {
                reactFailed = true;
                lastReactError = reason;
                broken = true;
                brokenCode = _reactCode(reason);
                brokenId = bytes32(uint256(i));
                break;
            }
            _syncGhosts();
            if (!_hasPending()) break;
        }
        maxSteps = previous;
        _syncGhosts();
    }

    function _reactCode(bytes memory reason) internal pure returns (uint8) {
        if (reason.length < 4) return CODE_REACT;
        bytes4 selector;
        assembly ("memory-safe") {
            selector := mload(add(reason, 32))
        }
        if (selector == ReactGasExceeded.selector) return CODE_GAS;
        return CODE_REACT;
    }

    function _recover() internal {
        _clearDrops();
        if (_hasPending()) _pumpObserved(fifo(), fifo(), HEAL_STEPS);
        if (_allGood()) return;

        warp(block.timestamp + 31);
        _reannounceUncredited();
        _nudgeAll(false);
        _pumpObserved(fifo(), fifo(), HEAL_STEPS);
        if (_allGood()) return;

        uint256 horizon = block.timestamp;
        uint256 n = tracked.length;
        for (uint256 i; i < n; ++i) {
            uint256 due = uint256(tracked[i].deadline) + 1;
            if (due > horizon) horizon = due;
        }
        if (horizon > block.timestamp) warp(horizon);

        for (uint256 round; round < 4; ++round) {
            warp(block.timestamp + 31);
            _reannounceUncredited();
            _nudgeAll(true);
            _pumpObserved(fifo(), fifo(), HEAL_STEPS);
            if (_allGood()) return;
        }
    }

    function _reannounceUncredited() internal {
        uint256 n = deps.length;
        for (uint256 i; i < n; ++i) {
            if (tandemHub.depositCredited(deps[i].id)) continue;
            onChain(deps[i].chainId);
            try _spoke(deps[i].chainId).reannounceDeposit(deps[i].id) {} catch {}
        }
    }

    function _nudgeAll(bool afterDeadline) internal {
        uint256 n = tracked.length;
        for (uint256 i; i < n; ++i) {
            if (_needsNudge(tracked[i])) _nudge(tracked[i], afterDeadline);
        }
    }

    function _nudge(Tracked memory order, bool afterDeadline) internal {
        TandemSpoke spoke = _spoke(order.src);
        (address sender, uint8 pokes, SourceStatus status, uint64 deadline,, uint64 lastPoke) =
            spoke.sourceOrders(order.id);
        if (status != SourceStatus.Open && status != SourceStatus.Refunded) return;
        if (pokes >= TandemTypes.MAX_POKES) return;
        if (block.timestamp < uint256(lastPoke) + spoke.pokeCooldown()) return;

        OrderStatus hubStatus = tandemHub.getOrder(order.id).status;
        bool refund = afterDeadline && hubStatus != OrderStatus.Filled
            && status == SourceStatus.Open && block.timestamp > deadline;
        if (hubStatus == OrderStatus.None && !refund) return;

        onChain(order.src);
        vm.prank(sender == address(0) ? order.sender : sender);
        if (refund) {
            try spoke.requestRefund(order.id) {} catch {}
        } else {
            try spoke.poke(order.id) {} catch {}
        }
    }

    function _allGood() internal view returns (bool) {
        if (_hasPending() || !_h4Holds() || tandemHub.activeOrderCount() != 0) return false;
        uint256 n = tracked.length;
        for (uint256 i; i < n; ++i) {
            if (!_orderDone(tracked[i])) return false;
        }
        return true;
    }

    function _orderDone(Tracked memory order) internal view returns (bool) {
        OrderStatus hubStatus = tandemHub.getOrder(order.id).status;
        (,, SourceStatus source,,,) = _spoke(order.src).sourceOrders(order.id);
        if (hubStatus == OrderStatus.Filled) return source == SourceStatus.Settled;
        if (hubStatus == OrderStatus.Refunded) return source == SourceStatus.Refunded;
        if (hubStatus == OrderStatus.Orphaned) return true;
        return false;
    }

    function _needsNudge(Tracked memory order) internal view returns (bool) {
        return !_orderDone(order);
    }

    function _assertTerminal() internal view {
        uint256 n = tracked.length;
        for (uint256 i; i < n; ++i) {
            Tracked memory order = tracked[i];
            OrderStatus hubStatus = tandemHub.getOrder(order.id).status;
            (,, SourceStatus source,,,) = _spoke(order.src).sourceOrders(order.id);
            (DestStatus dest,) = _spoke(order.dst).destFills(order.id);
            if (!_orderDone(order)) {
                revert NotTerminal(order.id, uint8(hubStatus), uint8(source), uint8(dest));
            }
        }
        uint256 active = tandemHub.activeOrderCount();
        if (active != 0) {
            bytes32 id = tandemHub.activeOrders(0, 1)[0];
            revert NotTerminal(id, uint8(tandemHub.getOrder(id).status), 0, 0);
        }
    }

    function _assertH4() internal view {
        _assertChain(BASE_SEPOLIA, baseToken.balanceOf(address(spokeBase)));
        _assertChain(UNI_SEPOLIA, uniToken.balanceOf(address(spokeUni)));
    }

    function _assertChain(uint256 chainId, uint256 spokeBalance) internal view {
        ChainLedger memory ledger = tandemHub.chainLedger(chainId);
        uint256 expected = ledger.poolBalance + ledger.escrow;
        if (expected != spokeBalance) revert HubLedgerMismatch(chainId, expected, spokeBalance);
    }

    function _h4Holds() internal view returns (bool) {
        ChainLedger memory base = tandemHub.chainLedger(BASE_SEPOLIA);
        ChainLedger memory uni = tandemHub.chainLedger(UNI_SEPOLIA);
        return base.poolBalance + base.escrow == baseToken.balanceOf(address(spokeBase))
            && uni.poolBalance + uni.escrow == uniToken.balanceOf(address(spokeUni));
    }

    function _syncGhosts() internal {
        if (!ready) return;
        uint256 n = tracked.length;
        for (uint256 i; i < n; ++i) {
            _syncOrder(tracked[i]);
        }
        _syncDeposits();
        _syncPriceAndShares();
        _syncLedgers();
        _syncBalances();
    }

    function _syncOrder(Tracked memory order) internal {
        TandemSpoke dstSpoke = _spoke(order.dst);
        (, uint8 pokeCount, SourceStatus source,, uint128 srcAmount,) =
            _spoke(order.src).sourceOrders(order.id);
        (DestStatus dest, uint128 amountOut) = dstSpoke.destFills(order.id);
        OrderStatus hubStatus = tandemHub.getOrder(order.id).status;
        bool active = tandemHub.getOrder(order.id).reservationActive;
        uint8 attempts = tandemHub.getOrder(order.id).attempts;

        if (dest == DestStatus.Filled && source == SourceStatus.Refunded) {
            _fail(CODE_DOUBLE_PAY, order.id);
        }
        if (hubStatus == OrderStatus.Refunded && dest == DestStatus.Filled) {
            _fail(CODE_DOUBLE_PAY, order.id);
        }
        if (hubStatus == OrderStatus.Filled && source == SourceStatus.Refunded) {
            _fail(CODE_DOUBLE_PAY, order.id);
        }

        if (destSeen[order.id]) {
            DestStatus prev = lastDest[order.id];
            if ((prev == DestStatus.Filled || prev == DestStatus.Voided) && dest != prev) {
                _fail(CODE_DEST, order.id);
            }
        }
        if (!destSeen[order.id] || lastDest[order.id] != DestStatus.Filled) {
            if (dest == DestStatus.Filled && lastDest[order.id] != DestStatus.Filled) {
                if (expectedSpoke[order.dst] < amountOut) _fail(CODE_CONSERVATION, order.id);
                else expectedSpoke[order.dst] -= amountOut;
            }
        }
        lastDest[order.id] = dest;
        destSeen[order.id] = true;

        if (sourceSeen[order.id]) {
            SourceStatus prevSource = lastSource[order.id];
            if (prevSource == SourceStatus.Settled && source != SourceStatus.Settled) {
                _fail(CODE_SOURCE, order.id);
            }
            if (prevSource == SourceStatus.Refunded && source != SourceStatus.Refunded) {
                _fail(CODE_SOURCE, order.id);
            }
        }
        if (source == SourceStatus.Refunded && lastSource[order.id] != SourceStatus.Refunded) {
            if (refundsSeen[order.id] != 0) _fail(CODE_SOURCE, order.id);
            refundsSeen[order.id] = 1;
            if (expectedSpoke[order.src] < srcAmount) _fail(CODE_CONSERVATION, order.id);
            else expectedSpoke[order.src] -= srcAmount;
        }
        if (
            (source == SourceStatus.Settled && lastSource[order.id] == SourceStatus.Refunded)
                || (source == SourceStatus.Refunded && lastSource[order.id] == SourceStatus.Settled)
        ) {
            _fail(CODE_SOURCE, order.id);
        }
        lastSource[order.id] = source;
        sourceSeen[order.id] = true;

        if (pokeSeen[order.id] && pokeCount < lastPokeCount[order.id]) _fail(CODE_POKE, order.id);
        if (pokeCount > TandemTypes.MAX_POKES) _fail(CODE_POKE, order.id);
        lastPokeCount[order.id] = pokeCount;
        pokeSeen[order.id] = true;

        if (active && !wasReserved[order.id]) {
            if (reserveCount[order.id] != 0) _fail(CODE_RESERVE, order.id);
            reserveCount[order.id] = 1;
        }
        if (!active && wasReserved[order.id]) {
            if (releaseCount[order.id] != 0) _fail(CODE_RESERVE, order.id);
            releaseCount[order.id] = 1;
        }
        wasReserved[order.id] = active;
        if (hubStatus == OrderStatus.Queued && (attempts != 0 || active)) {
            _fail(CODE_QUEUED, order.id);
        }
        if (active && attempts == 0) _fail(CODE_RESERVE, order.id);
        if (
            hubStatus == OrderStatus.Filled
                && (reserveCount[order.id] != 1 || releaseCount[order.id] != 1 || active)
        ) {
            _fail(CODE_RESERVE, order.id);
        }
        if (
            (hubStatus == OrderStatus.Refunded
                    || hubStatus == OrderStatus.Orphaned
                    || hubStatus == OrderStatus.Filled)
                && reserveCount[order.id] != releaseCount[order.id]
        ) {
            _fail(CODE_RESERVE, order.id);
        }
    }

    function _syncDeposits() internal {
        uint256 n = deps.length;
        for (uint256 i; i < n; ++i) {
            bytes32 id = deps[i].id;
            bool credited = tandemHub.depositCredited(id);
            if (credited && !wasCredited[id]) wasCredited[id] = true;
            else if (!credited && wasCredited[id]) _fail(CODE_DEPOSIT, id);
        }
    }

    function _syncPriceAndShares() internal {
        uint256 assets = tandemHub.totalAssets();
        uint256 shares = tandemHub.totalShares();
        // ShareMath prices with a 1-asset virtual offset, so the raw `totalAssets/totalShares`
        // ratio can fall by less than one wei when a deposit is minted. The offset price is
        // what existing LPs hold, and it reduces to `assets` not falling when shares are unchanged
        // (H-INV-7: fees do not decrease the price).
        if (priceReady && shares > 0 && lastShares > 0) {
            uint256 next = (assets + 1) * (lastShares + 1e6);
            uint256 prev = (lastAssets + 1) * (shares + 1e6);
            if (next < prev) _fail(CODE_PRICE, bytes32(0));
        }
        if (sharesReady && shares < lastShares) _fail(CODE_DEPOSIT, bytes32(uint256(shares)));
        _checkLp(lpBase);
        _checkLp(lpUni);
        uint256 n = actors.length;
        for (uint256 i; i < n; ++i) {
            _checkLp(actors[i]);
        }
        lastAssets = assets;
        lastShares = shares;
        priceReady = shares > 0;
        sharesReady = true;
        lastLpShares[lpBase] = tandemHub.sharesOf(lpBase);
        lastLpShares[lpUni] = tandemHub.sharesOf(lpUni);
        for (uint256 i; i < n; ++i) {
            lastLpShares[actors[i]] = tandemHub.sharesOf(actors[i]);
        }
    }

    function _checkLp(address lp) internal {
        if (!sharesReady) return;
        if (tandemHub.sharesOf(lp) < lastLpShares[lp]) {
            _fail(CODE_DEPOSIT, bytes32(uint256(uint160(lp))));
        }
    }

    function _syncLedgers() internal {
        _checkReserved(BASE_SEPOLIA);
        _checkReserved(UNI_SEPOLIA);
    }

    function _checkReserved(uint256 chainId) internal {
        ChainLedger memory ledger = tandemHub.chainLedger(chainId);
        if (ledger.reserved > ledger.poolBalance) {
            _fail(CODE_RESERVED_POOL, bytes32(chainId));
        }
    }

    function _syncBalances() internal {
        if (baseToken.balanceOf(address(spokeBase)) != expectedSpoke[BASE_SEPOLIA]) {
            _fail(CODE_CONSERVATION, bytes32(uint256(BASE_SEPOLIA)));
        }
        if (uniToken.balanceOf(address(spokeUni)) != expectedSpoke[UNI_SEPOLIA]) {
            _fail(CODE_CONSERVATION, bytes32(uint256(UNI_SEPOLIA)));
        }
        if (baseToken.totalSupply() != _sum(baseToken)) {
            _fail(CODE_CONSERVATION, bytes32(uint256(1)));
        }
        if (uniToken.totalSupply() != _sum(uniToken)) {
            _fail(CODE_CONSERVATION, bytes32(uint256(2)));
        }
    }

    function _sum(MockToken token) internal view returns (uint256 total) {
        uint256 n = actors.length;
        for (uint256 i; i < n; ++i) {
            total += token.balanceOf(actors[i]);
        }
        total += token.balanceOf(lpBase);
        total += token.balanceOf(lpUni);
        total += token.balanceOf(address(spokeBase));
        total += token.balanceOf(address(spokeUni));
        total += token.balanceOf(address(this));
    }

    function _fail(uint8 code, bytes32 id) internal {
        if (broken) return;
        broken = true;
        brokenCode = code;
        brokenId = id;
    }
}
