// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PackedUserOperation} from "./PackedUserOperation.sol";

/**
 * @title ERC4337Utils
 * @dev Validation-data packing, gas-limit unpacking, paymasterAndData slicing, and canonical
 * EntryPoint address constants for ERC-4337 v0.7 / v0.8 / v0.9.
 */
library ERC4337Utils {
    /// @dev Canonical EntryPoint v0.7 singleton address.
    address internal constant ENTRYPOINT_V07 = 0x0000000071727De22E5E9d8BAf0edAc6f37da032;

    /// @dev Canonical EntryPoint v0.8 singleton address (EIP-712 userOp hashing, EIP-7702).
    address internal constant ENTRYPOINT_V08 = 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108;

    /// @dev Canonical EntryPoint v0.9 singleton address (parallel paymaster signing, getCurrentUserOpHash).
    address internal constant ENTRYPOINT_V09 = 0x433709009B8330FDa32311DF1C2AFA402eD8D009;

    /// @dev Validation result indicating a valid signature with no aggregator and unbounded validity window.
    uint256 internal constant SIG_VALIDATION_SUCCESS = 0;

    /// @dev Validation result indicating signature failure (authorizer = `address(1)`).
    uint256 internal constant SIG_VALIDATION_FAILED = 1;

    /// @dev High bit of a 48-bit validity bound indicating block-number range instead of timestamp (v0.8+).
    uint48 internal constant VALIDITY_BLOCK_RANGE_FLAG = uint48(1) << 47;

    /// @dev Static prefix length of `paymasterAndData`: `address(20) + uint128(16) + uint128(16)`.
    uint256 internal constant PAYMASTER_DATA_OFFSET = 52;

    /**
     * @dev Pack signature status and validity window into ERC-4337 `validationData`.
     *
     * Layout: `validAfter` (bits 208..255) || `validUntil` (bits 160..207) || `authorizer` (bits 0..159).
     *
     * @param sigFailed True if signature validation failed (`authorizer = address(1)`), false for success (`address(0)`).
     * @param validUntil Last valid timestamp (or `0` for unbounded).
     * @param validAfter First valid timestamp.
     * @return validationData Packed 256-bit validation data word.
     */
    function packValidationData(bool sigFailed, uint48 validUntil, uint48 validAfter)
        internal
        pure
        returns (uint256 validationData)
    {
        return (sigFailed ? SIG_VALIDATION_FAILED : SIG_VALIDATION_SUCCESS) | (uint256(validUntil) << 160)
            | (uint256(validAfter) << 208);
    }

    /**
     * @dev Pack an aggregator (or status address) and validity window into ERC-4337 `validationData`.
     * @param aggregator `address(0)` for valid, `address(1)` for failed, or an `IAggregator` address.
     * @param validUntil Last valid timestamp (or `0` for unbounded).
     * @param validAfter First valid timestamp.
     * @return validationData Packed 256-bit validation data word.
     */
    function packValidationData(address aggregator, uint48 validUntil, uint48 validAfter)
        internal
        pure
        returns (uint256 validationData)
    {
        return uint256(uint160(aggregator)) | (uint256(validUntil) << 160) | (uint256(validAfter) << 208);
    }

    /**
     * @dev Unpack ERC-4337 `validationData`. Per spec, `validUntil == 0` is normalized to `type(uint48).max`.
     * @param validationData Packed 256-bit validation data word.
     * @return aggregator Authorizer address (`address(0)` valid, `address(1)` failed, or aggregator).
     * @return validUntil Normalized upper bound (`type(uint48).max` when stored as `0`).
     * @return validAfter Lower validity bound.
     */
    function parseValidationData(uint256 validationData)
        internal
        pure
        returns (address aggregator, uint48 validUntil, uint48 validAfter)
    {
        aggregator = address(uint160(validationData));
        validUntil = uint48(validationData >> 160);
        if (validUntil == 0) {
            validUntil = type(uint48).max;
        }
        validAfter = uint48(validationData >> 208);
    }

    /**
     * @dev Intersect account and paymaster `validationData` time ranges and combine signature status.
     *
     * Both inputs must use the same validity domain (timestamps or block numbers). If either side
     * reports `SIG_VALIDATION_FAILED` (`address(1)`), the combined authorizer is `address(1)`;
     * otherwise the account's authorizer (which may be `address(0)` or an aggregator) is preserved.
     *
     * @param accountValidationData Validation data returned by the account.
     * @param paymasterValidationData Validation data returned by the paymaster.
     * @return combined Packed intersection of both validation words.
     */
    function intersectTimeRange(uint256 accountValidationData, uint256 paymasterValidationData)
        internal
        pure
        returns (uint256 combined)
    {
        (address accAgg, uint48 accUntil, uint48 accAfter) = parseValidationData(accountValidationData);
        (address pmAgg, uint48 pmUntil, uint48 pmAfter) = parseValidationData(paymasterValidationData);

        address aggregator;
        if (accAgg == address(1) || pmAgg == address(1)) {
            aggregator = address(1);
        } else if (accAgg != address(0)) {
            aggregator = accAgg;
        } else {
            aggregator = pmAgg;
        }

        uint48 validAfter = accAfter > pmAfter ? accAfter : pmAfter;
        uint48 validUntil = accUntil < pmUntil ? accUntil : pmUntil;
        if (validUntil == type(uint48).max) {
            validUntil = 0;
        }

        return packValidationData(aggregator, validUntil, validAfter);
    }

    /// @dev Extract the high 128 bits of a packed `bytes32` pair.
    function unpackHigh128(bytes32 packed) internal pure returns (uint128) {
        return uint128(uint256(packed) >> 128);
    }

    /// @dev Extract the low 128 bits of a packed `bytes32` pair.
    function unpackLow128(bytes32 packed) internal pure returns (uint128) {
        return uint128(uint256(packed));
    }

    /// @dev Return `verificationGasLimit` from `userOp.accountGasLimits`.
    function verificationGasLimit(PackedUserOperation calldata userOp) internal pure returns (uint128) {
        return unpackHigh128(userOp.accountGasLimits);
    }

    /// @dev Return `callGasLimit` from `userOp.accountGasLimits`.
    function callGasLimit(PackedUserOperation calldata userOp) internal pure returns (uint128) {
        return unpackLow128(userOp.accountGasLimits);
    }

    /// @dev Return `maxPriorityFeePerGas` from `userOp.gasFees`.
    function maxPriorityFeePerGas(PackedUserOperation calldata userOp) internal pure returns (uint128) {
        return unpackHigh128(userOp.gasFees);
    }

    /// @dev Return `maxFeePerGas` from `userOp.gasFees`.
    function maxFeePerGas(PackedUserOperation calldata userOp) internal pure returns (uint128) {
        return unpackLow128(userOp.gasFees);
    }

    /**
     * @dev Slice `paymasterAndData` into its v0.7+ static header and trailing `paymasterData`.
     * Returns zero values and empty slice if `paymasterAndData.length < PAYMASTER_DATA_OFFSET` (52 bytes).
     *
     * @param paymasterAndData Raw `userOp.paymasterAndData` bytes.
     * @return paymaster Paymaster contract address.
     * @return paymasterVerificationGasLimit Gas limit for `validatePaymasterUserOp`.
     * @return paymasterPostOpGasLimit Gas limit for `postOp`.
     * @return paymasterData Remaining paymaster-specific bytes after offset 52.
     */
    function parsePaymasterStatic(bytes calldata paymasterAndData)
        internal
        pure
        returns (
            address paymaster,
            uint128 paymasterVerificationGasLimit,
            uint128 paymasterPostOpGasLimit,
            bytes calldata paymasterData
        )
    {
        if (paymasterAndData.length < PAYMASTER_DATA_OFFSET) {
            return (address(0), 0, 0, paymasterAndData[0:0]);
        }
        paymaster = address(bytes20(paymasterAndData[0:20]));
        paymasterVerificationGasLimit = uint128(bytes16(paymasterAndData[20:36]));
        paymasterPostOpGasLimit = uint128(bytes16(paymasterAndData[36:52]));
        paymasterData = paymasterAndData[52:];
    }
}
