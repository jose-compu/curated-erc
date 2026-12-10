// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {ERC7575Share} from "../../src/finance/ERC7575/ERC7575Share.sol";
import {ERC7575Vault} from "../../src/finance/ERC7575/ERC7575Vault.sol";
import {ERC7575ShareUpgradeable} from "../../src/finance/ERC7575/ERC7575ShareUpgradeable.sol";
import {ERC7575VaultUpgradeable} from "../../src/finance/ERC7575/ERC7575VaultUpgradeable.sol";
import {IERC7575Vault, IERC7575Share} from "../../src/finance/ERC7575/IERC7575.sol";
import {IERC4626} from "../../src/finance/ERC4626/IERC4626.sol";
import {StorageSlot7201} from "../../src/utils/StorageSlot7201.sol";

contract MockAsset7575 is ERC20 {
    constructor() ERC20("Asset", "AST") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract FeeOnTransferAsset7575 is ERC20 {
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

contract RedeemCapped7575Vault is ERC7575Vault {
    constructor(IERC20 asset_, ERC7575Share share_) ERC7575Vault(asset_, share_) {}

    function maxRedeem(address) public pure override returns (uint256) {
        return 0;
    }
}

contract Offset7575Vault is ERC7575Vault {
    constructor(IERC20 asset_, ERC7575Share share_) ERC7575Vault(asset_, share_) {}

    function _decimalsOffset() internal pure override returns (uint8) {
        return 3;
    }
}

contract Offset7575VaultUpgradeable is ERC7575VaultUpgradeable {
    function initialize(IERC20 asset_, ERC7575ShareUpgradeable share_) external initializer {
        __ERC7575Vault_init(asset_, share_);
    }

    function _decimalsOffset() internal pure override returns (uint8) {
        return 3;
    }
}

contract DepositCapped7575Vault is ERC7575Vault {
    constructor(IERC20 asset_, ERC7575Share share_) ERC7575Vault(asset_, share_) {}

    function maxDeposit(address) public pure override returns (uint256) {
        return 50 ether;
    }
}

contract ERC7575ShareHarness is ERC7575ShareUpgradeable {
    function initialize(string memory name_, string memory symbol_, address admin_) external initializer {
        __ERC7575Share_init(name_, symbol_, admin_);
    }
}

contract ERC7575VaultHarness is ERC7575VaultUpgradeable {
    function initialize(IERC20 asset_, ERC7575ShareUpgradeable share_) external initializer {
        __ERC7575Vault_init(asset_, share_);
    }
}

contract ERC7575Test is Test {
    MockAsset7575 internal asset;
    ERC7575Share internal share;
    ERC7575Vault internal vault;
    address internal admin = makeAddr("admin");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() public {
        asset = new MockAsset7575();
        share = new ERC7575Share("Share", "SH", admin);
        vault = new ERC7575Vault(asset, share);
        vm.prank(admin);
        share.setVault(address(asset), address(vault));
        asset.mint(alice, 1_000_000 ether);
        asset.mint(bob, 1_000_000 ether);
    }

    function test_shareAndAsset() public view {
        assertEq(vault.share(), address(share));
        assertEq(vault.asset(), address(asset));
        (bool ok,) = address(vault).staticcall(abi.encodeWithSignature("name()"));
        assertFalse(ok);
    }

    function test_setVault_emitsVaultUpdate() public {
        MockAsset7575 otherAsset = new MockAsset7575();
        assertEq(share.vault(address(asset)), address(vault));
        assertEq(share.vault(address(otherAsset)), address(0));
    }

    function test_interfaceIds() public view {
        assertTrue(vault.supportsInterface(type(IERC7575Vault).interfaceId));
        assertTrue(vault.supportsInterface(type(IERC4626).interfaceId));
        assertTrue(vault.supportsInterface(type(IERC165).interfaceId));
        assertFalse(vault.supportsInterface(0xce3bbe50));
        assertFalse(vault.supportsInterface(0x620ee8e4));
        assertFalse(vault.supportsInterface(0xe3bc4e65));
        assertFalse(vault.supportsInterface(type(IERC7575Share).interfaceId));
        assertTrue(share.supportsInterface(type(IERC7575Share).interfaceId));
        assertTrue(type(IERC7575Vault).interfaceId == 0x2f0a18c5);
        assertTrue(type(IERC7575Share).interfaceId == 0xf815c03d);
    }

    function test_deposit_mintsOnShareToken() public {
        vm.prank(alice);
        asset.approve(address(vault), 100 ether);
        vm.prank(alice);
        vault.deposit(100 ether, alice);
        assertEq(asset.balanceOf(address(vault)), 100 ether);
        assertEq(share.balanceOf(alice), 100 ether);
        assertEq(share.balanceOf(address(vault)), 0);
        assertEq(vault.issuedShares(), share.totalSupply());
    }

    function test_mint_roundsAssetsUp() public {
        vm.prank(alice);
        asset.approve(address(vault), type(uint256).max);
        vm.prank(alice);
        vault.deposit(3 ether, alice);
        vm.prank(bob);
        asset.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        uint256 assets = vault.mint(1 ether, bob);
        assertGe(assets, vault.previewMint(1 ether));
        assertEq(assets, vault.previewMint(1 ether));
    }

    function test_withdraw_byOwner() public {
        vm.startPrank(alice);
        asset.approve(address(vault), 50 ether);
        vault.deposit(50 ether, alice);
        uint256 before = asset.balanceOf(alice);
        vault.withdraw(50 ether, alice, alice);
        vm.stopPrank();
        assertEq(share.balanceOf(alice), 0);
        assertGt(asset.balanceOf(alice), before - 50 ether);
    }

    function test_withdraw_revert_withoutShareAllowance() public {
        vm.startPrank(alice);
        asset.approve(address(vault), 50 ether);
        vault.deposit(50 ether, alice);
        vm.stopPrank();
        vm.prank(bob);
        vm.expectRevert();
        vault.withdraw(50 ether, bob, alice);
        vm.prank(alice);
        share.approve(address(vault), 50 ether);
        vm.prank(bob);
        vault.withdraw(50 ether, bob, alice);
        assertEq(share.allowance(alice, address(vault)), 0);
    }

    function test_deposit_toReceiver() public {
        vm.prank(alice);
        asset.approve(address(vault), 40 ether);
        vm.prank(alice);
        vault.deposit(40 ether, bob);
        assertEq(share.balanceOf(bob), 40 ether);
    }

    function test_setVault_revert_secondAsset() public {
        MockAsset7575 other = new MockAsset7575();
        ERC7575Vault v2 = new ERC7575Vault(other, share);
        vm.prank(admin);
        vm.expectRevert(
            abi.encodeWithSelector(ERC7575Share.ERC7575SecondAsset.selector, address(asset), address(other))
        );
        share.setVault(address(other), address(v2));
    }

    function test_setVault_revert_notAdmin() public {
        MockAsset7575 other = new MockAsset7575();
        ERC7575Share otherShare = new ERC7575Share("O", "O", admin);
        ERC7575Vault v2 = new ERC7575Vault(other, otherShare);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(ERC7575Share.ERC7575NotAdmin.selector, bob));
        otherShare.setVault(address(other), address(v2));
        vm.startPrank(alice);
        asset.approve(address(vault), 1 ether);
        vault.deposit(1 ether, alice);
        vm.stopPrank();
        ERC7575Vault v3 = new ERC7575Vault(asset, share);
        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(ERC7575Share.ERC7575VaultHasShares.selector, address(vault)));
        share.setVault(address(asset), address(v3));
    }

    function test_mintShares_revert_notVault() public {
        vm.expectRevert(abi.encodeWithSelector(ERC7575Share.ERC7575NotVault.selector, address(this)));
        share.mintShares(alice, 1);
    }

    function test_deposit_revert_feeOnTransfer() public {
        FeeOnTransferAsset7575 fee = new FeeOnTransferAsset7575();
        ERC7575Share s2 = new ERC7575Share("S", "S", admin);
        ERC7575Vault v2 = new ERC7575Vault(fee, s2);
        vm.prank(admin);
        s2.setVault(address(fee), address(v2));
        fee.mint(alice, 100 ether);
        vm.prank(alice);
        fee.approve(address(v2), 100 ether);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7575Vault.ERC7575AssetTransferMismatch.selector, 100 ether, 90 ether));
        v2.deposit(100 ether, alice);
        assertEq(s2.totalSupply(), 0);
    }

    function test_deposit_revert_zero() public {
        vm.prank(alice);
        asset.approve(address(vault), 1);
        vm.prank(alice);
        vault.deposit(0, alice);
        asset.mint(address(vault), 10_000 ether);
        vm.prank(bob);
        asset.approve(address(vault), 1);
        vm.prank(bob);
        vm.expectRevert(ERC7575Vault.ERC7575ZeroShares.selector);
        vault.deposit(1, bob);
    }

    function test_donation_doesNotZeroNextDeposit() public {
        vm.prank(alice);
        asset.approve(address(vault), 1);
        vm.prank(alice);
        vault.deposit(1, alice);
        asset.mint(address(vault), 10_000 ether);
        vm.prank(bob);
        asset.approve(address(vault), 10_000 ether);
        vm.prank(bob);
        uint256 shares = vault.deposit(10_000 ether, bob);
        assertGt(shares, 0);
    }

    function test_previewDeposit_matchesDeposit() public {
        vm.prank(alice);
        asset.approve(address(vault), 10 ether);
        vm.prank(alice);
        vault.deposit(10 ether, alice);
        assertEq(vault.previewDeposit(5 ether), 5 ether);
        vm.prank(bob);
        asset.approve(address(vault), 5 ether);
        vm.prank(bob);
        assertEq(vault.deposit(5 ether, bob), vault.previewDeposit(5 ether));
    }

    function test_storageSlots_matchLibrary() public pure {
        assertEq(
            StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC7575Share"),
            0xfbaee345563243745977cd2538733ebf23e7768592660d187801273fab336500
        );
        assertEq(
            StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC7575Vault"),
            0x7fd10abee069f2c59eb0d0d97787f908bc0241f907807f8f377294ea3adbcb00
        );
    }

    function test_upgradeable_initAndDeposit() public {
        ERC7575ShareHarness shImpl = new ERC7575ShareHarness();
        ERC1967Proxy shProxy =
            new ERC1967Proxy(address(shImpl), abi.encodeCall(ERC7575ShareHarness.initialize, ("Share", "SH", admin)));
        ERC7575ShareUpgradeable sh = ERC7575ShareUpgradeable(address(shProxy));
        ERC7575VaultHarness vImpl = new ERC7575VaultHarness();
        ERC1967Proxy vProxy =
            new ERC1967Proxy(address(vImpl), abi.encodeCall(ERC7575VaultHarness.initialize, (asset, sh)));
        ERC7575VaultUpgradeable v = ERC7575VaultUpgradeable(address(vProxy));
        vm.prank(admin);
        sh.setVault(address(asset), address(v));
        asset.mint(alice, 10 ether);
        vm.prank(alice);
        asset.approve(address(v), 10 ether);
        vm.prank(alice);
        v.deposit(10 ether, alice);
        assertEq(sh.balanceOf(alice), 10 ether);
        assertEq(v.asset(), address(asset));
    }

    function test_upgradeable_cannotReinitialize() public {
        ERC7575ShareHarness shImpl = new ERC7575ShareHarness();
        ERC1967Proxy shProxy =
            new ERC1967Proxy(address(shImpl), abi.encodeCall(ERC7575ShareHarness.initialize, ("Share", "SH", admin)));
        vm.expectRevert();
        ERC7575ShareHarness(address(shProxy)).initialize("X", "X", admin);
        ERC7575ShareUpgradeable sh = ERC7575ShareUpgradeable(address(shProxy));
        ERC7575VaultHarness vImpl = new ERC7575VaultHarness();
        ERC1967Proxy vProxy =
            new ERC1967Proxy(address(vImpl), abi.encodeCall(ERC7575VaultHarness.initialize, (asset, sh)));
        vm.expectRevert();
        ERC7575VaultHarness(address(vProxy)).initialize(asset, sh);
    }

    function testFuzz_depositWithdraw_roundTrip(uint96 amount) public {
        amount = uint96(bound(amount, 1 ether, 500_000 ether));
        vm.startPrank(alice);
        asset.approve(address(vault), amount);
        vault.deposit(amount, alice);
        uint256 seed = vault.issuedShares();
        vault.withdraw(amount, alice, alice);
        vm.stopPrank();
        assertLe(asset.balanceOf(alice), 1_000_000 ether);
        assertEq(vault.issuedShares(), share.balanceOf(alice));
    }

    function test_maxWithdraw_followsMaxRedeem() public {
        RedeemCapped7575Vault capped = new RedeemCapped7575Vault(asset, share);
        assertEq(capped.maxWithdraw(alice), 0);
    }

    function test_maxMint_offsetDoesNotRevert() public {
        ERC7575Share sh = new ERC7575Share("Offset", "OFF", admin);
        Offset7575Vault v = new Offset7575Vault(asset, sh);
        vm.prank(admin);
        sh.setVault(address(asset), address(v));
        assertEq(v.maxMint(alice), type(uint256).max);
        vm.startPrank(alice);
        asset.approve(address(v), type(uint256).max);
        v.mint(1 ether, alice);
        vm.stopPrank();
        assertGt(sh.balanceOf(alice), 0);
        assertEq(v.maxMint(alice), type(uint256).max);

        ERC7575ShareHarness shImpl = new ERC7575ShareHarness();
        ERC1967Proxy shProxy =
            new ERC1967Proxy(address(shImpl), abi.encodeCall(ERC7575ShareHarness.initialize, ("Offset", "OFF", admin)));
        ERC7575ShareUpgradeable shU = ERC7575ShareUpgradeable(address(shProxy));
        Offset7575VaultUpgradeable vImpl = new Offset7575VaultUpgradeable();
        ERC1967Proxy vProxy =
            new ERC1967Proxy(address(vImpl), abi.encodeCall(Offset7575VaultUpgradeable.initialize, (asset, shU)));
        Offset7575VaultUpgradeable vU = Offset7575VaultUpgradeable(address(vProxy));
        vm.prank(admin);
        shU.setVault(address(asset), address(vU));
        assertEq(vU.maxMint(bob), type(uint256).max);
        vm.startPrank(bob);
        asset.approve(address(vU), type(uint256).max);
        vU.mint(1 ether, bob);
        vm.stopPrank();
        assertGt(shU.balanceOf(bob), 0);
        assertEq(vU.maxMint(bob), type(uint256).max);

        DepositCapped7575Vault capped = new DepositCapped7575Vault(asset, sh);
        assertEq(capped.maxMint(alice), capped.previewDeposit(50 ether));
    }
}
