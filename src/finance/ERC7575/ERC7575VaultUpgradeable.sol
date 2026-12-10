// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ERC165Upgradeable} from "@openzeppelin/contracts-upgradeable/utils/introspection/ERC165Upgradeable.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC4626} from "../ERC4626/IERC4626.sol";
import {IERC7575Vault} from "./IERC7575.sol";
import {ERC7575ShareUpgradeable} from "./ERC7575ShareUpgradeable.sol";

contract ERC7575VaultUpgradeable is Initializable, ERC165Upgradeable, IERC7575Vault {
    using Math for uint256;
    using SafeERC20 for IERC20;

    error ERC7575ZeroShares();
    error ERC7575ZeroAssets();
    error ERC7575ExceededMaxWithdraw(address owner, uint256 assets, uint256 maxAssets);
    error ERC7575ExceededMaxRedeem(address owner, uint256 shares, uint256 maxShares);
    error ERC7575AssetTransferMismatch(uint256 expected, uint256 received);
    error ERC7575InvalidAsset(address asset);
    error ERC4626ExceededMaxDeposit(address receiver, uint256 assets, uint256 maxAssets);
    error ERC4626ExceededMaxMint(address receiver, uint256 shares, uint256 maxShares);
    error ERC7575ReentrantCall();

    uint256 private constant _NOT_ENTERED = 1;
    uint256 private constant _ENTERED = 2;

    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC7575Vault
    struct ERC7575VaultStorage {
        IERC20 asset;
        ERC7575ShareUpgradeable shareToken;
        uint8 underlyingDecimals;
        uint256 issuedShares;
        uint256 reentrancyStatus;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC7575Vault")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC7575VaultStorageLocation =
        0x7fd10abee069f2c59eb0d0d97787f908bc0241f907807f8f377294ea3adbcb00;

    function _getERC7575VaultStorage() private pure returns (ERC7575VaultStorage storage $) {
        assembly {
            $.slot := ERC7575VaultStorageLocation
        }
    }

    constructor() {
        _disableInitializers();
    }

    function __ERC7575Vault_init(IERC20 asset_, ERC7575ShareUpgradeable share_) internal onlyInitializing {
        __ERC165_init();
        __ERC7575Vault_init_unchained(asset_, share_);
    }

    function __ERC7575Vault_init_unchained(IERC20 asset_, ERC7575ShareUpgradeable share_) internal onlyInitializing {
        if (address(asset_) == address(0)) {
            revert ERC7575InvalidAsset(address(0));
        }
        ERC7575VaultStorage storage $ = _getERC7575VaultStorage();
        (bool ok, uint8 assetDecimals) = _tryGetAssetDecimals(asset_);
        $.underlyingDecimals = ok ? assetDecimals : 18;
        $.asset = asset_;
        $.shareToken = share_;
        $.reentrancyStatus = _NOT_ENTERED;
    }

    modifier nonReentrant() {
        ERC7575VaultStorage storage $ = _getERC7575VaultStorage();
        if ($.reentrancyStatus == _ENTERED) {
            revert ERC7575ReentrantCall();
        }
        $.reentrancyStatus = _ENTERED;
        _;
        $.reentrancyStatus = _NOT_ENTERED;
    }

    function issuedShares() public view returns (uint256) {
        return _getERC7575VaultStorage().issuedShares;
    }

    function share() public view returns (address) {
        return address(_getERC7575VaultStorage().shareToken);
    }

    function asset() public view returns (address) {
        return address(_getERC7575VaultStorage().asset);
    }

    function totalAssets() public view returns (uint256) {
        return IERC20(asset()).balanceOf(address(this));
    }

    function decimals() public view returns (uint8) {
        return _getERC7575VaultStorage().underlyingDecimals + _decimalsOffset();
    }

    function supportsInterface(bytes4 interfaceId) public view override(ERC165Upgradeable) returns (bool) {
        return interfaceId == type(IERC7575Vault).interfaceId || interfaceId == type(IERC4626).interfaceId
            || super.supportsInterface(interfaceId);
    }

    function convertToShares(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Floor);
    }

    function convertToAssets(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

    /// @dev Uncapped. Returns `type(uint256).max` without converting so a non-zero
    /// {_decimalsOffset} cannot make this view revert.
    function maxDeposit(address) public view virtual returns (uint256) {
        return type(uint256).max;
    }

    /// @dev Matches {maxDeposit}. An uncapped deposit stays `type(uint256).max` instead of
    /// converting that value into shares.
    function maxMint(address receiver) public view virtual returns (uint256) {
        uint256 maxAssets = maxDeposit(receiver);
        if (maxAssets == type(uint256).max) {
            return type(uint256).max;
        }
        return previewDeposit(maxAssets);
    }

    function maxRedeem(address owner) public view virtual returns (uint256) {
        return _getERC7575VaultStorage().shareToken.balanceOf(owner);
    }

    function maxWithdraw(address owner) public view virtual returns (uint256) {
        return _convertToAssets(maxRedeem(owner), Math.Rounding.Floor);
    }

    function previewDeposit(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Floor);
    }

    function previewMint(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Ceil);
    }

    function previewWithdraw(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Ceil);
    }

    function previewRedeem(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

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
        ERC7575VaultStorage storage $ = _getERC7575VaultStorage();
        $.shareToken.mintShares(receiver, shares);
        $.issuedShares += shares;
        emit Deposit(msg.sender, receiver, assets, shares);
    }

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
        ERC7575VaultStorage storage $ = _getERC7575VaultStorage();
        $.shareToken.mintShares(receiver, shares);
        $.issuedShares += shares;
        emit Deposit(msg.sender, receiver, assets, shares);
    }

    function withdraw(uint256 assets, address receiver, address owner) public nonReentrant returns (uint256 shares) {
        uint256 maxAssets = maxWithdraw(owner);
        if (assets > maxAssets) {
            revert ERC7575ExceededMaxWithdraw(owner, assets, maxAssets);
        }
        shares = previewWithdraw(assets);
        if (assets != 0 && shares == 0) {
            revert ERC7575ZeroShares();
        }
        ERC7575VaultStorage storage $ = _getERC7575VaultStorage();
        _redeemShares(msg.sender, owner, shares);
        $.issuedShares -= shares;
        $.asset.safeTransfer(receiver, assets);
        emit Withdraw(msg.sender, receiver, owner, assets, shares);
    }

    function redeem(uint256 shares, address receiver, address owner) public nonReentrant returns (uint256 assets) {
        uint256 maxShares = maxRedeem(owner);
        if (shares > maxShares) {
            revert ERC7575ExceededMaxRedeem(owner, shares, maxShares);
        }
        assets = previewRedeem(shares);
        if (shares != 0 && assets == 0) {
            revert ERC7575ZeroAssets();
        }
        ERC7575VaultStorage storage $ = _getERC7575VaultStorage();
        _redeemShares(msg.sender, owner, shares);
        $.issuedShares -= shares;
        $.asset.safeTransfer(receiver, assets);
        emit Withdraw(msg.sender, receiver, owner, assets, shares);
    }

    function _decimalsOffset() internal view virtual returns (uint8) {
        return 0;
    }

    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view returns (uint256) {
        ERC7575VaultStorage storage $ = _getERC7575VaultStorage();
        return assets.mulDiv($.issuedShares + 10 ** _decimalsOffset(), totalAssets() + 1, rounding);
    }

    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view returns (uint256) {
        ERC7575VaultStorage storage $ = _getERC7575VaultStorage();
        return shares.mulDiv(totalAssets() + 1, $.issuedShares + 10 ** _decimalsOffset(), rounding);
    }

    function _pullAssets(address from, uint256 assets) private {
        IERC20 token = IERC20(asset());
        uint256 balanceBefore = token.balanceOf(address(this));
        token.safeTransferFrom(from, address(this), assets);
        uint256 received = token.balanceOf(address(this)) - balanceBefore;
        if (received != assets) {
            revert ERC7575AssetTransferMismatch(assets, received);
        }
    }

    function _redeemShares(address caller, address owner, uint256 shares) private {
        ERC7575ShareUpgradeable share_ = _getERC7575VaultStorage().shareToken;
        if (caller != owner) {
            share_.spendAllowance(owner, address(this), shares);
        }
        share_.burnShares(owner, shares);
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
}
