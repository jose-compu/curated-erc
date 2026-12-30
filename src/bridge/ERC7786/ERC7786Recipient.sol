// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC165} from "@openzeppelin/contracts/utils/introspection/ERC165.sol";
import {IERC7786Recipient} from "./IERC7786Recipient.sol";

/**
 * @title ERC7786Recipient
 * @notice Abstract ERC-7786 recipient base contract with gateway authentication and per-gateway `receiveId`
 *         replay protection.
 * @dev Subclasses MUST implement `_isAuthorizedGateway` (authenticating `msg.sender` and optionally `sender`)
 *      and `_processMessage` (handling the payload and any attached `msg.value`).
 *
 *      Replay protection marks `(gateway, receiveId)` as processed BEFORE calling `_processMessage`
 *      (Checks-Effects-Interactions) and rejects `bytes32(0)` by default so every accepted message has a unique
 *      identifier. Subclasses that accept gateways emitting empty `receiveId` values may override
 *      `_checkAndMarkReceiveId`.
 */
abstract contract ERC7786Recipient is ERC165, IERC7786Recipient {
    /// @dev Thrown when `receiveMessage` is called by an unauthorized gateway or with an unauthorized remote sender.
    error ERC7786RecipientUnauthorizedGateway(address gateway, bytes sender);

    /// @dev Thrown when `receiveMessage` is called with `receiveId == bytes32(0)`.
    error ERC7786RecipientInvalidReceiveId();

    /// @dev Thrown when `(gateway, receiveId)` has already been processed.
    error ERC7786RecipientAlreadyProcessed(address gateway, bytes32 receiveId);

    mapping(address gateway => mapping(bytes32 receiveId => bool)) private _processedMessages;

    /// @inheritdoc IERC7786Recipient
    function receiveMessage(bytes32 receiveId, bytes calldata sender, bytes calldata payload)
        external
        payable
        virtual
        override
        returns (bytes4)
    {
        if (!_isAuthorizedGateway(msg.sender, sender)) {
            revert ERC7786RecipientUnauthorizedGateway(msg.sender, sender);
        }
        _checkAndMarkReceiveId(msg.sender, receiveId);
        _processMessage(msg.sender, receiveId, sender, payload);
        return IERC7786Recipient.receiveMessage.selector;
    }

    /// @notice Return whether `(gateway, receiveId)` has already been processed by this recipient.
    function isMessageProcessed(address gateway, bytes32 receiveId) public view virtual returns (bool) {
        return _processedMessages[gateway][receiveId];
    }

    /// @inheritdoc ERC165
    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return interfaceId == type(IERC7786Recipient).interfaceId || super.supportsInterface(interfaceId);
    }

    /**
     * @dev Verify that `receiveId` is non-zero and not yet processed for `gateway`, then mark it processed.
     *      Called before `_processMessage` to prevent reentrancy replay.
     */
    function _checkAndMarkReceiveId(address gateway, bytes32 receiveId) internal virtual {
        if (receiveId == bytes32(0)) revert ERC7786RecipientInvalidReceiveId();
        if (_processedMessages[gateway][receiveId]) {
            revert ERC7786RecipientAlreadyProcessed(gateway, receiveId);
        }
        _processedMessages[gateway][receiveId] = true;
    }

    /**
     * @dev Return true if `gateway` is trusted to deliver messages from `sender`.
     *      Must be implemented by subclasses; never return `true` unconditionally.
     */
    function _isAuthorizedGateway(address gateway, bytes calldata sender) internal view virtual returns (bool);

    /**
     * @dev Handle an authenticated, non-replayed cross-chain message.
     *      Subclasses that do not expect native ETH should explicitly check `msg.value == 0`.
     */
    function _processMessage(address gateway, bytes32 receiveId, bytes calldata sender, bytes calldata payload)
        internal
        virtual;
}
