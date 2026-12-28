// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title PackedUserOperation
 * @dev Packed user operation struct defined by ERC-4337 v0.7+ (unchanged in v0.8 and v0.9).
 *
 * Packing layout:
 * - `accountGasLimits`: `verificationGasLimit` (high 128 bits) || `callGasLimit` (low 128 bits)
 * - `gasFees`: `maxPriorityFeePerGas` (high 128 bits) || `maxFeePerGas` (low 128 bits)
 * - `paymasterAndData`: empty, or `paymaster` (20B) || `paymasterVerificationGasLimit` (16B) ||
 *   `paymasterPostOpGasLimit` (16B) || `paymasterData` (variable)
 */
struct PackedUserOperation {
    address sender;
    uint256 nonce;
    bytes initCode;
    bytes callData;
    bytes32 accountGasLimits;
    uint256 preVerificationGas;
    bytes32 gasFees;
    bytes paymasterAndData;
    bytes signature;
}
