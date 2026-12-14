// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title IERC7535
 * @dev ERC-4626 vault interface with payable deposit and mint for a native asset.
 * See https://eips.ethereum.org/EIPS/eip-7535
 * Selectors match {IERC4626}. `payable` is not part of a selector.
 */
interface IERC7535 is IERC20 {
    event Deposit(address indexed sender, address indexed owner, uint256 assets, uint256 shares);

    event Withdraw(
        address indexed sender, address indexed receiver, address indexed owner, uint256 assets, uint256 shares
    );

    /// @dev ERC-7528 native-asset sentinel. Must not revert.
    function asset() external view returns (address assetTokenAddress);

    /// @dev ETH held by the vault, excluding `msg.value` of the current call. Must not revert.
    function totalAssets() external view returns (uint256 totalManagedAssets);

    function convertToShares(uint256 assets) external view returns (uint256 shares);

    function convertToAssets(uint256 shares) external view returns (uint256 assets);

    function maxDeposit(address receiver) external view returns (uint256 maxAssets);

    function previewDeposit(uint256 assets) external view returns (uint256 shares);

    /// @dev `msg.value` must equal `assets`. Emits {Deposit}.
    function deposit(uint256 assets, address receiver) external payable returns (uint256 shares);

    function maxMint(address receiver) external view returns (uint256 maxShares);

    function previewMint(uint256 shares) external view returns (uint256 assets);

    /// @dev `msg.value` must be at least the assets required. Surplus is refunded. Emits {Deposit}.
    function mint(uint256 shares, address receiver) external payable returns (uint256 assets);

    function maxWithdraw(address owner) external view returns (uint256 maxAssets);

    function previewWithdraw(uint256 assets) external view returns (uint256 shares);

    function withdraw(uint256 assets, address receiver, address owner) external returns (uint256 shares);

    function maxRedeem(address owner) external view returns (uint256 maxShares);

    function previewRedeem(uint256 shares) external view returns (uint256 assets);

    function redeem(uint256 shares, address receiver, address owner) external returns (uint256 assets);
}
