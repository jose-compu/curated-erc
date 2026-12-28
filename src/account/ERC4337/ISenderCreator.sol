// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title ISenderCreator
 * @dev ERC-4337 v0.8 EntryPoint helper interface for deploying counterfactual accounts and
 * initializing EIP-7702 delegated accounts.
 */
interface ISenderCreator {
    /**
     * @dev Deploy a sender account from `initCode` (`factory (20B) || factoryCalldata`).
     * @param initCode Factory address followed by initialization calldata.
     * @return sender Newly deployed account address, or `address(0)` on failure.
     */
    function createSender(bytes calldata initCode) external returns (address sender);

    /**
     * @dev Invoke `initCallData` on an EIP-7702 delegated account during its first UserOperation.
     * @param sender The EIP-7702 delegated EOA address.
     * @param initCallData Initialization calldata to execute on `sender`.
     */
    function initEip7702Sender(address sender, bytes memory initCallData) external;
}
