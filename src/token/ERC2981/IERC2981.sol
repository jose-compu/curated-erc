// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

/**
 * @title IERC2981
 * @notice ERC-2981 NFT Royalty Standard.
 * See https://eips.ethereum.org/EIPS/eip-2981
 *
 * `royaltyInfo` reports who should be paid, and how much, for a sale at `salePrice`.
 * The call does not transfer tokens or ETH. Payment is voluntary.
 * ERC-2981 defines no events. Indexers read `royaltyInfo`.
 */
interface IERC2981 is IERC165 {
    /**
     * @notice Royalty for a sale of `tokenId` at `salePrice`.
     * @param tokenId The token being sold. This mixin does not check that the token exists.
     * @param salePrice Sale price in the sale token's smallest unit.
     * @return receiver Royalty recipient. The zero address means no royalty is due.
     * @return royaltyAmount Amount due to `receiver`. Zero when `receiver` is the zero address.
     */
    function royaltyInfo(uint256 tokenId, uint256 salePrice)
        external
        view
        returns (address receiver, uint256 royaltyAmount);
}
