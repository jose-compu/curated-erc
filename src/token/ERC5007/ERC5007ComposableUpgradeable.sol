// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC5007Upgradeable} from "./ERC5007Upgradeable.sol";
import {IERC5007Composable} from "./IERC5007Composable.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

/**
 * @title ERC5007ComposableUpgradeable
 * @dev Upgradeable ERC-5007 composable extension with separate ERC-7201 asset-id storage.
 */
abstract contract ERC5007ComposableUpgradeable is ERC5007Upgradeable, IERC5007Composable {
    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC5007Composable
    struct ERC5007ComposableStorage {
        mapping(uint256 tokenId => uint256) assetIds;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC5007Composable")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC5007ComposableStorageLocation =
        0xdda1cee22a0d32eb0bbfba4794f586304391224e71010a690d75419161885e00;

    error ERC5007InvalidSplitTime(uint256 tokenId, uint64 splitTime);
    error ERC5007NotAdjacent(uint64 firstEnd, uint64 secondStart);
    error ERC5007AssetIdMismatch(uint256 firstTokenId, uint256 secondTokenId);
    error ERC5007SameToken(uint256 tokenId);
    error ERC5007TokenExists(uint256 tokenId);
    error ERC5007MissingAssetId();

    function _getERC5007ComposableStorage() private pure returns (ERC5007ComposableStorage storage $) {
        assembly {
            $.slot := ERC5007ComposableStorageLocation
        }
    }

    constructor() {
        _disableInitializers();
    }

    function __ERC5007Composable_init() internal onlyInitializing {
        __ERC5007_init();
        __ERC5007Composable_init_unchained();
    }

    function __ERC5007Composable_init_unchained() internal onlyInitializing {}

    /// @inheritdoc IERC5007Composable
    function assetId(uint256 tokenId) public view virtual returns (uint256) {
        _requireOwned(tokenId);
        return _getERC5007ComposableStorage().assetIds[tokenId];
    }

    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return interfaceId == type(IERC5007Composable).interfaceId || super.supportsInterface(interfaceId);
    }

    function _mintTimeNft(address, uint256, uint64, uint64) internal virtual override {
        revert ERC5007MissingAssetId();
    }

    function _mintTimeNftWithAssetId(address to, uint256 tokenId, uint256 assetId_, uint64 startTime_, uint64 endTime_)
        internal
        virtual
    {
        _getERC5007ComposableStorage().assetIds[tokenId] = assetId_;
        super._mintTimeNft(to, tokenId, startTime_, endTime_);
    }

    function _update(address to, uint256 tokenId, address auth) internal virtual override returns (address) {
        if (to == address(0)) {
            delete _getERC5007ComposableStorage().assetIds[tokenId];
        }
        return super._update(to, tokenId, auth);
    }

    /// @inheritdoc IERC5007Composable
    function split(
        uint256 oldTokenId,
        uint256 newToken1Id,
        address newToken1Owner,
        uint256 newToken2Id,
        address newToken2Owner,
        uint64 splitTime
    ) public virtual {
        address owner = _requireOwned(oldTokenId);
        if (!_isAuthorized(owner, msg.sender, oldTokenId)) {
            revert ERC721InsufficientApproval(msg.sender, oldTokenId);
        }
        if (newToken1Owner == address(0) || newToken2Owner == address(0)) {
            revert ERC721InvalidReceiver(address(0));
        }
        if (newToken1Id == newToken2Id) {
            revert ERC5007TokenExists(newToken1Id);
        }
        if (newToken1Id == oldTokenId || newToken2Id == oldTokenId) {
            revert ERC5007TokenExists(oldTokenId);
        }
        if (_ownerOf(newToken1Id) != address(0)) {
            revert ERC5007TokenExists(newToken1Id);
        }
        if (_ownerOf(newToken2Id) != address(0)) {
            revert ERC5007TokenExists(newToken2Id);
        }

        uint64 start = startTime(oldTokenId);
        uint64 end = endTime(oldTokenId);
        if (start > splitTime || splitTime >= end) {
            revert ERC5007InvalidSplitTime(oldTokenId, splitTime);
        }

        uint256 assetId_ = assetId(oldTokenId);
        _burn(oldTokenId);
        _mintTimeNftWithAssetId(newToken1Owner, newToken1Id, assetId_, start, splitTime);
        _mintTimeNftWithAssetId(newToken2Owner, newToken2Id, assetId_, splitTime + 1, end);
    }

    /// @inheritdoc IERC5007Composable
    function merge(uint256 firstTokenId, uint256 secondTokenId, address newTokenOwner, uint256 newTokenId)
        public
        virtual
    {
        if (firstTokenId == secondTokenId) {
            revert ERC5007SameToken(firstTokenId);
        }

        address owner1 = _requireOwned(firstTokenId);
        if (!_isAuthorized(owner1, msg.sender, firstTokenId)) {
            revert ERC721InsufficientApproval(msg.sender, firstTokenId);
        }
        address owner2 = _requireOwned(secondTokenId);
        if (!_isAuthorized(owner2, msg.sender, secondTokenId)) {
            revert ERC721InsufficientApproval(msg.sender, secondTokenId);
        }
        if (newTokenOwner == address(0)) {
            revert ERC721InvalidReceiver(address(0));
        }
        if (newTokenId == firstTokenId || newTokenId == secondTokenId) {
            revert ERC5007TokenExists(newTokenId);
        }
        if (_ownerOf(newTokenId) != address(0)) {
            revert ERC5007TokenExists(newTokenId);
        }

        uint256 asset1 = assetId(firstTokenId);
        uint256 asset2 = assetId(secondTokenId);
        if (asset1 != asset2) {
            revert ERC5007AssetIdMismatch(firstTokenId, secondTokenId);
        }

        uint64 start1 = startTime(firstTokenId);
        uint64 end1 = endTime(firstTokenId);
        uint64 start2 = startTime(secondTokenId);
        uint64 end2 = endTime(secondTokenId);
        if (start2 == 0 || end1 != start2 - 1) {
            revert ERC5007NotAdjacent(end1, start2);
        }

        _burn(firstTokenId);
        _burn(secondTokenId);
        _mintTimeNftWithAssetId(newTokenOwner, newTokenId, asset1, start1, end2);
    }
}
