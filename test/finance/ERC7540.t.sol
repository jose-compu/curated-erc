// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ERC7540} from "../../src/finance/ERC7540/ERC7540.sol";
import {ERC7540Upgradeable} from "../../src/finance/ERC7540/ERC7540Upgradeable.sol";
import {IERC7540Deposit, IERC7540Redeem, IERC7540Operator} from "../../src/finance/ERC7540/IERC7540.sol";
import {IERC7575Share} from "../../src/finance/ERC7575/IERC7575.sol";
import {IERC4626} from "../../src/finance/ERC4626/IERC4626.sol";
import {StorageSlot7201} from "../../src/utils/StorageSlot7201.sol";
import {ERC4626} from "../../src/finance/ERC4626/ERC4626.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract MockAsset7540 is ERC20 {
    constructor() ERC20("Asset", "AST") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract AsyncVault is ERC7540 {
    constructor(IERC20 asset_, address manager_) ERC20("Async", "aV") ERC7540(asset_, manager_) {}
}

/// @dev README usage sample. Keeping it here makes a missing import fail the build.
contract MyAsyncVault is ERC7540 {
    constructor(IERC20 asset_, address manager_) ERC20("Async Vault", "avMY") ERC7540(asset_, manager_) {}
}

contract AsyncVaultUpgradeable is ERC7540Upgradeable {
    function initialize(IERC20 asset_, string memory name_, string memory symbol_, address manager_)
        external
        initializer
    {
        __ERC7540_init(asset_, name_, symbol_, manager_);
    }
}

enum ReentrantAction {
    None,
    FulfillDeposit,
    ClaimDeposit
}

contract ReentrantAsset is ERC20 {
    AsyncVault public vault;
    address public controller;
    uint256 public fulfillAssets;
    ReentrantAction public action;

    constructor() ERC20("Re", "RE") {}

    function configure(AsyncVault vault_, ReentrantAction action_, address controller_, uint256 assets_) external {
        vault = vault_;
        action = action_;
        controller = controller_;
        fulfillAssets = assets_;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (action != ReentrantAction.None && to == address(vault)) {
            if (action == ReentrantAction.FulfillDeposit) {
                vault.fulfillDeposit(controller, fulfillAssets);
            } else {
                vault.deposit(fulfillAssets, from, controller);
            }
        }
        return super.transferFrom(from, to, amount);
    }
}

contract FeeOnTransfer7540 is ERC20 {
    constructor() ERC20("Fee", "FEE") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        uint256 fee = amount / 10;
        _spendAllowance(from, _msgSender(), amount);
        _transfer(from, to, amount - fee);
        return true;
    }
}

interface IAsyncClaim {
    function requestDeposit(uint256 assets, address controller, address owner) external returns (uint256);
    function fulfillDeposit(address controller, uint256 assets) external;
    function deposit(uint256 assets, address receiver, address controller) external returns (uint256 shares);
    function mint(uint256 shares, address receiver, address controller) external returns (uint256 assets);
    function maxDeposit(address controller) external view returns (uint256);
    function balanceOf(address account) external view returns (uint256);
    function requestRedeem(uint256 shares, address controller, address owner) external returns (uint256);
    function fulfillRedeem(address controller, uint256 shares) external;
    function withdraw(uint256 assets, address receiver, address controller) external returns (uint256 shares);
    function maxWithdraw(address controller) external view returns (uint256);
    function maxRedeem(address controller) external view returns (uint256);
}

