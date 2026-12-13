// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {ERC165Upgradeable} from "@openzeppelin/contracts-upgradeable/utils/introspection/ERC165Upgradeable.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC2981} from "./IERC2981.sol";

/**
 * @title ERC2981Upgradeable
 * @notice Upgradeable {ERC2981}. ERC-7201 storage. Implementation constructors
 * call `_disableInitializers()`.
 *
 * Setters are internal and do not read `msg.sender`.
 */
abstract contract ERC2981Upgradeable is Initializable, ERC165Upgradeable, IERC2981 {
    struct RoyaltyInfo {
        address receiver;
        uint96 royaltyFraction;
    }

    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC2981
    struct ERC2981Storage {
        RoyaltyInfo defaultRoyaltyInfo;
        mapping(uint256 tokenId => RoyaltyInfo) tokenRoyaltyInfo;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC2981")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC2981StorageLocation =
        0x49c6bf61b63783ac2fcb2043e448d65dd96b9ee5eb0f22ac405edd915c76d100;

    error ERC2981InvalidDefaultRoyalty(uint256 numerator, uint256 denominator);
    error ERC2981InvalidDefaultRoyaltyReceiver(address receiver);
    error ERC2981InvalidTokenRoyalty(uint256 tokenId, uint256 numerator, uint256 denominator);
    error ERC2981InvalidTokenRoyaltyReceiver(uint256 tokenId, address receiver);

    function _getERC2981Storage() private pure returns (ERC2981Storage storage $) {
        assembly {
            $.slot := ERC2981StorageLocation
        }
    }

    constructor() {
        _disableInitializers();
    }

    function __ERC2981_init() internal onlyInitializing {
        __ERC165_init();
        __ERC2981_init_unchained();
    }

    function __ERC2981_init_unchained() internal onlyInitializing {}

    /// @inheritdoc IERC2981
    function royaltyInfo(uint256 tokenId, uint256 salePrice) public view virtual returns (address, uint256) {
        ERC2981Storage storage $ = _getERC2981Storage();
        RoyaltyInfo memory royalty = $.tokenRoyaltyInfo[tokenId];
        if (royalty.receiver == address(0)) {
            royalty = $.defaultRoyaltyInfo;
        }
        uint256 royaltyAmount = (salePrice * royalty.royaltyFraction) / _feeDenominator();
        return (royalty.receiver, royaltyAmount);
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId)
        public
        view
        virtual
        override(ERC165Upgradeable, IERC165)
        returns (bool)
    {
        return interfaceId == type(IERC2981).interfaceId || super.supportsInterface(interfaceId);
    }

    /// @dev See {ERC2981-_setDefaultRoyalty}.
    function _setDefaultRoyalty(address receiver, uint96 feeNumerator) internal virtual {
        uint256 denominator = _feeDenominator();
        if (feeNumerator > denominator) {
            revert ERC2981InvalidDefaultRoyalty(feeNumerator, denominator);
        }
        if (receiver == address(0)) {
            revert ERC2981InvalidDefaultRoyaltyReceiver(address(0));
        }
        _getERC2981Storage().defaultRoyaltyInfo = RoyaltyInfo(receiver, feeNumerator);
    }

    /// @dev See {ERC2981-_deleteDefaultRoyalty}.
    function _deleteDefaultRoyalty() internal virtual {
        delete _getERC2981Storage().defaultRoyaltyInfo;
    }

    /// @dev See {ERC2981-_setTokenRoyalty}.
    function _setTokenRoyalty(uint256 tokenId, address receiver, uint96 feeNumerator) internal virtual {
        uint256 denominator = _feeDenominator();
        if (feeNumerator > denominator) {
            revert ERC2981InvalidTokenRoyalty(tokenId, feeNumerator, denominator);
        }
        if (receiver == address(0)) {
            revert ERC2981InvalidTokenRoyaltyReceiver(tokenId, address(0));
        }
        _getERC2981Storage().tokenRoyaltyInfo[tokenId] = RoyaltyInfo(receiver, feeNumerator);
    }

    /// @dev See {ERC2981-_resetTokenRoyalty}.
    function _resetTokenRoyalty(uint256 tokenId) internal virtual {
        delete _getERC2981Storage().tokenRoyaltyInfo[tokenId];
    }

    /// @dev See {ERC2981-_feeDenominator}.
    function _feeDenominator() internal pure virtual returns (uint96) {
        return 10_000;
    }
}
