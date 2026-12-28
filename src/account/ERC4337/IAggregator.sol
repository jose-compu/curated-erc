// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PackedUserOperation} from "./PackedUserOperation.sol";

/**
 * @title IAggregator
 * @dev ERC-4337 signature aggregator interface for batching signatures across multiple user operations.
 */
interface IAggregator {
    /**
     * @dev Validate an aggregated signature over a batch of user operations. MUST revert if invalid.
     * @param userOps Array of user operations covered by the aggregated signature.
     * @param signature Aggregated signature bytes.
     */
    function validateSignatures(PackedUserOperation[] calldata userOps, bytes calldata signature) external view;

    /**
     * @dev Validate a single user operation's signature and return an alternative signature for aggregation.
     * @param userOp The user operation to validate.
     * @return sigForUserOp Normalized signature bytes to pass into `aggregateSignatures`.
     */
    function validateUserOpSignature(PackedUserOperation calldata userOp)
        external
        view
        returns (bytes memory sigForUserOp);

    /**
     * @dev Aggregate multiple user operation signatures into a single signature.
     * @param userOps Array of user operations whose signatures should be aggregated.
     * @return aggregatedSignature Combined signature bytes.
     */
    function aggregateSignatures(PackedUserOperation[] calldata userOps)
        external
        view
        returns (bytes memory aggregatedSignature);
}
