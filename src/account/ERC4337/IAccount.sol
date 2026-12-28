// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PackedUserOperation} from "./PackedUserOperation.sol";

/**
 * @title IAccount
 * @dev Core ERC-4337 smart account validation interface (v0.7 / v0.8 / v0.9).
 */
interface IAccount {
    /**
     * @dev Validate a user operation's signature and nonce, and pay any missing prefund to the EntryPoint.
     *
     * MUST return `SIG_VALIDATION_FAILED` (1) on signature failure rather than reverting, so bundlers
     * can simulate time-range and gas estimation accurately.
     *
     * @param userOp The packed user operation to validate.
     * @param userOpHash Hash of the user operation (EIP-712 typed hash in EntryPoint v0.8+).
     * @param missingAccountFunds Minimum wei the account must transfer to the EntryPoint.
     * @return validationData Packed `(aggregator, validUntil, validAfter)` validation result.
     */
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
        external
        returns (uint256 validationData);
}
