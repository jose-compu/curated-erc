// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IERC5007
 * @dev ERC-721 time window. Selectors XOR to 0x7a0cdf92.
 * See https://eips.ethereum.org/EIPS/eip-5007
 * The EIP comment prints 0xf140be0d. That is not this XOR.
 */
interface IERC5007 {
    /// @dev UNIX timestamp. Reverts if `tokenId` does not exist.
    function startTime(uint256 tokenId) external view returns (uint64);

    /// @dev UNIX timestamp. Reverts if `tokenId` does not exist.
    function endTime(uint256 tokenId) external view returns (uint64);
}
