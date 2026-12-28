// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IStakeManager
 * @dev ERC-4337 EntryPoint deposit and stake management interface.
 */
interface IStakeManager {
    /// @dev Deposit and stake state tracked per account, paymaster, or factory.
    struct DepositInfo {
        uint256 deposit;
        bool staked;
        uint112 stake;
        uint32 unstakeDelaySec;
        uint48 withdrawTime;
    }

    event Deposited(address indexed account, uint256 totalDeposit);
    event Withdrawn(address indexed account, address withdrawAddress, uint256 amount);
    event StakeLocked(address indexed account, uint256 totalStaked, uint256 unstakeDelaySec);
    event StakeUnlocked(address indexed account, uint256 withdrawTime);
    event StakeWithdrawn(address indexed account, address withdrawAddress, uint256 amount);

    /// @dev Return the full deposit and stake record for `account`.
    function getDepositInfo(address account) external view returns (DepositInfo memory info);

    /// @dev Return the gas deposit balance for `account`.
    function balanceOf(address account) external view returns (uint256);

    /// @dev Add `msg.value` to `account`'s gas deposit.
    function depositTo(address account) external payable;

    /// @dev Add `msg.value` to the caller's stake and lock it for at least `unstakeDelaySec`.
    function addStake(uint32 unstakeDelaySec) external payable;

    /// @dev Begin the unstaking delay for the caller's stake.
    function unlockStake() external;

    /// @dev Withdraw unlocked stake to `withdrawAddress`.
    function withdrawStake(address payable withdrawAddress) external;

    /// @dev Withdraw `withdrawAmount` from the caller's gas deposit to `withdrawAddress`.
    function withdrawTo(address payable withdrawAddress, uint256 withdrawAmount) external;
}
