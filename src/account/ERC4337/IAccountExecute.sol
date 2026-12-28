// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PackedUserOperation} from "./PackedUserOperation.sol";

/**
 * @title IAccountExecute
 * @dev Optional ERC-4337 execution interface. When `userOp.callData` begins with
 * `IAccountExecute.executeUserOp.selector` (`0x8dd7712f`), EntryPoint invokes this method
 * passing the full `PackedUserOperation` and `userOpHash`.
 */
interface IAccountExecute {
    /**
     * @dev Execute a user operation directly with access to the full operation struct and hash.
     * @param userOp The packed user operation being executed.
     * @param userOpHash Hash of the user operation.
     */
    function executeUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash) external;
}
