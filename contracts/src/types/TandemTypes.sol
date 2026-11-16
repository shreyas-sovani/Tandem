// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

library TandemTypes {
    uint256 internal constant LASNA_CHAIN_ID = 5318007;
    address internal constant CRON_SOURCE = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON100_TOPIC_0 =
        0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint16 internal constant BPS = 10_000;
    bytes32 internal constant ORDER_TYPEHASH_V1 = keccak256(
        "TandemOrderV1(uint256 srcChainId,address srcSpoke,address sender,uint256 senderNonce,address recipient,uint256 dstChainId,uint256 amount,uint16 maxFeeBps,uint64 deadline)"
    );
    uint8 internal constant MAX_POKES = 8;
    uint8 internal constant MAX_CHAINS = 4;
}

enum OrderStatus {
    None,
    AwaitingConfirm,
    Queued,
    FillPending,
    Filled,
    VoidPending,
    RefundPending,
    Refunded,
    Orphaned
}

enum Tier {
    Instant,
    Verified
}

enum Reason {
    None,
    InvalidRoute,
    AmountOutOfBounds,
    DeadlineTooSoon,
    FeeTooHigh,
    Expired,
    HubPaused,
    UserRequested,
    TransferFailed,
    ConfirmFailed,
    InsufficientLiquidity
}

enum SourceStatus {
    None,
    Open,
    Refunded,
    Settled
}

enum DestStatus {
    None,
    Filled,
    Voided
}

enum AckStatus {
    None,
    AlreadyFilled,
    AlreadyVoided
}

struct HubParams {
    uint128 minOrder;
    uint128 maxOrder;
    uint128 instantCap;
    uint128 flatFee;
    uint16 baseFeeBps;
    uint16 imbalanceSlopeBps;
    uint16 rebateBps;
    uint16 minFeeBps;
    uint16 maxFeeBpsCap;
    uint32 minDeadlineBuffer;
    uint32 retryAfter;
    uint8 maxDrainPerReact;
    uint8 cronSweepBatch;
    uint64 gasFill;
    uint64 gasVoid;
    uint64 gasConfirm;
    uint64 gasRefund;
    uint64 gasRelease;
    uint64 gasSettle;
}

struct ChainLedger {
    address spoke;
    bool active;
    bool paused;
    uint16 weightBps;
    uint256 poolBalance;
    uint256 reserved;
    uint256 escrow;
    uint256 lastObservedBalance;
    uint64 lastObservedBlock;
    uint32 lastObservedLogIndex;
}

struct Order {
    uint64 srcChainId;
    uint64 dstChainId;
    OrderStatus status;
    Tier tier;
    uint8 attempts;
    Reason reason;
    bool reservationActive;
    bool unescrowed;
    uint16 maxFeeBps;
    uint16 feeBps;
    address sender;
    address recipient;
    uint128 amount;
    uint128 amountOut;
    uint64 deadline;
    uint64 openedAtMs;
    uint64 filledAtMs;
    uint64 acceptedAt;
    uint64 lastActionAt;
    uint64 completedAt;
    uint256 openTxHash;
    uint256 fillTxHash;
    uint256 refundTxHash;
}

struct Quote {
    uint16 feeBps;
    uint256 fee;
    uint256 amountOut;
    Tier tier;
    bool fillableNow;
    uint256 queueLength;
    uint256 destinationAvailable;
}
