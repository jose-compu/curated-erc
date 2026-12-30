// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IERC7786Recipient
 * @notice ERC-7786 (Final) recipient interface for receiving cross-chain messages from a destination gateway.
 * @dev `receiveMessage` MUST validate that the caller is a trusted gateway and MUST return
 *      `IERC7786Recipient.receiveMessage.selector` (`0x2432ef26`).
 *      ERC-165 interface ID: `0x2432ef26`.
 */
interface IERC7786Recipient {
    /**
     * @notice Deliver a cross-chain message from a destination gateway.
     * @param receiveId Gateway-unique message identifier (or `bytes32(0)` if the gateway does not issue one).
     * @param sender ERC-7930 binary Interoperable Address of the original sender on the source chain.
     * @param payload Opaque message payload.
     * @return Must return `IERC7786Recipient.receiveMessage.selector` (`0x2432ef26`).
     */
    function receiveMessage(bytes32 receiveId, bytes calldata sender, bytes calldata payload)
        external
        payable
        returns (bytes4);
}
