// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PackedUserOperation} from "./PackedUserOperation.sol";
import {IAccount} from "./IAccount.sol";
import {IAccountExecute} from "./IAccountExecute.sol";
import {IEntryPoint} from "./IEntryPoint.sol";

/**
 * @title ERC4337Account
 * @dev Abstract ERC-4337 v0.8 smart account base contract targeting a canonical EntryPoint singleton.
 *
 * Subclasses MUST implement `_validateSignature` (returning `SIG_VALIDATION_FAILED` rather than
 * reverting on invalid signatures) and MAY override `_validateNonce`, `_payPrefund`, or `_executeUserOp`.
 */
abstract contract ERC4337Account is IAccount, IAccountExecute {
    error ERC4337ZeroEntryPoint();
    error ERC4337UnauthorizedCaller(address caller);
    error ERC4337BatchLengthMismatch();
    error ERC4337ExecuteFailed(bytes returndata);
    error ERC4337MustOverride();

    IEntryPoint private immutable _entryPoint;

    /// @dev Restrict caller to the configured EntryPoint.
    modifier onlyEntryPoint() {
        _checkEntryPoint();
        _;
    }

    /// @dev Restrict caller to the configured EntryPoint or the account itself (for batched/self calls).
    modifier onlyEntryPointOrSelf() {
        _checkEntryPointOrSelf();
        _;
    }

    /**
     * @dev Pin the EntryPoint singleton address at deployment.
     * @param entryPoint_ Canonical EntryPoint contract address.
     */
    constructor(IEntryPoint entryPoint_) {
        if (address(entryPoint_) == address(0)) revert ERC4337ZeroEntryPoint();
        _entryPoint = entryPoint_;
    }

    /// @dev Accept native ETH for prefunding user operations and receiving transfers.
    receive() external payable virtual {}

    /// @dev Return the EntryPoint singleton this account trusts.
    function entryPoint() public view virtual returns (IEntryPoint) {
        return _entryPoint;
    }

    /// @dev Return the next sequential nonce on channel `0` from the EntryPoint.
    function getNonce() public view virtual returns (uint256) {
        return entryPoint().getNonce(address(this), 0);
    }

    /// @dev Return the next sequential nonce on channel `key` from the EntryPoint.
    function getNonce(uint192 key) public view virtual returns (uint256) {
        return entryPoint().getNonce(address(this), key);
    }

    /// @dev Return this account's current gas deposit held in the EntryPoint.
    function getDeposit() public view virtual returns (uint256) {
        return entryPoint().balanceOf(address(this));
    }

    /// @dev Deposit `msg.value` into the EntryPoint on behalf of this account.
    function addDeposit() public payable virtual {
        entryPoint().depositTo{value: msg.value}(address(this));
    }

    /// @inheritdoc IAccount
    function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
        external
        virtual
        override
        onlyEntryPoint
        returns (uint256 validationData)
    {
        validationData = _validateSignature(userOp, userOpHash);
        _validateNonce(userOp.nonce);
        _payPrefund(missingAccountFunds);
    }

    /**
     * @dev Execute a single external call from this account.
     * @param target Destination address.
     * @param value Native ETH value in wei.
     * @param data Calldata forwarded to `target`.
     * @return result Raw return bytes from `target`.
     */
    function execute(address target, uint256 value, bytes calldata data)
        external
        virtual
        onlyEntryPointOrSelf
        returns (bytes memory result)
    {
        return _call(target, value, data);
    }

    /**
     * @dev Execute a batch of external calls atomically in order.
     * @param targets Destination addresses.
     * @param values Native ETH values in wei.
     * @param datas Calldata arrays forwarded to each target.
     * @return results Raw return bytes from each call.
     */
    function executeBatch(address[] calldata targets, uint256[] calldata values, bytes[] calldata datas)
        external
        virtual
        onlyEntryPointOrSelf
        returns (bytes[] memory results)
    {
        uint256 len = targets.length;
        if (len != values.length || len != datas.length) {
            revert ERC4337BatchLengthMismatch();
        }
        results = new bytes[](len);
        for (uint256 i = 0; i < len; ++i) {
            results[i] = _call(targets[i], values[i], datas[i]);
        }
    }

    /// @inheritdoc IAccountExecute
    function executeUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash)
        external
        virtual
        override
        onlyEntryPoint
    {
        _executeUserOp(userOp, userOpHash);
    }

    /**
     * @dev Validate `userOp.signature` against `userOpHash`.
     * MUST return `ERC4337Utils.SIG_VALIDATION_FAILED` (1) instead of reverting on bad signatures.
     */
    function _validateSignature(PackedUserOperation calldata userOp, bytes32 userOpHash)
        internal
        virtual
        returns (uint256 validationData);

    /**
     * @dev Optional nonce policy hook. EntryPoint already enforces 2D nonce uniqueness; subclasses may
     * restrict keys or sequence rules here.
     */
    function _validateNonce(uint256 nonce) internal view virtual {
        (nonce);
    }

    /**
     * @dev Transfer `missingAccountFunds` to `msg.sender` (the EntryPoint).
     * Intentionally ignores call failure per the canonical ERC-4337 BaseAccount pattern because
     * EntryPoint verifies its own deposit increase immediately afterward.
     */
    function _payPrefund(uint256 missingAccountFunds) internal virtual {
        if (missingAccountFunds != 0) {
            (bool success,) = payable(msg.sender).call{value: missingAccountFunds}("");
            (success);
        }
    }

    /**
     * @dev Hook invoked by `executeUserOp`. Reverts by default so subclasses must opt in explicitly.
     */
    function _executeUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash) internal virtual {
        (userOp, userOpHash);
        revert ERC4337MustOverride();
    }

    /// @dev Execute a low-level call and bubble up the callee's revert data when present.
    function _call(address target, uint256 value, bytes memory data) internal returns (bytes memory result) {
        bool success;
        (success, result) = target.call{value: value}(data);
        if (!success) {
            if (result.length > 0) {
                assembly ("memory-safe") {
                    revert(add(result, 0x20), mload(result))
                }
            }
            revert ERC4337ExecuteFailed(result);
        }
    }

    function _checkEntryPoint() internal view virtual {
        if (msg.sender != address(entryPoint())) {
            revert ERC4337UnauthorizedCaller(msg.sender);
        }
    }

    function _checkEntryPointOrSelf() internal view virtual {
        if (msg.sender != address(entryPoint()) && msg.sender != address(this)) {
            revert ERC4337UnauthorizedCaller(msg.sender);
        }
    }
}