contract ERC7540Test is Test {
    MockAsset7540 internal asset;
    AsyncVault internal vault;
    address internal manager = makeAddr("manager");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal operator = makeAddr("operator");

    function setUp() public {
        asset = new MockAsset7540();
        vault = new AsyncVault(asset, manager);
        asset.mint(alice, 2_000_000 ether);
        asset.mint(bob, 2_000_000 ether);
    }

    function _approveAsset(address who, uint256 amount) internal {
        vm.prank(who);
        asset.approve(address(vault), amount);
    }

    function _fulfillDeposit(address controller, uint256 amount) internal {
        _approveAsset(controller, amount);
        vm.startPrank(controller);
        vault.requestDeposit(amount, controller, controller);
        vm.stopPrank();
        vm.startPrank(manager);
        vault.fulfillDeposit(controller, amount);
        vm.stopPrank();
    }

    function _seedVault(uint256 amount) internal returns (uint256 shares) {
        _fulfillDeposit(alice, amount);
        vm.prank(alice);
        return vault.deposit(amount, alice, alice);
    }

    function test_share_isSelf() public view {
        assertEq(vault.share(), address(vault));
    }

    function test_vault_matchesAsset() public view {
        assertEq(vault.vault(address(asset)), address(vault));
        assertEq(vault.vault(address(0xdead)), address(0));
    }

    function test_interfaceIds() public view {
        assertTrue(type(IERC7540Deposit).interfaceId == 0xce3bbe50);
        assertTrue(type(IERC7540Redeem).interfaceId == 0x620ee8e4);
        assertTrue(type(IERC7540Operator).interfaceId == 0xe3bc4e65);
        assertTrue(vault.supportsInterface(0x2f0a18c5));
        assertTrue(vault.supportsInterface(type(IERC7575Share).interfaceId));
        assertTrue(vault.supportsInterface(type(IERC4626).interfaceId));
        assertTrue(vault.supportsInterface(type(IERC165).interfaceId));
    }

    function test_requestDeposit_locksAndEmits() public {
        _approveAsset(alice, 100 ether);
        vm.prank(alice);
        vm.expectEmit(true, true, true, true);
        emit IERC7540Deposit.DepositRequest(alice, alice, 0, alice, 100 ether);
        uint256 id = vault.requestDeposit(100 ether, alice, alice);
        assertEq(id, 0);
        assertEq(vault.pendingDepositRequest(0, alice), 100 ether);
        assertEq(vault.claimableDepositRequest(0, alice), 0);
        assertEq(vault.balanceOf(alice), 0);
        assertEq(asset.balanceOf(address(vault)), 100 ether);
    }

    function test_requestDeposit_operator() public {
        vm.prank(alice);
        vault.setOperator(operator, true);
        _approveAsset(alice, 50 ether);
        vm.prank(operator);
        vault.requestDeposit(50 ether, operator, alice);
        assertEq(vault.pendingDepositRequest(0, operator), 50 ether);
        assertEq(asset.balanceOf(alice), 2_000_000 ether - 50 ether);
    }

    function test_requestDeposit_revert_unauthorized() public {
        _approveAsset(alice, 1 ether);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540NotOperator.selector, bob, alice));
        vault.requestDeposit(1 ether, alice, alice);
    }

    function test_requestDeposit_revert_zero() public {
        vm.expectRevert(ERC7540.ERC7540ZeroAmount.selector);
        vault.requestDeposit(0, alice, alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540InvalidController.selector, address(0)));
        vault.requestDeposit(1, address(0), alice);
    }

    function test_requestDeposit_revert_feeOnTransfer() public {
        FeeOnTransfer7540 fee = new FeeOnTransfer7540();
        AsyncVault v = new AsyncVault(fee, manager);
        fee.mint(alice, 100 ether);
        vm.prank(alice);
        fee.approve(address(v), 100 ether);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC4626.ERC4626AssetTransferMismatch.selector, 100 ether, 90 ether));
        v.requestDeposit(100 ether, alice, alice);
        assertEq(v.pendingDepositRequest(0, alice), 0);
    }

    function test_requestDeposit_aggregatesController() public {
        _approveAsset(alice, 200 ether);
        vm.startPrank(alice);
        assertEq(vault.requestDeposit(50 ether, alice, alice), 0);
        assertEq(vault.requestDeposit(150 ether, alice, alice), 0);
        vm.stopPrank();
        assertEq(vault.pendingDepositRequest(0, alice), 200 ether);
    }

    function test_pending_isolatedByController() public {
        _approveAsset(alice, 10 ether);
        _approveAsset(bob, 20 ether);
        vm.prank(alice);
        vault.requestDeposit(10 ether, alice, alice);
        vm.prank(bob);
        vault.requestDeposit(20 ether, bob, bob);
        assertEq(vault.pendingDepositRequest(0, alice), 10 ether);
        assertEq(vault.pendingDepositRequest(0, bob), 20 ether);
    }

    function test_views_zeroWhenRequestIdNonzero() public view {
        assertEq(vault.pendingDepositRequest(1, alice), 0);
        assertEq(vault.claimableDepositRequest(1, alice), 0);
        assertEq(vault.pendingRedeemRequest(1, alice), 0);
        assertEq(vault.claimableRedeemRequest(1, alice), 0);
    }

    function test_requestDeposit_excludesAssetsFromPrice() public {
        _seedVault(1000 ether);
        uint256 priceBefore = vault.convertToShares(1 ether);
        _approveAsset(bob, 5000 ether);
        vm.prank(bob);
        vault.requestDeposit(5000 ether, bob, bob);
        assertEq(vault.convertToShares(1 ether), priceBefore);
    }

    function test_deposit_revert_syncEntry() public {
        vm.expectRevert(ERC7540.ERC7540SyncDisabled.selector);
        vault.deposit(1 ether, alice);
    }

    function test_mint_revert_syncEntry() public {
        vm.expectRevert(ERC7540.ERC7540SyncDisabled.selector);
        vault.mint(1 ether, alice);
    }

    function test_previewDeposit_reverts() public {
        vm.expectRevert(ERC7540.ERC7540PreviewDisabled.selector);
        vault.previewDeposit(0);
        vm.expectRevert(ERC7540.ERC7540PreviewDisabled.selector);
        vault.previewDeposit(1);
    }

    function test_previewMint_reverts() public {
        vm.expectRevert(ERC7540.ERC7540PreviewDisabled.selector);
        vault.previewMint(1);
    }

    function test_fulfillDeposit_partial() public {
        _approveAsset(alice, 100 ether);
        vm.prank(alice);
        vault.requestDeposit(100 ether, alice, alice);
        vm.prank(manager);
        vault.fulfillDeposit(alice, 40 ether);
        assertEq(vault.pendingDepositRequest(0, alice), 60 ether);
        assertEq(vault.claimableDepositRequest(0, alice), 40 ether);
        assertGt(vault.maxMint(alice), 0);
    }

    function test_fulfillDeposit_revert_exceedsPending() public {
        _approveAsset(alice, 10 ether);
        vm.prank(alice);
        vault.requestDeposit(10 ether, alice, alice);
        vm.prank(manager);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540ExceededPending.selector, alice, 11 ether, 10 ether));
        vault.fulfillDeposit(alice, 11 ether);
    }

    function test_fulfillDeposit_revert_notManager() public {
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540NotManager.selector, bob));
        vault.fulfillDeposit(alice, 1);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540NotManager.selector, bob));
        vault.setManager(makeAddr("next"));
        vm.prank(manager);
        vault.setManager(makeAddr("m2"));
    }

    function test_fulfillDeposit_sharesRoundDown() public {
        _approveAsset(alice, 3 ether);
        vm.prank(alice);
        vault.requestDeposit(3 ether, alice, alice);
        vm.prank(manager);
        vault.fulfillDeposit(alice, 3 ether);
        uint256 locked = vault.maxMint(alice);
        assertLe(locked, vault.convertToShares(3 ether));
    }

    function test_deposit_claimPartialThenSweep() public {
        _fulfillDeposit(alice, 100 ether);
        uint256 totalShares = vault.maxMint(alice);
        vm.prank(alice);
        vault.deposit(40 ether, alice, alice);
        uint256 remainder = vault.claimableDepositRequest(0, alice);
        assertGt(remainder, 0);
        vm.prank(alice);
        vault.deposit(remainder, alice, alice);
        assertEq(vault.claimableDepositRequest(0, alice), 0);
        assertEq(vault.maxMint(alice), 0);
        assertEq(vault.balanceOf(alice), totalShares);
    }

    function test_deposit_claimByOperator() public {
        _approveAsset(alice, 50 ether);
        vm.prank(alice);
        vault.requestDeposit(50 ether, alice, alice);
        vm.prank(manager);
        vault.fulfillDeposit(alice, 50 ether);
        vm.prank(alice);
        vault.setOperator(operator, true);
        vm.prank(operator);
        vault.deposit(50 ether, bob, alice);
        assertGt(vault.balanceOf(bob), 0);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540NotOperator.selector, alice, bob));
        vault.deposit(1, bob, bob);
    }

    function test_deposit_revert_notController() public {
        _fulfillDeposit(alice, 10 ether);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540NotOperator.selector, bob, alice));
        vault.deposit(1 ether, bob, alice);
        uint256 claimable = vault.maxDeposit(alice);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540ExceededClaimable.selector, alice, 100 ether, claimable));
        vault.deposit(100 ether, alice, alice);
    }

    function test_deposit_eventControllerAndReceiver() public {
        _fulfillDeposit(alice, 10 ether);
        uint256 mintable = vault.maxMint(alice);
        vm.prank(alice);
        vault.setOperator(operator, true);
        vm.prank(operator);
        vm.expectEmit(true, true, true, true);
        emit IERC4626.Deposit(alice, bob, 10 ether, mintable);
        vault.deposit(10 ether, bob, alice);
    }

    function test_mint_claimRoundsAssetsUp() public {
        _fulfillDeposit(alice, 9 ether);
        uint256 claimShares = vault.maxMint(alice);
        vm.prank(alice);
        uint256 assetsUsed = vault.mint(claimShares / 2, alice, alice);
        assertGe(assetsUsed, 4 ether);
        uint256 tailShares = vault.maxMint(alice);
        vm.prank(alice);
        vault.mint(tailShares, alice, alice);
        assertEq(vault.claimableDepositRequest(0, alice), 0);
    }

    function test_maxDeposit_equalsClaimable() public view {
        assertEq(vault.maxDeposit(alice), 0);
        assertEq(vault.maxMint(alice), 0);
        assertEq(vault.maxWithdraw(alice), 0);
        assertEq(vault.maxRedeem(alice), 0);
    }

    function test_claim_preservesSharePrice() public {
        _seedVault(500 ether);
        uint256 before = vault.convertToShares(1 ether);
        _approveAsset(bob, 100 ether);
        vm.prank(bob);
        vault.requestDeposit(100 ether, bob, bob);
        vm.prank(manager);
        vault.fulfillDeposit(bob, 100 ether);
        vm.prank(bob);
        vault.deposit(100 ether, bob, bob);
        assertEq(vault.convertToShares(1 ether), before);
    }

    function test_requestRedeem_escrows() public {
        uint256 shares = _seedVault(200 ether);
        vm.prank(alice);
        vault.requestRedeem(shares / 2, alice, alice);
        assertEq(vault.balanceOf(alice), shares / 2);
        assertEq(vault.balanceOf(address(vault)), shares / 2);
        assertEq(vault.totalSupply(), shares);
        assertEq(vault.pendingRedeemRequest(0, alice), shares / 2);
    }

    function test_requestRedeem_spendAllowance() public {
        uint256 shares = _seedVault(100 ether);
        vm.prank(alice);
        vault.approve(bob, shares);
        vm.prank(bob);
        vault.requestRedeem(shares / 2, alice, alice);
        assertEq(vault.allowance(alice, bob), shares / 2);
        vm.prank(bob);
        vm.expectRevert();
        vault.requestRedeem(shares, alice, alice);
    }

    function test_requestRedeem_operatorSkipsAllowance() public {
        uint256 shares = _seedVault(80 ether);
        vm.prank(alice);
        vault.setOperator(operator, true);
        vm.prank(operator);
        vault.requestRedeem(10 ether, operator, alice);
        assertEq(vault.pendingRedeemRequest(0, operator), 10 ether);
    }

    function test_requestRedeem_revert_insufficient() public {
        vm.expectRevert(ERC7540.ERC7540ZeroAmount.selector);
        vault.requestRedeem(0, alice, alice);
        vm.prank(alice);
        vm.expectRevert();
        vault.requestRedeem(1 ether, alice, alice);
    }

    function test_previewWithdraw_reverts() public {
        vm.expectRevert(ERC7540.ERC7540PreviewDisabled.selector);
        vault.previewWithdraw(1);
    }

    function test_previewRedeem_reverts() public {
        vm.expectRevert(ERC7540.ERC7540PreviewDisabled.selector);
        vault.previewRedeem(1);
    }

    function test_fulfillRedeem_burnsEscrowAndReserves() public {
        uint256 shares = _seedVault(300 ether);
        vm.prank(alice);
        vault.requestRedeem(100 ether, alice, alice);
        uint256 supplyBefore = vault.totalSupply();
        uint256 assetsBefore = vault.totalAssets();
        vm.prank(manager);
        vault.fulfillRedeem(alice, 100 ether);
        assertEq(vault.totalSupply(), supplyBefore - 100 ether);
        assertGt(vault.claimableRedeemRequest(0, alice), 0);
        assertLt(vault.totalAssets(), assetsBefore);
    }

    function test_fulfillRedeem_doesNotSpendPendingDeposits() public {
        _seedVault(100 ether);
        _approveAsset(bob, 1000 ether);
        vm.prank(bob);
        vault.requestDeposit(1000 ether, bob, bob);
        vm.prank(alice);
        vault.requestRedeem(50 ether, alice, alice);
        vm.prank(manager);
        vault.fulfillRedeem(alice, 50 ether);
        vm.prank(manager);
        vault.fulfillDeposit(bob, 1000 ether);
        vm.prank(bob);
        vault.deposit(1000 ether, bob, bob);
        assertEq(vault.pendingDepositRequest(0, bob), 0);
    }

    function test_withdraw_claimPaysAssets() public {
        uint256 shares = _seedVault(200 ether);
        vm.prank(alice);
        vault.requestRedeem(shares, alice, alice);
        vm.prank(manager);
        vault.fulfillRedeem(alice, shares);
        uint256 assets = vault.maxWithdraw(alice);
        uint256 bal = asset.balanceOf(bob);
        vm.prank(alice);
        vault.withdraw(assets, bob, alice);
        assertEq(asset.balanceOf(bob), bal + assets);
        assertEq(vault.maxWithdraw(alice), 0);
    }

    function test_redeem_claimPartial() public {
        uint256 shares = _seedVault(400 ether);
        vm.prank(alice);
        vault.requestRedeem(200 ether, alice, alice);
        vm.prank(manager);
        vault.fulfillRedeem(alice, 200 ether);
        vm.prank(alice);
        vault.redeem(50 ether, bob, alice);
        uint256 tail = vault.maxRedeem(alice);
        assertGt(tail, 0);
        vm.prank(alice);
        vault.redeem(tail, bob, alice);
        assertEq(vault.maxRedeem(alice), 0);
    }

    function test_withdraw_revert_notController() public {
        uint256 shares = _seedVault(50 ether);
        vm.prank(alice);
        vault.requestRedeem(shares, alice, alice);
        vm.prank(manager);
        vault.fulfillRedeem(alice, shares);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(ERC7540.ERC7540NotOperator.selector, bob, alice));
        vault.withdraw(1 ether, bob, alice);
    }

    function test_setOperator_setsAndReturnsTrue() public {
        vm.prank(alice);
        assertTrue(vault.setOperator(operator, true));
        assertTrue(vault.isOperator(alice, operator));
        vm.expectEmit(true, true, true, true);
        emit IERC7540Operator.OperatorSet(alice, operator, true);
        vm.prank(alice);
        vault.setOperator(operator, true);
    }

    function test_setOperator_doesNotSetForOtherController() public {
        vm.prank(alice);
        vault.setOperator(operator, true);
        assertFalse(vault.isOperator(bob, operator));
    }

    function test_reentrancy_duringRequestDeposit() public {
        ReentrantAsset re = new ReentrantAsset();
        AsyncVault v = new AsyncVault(re, manager);
        re.configure(v, ReentrantAction.FulfillDeposit, alice, 1 ether);
        re.mint(alice, 100 ether);
        vm.prank(alice);
        re.approve(address(v), 50 ether);
        vm.prank(alice);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        v.requestDeposit(50 ether, alice, alice);
        assertEq(v.pendingDepositRequest(0, alice), 0);
    }

    function test_donation_doesNotZeroNextFulfill() public {
        _seedVault(2 ether);
        asset.mint(address(vault), 10_000 ether);
        _approveAsset(bob, 50 ether);
        vm.prank(bob);
        vault.requestDeposit(50 ether, bob, bob);
        vm.prank(manager);
        vault.fulfillDeposit(bob, 50 ether);
        assertGt(vault.maxMint(bob), 0);
    }

    function test_storageSlot_matchesLibrary() public pure {
        assertEq(
            StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC7540"),
            0x49652d7d923854830c631019d2d3045f023a47b01f6521845231c73736281900
        );
    }

    function test_upgradeable_initAndClaim() public {
        AsyncVaultUpgradeable impl = new AsyncVaultUpgradeable();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(impl), abi.encodeCall(AsyncVaultUpgradeable.initialize, (asset, "Async", "aV", manager))
        );
        AsyncVaultUpgradeable v = AsyncVaultUpgradeable(address(proxy));
        asset.mint(alice, 100 ether);
        vm.startPrank(alice);
        asset.approve(address(v), 100 ether);
        v.requestDeposit(100 ether, alice, alice);
        vm.stopPrank();
        vm.prank(manager);
        v.fulfillDeposit(alice, 100 ether);
        vm.prank(alice);
        v.deposit(100 ether, alice, alice);
        assertEq(v.asset(), address(asset));
        assertEq(v.name(), "Async");
        assertEq(v.share(), address(v));
    }

    function test_upgradeable_cannotReinitialize() public {
        AsyncVaultUpgradeable impl = new AsyncVaultUpgradeable();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(impl), abi.encodeCall(AsyncVaultUpgradeable.initialize, (asset, "Async", "aV", manager))
        );
        vm.expectRevert();
        AsyncVaultUpgradeable(address(proxy)).initialize(asset, "X", "X", manager);
    }

    function test_upgradeable_parentStorageIntact() public {
        AsyncVaultUpgradeable impl = new AsyncVaultUpgradeable();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(impl), abi.encodeCall(AsyncVaultUpgradeable.initialize, (asset, "Async", "aV", manager))
        );
        AsyncVaultUpgradeable v = AsyncVaultUpgradeable(address(proxy));
        asset.mint(alice, 10 ether);
        vm.prank(alice);
        asset.approve(address(v), 10 ether);
        vm.prank(alice);
        v.requestDeposit(10 ether, alice, alice);
        vm.prank(manager);
        v.fulfillDeposit(alice, 10 ether);
        assertEq(v.asset(), address(asset));
        assertEq(v.name(), "Async");
    }

    function testFuzz_claimSharesRoundDown(uint96 assets) public {
        assets = uint96(bound(assets, 1 ether, 500_000 ether));
        _approveAsset(alice, assets);
        vm.prank(alice);
        vault.requestDeposit(assets, alice, alice);
        vm.prank(manager);
        vault.fulfillDeposit(alice, assets);
        uint256 claimableShares = vault.maxMint(alice);
        assertLe(claimableShares, vault.convertToShares(assets));
        vm.prank(alice);
        vault.deposit(assets, alice, alice);
        assertEq(vault.balanceOf(alice), claimableShares);
    }

    function test_readmeSample_constructs() public {
        MyAsyncVault sample = new MyAsyncVault(asset, manager);
        assertEq(sample.share(), address(sample));
        assertEq(sample.manager(), manager);
    }

    /// @dev Partial claim products above 2^256 must not revert. The last slice still sweeps.
    function test_claimSlice_largePositionDoesNotOverflow() public {
        uint256 amount = 1 << 200;
        _claimLarge(address(vault), amount);
        AsyncVaultUpgradeable impl = new AsyncVaultUpgradeable();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(impl), abi.encodeCall(AsyncVaultUpgradeable.initialize, (asset, "Async", "aV", manager))
        );
        _claimLarge(address(proxy), amount);
    }

    function _claimLarge(address v, uint256 amount) internal {
        IAsyncClaim vault_ = IAsyncClaim(v);
        asset.mint(alice, amount);
        vm.startPrank(alice);
        asset.approve(v, amount);
        vault_.requestDeposit(amount, alice, alice);
        vm.stopPrank();
        vm.prank(manager);
        vault_.fulfillDeposit(alice, amount);

        uint256 half = amount / 2;
        vm.prank(alice);
        uint256 minted = vault_.deposit(half, alice, alice);
        assertEq(minted, half);
        vm.prank(alice);
        uint256 taken = vault_.mint(half / 2, alice, alice);
        assertEq(taken, half / 2);
        uint256 rest = vault_.maxDeposit(alice);
        vm.prank(alice);
        vault_.deposit(rest, alice, alice);
        assertEq(vault_.maxDeposit(alice), 0);
        assertEq(vault_.balanceOf(alice), amount);

        vm.prank(alice);
        vault_.requestRedeem(half, alice, alice);
        vm.prank(manager);
        vault_.fulfillRedeem(alice, half);
        uint256 claimableAssets = vault_.maxWithdraw(alice);
        uint256 slice = claimableAssets / 2;
        vm.prank(alice);
        uint256 paidShares = vault_.withdraw(slice, alice, alice);
        assertGt(paidShares, 0);
        uint256 tail = vault_.maxWithdraw(alice);
        vm.prank(alice);
        vault_.withdraw(tail, alice, alice);
        assertEq(vault_.maxWithdraw(alice), 0);
        assertEq(vault_.maxRedeem(alice), 0);
    }

    function testFuzz_redeemAssetsRoundDown(uint96 shares) public {
        shares = uint96(bound(shares, 1 ether, 200_000 ether));
        uint256 minted = _seedVault(400_000 ether);
        if (shares > minted) {
            shares = uint96(minted);
        }
        _approveAsset(bob, 1000 ether);
        vm.prank(bob);
        vault.requestDeposit(1000 ether, bob, bob);
        vm.prank(alice);
        vault.requestRedeem(shares, alice, alice);
        uint256 quoted = vault.convertToAssets(shares);
        vm.prank(manager);
        vault.fulfillRedeem(alice, shares);
        uint256 paid = vault.maxWithdraw(alice);
        assertLe(paid, quoted);
        vm.prank(manager);
        vault.fulfillDeposit(bob, 1000 ether);
        assertEq(vault.pendingDepositRequest(0, bob), 0);
    }
}
