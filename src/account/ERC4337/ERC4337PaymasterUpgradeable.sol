// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {PackedUserOperation} from "./PackedUserOperation.sol";
import {IPaymaster} from "./IPaymaster.sol";
import {IEntryPoint} from "./IEntryPoint.sol";

/**
 * @title ERC4337PaymasterUpgradeable
 * @dev Upgradeable abstract ERC-4337 v0.8 paymaster base contract with ERC-7201 namespaced storage.
 */
abstract contract ERC4337PaymasterUpgradeable is Initializable, IPaymaster {
    error ERC4337ZeroEntryPoint();
    error ERC4337ZeroOwner();
    error ERC4337ZeroAddress();
    error ERC4337UnauthorizedCaller(address caller);
    error ERC4337UnexpectedPostOpMode(PostOpMode mode);

    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC4337Paymaster
    struct ERC4337PaymasterStorage {
        IEntryPoint entryPoint;
        address owner;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC4337Paymaster")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC4337PaymasterStorageLocation =
        0x262d232477aca8b1978385419ed936fcda9b9d064a792c296312819c22f7a500;

    function _getERC4337PaymasterStorage() private pure returns (ERC4337PaymasterStorage storage $) {
        assembly {
            $.slot := ERC4337PaymasterStorageLocation
        }
    }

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

    constructor() {
        _disableInitializers();
    }

    function __ERC4337Paymaster_init(IEntryPoint entryPoint_, address initialOwner) internal onlyInitializing {
        __ERC4337Paymaster_init_unchained(entryPoint_, initialOwner);
    }

    function __ERC4337Paymaster_init_unchained(IEntryPoint entryPoint_, address initialOwner)
        internal
        onlyInitializing
    {
        if (address(entryPoint_) == address(0)) revert ERC4337ZeroEntryPoint();
        if (initialOwner == address(0)) revert ERC4337ZeroOwner();
        ERC4337PaymasterStorage storage $ = _getERC4337PaymasterStorage();
        $.entryPoint = entryPoint_;
        $.owner = initialOwner;
        emit OwnershipTransferred(address(0), initialOwner);
    }

    /// @dev Return the EntryPoint singleton this paymaster trusts.
    function entryPoint() public view virtual returns (IEntryPoint) {
        return _getERC4337PaymasterStorage().entryPoint;
    }

    /// @dev Return the current owner authorized to manage deposits and stake.
    function owner() public view virtual returns (address) {
        return _getERC4337PaymasterStorage().owner;
    }

    /**
     * @dev Transfer paymaster ownership to `newOwner`.
     * @param newOwner Non-zero address of the new owner.
     */
    function transferOwnership(address newOwner) public virtual onlyOwner {
        if (newOwner == address(0)) revert ERC4337ZeroOwner();
        ERC4337PaymasterStorage storage $ = _getERC4337PaymasterStorage();
        address previous = $.owner;
        $.owner = newOwner;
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
     * @dev Optional post-operation settlement hook.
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
