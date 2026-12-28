// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PackedUserOperation} from "./PackedUserOperation.sol";

/**
 * @title IPaymaster
 * @dev ERC-4337 paymaster interface for gas sponsorship and post-operation settlement (v0.7 / v0.8 / v0.9).
 */
interface IPaymaster {
    /// @dev Execution outcome passed by the EntryPoint into `postOp`.
    enum PostOpMode {
        /// @dev User operation execution succeeded.
        opSucceeded,
        /// @dev User operation execution reverted; paymaster still pays gas.
        opReverted,
        /// @dev Reserved enum value; EntryPoint v0.7+ does not invoke `postOp` with this mode.
        postOpReverted
    }

    /**
     * @dev Validate whether the paymaster agrees to sponsor the user operation.
     * @param userOp The packed user operation.
     * @param userOpHash Hash of the user operation.
     * @param maxCost Maximum wei this operation can cost the paymaster.
     * @return context Arbitrary data forwarded to `postOp`; empty skips `postOp`.
     * @return validationData Packed `(sigFailed, validUntil, validAfter)` validation result.
     */
    function validatePaymasterUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 maxCost)
        external
        returns (bytes memory context, uint256 validationData);

    /**
     * @dev Post-operation handler invoked by the EntryPoint when `context` is non-empty.
     * @param mode Whether the user operation succeeded or reverted.
     * @param context Context bytes returned by `validatePaymasterUserOp`.
     * @param actualGasCost Actual gas cost paid so far (excluding this `postOp` call).
     * @param actualUserOpFeePerGas Effective gas price of this user operation.
     */
    function postOp(PostOpMode mode, bytes calldata context, uint256 actualGasCost, uint256 actualUserOpFeePerGas)
        external;
}
