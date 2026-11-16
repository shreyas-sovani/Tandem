// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";

/// @notice Six-decimal test stablecoin. Public cooldown faucet and owner mint (PRD §11.7).
/// @dev No pause, blacklist, fee-on-transfer, or admin debit. The owner can only mint.
contract TandemTestUSD is ERC20, ERC20Permit {
    error FaucetCooldown(uint256 availableAt);
    error NotOwner();

    event FaucetClaimed(address indexed to, uint256 amount);

    address public immutable owner;
    uint256 public immutable FAUCET_AMOUNT;
    uint256 public immutable FAUCET_COOLDOWN;

    /// @notice Timestamp of the account's last successful faucet claim. Zero means never claimed.
    mapping(address account => uint256 timestamp) public lastClaim;

    constructor(address owner_, uint256 faucetAmount_, uint256 faucetCooldown_)
        ERC20("Tandem Test USD", "tUSDC")
        ERC20Permit("Tandem Test USD")
    {
        owner = owner_;
        FAUCET_AMOUNT = faucetAmount_;
        FAUCET_COOLDOWN = faucetCooldown_;
    }

    function decimals() public view override returns (uint8) {
        return 6;
    }

    /// @notice Mint `FAUCET_AMOUNT` to the caller. The first claim always succeeds.
    function faucet() external {
        uint256 claimedAt = lastClaim[msg.sender];
        // A zero timestamp means this address has never claimed. Applying the cooldown to that
        // sentinel would reject the first claim while `block.timestamp < FAUCET_COOLDOWN`.
        if (claimedAt != 0) {
            uint256 availableAt = claimedAt + FAUCET_COOLDOWN;
            if (block.timestamp < availableAt) revert FaucetCooldown(availableAt);
        }

        lastClaim[msg.sender] = block.timestamp;
        _mint(msg.sender, FAUCET_AMOUNT);
        emit FaucetClaimed(msg.sender, FAUCET_AMOUNT);
    }

    /// @notice Mint `amount` to `to`. Does not debit any existing holder.
    function mint(address to, uint256 amount) external {
        if (msg.sender != owner) revert NotOwner();
        _mint(to, amount);
    }
}
