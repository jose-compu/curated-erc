// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC165} from "@openzeppelin/contracts/utils/introspection/ERC165.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC2981} from "./IERC2981.sol";

/**
 * @title ERC2981
 * @notice Royalty lookup mixin. Default royalty, with a per-token override.
 *
 * Setters are internal and do not read `msg.sender`. The inheriting contract
 * decides who may call them. This contract does not mint, transfer, or pay.
 *
 * Fee fractions use {_feeDenominator}. The default denominator is 10_000.
 * `royaltyInfo` multiplies with checked arithmetic and rounds down.
 */
abstract contract ERC2981 is ERC165, IERC2981 {
    struct RoyaltyInfo {
        address receiver;
        uint96 royaltyFraction;
    }

    /// @notice `feeNumerator` is above the fee denominator.
    error ERC2981InvalidDefaultRoyalty(uint256 numerator, uint256 denominator);
    /// @notice Default royalty receiver is the zero address.
    error ERC2981InvalidDefaultRoyaltyReceiver(address receiver);
    /// @notice Per-token `feeNumerator` is above the fee denominator.
    error ERC2981InvalidTokenRoyalty(uint256 tokenId, uint256 numerator, uint256 denominator);
    /// @notice Per-token royalty receiver is the zero address.
    error ERC2981InvalidTokenRoyaltyReceiver(uint256 tokenId, address receiver);

    RoyaltyInfo private _defaultRoyaltyInfo;
    mapping(uint256 tokenId => RoyaltyInfo) private _tokenRoyaltyInfo;

    /// @inheritdoc IERC2981
    function royaltyInfo(uint256 tokenId, uint256 salePrice) public view virtual returns (address, uint256) {
        RoyaltyInfo memory royalty = _tokenRoyaltyInfo[tokenId];
        if (royalty.receiver == address(0)) {
            royalty = _defaultRoyaltyInfo;
        }
        uint256 royaltyAmount = (salePrice * royalty.royaltyFraction) / _feeDenominator();
        return (royalty.receiver, royaltyAmount);
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual override(ERC165, IERC165) returns (bool) {
        return interfaceId == type(IERC2981).interfaceId || super.supportsInterface(interfaceId);
    }

    /**
     * @notice Sets the default royalty for every token that has no override.
     * @dev Reverts if `receiver` is the zero address, including when `feeNumerator` is 0.
     * Reverts if `feeNumerator` is above {_feeDenominator}.
     */
    function _setDefaultRoyalty(address receiver, uint96 feeNumerator) internal virtual {
        uint256 denominator = _feeDenominator();
        if (feeNumerator > denominator) {
            revert ERC2981InvalidDefaultRoyalty(feeNumerator, denominator);
        }
        if (receiver == address(0)) {
            revert ERC2981InvalidDefaultRoyaltyReceiver(address(0));
        }
        _defaultRoyaltyInfo = RoyaltyInfo(receiver, feeNumerator);
    }

    /// @notice Clears the default royalty. Per-token overrides stay in place.
    function _deleteDefaultRoyalty() internal virtual {
        delete _defaultRoyaltyInfo;
    }

    /**
     * @notice Sets a royalty that replaces the default for `tokenId`.
     * @dev A non-zero `receiver` with `feeNumerator` 0 is a real override:
     * `royaltyInfo` returns that receiver and a zero amount, and does not fall
     * through to the default. The zero address always reverts.
     */
    function _setTokenRoyalty(uint256 tokenId, address receiver, uint96 feeNumerator) internal virtual {
        uint256 denominator = _feeDenominator();
        if (feeNumerator > denominator) {
            revert ERC2981InvalidTokenRoyalty(tokenId, feeNumerator, denominator);
        }
        if (receiver == address(0)) {
            revert ERC2981InvalidTokenRoyaltyReceiver(tokenId, address(0));
        }
        _tokenRoyaltyInfo[tokenId] = RoyaltyInfo(receiver, feeNumerator);
    }

    /// @notice Removes the per-token royalty. Later lookups use the default.
    function _resetTokenRoyalty(uint256 tokenId) internal virtual {
        delete _tokenRoyaltyInfo[tokenId];
    }

    /**
     * @notice Fee denominator. 10_000 means `feeNumerator` is in basis points.
     * @dev Subclass overrides stay `pure` and non-zero. A zero denominator
     * makes `royaltyInfo` revert on the division.
     */
    function _feeDenominator() internal pure virtual returns (uint96) {
        return 10_000;
    }
}
