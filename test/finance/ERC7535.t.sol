// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC7535} from "../../src/finance/ERC7535/ERC7535.sol";
import {ERC7535Upgradeable} from "../../src/finance/ERC7535/ERC7535Upgradeable.sol";
import {IERC7535} from "../../src/finance/ERC7535/IERC7535.sol";
import {IERC4626} from "../../src/finance/ERC4626/IERC4626.sol";
import {StorageSlot7201} from "../../src/utils/StorageSlot7201.sol";

contract MockEthVault is ERC7535 {
    constructor() ERC20("ETH Vault", "vETH") {}
}

contract MockEthVaultOffset is ERC7535 {
    constructor() ERC20("ETH Offset", "vOFF") {}

    function _decimalsOffset() internal pure override returns (uint8) {
        return 3;
    }
}

contract RedeemCappedEthVault is ERC7535 {
    constructor() ERC20("Redeem Cap", "vRC") {}

    function maxRedeem(address) public pure override returns (uint256) {
        return 0;
    }
}

contract CappedDepositEthVault is ERC7535 {
    constructor() ERC20("Deposit Cap", "vDC") {}

    function maxDeposit(address) public pure override returns (uint256) {
        return 0;
    }
}

contract CappedMintEthVault is ERC7535 {
    constructor() ERC20("Mint Cap", "vMC") {}

    function maxMint(address) public pure override returns (uint256) {
        return 0;
    }
}

/// @dev Reports idle ETH plus assets held outside the contract.
contract ManagedAssetEthVault is ERC7535 {
    uint256 public externalAssets;

    constructor() ERC20("Managed ETH", "vMETH") {}

    function setExternalAssets(uint256 amount) external {
        externalAssets = amount;
    }

    function totalAssets() public view override returns (uint256) {
        return _totalAssetsManaged() + externalAssets;
    }
}

contract ManagedAssetEthVaultUpgradeable is ERC7535Upgradeable {
    uint256 public externalAssets;

    function initialize(string memory name_, string memory symbol_) external initializer {
        __ERC7535_init(name_, symbol_);
    }

    function setExternalAssets(uint256 amount) external {
        externalAssets = amount;
    }

    function totalAssets() public view override returns (uint256) {
        return _totalAssetsManaged() + externalAssets;
    }
}

contract MockEthVaultUpgradeable is ERC7535Upgradeable {
    function initialize(string memory name_, string memory symbol_) external initializer {
        __ERC7535_init(name_, symbol_);
    }
}

contract RejectEth {
    receive() external payable {
        revert("no eth");
    }
}

contract ReenterWithdraw {
    IERC7535 public vault;
    address public owner;
    uint256 public assets;

    function configure(IERC7535 vault_, address owner_, uint256 assets_) external {
        vault = vault_;
        owner = owner_;
        assets = assets_;
    }

    receive() external payable {
        try vault.withdraw(assets, address(this), owner) {} catch {}
    }
}

contract ReenterWithdrawProbe {
    IERC7535 public vault;
    address public owner;
    uint256 public assets;
    bool public sawReentrant;

    function configure(IERC7535 vault_, address owner_, uint256 assets_) external {
        vault = vault_;
        owner = owner_;
        assets = assets_;
    }

    receive() external payable {
        try vault.withdraw(assets, address(this), owner) {}
        catch (bytes memory reason) {
            if (reason.length >= 4) {
                bytes4 selector;
                assembly {
                    selector := mload(add(reason, 32))
                }
                if (selector == ERC7535Upgradeable.ERC7535ReentrantCall.selector) {
                    sawReentrant = true;
                }
            }
        }
    }
}

contract MintRefundRejecter {
    function mintWithSurplus(IERC7535 vault, uint256 shares, address receiver) external payable {
        vault.mint{value: msg.value}(shares, receiver);
    }
}

contract BalanceCheckReceiver {
    IERC7535 public vault;
    address public owner;
    bool public sawZeroBalance;

    function configure(IERC7535 vault_, address owner_) external {
        vault = vault_;
        owner = owner_;
    }

    receive() external payable {
        sawZeroBalance = vault.balanceOf(owner) == 0;
    }
}

contract Boom {
    constructor(address payable sink) payable {
        selfdestruct(sink);
    }
}

