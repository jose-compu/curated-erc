// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title INonceManager
 * @dev ERC-4337 two-dimensional nonce manager interface (`uint192 key || uint64 sequence`).
 */
interface INonceManager {
    /**
     * @dev Return the next valid nonce for `sender` under `key`.
     * @param sender Account address.
     * @param key 192-bit nonce channel key.
     * @return nonce Packed `(uint256(key) << 64) | sequence`.
     */
    function getNonce(address sender, uint192 key) external view returns (uint256 nonce);

    /**
     * @dev Increment the caller's sequence number for `key` to invalidate pending operations.
     * @param key 192-bit nonce channel key.
     */
    function incrementNonce(uint192 key) external;
}
