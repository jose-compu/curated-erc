// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IERC7786GatewaySource
 * @notice ERC-7786 (Final) source gateway interface for sending arbitrary cross-chain messages.
 * @dev Sender and recipient accounts are encoded in ERC-7930 binary Interoperable Address format.
 *      ERC-165 interface ID: `0x11967553`.
 */
interface IERC7786GatewaySource {
    /**
     * @notice Emitted when a cross-chain message is submitted to the source gateway.
     * @param sendId Optional unique send identifier (or `bytes32(0)` if unused).
     * @param sender ERC-7930 binary Interoperable Address of the sender on the source chain.
     * @param recipient ERC-7930 binary Interoperable Address of the recipient on the destination chain.
     * @param payload Opaque message payload.
     * @param value Native token value attached to the message.
     * @param attributes Structured gateway attributes (`bytes4` key concatenated with value bytes).
     */
    event MessageSent(
        bytes32 indexed sendId, bytes sender, bytes recipient, bytes payload, uint256 value, bytes[] attributes
    );

    /**
     * @notice Thrown when `sendMessage` receives an attribute whose 4-byte selector is not supported.
     * @param selector The unsupported 4-byte attribute key.
     */
    error UnsupportedAttribute(bytes4 selector);

    /**
     * @notice Return whether this gateway supports the attribute identified by `selector`.
     * @param selector 4-byte attribute key.
     * @return True if the attribute is supported.
     */
    function supportsAttribute(bytes4 selector) external view returns (bool);

    /**
     * @notice Initiate sending a cross-chain message.
     * @param recipient ERC-7930 binary Interoperable Address of the destination recipient (may be empty or zeroed
     *                  for unspecified/broadcast recipients if supported by the gateway).
     * @param payload Opaque message payload.
     * @param attributes Optional list of structured attributes; an empty list MUST be accepted.
     * @return sendId Optional unique non-zero send identifier, or `bytes32(0)` if not used.
     */
    function sendMessage(bytes calldata recipient, bytes calldata payload, bytes[] calldata attributes)
        external
        payable
        returns (bytes32 sendId);
}
