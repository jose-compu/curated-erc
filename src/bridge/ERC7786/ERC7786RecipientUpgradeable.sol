// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {ERC165Upgradeable} from "@openzeppelin/contracts-upgradeable/utils/introspection/ERC165Upgradeable.sol";
import {IERC7786Recipient} from "./IERC7786Recipient.sol";

/**
 * @title ERC7786RecipientUpgradeable
 * @notice Upgradeable abstract ERC-7786 recipient base contract with ERC-7201 namespaced storage,
 *         gateway authentication, and per-gateway `receiveId` replay protection.
 * @dev Subclasses MUST call `__ERC7786Recipient_init()` inside their initializer and implement
 *      `_isAuthorizedGateway` and `_processMessage`.
 */
abstract contract ERC7786RecipientUpgradeable is Initializable, ERC165Upgradeable, IERC7786Recipient {
    /// @dev Thrown when `receiveMessage` is called by an unauthorized gateway or with an unauthorized remote sender.
    error ERC7786RecipientUnauthorizedGateway(address gateway, bytes sender);

    /// @dev Thrown when `receiveMessage` is called with `receiveId == bytes32(0)`.
    error ERC7786RecipientInvalidReceiveId();

    /// @dev Thrown when `(gateway, receiveId)` has already been processed.
    error ERC7786RecipientAlreadyProcessed(address gateway, bytes32 receiveId);

    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC7786Recipient
    struct ERC7786RecipientStorage {
        mapping(address gateway => mapping(bytes32 receiveId => bool)) processedMessages;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC7786Recipient")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC7786RecipientStorageLocation =
        0xdc9af1c1511f7f016b1891684025d75672464a11a0bc7a29d5f8a85913fa6b00;

    function _getERC7786RecipientStorage() private pure returns (ERC7786RecipientStorage storage $) {
        assembly {
            $.slot := ERC7786RecipientStorageLocation
        }
    }

    constructor() {
        _disableInitializers();
    }

    function __ERC7786Recipient_init() internal onlyInitializing {
        __ERC165_init_unchained();
        __ERC7786Recipient_init_unchained();
    }

    function __ERC7786Recipient_init_unchained() internal onlyInitializing {}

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
        return _getERC7786RecipientStorage().processedMessages[gateway][receiveId];
    }

    /// @inheritdoc ERC165Upgradeable
    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return interfaceId == type(IERC7786Recipient).interfaceId || super.supportsInterface(interfaceId);
    }

    /**
     * @dev Verify that `receiveId` is non-zero and not yet processed for `gateway`, then mark it processed.
     *      Called before `_processMessage` to prevent reentrancy replay.
     */
    function _checkAndMarkReceiveId(address gateway, bytes32 receiveId) internal virtual {
        if (receiveId == bytes32(0)) revert ERC7786RecipientInvalidReceiveId();
        ERC7786RecipientStorage storage $ = _getERC7786RecipientStorage();
        if ($.processedMessages[gateway][receiveId]) {
            revert ERC7786RecipientAlreadyProcessed(gateway, receiveId);
        }
        $.processedMessages[gateway][receiveId] = true;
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