contract ERC7535Test is Test {
    MockEthVault internal vault;
    MockEthVaultOffset internal vaultOffset;
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal constant NATIVE = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;

    function setUp() public {
        vm.deal(alice, 1_000_000 ether);
        vm.deal(bob, 1_000_000 ether);
        vault = new MockEthVault();
        vaultOffset = new MockEthVaultOffset();
    }

    function _deposit(address who, uint256 assets, address receiver) internal returns (uint256 shares) {
        vm.prank(who);
        return vault.deposit{value: assets}(assets, receiver);
    }

    function _mint(address who, uint256 shares, address receiver) internal returns (uint256 assets) {
        uint256 cost = vault.previewMint(shares);
        vm.prank(who);
        return vault.mint{value: cost}(shares, receiver);
    }

    function test_asset_isNativeSentinel() public view {
        assertEq(vault.asset(), NATIVE);
        assertEq(vault.decimals(), 18);
    }

    function test_decimals_withOffset() public view {
        assertEq(vaultOffset.decimals(), 21);
    }

    function test_deposit_exactValue_mintsShares() public {
        uint256 assets = 100 ether;
        vm.expectEmit(true, true, false, true);
        emit IERC7535.Deposit(alice, alice, assets, assets);
        vm.prank(alice);
        uint256 shares = vault.deposit{value: assets}(assets, alice);
        assertEq(shares, assets);
        assertEq(vault.totalAssets(), assets);
        assertEq(vault.balanceOf(alice), shares);
    }

    function test_deposit_revert_msgValueAboveAssets() public {
        uint256 balBefore = alice.balance;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535MsgValueMismatch.selector, 50 ether, 60 ether));
        vault.deposit{value: 60 ether}(50 ether, alice);
        assertEq(vault.totalSupply(), 0);
        assertEq(alice.balance, balBefore);
    }

    function test_deposit_revert_msgValueBelowAssets() public {
        uint256 balBefore = alice.balance;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535MsgValueMismatch.selector, 50 ether, uint256(0)));
        vault.deposit{value: 0}(50 ether, alice);
        assertEq(vault.totalSupply(), 0);
        assertEq(alice.balance, balBefore);
    }

    function test_deposit_previewMatchesWhenVaultNonempty() public {
        _deposit(alice, 100 ether, alice);
        uint256 assets = 25 ether;
        uint256 preview = vault.previewDeposit(assets);
        uint256 shares = _deposit(bob, assets, bob);
        assertEq(shares, preview);
    }

    function test_mint_exactValue_noRefund() public {
        uint256 shares = 50 ether;
        uint256 assets = vault.previewMint(shares);
        uint256 balBefore = alice.balance;
        vm.prank(alice);
        uint256 returned = vault.mint{value: assets}(shares, alice);
        assertEq(returned, assets);
        assertEq(vault.balanceOf(alice), shares);
        assertEq(alice.balance, balBefore - assets);
    }

    function test_mint_excessValue_refundsSender() public {
        uint256 shares = 40 ether;
        uint256 assets = vault.previewMint(shares);
        uint256 surplus = 5 ether;
        uint256 balBefore = alice.balance;
        vm.expectEmit(true, true, false, true);
        emit IERC7535.Deposit(alice, alice, assets, shares);
        vm.prank(alice);
        uint256 kept = vault.mint{value: assets + surplus}(shares, alice);
        assertEq(kept, assets);
        assertEq(vault.totalAssets(), assets);
        assertEq(alice.balance, balBefore - assets);
        assertEq(vault.balanceOf(alice), shares);
    }

    function test_mint_revert_insufficientValue() public {
        uint256 shares = 10 ether;
        uint256 assets = vault.previewMint(shares);
        uint256 balBefore = alice.balance;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535InsufficientValue.selector, assets, assets - 1));
        vault.mint{value: assets - 1}(shares, alice);
        assertEq(vault.totalSupply(), 0);
        assertEq(alice.balance, balBefore);
    }

    function test_mint_revert_refundFailed() public {
        uint256 shares = 5 ether;
        uint256 assets = vault.previewMint(shares);
        MintRefundRejecter rejecter = new MintRefundRejecter();
        vm.deal(address(rejecter), assets + 1 ether);
        vm.expectRevert(ERC7535.ERC7535RefundFailed.selector);
        rejecter.mintWithSurplus{value: assets + 1 ether}(vault, shares, alice);
        assertEq(vault.balanceOf(alice), 0);
    }

    function test_withdraw_sendsEthAndBurnsFirst() public {
        uint256 assets = 30 ether;
        _deposit(alice, assets, alice);
        BalanceCheckReceiver receiver = new BalanceCheckReceiver();
        receiver.configure(vault, alice);
        uint256 balBefore = address(receiver).balance;
        vm.prank(alice);
        vault.withdraw(assets, address(receiver), alice);
        assertEq(address(receiver).balance, balBefore + assets);
        assertEq(vault.totalSupply(), 0);
        assertTrue(receiver.sawZeroBalance());
    }

    function test_withdraw_revert_sendFailed() public {
        _deposit(alice, 10 ether, alice);
        RejectEth reject = new RejectEth();
        uint256 supplyBefore = vault.totalSupply();
        uint256 vaultBalBefore = address(vault).balance;
        vm.prank(alice);
        vm.expectRevert(ERC7535.ERC7535EthTransferFailed.selector);
        vault.withdraw(10 ether, address(reject), alice);
        assertEq(vault.balanceOf(alice), supplyBefore);
        assertEq(address(vault).balance, vaultBalBefore);
    }

    function test_redeem_sendsEth() public {
        uint256 assets = 20 ether;
        uint256 shares = _deposit(alice, assets, alice);
        uint256 expected = vault.previewRedeem(shares);
        uint256 bobBefore = bob.balance;
        vm.prank(alice);
        uint256 out = vault.redeem(shares, bob, alice);
        assertEq(out, expected);
        assertEq(bob.balance, bobBefore + expected);
        assertEq(vault.balanceOf(alice), 0);
    }

    function test_redeem_revert_sendFailed() public {
        uint256 shares = _deposit(alice, 8 ether, alice);
        RejectEth reject = new RejectEth();
        vm.prank(alice);
        vm.expectRevert(ERC7535.ERC7535EthTransferFailed.selector);
        vault.redeem(shares, address(reject), alice);
        assertEq(vault.balanceOf(alice), shares);
    }

    function test_withdraw_revert_zeroReceiver() public {
        _deposit(alice, 5 ether, alice);
        uint256 sharesBefore = vault.balanceOf(alice);
        uint256 balBefore = address(vault).balance;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535InvalidReceiver.selector, address(0)));
        vault.withdraw(5 ether, address(0), alice);
        assertEq(vault.balanceOf(alice), sharesBefore);
        assertEq(address(vault).balance, balBefore);
    }

    function test_redeem_revert_zeroReceiver() public {
        uint256 shares = _deposit(alice, 5 ether, alice);
        uint256 balBefore = address(vault).balance;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535InvalidReceiver.selector, address(0)));
        vault.redeem(shares, address(0), alice);
        assertEq(vault.balanceOf(alice), shares);
        assertEq(address(vault).balance, balBefore);
    }

    function test_withdraw_reentrancyBlocked() public {
        uint256 assets = 15 ether;
        _deposit(alice, assets, alice);
        ReenterWithdraw reenter = new ReenterWithdraw();
        reenter.configure(vault, alice, assets);
        vm.prank(alice);
        vault.withdraw(assets, address(reenter), alice);
        assertEq(vault.balanceOf(alice), 0);
        assertEq(address(reenter).balance, assets);
        assertEq(vault.totalSupply(), 0);
    }

    function test_withdraw_byAllowance() public {
        uint256 assets = 25 ether;
        _deposit(alice, assets, alice);
        uint256 shares = vault.balanceOf(alice);
        uint256 burnShares = vault.previewWithdraw(assets / 2);
        vm.prank(alice);
        vault.approve(bob, burnShares);
        address receiver = makeAddr("receiver");
        uint256 recvBefore = receiver.balance;
        vm.prank(bob);
        vault.withdraw(assets / 2, receiver, alice);
        assertEq(receiver.balance, recvBefore + assets / 2);
        assertEq(vault.allowance(alice, bob), 0);
    }

    function test_redeem_byAllowance() public {
        _deposit(alice, 40 ether, alice);
        uint256 shares = vault.balanceOf(alice) / 2;
        vm.prank(alice);
        vault.approve(bob, shares);
        address receiver = makeAddr("receiver2");
        uint256 recvBefore = receiver.balance;
        uint256 expected = vault.previewRedeem(shares);
        vm.prank(bob);
        vault.redeem(shares, receiver, alice);
        assertEq(receiver.balance, recvBefore + expected);
        assertEq(vault.allowance(alice, bob), 0);
    }

    function test_withdraw_revert_exceedsMax() public {
        _deposit(alice, 10 ether, alice);
        uint256 max = vault.maxWithdraw(alice);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535ExceededMaxWithdraw.selector, alice, max + 1, max));
        vault.withdraw(max + 1, alice, alice);
    }

    function test_redeem_revert_exceedsMax() public {
        _deposit(alice, 10 ether, alice);
        uint256 max = vault.maxRedeem(alice);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535ExceededMaxRedeem.selector, alice, max + 1, max));
        vault.redeem(max + 1, alice, alice);
    }

    function test_maxRedeem_isBalance() public {
        _deposit(alice, 12 ether, alice);
        assertEq(vault.maxRedeem(alice), vault.balanceOf(alice));
    }

    function test_maxWithdraw_followsMaxRedeem() public {
        RedeemCappedEthVault capped = new RedeemCappedEthVault();
        assertEq(capped.maxRedeem(alice), 0);
        assertEq(capped.maxWithdraw(alice), 0);
    }

    function test_totalAssets_includesDealtBalance() public {
        vm.deal(address(vault), 500 ether);
        assertEq(vault.totalAssets(), 500 ether);
        assertEq(vault.totalSupply(), 0);
    }

    /// @dev Conversion must follow an override of `totalAssets`, and a value-call must still exclude `msg.value`.
    function test_totalAssetsOverride_pricesDeposit() public {
        uint256 assets = 100 ether;
        ManagedAssetEthVault managed = new ManagedAssetEthVault();
        vm.prank(alice);
        managed.deposit{value: assets}(assets, alice);
        managed.setExternalAssets(assets);
        uint256 expected = _expectedShares(assets, managed.totalSupply(), managed.totalAssets());
        assertEq(managed.totalAssets(), 200 ether);
        assertLt(expected, assets);
        assertEq(managed.previewDeposit(assets), expected);
        assertEq(managed.previewMint(expected), assets);
        vm.prank(bob);
        uint256 minted = managed.deposit{value: assets}(assets, bob);
        assertEq(minted, expected);
        assertEq(managed.totalAssets(), 300 ether);

        ManagedAssetEthVaultUpgradeable impl = new ManagedAssetEthVaultUpgradeable();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(impl), abi.encodeCall(ManagedAssetEthVaultUpgradeable.initialize, ("Managed ETH", "vMETH"))
        );
        ManagedAssetEthVaultUpgradeable proxied = ManagedAssetEthVaultUpgradeable(address(proxy));
        vm.prank(alice);
        proxied.deposit{value: assets}(assets, alice);
        proxied.setExternalAssets(assets);
        uint256 expectedProxy = _expectedShares(assets, proxied.totalSupply(), proxied.totalAssets());
        assertEq(proxied.previewDeposit(assets), expectedProxy);
        vm.prank(bob);
        assertEq(proxied.deposit{value: assets}(assets, bob), expectedProxy);
    }

    function _expectedShares(uint256 assets, uint256 supply, uint256 reportedAssets) internal pure returns (uint256) {
        return assets * (supply + 1) / (reportedAssets + 1);
    }

    function test_selfdestruct_increasesAssetsNotShares() public {
        uint256 amount = 7 ether;
        uint256 supplyBefore = vault.totalSupply();
        uint256 balBefore = address(vault).balance;
        new Boom{value: amount}(payable(address(vault)));
        assertEq(address(vault).balance, balBefore + amount);
        assertEq(vault.totalAssets(), balBefore + amount);
        assertEq(vault.totalSupply(), supplyBefore);
    }

    function test_plainEthTransfer_reverts() public {
        uint256 balBefore = address(vault).balance;
        (bool ok,) = address(vault).call{value: 1}("");
        assertFalse(ok);
        assertEq(address(vault).balance, balBefore);
    }

    function test_deposit_revert_zeroSharesAfterDonation() public {
        _deposit(alice, 1, alice);
        vm.deal(address(vault), address(vault).balance + 10_000 ether);
        vm.prank(bob);
        vm.expectRevert(ERC7535.ERC7535ZeroShares.selector);
        vault.deposit{value: 1}(1, bob);
    }

    function test_offset_donationDoesNotZeroNextDeposit() public {
        vm.prank(alice);
        vaultOffset.deposit{value: 1}(1, alice);
        vm.deal(address(vaultOffset), address(vaultOffset).balance + 10_000 ether);
        vm.prank(bob);
        uint256 shares = vaultOffset.deposit{value: 10_000 ether}(10_000 ether, bob);
        assertGt(shares, 0);
        assertGt(vaultOffset.previewRedeem(shares), 0);
    }

    function test_rounding_favorsVault() public {
        vm.prank(alice);
        vaultOffset.deposit{value: 1_000 ether}(1_000 ether, alice);
        vm.deal(address(vaultOffset), address(vaultOffset).balance + 333 ether);
        vm.prank(bob);
        vaultOffset.deposit{value: 100 ether}(100 ether, bob);
        uint256 assets = 77 ether;
        assertEq(vaultOffset.previewDeposit(assets), vaultOffset.convertToShares(assets));
        assertGe(vaultOffset.previewMint(assets), vaultOffset.convertToAssets(assets));
        assertGe(vaultOffset.previewWithdraw(assets), vaultOffset.convertToShares(assets));
        assertEq(vaultOffset.previewRedeem(assets), vaultOffset.convertToAssets(assets));
        uint256 dep = 50 ether;
        uint256 bobBefore = vaultOffset.balanceOf(bob);
        vm.prank(bob);
        vaultOffset.deposit{value: dep}(dep, bob);
        uint256 minted = vaultOffset.balanceOf(bob) - bobBefore;
        vm.prank(bob);
        uint256 back = vaultOffset.redeem(minted, bob, bob);
        assertLe(back, dep);
    }

    function test_convert_afterSecondDepositor() public {
        _deposit(alice, 100 ether, alice);
        vm.deal(address(vault), address(vault).balance + 50 ether);
        uint256 assets = 20 ether;
        uint256 shares = vault.convertToShares(assets);
        assertGt(shares, 0);
        assertEq(vault.totalAssets(), 150 ether);
    }

    function test_deposit_toOtherReceiver() public {
        uint256 assets = 10 ether;
        uint256 balBefore = alice.balance;
        vm.prank(alice);
        vault.deposit{value: assets}(assets, bob);
        assertEq(vault.balanceOf(bob), assets);
        assertEq(alice.balance, balBefore - assets);
    }

    function test_deposit_zero() public {
        vm.prank(alice);
        uint256 shares = vault.deposit{value: 0}(0, alice);
        assertEq(shares, 0);
    }

    function test_mint_zero() public {
        vm.prank(alice);
        uint256 assets = vault.mint{value: 0}(0, alice);
        assertEq(assets, 0);
    }

    function test_deposit_revert_exceedsCap() public {
        CappedDepositEthVault capped = new CappedDepositEthVault();
        uint256 balBefore = alice.balance;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535ExceededMaxDeposit.selector, alice, 1 ether, uint256(0)));
        capped.deposit{value: 1 ether}(1 ether, alice);
        assertEq(alice.balance, balBefore);
    }

    function test_mint_revert_exceedsCap() public {
        CappedMintEthVault capped = new CappedMintEthVault();
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC7535.ERC7535ExceededMaxMint.selector, alice, 1 ether, uint256(0)));
        capped.mint{value: 1 ether}(1 ether, alice);
    }

    function test_previewWithdraw_matchesWithdraw() public {
        _deposit(alice, 50 ether, alice);
        uint256 assets = 10 ether;
        uint256 previewShares = vault.previewWithdraw(assets);
        vm.prank(alice);
        uint256 burned = vault.withdraw(assets, alice, alice);
        assertEq(burned, previewShares);
    }

    function test_previewRedeem_matchesRedeem() public {
        uint256 shares = _deposit(alice, 50 ether, alice);
        uint256 preview = vault.previewRedeem(shares);
        vm.prank(alice);
        uint256 assets = vault.redeem(shares, alice, alice);
        assertEq(assets, preview);
    }

    function test_supportsInterface() public view {
        assertTrue(type(IERC7535).interfaceId == type(IERC4626).interfaceId);
        assertTrue(type(IERC7535).interfaceId == 0x87dfe5a0);
        assertTrue(vault.supportsInterface(0x87dfe5a0));
        assertTrue(vault.supportsInterface(0x01ffc9a7));
        assertFalse(vault.supportsInterface(0xffffffff));
        assertFalse(vault.supportsInterface(bytes4(0)));
    }

    function test_storageSlot_matchesLibrary() public pure {
        bytes32 slot = StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC7535");
        assertEq(slot, 0xbb7a4f723a761ad7aff90a081e136aeeef6fd6e03f4e775b7aeef0391367a800);
        assertTrue(slot != StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC4626"));
        assertTrue(slot != 0xf0c57e16840df040f15088dc2f81fe391c3923bec73e23a9662efc9c229c6a00);
    }

    function test_upgradeable_initAndDeposit() public {
        MockEthVaultUpgradeable impl = new MockEthVaultUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockEthVaultUpgradeable.initialize, ("Proxy ETH", "pETH")));
        MockEthVaultUpgradeable proxied = MockEthVaultUpgradeable(address(proxy));
        assertEq(proxied.name(), "Proxy ETH");
        assertEq(proxied.symbol(), "pETH");
        assertEq(proxied.asset(), NATIVE);
        assertEq(proxied.decimals(), 18);
        vm.prank(alice);
        uint256 shares = proxied.deposit{value: 25 ether}(25 ether, alice);
        assertEq(shares, 25 ether);
        vm.prank(alice);
        proxied.withdraw(25 ether, alice, alice);
        vm.expectRevert();
        impl.initialize("x", "y");
    }

    function test_upgradeable_cannotReinitialize() public {
        MockEthVaultUpgradeable impl = new MockEthVaultUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockEthVaultUpgradeable.initialize, ("Proxy ETH", "pETH")));
        vm.expectRevert();
        MockEthVaultUpgradeable(address(proxy)).initialize("x", "y");
    }

    function test_upgradeable_implementationDisabled() public {
        MockEthVaultUpgradeable impl = new MockEthVaultUpgradeable();
        vm.expectRevert();
        impl.initialize("x", "y");
    }

    function test_upgradeable_refundAndReentrancy() public {
        MockEthVaultUpgradeable impl = new MockEthVaultUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockEthVaultUpgradeable.initialize, ("Proxy ETH", "pETH")));
        IERC7535 proxied = IERC7535(address(proxy));
        uint256 shares = 10 ether;
        uint256 assets = proxied.previewMint(shares);
        uint256 balBefore = alice.balance;
        vm.prank(alice);
        proxied.mint{value: assets + 2 ether}(shares, alice);
        assertEq(alice.balance, balBefore - assets);
        ReenterWithdrawProbe probe = new ReenterWithdrawProbe();
        _depositProxy(proxied, alice, 20 ether, alice);
        probe.configure(proxied, alice, 20 ether);
        vm.prank(alice);
        proxied.withdraw(20 ether, address(probe), alice);
        assertTrue(probe.sawReentrant());
    }

    function _depositProxy(IERC7535 v, address who, uint256 assets, address receiver) internal {
        vm.prank(who);
        v.deposit{value: assets}(assets, receiver);
    }

    function testFuzz_depositRedeem_roundTrip(uint96 amount) public {
        uint256 assets = bound(uint256(amount), 1, 100_000 ether);
        vm.prank(alice);
        uint256 shares = vault.deposit{value: assets}(assets, alice);
        vm.prank(alice);
        uint256 back = vault.redeem(shares, alice, alice);
        assertLe(back, assets);
        assertEq(vault.balanceOf(alice), 0);
    }

    function testFuzz_previewDeposit_leExecuted(uint96 amount) public {
        uint256 assets = bound(uint256(amount), 0, 50_000 ether);
        if (assets == 0) {
            assertEq(vault.previewDeposit(0), 0);
            return;
        }
        _deposit(alice, 1 ether, alice);
        uint256 preview = vault.previewDeposit(assets);
        uint256 shares = _deposit(bob, assets, bob);
        assertGe(shares, preview);
    }

    function testFuzz_mint_refundsExcess(uint96 sharesRaw, uint96 extraRaw) public {
        uint256 shares = bound(uint256(sharesRaw), 1, 1000 ether);
        _deposit(alice, 1000 ether, alice);
        uint256 assets = vault.previewMint(shares);
        vm.assume(assets >= 1);
        uint256 extra = bound(uint256(extraRaw), 1, 10 ether);
        uint256 balBefore = bob.balance;
        uint256 vaultBefore = address(vault).balance;
        vm.prank(bob);
        vault.mint{value: assets + extra}(shares, bob);
        assertEq(address(vault).balance, vaultBefore + assets);
        assertEq(bob.balance, balBefore - assets);
    }

    function testFuzz_convertPair(uint96 assetsRaw) public {
        uint256 assets = bound(uint256(assetsRaw), 1, 10_000 ether);
        _deposit(alice, assets, alice);
        uint256 roundTrip = vault.convertToAssets(vault.convertToShares(assets));
        assertLe(roundTrip, assets);
    }
}
