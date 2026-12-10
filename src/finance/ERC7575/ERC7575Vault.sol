// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ERC165} from "@openzeppelin/contracts/utils/introspection/ERC165.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC4626} from "../ERC4626/IERC4626.sol";
import {IERC7575Vault} from "./IERC7575.sol";
import {ERC7575Share} from "./ERC7575Share.sol";

/**
 * @title ERC7575Vault
 * @dev Single-asset ERC-7575 vault entry point (not an ERC-20). Mints and burns on a separate
 * {ERC7575Share}. Call {ERC7575Share.setVault} after deployment before accepting deposits.
 * {maxMint} returns `type(uint256).max` when {maxDeposit} is uncapped, so a non-zero
 * {_decimalsOffset} cannot overflow the conversion and revert the view.
 */
contract ERC7575Vault is ReentrancyGuard, ERC165, IERC7575Vault {
    using Math for uint256;
    using SafeERC20 for IERC20;

    error ERC7575ZeroShares();
    error ERC7575ZeroAssets();
    error ERC7575ExceededMaxWithdraw(address owner, uint256 assets, uint256 maxAssets);
    error ERC7575ExceededMaxRedeem(address owner, uint256 shares, uint256 maxShares);
    error ERC7575AssetTransferMismatch(uint256 expected, uint256 received);
    error ERC7575InvalidAsset(address asset);

    IERC20 private immutable _asset;
    ERC7575Share private immutable _share;
    uint8 private immutable _underlyingDecimals;
    uint256 private _issuedShares;

    constructor(IERC20 asset_, ERC7575Share share_) {
        if (address(asset_) == address(0)) {
            revert ERC7575InvalidAsset(address(0));
        }
        _asset = asset_;
        _share = share_;
        (bool ok, uint8 assetDecimals) = _tryGetAssetDecimals(asset_);
        _underlyingDecimals = ok ? assetDecimals : 18;
    }

    function issuedShares() public view returns (uint256) {
        return _issuedShares;
    }

    /// @inheritdoc IERC7575Vault
    function share() public view returns (address) {
        return address(_share);
    }

    /// @inheritdoc IERC7575Vault
    function asset() public view returns (address) {
        return address(_asset);
    }

    /// @inheritdoc IERC7575Vault
    function totalAssets() public view returns (uint256) {
        return _asset.balanceOf(address(this));
    }

    function decimals() public view returns (uint8) {
        return _underlyingDecimals + _decimalsOffset();
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view override(ERC165) returns (bool) {
        return interfaceId == type(IERC7575Vault).interfaceId || interfaceId == type(IERC4626).interfaceId
            || super.supportsInterface(interfaceId);
    }

    /// @inheritdoc IERC7575Vault
    function convertToShares(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7575Vault
    function convertToAssets(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7575Vault
    function maxDeposit(address) public view virtual returns (uint256) {
        return type(uint256).max;
    }

    /// @inheritdoc IERC7575Vault
    function maxMint(address receiver) public view virtual returns (uint256) {
        uint256 maxAssets = maxDeposit(receiver);
        if (maxAssets == type(uint256).max) {
            return type(uint256).max;
        }
        return previewDeposit(maxAssets);
    }

    /// @inheritdoc IERC7575Vault
    function maxRedeem(address owner) public view virtual returns (uint256) {
        return _share.balanceOf(owner);
    }

    /// @inheritdoc IERC7575Vault
    function maxWithdraw(address owner) public view virtual returns (uint256) {
        return _convertToAssets(maxRedeem(owner), Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7575Vault
    function previewDeposit(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7575Vault
    function previewMint(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Ceil);
    }

    /// @inheritdoc IERC7575Vault
    function previewWithdraw(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Ceil);
    }

    /// @inheritdoc IERC7575Vault
    function previewRedeem(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7575Vault
    function deposit(uint256 assets, address receiver) public nonReentrant returns (uint256 shares) {
        uint256 maxAssets = maxDeposit(receiver);
        if (assets > maxAssets) {
            revert ERC4626ExceededMaxDeposit(receiver, assets, maxAssets);
        }
        shares = previewDeposit(assets);
        if (assets != 0 && shares == 0) {
            revert ERC7575ZeroShares();
        }
        _pullAssets(msg.sender, assets);
        _share.mintShares(receiver, shares);
        _issuedShares += shares;
        emit Deposit(msg.sender, receiver, assets, shares);
    }

    /// @inheritdoc IERC7575Vault
    function mint(uint256 shares, address receiver) public nonReentrant returns (uint256 assets) {
        uint256 maxShares = maxMint(receiver);
        if (shares > maxShares) {
            revert ERC4626ExceededMaxMint(receiver, shares, maxShares);
        }
        assets = previewMint(shares);
        if (shares != 0 && assets == 0) {
            revert ERC7575ZeroAssets();
        }
        _pullAssets(msg.sender, assets);
        _share.mintShares(receiver, shares);
        _issuedShares += shares;
        emit Deposit(msg.sender, receiver, assets, shares);
    }

    /// @inheritdoc IERC7575Vault
    function withdraw(uint256 assets, address receiver, address owner) public nonReentrant returns (uint256 shares) {
        uint256 maxAssets = maxWithdraw(owner);
        if (assets > maxAssets) {
            revert ERC7575ExceededMaxWithdraw(owner, assets, maxAssets);
        }
        shares = previewWithdraw(assets);
        if (assets != 0 && shares == 0) {
            revert ERC7575ZeroShares();
        }
        _redeemShares(msg.sender, owner, shares);
        _issuedShares -= shares;
        _asset.safeTransfer(receiver, assets);
        emit Withdraw(msg.sender, receiver, owner, assets, shares);
    }

    /// @inheritdoc IERC7575Vault
    function redeem(uint256 shares, address receiver, address owner) public nonReentrant returns (uint256 assets) {
        uint256 maxShares = maxRedeem(owner);
        if (shares > maxShares) {
            revert ERC7575ExceededMaxRedeem(owner, shares, maxShares);
        }
        assets = previewRedeem(shares);
        if (shares != 0 && assets == 0) {
            revert ERC7575ZeroAssets();
        }
        _redeemShares(msg.sender, owner, shares);
        _issuedShares -= shares;
        _asset.safeTransfer(receiver, assets);
        emit Withdraw(msg.sender, receiver, owner, assets, shares);
    }

    function _decimalsOffset() internal view virtual returns (uint8) {
        return 0;
    }

    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view returns (uint256) {
        return assets.mulDiv(_issuedShares + 10 ** _decimalsOffset(), totalAssets() + 1, rounding);
    }

    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view returns (uint256) {
        return shares.mulDiv(totalAssets() + 1, _issuedShares + 10 ** _decimalsOffset(), rounding);
    }

    function _pullAssets(address from, uint256 assets) private {
        uint256 balanceBefore = _asset.balanceOf(address(this));
        _asset.safeTransferFrom(from, address(this), assets);
        uint256 received = _asset.balanceOf(address(this)) - balanceBefore;
        if (received != assets) {
            revert ERC7575AssetTransferMismatch(assets, received);
        }
    }

    function _redeemShares(address caller, address owner, uint256 shares) private {
        if (caller != owner) {
            _share.spendAllowance(owner, address(this), shares);
        }
        _share.burnShares(owner, shares);
    }

    function _tryGetAssetDecimals(IERC20 asset_) private view returns (bool ok, uint8 assetDecimals) {
        (bool success, bytes memory data) = address(asset_).staticcall(abi.encodeCall(IERC20Metadata.decimals, ()));
        if (success && data.length >= 32) {
            uint256 decoded = abi.decode(data, (uint256));
            if (decoded <= type(uint8).max) {
                return (true, uint8(decoded));
            }
        }
        return (false, 0);
    }

    error ERC4626ExceededMaxDeposit(address receiver, uint256 assets, uint256 maxAssets);
    error ERC4626ExceededMaxMint(address receiver, uint256 shares, uint256 maxShares);
}
