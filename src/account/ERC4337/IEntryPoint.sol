// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PackedUserOperation} from "./PackedUserOperation.sol";
import {IAggregator} from "./IAggregator.sol";
import {IStakeManager} from "./IStakeManager.sol";
import {INonceManager} from "./INonceManager.sol";
import {ISenderCreator} from "./ISenderCreator.sol";

/**
 * @title IEntryPoint
 * @dev Canonical ERC-4337 v0.8 EntryPoint interface (EIP-712 userOp hashing and EIP-7702 support).
 *
 * Consumers target the canonical EntryPoint singleton rather than redeploying EntryPoint:
 * - v0.7: `0x0000000071727De22E5E9d8BAf0edAc6f37da032`
 * - v0.8: `0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108`
 * - v0.9: `0x433709009B8330FDa32311DF1C2AFA402eD8D009` (adds `getCurrentUserOpHash()` and parallel paymaster signing)
 */
interface IEntryPoint is IStakeManager, INonceManager {
    /// @dev Batch of user operations validated by a shared signature aggregator.
    struct UserOpsPerAggregator {
        PackedUserOperation[] userOps;
        IAggregator aggregator;
        bytes signature;
    }

    event UserOperationEvent(
        bytes32 indexed userOpHash,
        address indexed sender,
        address indexed paymaster,
        uint256 nonce,
        bool success,
        uint256 actualGasCost,
        uint256 actualGasUsed
    );

    event AccountDeployed(bytes32 indexed userOpHash, address indexed sender, address factory, address paymaster);

    event UserOperationRevertReason(
        bytes32 indexed userOpHash, address indexed sender, uint256 nonce, bytes revertReason
    );

    event PostOpRevertReason(bytes32 indexed userOpHash, address indexed sender, uint256 nonce, bytes revertReason);

    event UserOperationPrefundTooLow(bytes32 indexed userOpHash, address indexed sender, uint256 nonce);

    event BeforeExecution();

    event SignatureAggregatorChanged(address indexed aggregator);

    event EIP7702AccountInitialized(bytes32 indexed userOpHash, address indexed sender);

    error FailedOp(uint256 opIndex, string reason);
    error FailedOpWithRevert(uint256 opIndex, string reason, bytes inner);
    error SenderAddressResult(address sender);
    error SignatureValidationFailed(address aggregator);
    error DelegateAndRevert(bool success, bytes ret);

    /**
     * @dev Execute a batch of user operations and compensate `beneficiary` for gas.
     * @param ops Array of packed user operations.
     * @param beneficiary Address receiving gas fee compensation.
     */
    function handleOps(PackedUserOperation[] calldata ops, address payable beneficiary) external;

    /**
     * @dev Execute batches of user operations with aggregated signatures.
     * @param opsPerAggregator Operations grouped by signature aggregator.
     * @param beneficiary Address receiving gas fee compensation.
     */
    function handleAggregatedOps(UserOpsPerAggregator[] calldata opsPerAggregator, address payable beneficiary) external;

    /**
     * @dev Compute the canonical hash of `userOp` for this EntryPoint and chain.
     * @param userOp The packed user operation.
     * @return The EIP-712 user operation hash (v0.8+).
     */
    function getUserOpHash(PackedUserOperation calldata userOp) external view returns (bytes32);

    /**
     * @dev Compute the counterfactual sender address by reverting with `SenderAddressResult(sender)`.
     * @param initCode Factory address followed by initialization calldata.
     */
    function getSenderAddress(bytes memory initCode) external;

    /**
     * @dev Delegate-call `target` with `data` and always revert with `DelegateAndRevert(success, ret)`.
     * @param target Target contract to delegatecall.
     * @param data Calldata forwarded to `target`.
     */
    function delegateAndRevert(address target, bytes memory data) external;

    /// @dev Return the EntryPoint's `ISenderCreator` helper contract.
    function senderCreator() external view returns (ISenderCreator);
}
