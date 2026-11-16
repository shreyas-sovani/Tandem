// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";

/// @notice Test stand-in for a destination-chain callback proxy.
/// @dev `deliver` copies the payload, writes `abi.encode(requester)` over bytes [4:36], and
///      calls the recipient with `gasLimit - overhead` (default 130_000). A reverting call
///      emits `CallbackFailure` and returns. An in-debt recipient reverts `InDebt` with no
///      event (threat X8). If `gasLimit <= overhead`, or the transaction cannot forward the
///      full stipend, `deliver` reverts `InsufficientGas` and does not emit.
///      Debt is test-controlled via `setDebt`. This mock does not charge the recipient.
contract MockCallbackProxy is IPayable {
    /// @notice Default delivery overhead, matching the testnet proxy floor used by the PRD.
    uint256 public constant DEFAULT_OVERHEAD = 130_000;

    /// @notice `keccak256("CallbackFailure(address,bytes)")`.
    bytes32 public constant CALLBACK_FAILURE_TOPIC =
        0xc8313f695443128e273f1edfcec40b94b7deea8dfbeafd0043290d6601d999db;

    /// @dev Warm zero-value `CALL` costs 100, and EIP-150 forwards the full request only when
    ///      it is strictly under the 63/64 cap. This margin covers that base cost plus the
    ///      opcodes between the `gasleft()` snapshot and `CALL`, so a passing check still
    ///      hands the child the entire `gasLimit - overhead` stipend.
    uint256 private constant _FORWARD_MARGIN = 10_000;

    /// @notice One callback to deliver. Field order matches `OmniMockSystem.Callback`.
    struct Callback {
        address requester;
        ISystemContract.CallbackVersion version;
        uint256 chainId;
        address recipient;
        uint64 gasLimit;
        bytes payload;
    }

    /// @notice Recipient still owes the proxy, so the callback is not delivered.
    error InDebt(address contract_, uint256 debt_);

    /// @notice `remaining_` gas cannot cover `required_` for this delivery.
    error InsufficientGas(uint256 remaining_, uint256 required_);

    /// @notice Callback target has no code.
    error NotAContract(address target_);

    /// @notice Payload has no 32-byte argument slot at bytes [4:36].
    error PayloadTooShort(uint256 length);

    /// @notice Emitted only when the recipient call returns failure. Delivery itself succeeds.
    event CallbackFailure(address indexed target, bytes payload);

    /// @notice Gas subtracted from `gasLimit` before the recipient call.
    uint256 public overhead = DEFAULT_OVERHEAD;

    mapping(address account => uint256 amount) internal _debt;
    mapping(address account => uint256 amount) internal _reserves;

    /// @inheritdoc IPayable
    function debt(address account) external view override returns (uint256) {
        return _debt[account];
    }

    /// @notice Prepaid balance for `account`. Payments reduce debt before crediting reserves.
    function reserves(address account) external view returns (uint256) {
        return _reserves[account];
    }

    /// @notice Test hook. Any non-zero amount makes `account` in debt.
    function setDebt(address account, uint256 amount) external {
        _debt[account] = amount;
    }

    /// @notice Replace the gas overhead subtracted from each callback's `gasLimit`.
    function setOverhead(uint256 overhead_) external {
        overhead = overhead_;
    }

    /// @inheritdoc IPayable
    receive() external payable override {
        _deposit(msg.sender, msg.value);
    }

    /// @notice Credit `account`'s debt, then reserves, by `msg.value`.
    function depositTo(address account) external payable {
        _deposit(account, msg.value);
    }

    /// @notice Deliver `cb` to its recipient with the requester written into the first argument.
    function deliver(Callback calldata cb) external {
        uint256 owed = _debt[cb.recipient];
        if (owed > 0) revert InDebt(cb.recipient, owed);
        if (cb.recipient.code.length == 0) revert NotAContract(cb.recipient);

        uint256 limit = uint256(cb.gasLimit);
        uint256 cost = overhead;
        if (limit <= cost) revert InsufficientGas(limit, cost);

        // Copy out of calldata, then patch the copy. Calldata cannot be written in place.
        bytes memory payload = cb.payload;
        _injectRequester(payload, cb.requester);

        uint256 forwarded = limit - cost;
        uint256 gasLeft = gasleft();
        if (gasLeft <= _FORWARD_MARGIN) revert InsufficientGas(gasLeft, forwarded);
        uint256 afterMargin = gasLeft - _FORWARD_MARGIN;
        uint256 maxChild = afterMargin - afterMargin / 64;
        if (maxChild <= forwarded) revert InsufficientGas(gasLeft, forwarded);

        address recipient = cb.recipient;
        bool ok;
        assembly ("memory-safe") {
            ok := call(forwarded, recipient, 0, add(payload, 0x20), mload(payload), 0, 0)
        }
        if (!ok) emit CallbackFailure(recipient, payload);
    }

    /// @dev Overwrites payload bytes [4:36] with `abi.encode(requester)`.
    function _injectRequester(bytes memory payload, address requester) internal pure {
        if (payload.length < 36) revert PayloadTooShort(payload.length);
        bytes memory encoded = abi.encode(requester);
        assembly {
            mstore(add(payload, 36), mload(add(encoded, 0x20)))
        }
    }

    function _deposit(address account, uint256 amount) internal {
        if (amount == 0) return;
        uint256 owed = _debt[account];
        if (amount < owed) {
            _debt[account] = owed - amount;
            return;
        }
        _debt[account] = 0;
        _reserves[account] += amount - owed;
    }
}
