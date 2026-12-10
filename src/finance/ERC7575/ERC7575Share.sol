// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC165} from "@openzeppelin/contracts/utils/introspection/ERC165.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC7575Share, IERC7575Issued} from "./IERC7575.sol";

/**
 * @title ERC7575Share
 * @dev ERC-20 share token for a single-asset ERC-7575 vault. Register the vault via {setVault}
 * before users deposit; only registered vaults may mint, burn, or {spendAllowance}.
 * `decimals` stays 18. {ERC7575Vault.decimals} follows the asset plus the vault offset.
 * Scale amounts from the asset, not from this token's `decimals`.
 */
contract ERC7575Share is ERC20, ERC165, IERC7575Share {
    error ERC7575InvalidAdmin(address admin);
    error ERC7575NotAdmin(address caller);
    error ERC7575NotVault(address caller);
    error ERC7575InvalidAsset(address asset);
    error ERC7575InvalidVault(address vault_);
    error ERC7575SecondAsset(address existing, address asset);
    error ERC7575VaultHasShares(address vault_);

    address private _admin;
    address private _asset;
    mapping(address asset => address vault_) private _vault;
    mapping(address vault_ => bool) private _isVault;

    constructor(string memory name_, string memory symbol_, address admin_) ERC20(name_, symbol_) {
        if (admin_ == address(0)) {
            revert ERC7575InvalidAdmin(address(0));
        }
        _admin = admin_;
    }

    function admin() public view returns (address) {
        return _admin;
    }

    function setAdmin(address next) external {
        if (msg.sender != _admin) {
            revert ERC7575NotAdmin(msg.sender);
        }
        if (next == address(0)) {
            revert ERC7575InvalidAdmin(address(0));
        }
        _admin = next;
    }

    /// @inheritdoc IERC7575Share
    function vault(address asset_) public view returns (address vault_) {
        return _vault[asset_];
    }

    function setVault(address asset_, address vault_) external {
        if (msg.sender != _admin) {
            revert ERC7575NotAdmin(msg.sender);
        }
        if (asset_ == address(0) || vault_ == address(0)) {
            if (asset_ == address(0)) {
                revert ERC7575InvalidAsset(address(0));
            }
            revert ERC7575InvalidVault(address(0));
        }
        if (_asset != address(0) && _asset != asset_) {
            revert ERC7575SecondAsset(_asset, asset_);
        }
        address old = _vault[asset_];
        if (old != address(0) && old != vault_ && IERC7575Issued(old).issuedShares() != 0) {
            revert ERC7575VaultHasShares(old);
        }
        if (old != address(0)) {
            _isVault[old] = false;
        }
        _asset = asset_;
        _vault[asset_] = vault_;
        _isVault[vault_] = true;
        emit VaultUpdate(asset_, vault_);
    }

    function mintShares(address to, uint256 amount) external {
        if (!_isVault[msg.sender]) {
            revert ERC7575NotVault(msg.sender);
        }
        _mint(to, amount);
    }

    function burnShares(address from, uint256 amount) external {
        if (!_isVault[msg.sender]) {
            revert ERC7575NotVault(msg.sender);
        }
        _burn(from, amount);
    }

    function spendAllowance(address owner, address spender, uint256 amount) external {
        if (!_isVault[msg.sender]) {
            revert ERC7575NotVault(msg.sender);
        }
        _spendAllowance(owner, spender, amount);
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view override(ERC165) returns (bool) {
        return interfaceId == type(IERC7575Share).interfaceId || super.supportsInterface(interfaceId);
    }
}
