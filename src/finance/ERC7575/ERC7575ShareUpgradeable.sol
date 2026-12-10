// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {ERC165Upgradeable} from "@openzeppelin/contracts-upgradeable/utils/introspection/ERC165Upgradeable.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {IERC7575Share, IERC7575Issued} from "./IERC7575.sol";

/// @dev Upgradeable {ERC7575Share}. `decimals` stays 18; scale amounts from the asset.
contract ERC7575ShareUpgradeable is Initializable, ERC20Upgradeable, ERC165Upgradeable, IERC7575Share {
    error ERC7575InvalidAdmin(address admin);
    error ERC7575NotAdmin(address caller);
    error ERC7575NotVault(address caller);
    error ERC7575InvalidAsset(address asset);
    error ERC7575InvalidVault(address vault_);
    error ERC7575SecondAsset(address existing, address asset);
    error ERC7575VaultHasShares(address vault_);

    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC7575Share
    struct ERC7575ShareStorage {
        address admin;
        address asset;
        mapping(address asset => address vault_) vault;
        mapping(address vault_ => bool) isVault;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC7575Share")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC7575ShareStorageLocation =
        0xfbaee345563243745977cd2538733ebf23e7768592660d187801273fab336500;

    function _getERC7575ShareStorage() private pure returns (ERC7575ShareStorage storage $) {
        assembly {
            $.slot := ERC7575ShareStorageLocation
        }
    }

    constructor() {
        _disableInitializers();
    }

    function __ERC7575Share_init(string memory name_, string memory symbol_, address admin_) internal onlyInitializing {
        __ERC20_init(name_, symbol_);
        __ERC165_init();
        __ERC7575Share_init_unchained(admin_);
    }

    function __ERC7575Share_init_unchained(address admin_) internal onlyInitializing {
        if (admin_ == address(0)) {
            revert ERC7575InvalidAdmin(address(0));
        }
        _getERC7575ShareStorage().admin = admin_;
    }

    function admin() public view returns (address) {
        return _getERC7575ShareStorage().admin;
    }

    function setAdmin(address next) external {
        ERC7575ShareStorage storage $ = _getERC7575ShareStorage();
        if (msg.sender != $.admin) {
            revert ERC7575NotAdmin(msg.sender);
        }
        if (next == address(0)) {
            revert ERC7575InvalidAdmin(address(0));
        }
        $.admin = next;
    }

    function vault(address asset_) public view returns (address vault_) {
        return _getERC7575ShareStorage().vault[asset_];
    }

    function setVault(address asset_, address vault_) external {
        ERC7575ShareStorage storage $ = _getERC7575ShareStorage();
        if (msg.sender != $.admin) {
            revert ERC7575NotAdmin(msg.sender);
        }
        if (asset_ == address(0)) {
            revert ERC7575InvalidAsset(address(0));
        }
        if (vault_ == address(0)) {
            revert ERC7575InvalidVault(address(0));
        }
        if ($.asset != address(0) && $.asset != asset_) {
            revert ERC7575SecondAsset($.asset, asset_);
        }
        address old = $.vault[asset_];
        if (old != address(0) && old != vault_ && IERC7575Issued(old).issuedShares() != 0) {
            revert ERC7575VaultHasShares(old);
        }
        if (old != address(0)) {
            $.isVault[old] = false;
        }
        $.asset = asset_;
        $.vault[asset_] = vault_;
        $.isVault[vault_] = true;
        emit VaultUpdate(asset_, vault_);
    }

    function mintShares(address to, uint256 amount) external {
        if (!_getERC7575ShareStorage().isVault[msg.sender]) {
            revert ERC7575NotVault(msg.sender);
        }
        _mint(to, amount);
    }

    function burnShares(address from, uint256 amount) external {
        if (!_getERC7575ShareStorage().isVault[msg.sender]) {
            revert ERC7575NotVault(msg.sender);
        }
        _burn(from, amount);
    }

    function spendAllowance(address owner, address spender, uint256 amount) external {
        if (!_getERC7575ShareStorage().isVault[msg.sender]) {
            revert ERC7575NotVault(msg.sender);
        }
        _spendAllowance(owner, spender, amount);
    }

    function supportsInterface(bytes4 interfaceId) public view override(ERC165Upgradeable) returns (bool) {
        return interfaceId == type(IERC7575Share).interfaceId || super.supportsInterface(interfaceId);
    }
}
