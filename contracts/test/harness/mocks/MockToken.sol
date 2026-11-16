// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Test-only ERC-20. Never deploy.
/// @dev `transfer` and `transferFrom` share `transferMode`. Success moves balances.
///      ReturnFalse returns ABI-encoded `false` (not empty returndata) and does not
///      move balances or allowances. Revert raises `MockTransferReverted` before any
///      write, so the error bubbles to a caller that does not catch it.
contract MockToken is IERC20 {
    enum TransferMode {
        Success,
        ReturnFalse,
        Revert
    }

    error MockTransferReverted();
    error InsufficientBalance();
    error InsufficientAllowance();
    error ZeroAddress();

    uint256 private _totalSupply;
    mapping(address account => uint256) private _balances;
    mapping(address owner => mapping(address spender => uint256)) private _allowances;

    TransferMode public transferMode;

    function name() external pure returns (string memory) {
        return "Mock USD";
    }

    function symbol() external pure returns (string memory) {
        return "mUSD";
    }

    function decimals() external pure returns (uint8) {
        return 6;
    }

    function setTransferMode(TransferMode mode) external {
        transferMode = mode;
    }

    function mint(address to, uint256 amount) public {
        if (to == address(0)) revert ZeroAddress();
        _totalSupply += amount;
        _balances[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    function totalSupply() external view override returns (uint256) {
        return _totalSupply;
    }

    function balanceOf(address account) external view override returns (uint256) {
        return _balances[account];
    }

    function allowance(address owner, address spender) external view override returns (uint256) {
        return _allowances[owner][spender];
    }

    function approve(address spender, uint256 value) external override returns (bool) {
        if (spender == address(0)) revert ZeroAddress();
        _allowances[msg.sender][spender] = value;
        emit Approval(msg.sender, spender, value);
        return true;
    }

    function transfer(address to, uint256 value) external override returns (bool) {
        if (_blocked()) return false;
        _move(msg.sender, to, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value)
        external
        override
        returns (bool)
    {
        if (_blocked()) return false;
        _spend(from, msg.sender, value);
        _move(from, to, value);
        return true;
    }

    function _blocked() internal view returns (bool returnFalse) {
        if (transferMode == TransferMode.Revert) revert MockTransferReverted();
        return transferMode == TransferMode.ReturnFalse;
    }

    function _move(address from, address to, uint256 value) internal {
        if (from == address(0) || to == address(0)) revert ZeroAddress();
        uint256 fromBal = _balances[from];
        if (fromBal < value) revert InsufficientBalance();
        unchecked {
            _balances[from] = fromBal - value;
        }
        _balances[to] += value;
        emit Transfer(from, to, value);
    }

    function _spend(address owner, address spender, uint256 value) internal {
        uint256 current = _allowances[owner][spender];
        if (current == type(uint256).max) return;
        if (current < value) revert InsufficientAllowance();
        unchecked {
            _allowances[owner][spender] = current - value;
        }
    }
}
