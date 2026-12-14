// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC721Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC721/ERC721Upgradeable.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {IERC5007} from "./IERC5007.sol";

/**
 * @title ERC5007Upgradeable
 * @dev Upgradeable ERC-5007 time NFT with ERC-7201 namespaced storage.
 */
abstract contract ERC5007Upgradeable is Initializable, ERC721Upgradeable, IERC5007 {
    struct TimeWindow {
        uint64 startTime;
        uint64 endTime;
    }

    error ERC5007InvalidTimeRange(uint64 startTime, uint64 endTime);

    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC5007
    struct ERC5007Storage {
        mapping(uint256 tokenId => TimeWindow) times;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC5007")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC5007StorageLocation =
        0x2eefda5b4708e1e7bcc6f66385ff578c7b2d99ce5cd039bf875e6e698660ca00;

    function _getERC5007Storage() private pure returns (ERC5007Storage storage $) {
        assembly {
            $.slot := ERC5007StorageLocation
        }
    }

    constructor() {
        _disableInitializers();
    }

    function __ERC5007_init() internal onlyInitializing {
        __ERC5007_init_unchained();
    }

    function __ERC5007_init_unchained() internal onlyInitializing {}

    /// @inheritdoc IERC5007
    function startTime(uint256 tokenId) public view virtual returns (uint64) {
        _requireOwned(tokenId);
        return _getERC5007Storage().times[tokenId].startTime;
    }

    /// @inheritdoc IERC5007
    function endTime(uint256 tokenId) public view virtual returns (uint64) {
        _requireOwned(tokenId);
        return _getERC5007Storage().times[tokenId].endTime;
    }

    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return interfaceId == type(IERC5007).interfaceId || super.supportsInterface(interfaceId);
    }

    function _mintTimeNft(address to, uint256 tokenId, uint64 startTime_, uint64 endTime_) internal virtual {
        if (startTime_ > endTime_) {
            revert ERC5007InvalidTimeRange(startTime_, endTime_);
        }
        _getERC5007Storage().times[tokenId] = TimeWindow(startTime_, endTime_);
        _mint(to, tokenId);
    }

    function _update(address to, uint256 tokenId, address auth) internal virtual override returns (address) {
        if (to == address(0)) {
            delete _getERC5007Storage().times[tokenId];
        }
        return super._update(to, tokenId, auth);
    }
}
