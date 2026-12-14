// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IERC5007Composable
 * @dev Optional split and merge. Selectors XOR to 0x75cf3842.
 * See https://eips.ethereum.org/EIPS/eip-5007
 */
interface IERC5007Composable {
    /// @dev Shared id for slices that may be merged. Reverts if `tokenId` does not exist.
    function assetId(uint256 tokenId) external view returns (uint256);

    /// @dev Burns `oldTokenId`. Mints `[start, splitTime]` and `[splitTime + 1, end]`.
    function split(
        uint256 oldTokenId,
        uint256 newToken1Id,
        address newToken1Owner,
        uint256 newToken2Id,
        address newToken2Owner,
        uint64 splitTime
    ) external;

    /// @dev Burns both sources. Mints `[first.startTime, second.endTime]`.
    function merge(uint256 firstTokenId, uint256 secondTokenId, address newTokenOwner, uint256 newTokenId) external;
}
