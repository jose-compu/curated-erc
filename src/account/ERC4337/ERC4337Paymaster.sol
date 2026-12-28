// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PackedUserOperation} from "./PackedUserOperation.sol";
import {IPaymaster} from "./IPaymaster.sol";
import {IEntryPoint} from "./IEntryPoint.sol";

/**
 * @title ERC4337Paymaster
 * @dev Abstract ERC-4337 v0.8 paymaster base contract with EntryPoint deposit/stake forwarding
 * and owner-gated treasury controls.
 *
 * Subclasses MUST implement `_validatePaymasterUserOp` and MAY override `_postOp` when
 * settlement after operation execution is required.
 */
abstract contract ERC4337Paymaster is IPaymaster {
    error ERC4337ZeroEntryPoint();
    error ERC4337ZeroOwner();
    error ERC4337ZeroAddress();
    error ERC4337UnauthorizedCaller(address caller);
    error ERC4337UnexpectedPostOpMode(PostOpMode mode);

    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    IEntryPoint private immutable _entryPoint;
    address private _owner;

    /// @dev Restrict caller to the configured EntryPoint.
    modifier onlyEntryPoint() {
        _checkEntryPoint();
        _;
    }

    /// @dev Restrict caller to the paymaster owner.
    modifier onlyOwner() {
        _checkOwner();
        _;
    }

    /**
     * @dev Pin the EntryPoint singleton and set the initial paymaster owner.
     * @param entryPoint_ Canonical EntryPoint contract address.
     * @param initialOwner Owner authorized to withdraw deposits, manage stake, and transfer ownership.
     */
    constructor(IEntryPoint entryPoint_, address initialOwner) {
        if (address(entryPoint_) == address(0)) revert ERC4337ZeroEntryPoint();
        if (initialOwner == address(0)) revert ERC4337ZeroOwner();
        _entryPoint = entryPoint_;
        _owner = initialOwner;
        emit OwnershipTransferred(address(0), initialOwner);
    }

    /// @dev Return the EntryPoint singleton this paymaster trusts.
    function entryPoint() public view virtual returns (IEntryPoint) {
        return _entryPoint;
    }

    /// @dev Return the current owner authorized to manage deposits and stake.
    function owner() public view virtual returns (address) {
        return _owner;
    }

    /**
     * @dev Transfer paymaster ownership to `newOwner`.
     * @param newOwner Non-zero address of the new owner.
     */
    function transferOwnership(address newOwner) public virtual onlyOwner {
        if (newOwner == address(0)) revert ERC4337ZeroOwner();
        address previous = _owner;
        _owner = newOwner;
        emit OwnershipTransferred(previous, newOwner);
    }

    /// @inheritdoc IPaymaster
    function validatePaymasterUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 maxCost)
        external
        virtual
        override
        onlyEntryPoint
        returns (bytes memory context, uint256 validationData)
    {
        return _validatePaymasterUserOp(userOp, userOpHash, maxCost);
    }

    /// @inheritdoc IPaymaster
    function postOp(PostOpMode mode, bytes calldata context, uint256 actualGasCost, uint256 actualUserOpFeePerGas)
        external
        virtual
        override
        onlyEntryPoint
    {
        if (mode == PostOpMode.postOpReverted) {
            revert ERC4337UnexpectedPostOpMode(mode);
        }
        _postOp(mode, context, actualGasCost, actualUserOpFeePerGas);
    }

    /// @dev Return this paymaster's gas deposit held in the EntryPoint.
    function getDeposit() public view virtual returns (uint256) {
        return entryPoint().balanceOf(address(this));
    }

    /// @dev Deposit `msg.value` into the EntryPoint on behalf of this paymaster.
    function deposit() public payable virtual {
        entryPoint().depositTo{value: msg.value}(address(this));
    }

    /**
     * @dev Withdraw `amount` from this paymaster's EntryPoint gas deposit to `withdrawAddress`.
     * @param withdrawAddress Non-zero recipient address.
     * @param amount Wei to withdraw.
     */
    function withdrawTo(address payable withdrawAddress, uint256 amount) public virtual onlyOwner {
        if (withdrawAddress == address(0)) revert ERC4337ZeroAddress();
        entryPoint().withdrawTo(withdrawAddress, amount);
    }

    /**
     * @dev Add `msg.value` to this paymaster's EntryPoint stake with `unstakeDelaySec`.
     * @param unstakeDelaySec Minimum unstaking delay in seconds.
     */
    function addStake(uint32 unstakeDelaySec) external payable virtual onlyOwner {
        entryPoint().addStake{value: msg.value}(unstakeDelaySec);
    }

    /// @dev Begin the unstaking delay on the EntryPoint.
    function unlockStake() external virtual onlyOwner {
        entryPoint().unlockStake();
    }

    /**
     * @dev Withdraw unlocked stake from the EntryPoint to `withdrawAddress`.
     * @param withdrawAddress Non-zero recipient address.
     */
    function withdrawStake(address payable withdrawAddress) external virtual onlyOwner {
        if (withdrawAddress == address(0)) revert ERC4337ZeroAddress();
        entryPoint().withdrawStake(withdrawAddress);
    }

    /**
     * @dev Subclass sponsorship policy hook. Must be implemented explicitly so a bare subclass
     * cannot sponsor operations by accident.
     */
    function _validatePaymasterUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 maxCost)
        internal
        virtual
        returns (bytes memory context, uint256 validationData);

    /**
     * @dev Optional post-operation settlement hook. Empty by default; subclasses that return a
     * non-empty `context` should override this to account for actual gas used.
     */
    function _postOp(PostOpMode mode, bytes calldata context, uint256 actualGasCost, uint256 actualUserOpFeePerGas)
        internal
        virtual
    {
        (mode, context, actualGasCost, actualUserOpFeePerGas);
    }

    function _checkEntryPoint() internal view virtual {
        if (msg.sender != address(entryPoint())) {
            revert ERC4337UnauthorizedCaller(msg.sender);
        }
    }

    function _checkOwner() internal view virtual {
        if (msg.sender != owner()) {
            revert ERC4337UnauthorizedCaller(msg.sender);
        }
    }
}
