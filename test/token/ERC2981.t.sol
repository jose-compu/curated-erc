// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {ERC2981} from "../../src/token/ERC2981/ERC2981.sol";
import {ERC2981Upgradeable} from "../../src/token/ERC2981/ERC2981Upgradeable.sol";
import {IERC2981} from "../../src/token/ERC2981/IERC2981.sol";
import {StorageSlot7201} from "../../src/utils/StorageSlot7201.sol";

contract ERC2981Harness is ERC2981 {
    function exposeSetDefaultRoyalty(address receiver, uint96 feeNumerator) external {
        _setDefaultRoyalty(receiver, feeNumerator);
    }

    function exposeDeleteDefaultRoyalty() external {
        _deleteDefaultRoyalty();
    }

    function exposeSetTokenRoyalty(uint256 tokenId, address receiver, uint96 feeNumerator) external {
        _setTokenRoyalty(tokenId, receiver, feeNumerator);
    }

    function exposeResetTokenRoyalty(uint256 tokenId) external {
        _resetTokenRoyalty(tokenId);
    }
}

contract ERC2981CustomDenomHarness is ERC2981 {
    function _feeDenominator() internal pure override returns (uint96) {
        return 100;
    }

    function exposeSetDefaultRoyalty(address receiver, uint96 feeNumerator) external {
        _setDefaultRoyalty(receiver, feeNumerator);
    }
}

contract ERC2981UpgradeableHarness is ERC2981Upgradeable {
    function initialize() external initializer {
        __ERC2981_init();
    }

    function exposeSetDefaultRoyalty(address receiver, uint96 feeNumerator) external {
        _setDefaultRoyalty(receiver, feeNumerator);
    }

    function exposeDeleteDefaultRoyalty() external {
        _deleteDefaultRoyalty();
    }

    function exposeSetTokenRoyalty(uint256 tokenId, address receiver, uint96 feeNumerator) external {
        _setTokenRoyalty(tokenId, receiver, feeNumerator);
    }

    function exposeResetTokenRoyalty(uint256 tokenId) external {
        _resetTokenRoyalty(tokenId);
    }
}

contract ERC2981Test is Test {
    ERC2981Harness internal harness;
    address internal receiver;
    address internal overrideReceiver;

    function setUp() public {
        harness = new ERC2981Harness();
        receiver = makeAddr("receiver");
        overrideReceiver = makeAddr("override");
    }

    function _deployProxy() internal returns (ERC2981UpgradeableHarness proxied) {
        ERC2981UpgradeableHarness impl = new ERC2981UpgradeableHarness();
        ERC1967Proxy proxy = new ERC1967Proxy(address(impl), abi.encodeCall(ERC2981UpgradeableHarness.initialize, ()));
        proxied = ERC2981UpgradeableHarness(address(proxy));
    }

    function test_supportsInterface_erc2981AndErc165() public view {
        assertTrue(type(IERC2981).interfaceId == 0x2a55205a);
        assertTrue(harness.supportsInterface(0x2a55205a));
        assertTrue(harness.supportsInterface(0x01ffc9a7));
    }

    function test_supportsInterface_unknownReturnsFalse() public view {
        assertFalse(harness.supportsInterface(0xffffffff));
        assertFalse(harness.supportsInterface(bytes4(0)));
    }

    function test_royaltyInfo_unsetReturnsZero() public view {
        (address r0, uint256 a0) = harness.royaltyInfo(0, 10_000);
        (address r42, uint256 a42) = harness.royaltyInfo(42, 10_000);
        assertEq(r0, address(0));
        assertEq(a0, 0);
        assertEq(r42, address(0));
        assertEq(a42, 0);
    }

    function test_setDefaultRoyalty_appliesToAnyToken() public {
        harness.exposeSetDefaultRoyalty(receiver, 1000);
        uint256[] memory tokenIds = new uint256[](3);
        tokenIds[0] = 0;
        tokenIds[1] = 1;
        tokenIds[2] = type(uint256).max;
        for (uint256 i = 0; i < tokenIds.length; i++) {
            (address r, uint256 amount) = harness.royaltyInfo(tokenIds[i], 10_000);
            assertEq(r, receiver);
            assertEq(amount, 1_000);
        }
    }

    function test_setDefaultRoyalty_revert_zeroReceiver() public {
        vm.expectRevert(abi.encodeWithSelector(ERC2981.ERC2981InvalidDefaultRoyaltyReceiver.selector, address(0)));
        harness.exposeSetDefaultRoyalty(address(0), 0);
        vm.expectRevert(abi.encodeWithSelector(ERC2981.ERC2981InvalidDefaultRoyaltyReceiver.selector, address(0)));
        harness.exposeSetDefaultRoyalty(address(0), 1);
    }

    function test_setDefaultRoyalty_revert_feeAboveDenominator() public {
        vm.expectRevert(abi.encodeWithSelector(ERC2981.ERC2981InvalidDefaultRoyalty.selector, 10_001, 10_000));
        harness.exposeSetDefaultRoyalty(receiver, 10_001);
    }

    function test_setDefaultRoyalty_allowsDenominator() public {
        harness.exposeSetDefaultRoyalty(receiver, 10_000);
        (, uint256 amount) = harness.royaltyInfo(0, 12_345);
        assertEq(amount, 12_345);
    }

    function test_deleteDefaultRoyalty_clearsDefaultKeepsOverride() public {
        harness.exposeSetDefaultRoyalty(receiver, 1000);
        harness.exposeSetTokenRoyalty(1, overrideReceiver, 500);
        harness.exposeDeleteDefaultRoyalty();
        (address r1, uint256 a1) = harness.royaltyInfo(1, 10_000);
        assertEq(r1, overrideReceiver);
        assertEq(a1, 500);
        (address r2, uint256 a2) = harness.royaltyInfo(2, 10_000);
        assertEq(r2, address(0));
        assertEq(a2, 0);
    }

    function test_setTokenRoyalty_overridesDefault() public {
        harness.exposeSetDefaultRoyalty(receiver, 1000);
        harness.exposeSetTokenRoyalty(7, overrideReceiver, 250);
        (address r7, uint256 a7) = harness.royaltyInfo(7, 10_000);
        assertEq(r7, overrideReceiver);
        assertEq(a7, 250);
        (address r8, uint256 a8) = harness.royaltyInfo(8, 10_000);
        assertEq(r8, receiver);
        assertEq(a8, 1_000);
    }

    function test_setTokenRoyalty_zeroFractionDoesNotFallThrough() public {
        harness.exposeSetDefaultRoyalty(receiver, 1000);
        harness.exposeSetTokenRoyalty(7, overrideReceiver, 0);
        (address r7, uint256 a7) = harness.royaltyInfo(7, 10_000);
        assertEq(r7, overrideReceiver);
        assertEq(a7, 0);
        (, uint256 a8) = harness.royaltyInfo(8, 10_000);
        assertEq(a8, 1_000);
    }

    function test_resetTokenRoyalty_fallsBackToDefault() public {
        harness.exposeSetDefaultRoyalty(receiver, 1000);
        harness.exposeSetTokenRoyalty(7, overrideReceiver, 250);
        harness.exposeResetTokenRoyalty(7);
        (address r7, uint256 a7) = harness.royaltyInfo(7, 10_000);
        assertEq(r7, receiver);
        assertEq(a7, 1_000);
    }

    function test_setTokenRoyalty_revert_zeroReceiver() public {
        uint256 tokenId = 99;
        vm.expectRevert(
            abi.encodeWithSelector(ERC2981.ERC2981InvalidTokenRoyaltyReceiver.selector, tokenId, address(0))
        );
        harness.exposeSetTokenRoyalty(tokenId, address(0), 1);
    }

    function test_setTokenRoyalty_revert_feeAboveDenominator() public {
        uint256 tokenId = 99;
        vm.expectRevert(abi.encodeWithSelector(ERC2981.ERC2981InvalidTokenRoyalty.selector, tokenId, 10_001, 10_000));
        harness.exposeSetTokenRoyalty(tokenId, overrideReceiver, 10_001);
    }

    function test_royaltyInfo_zeroSalePrice() public {
        harness.exposeSetDefaultRoyalty(receiver, 10_000);
        (address r, uint256 amount) = harness.royaltyInfo(0, 0);
        assertEq(r, receiver);
        assertEq(amount, 0);
    }

    function test_royaltyInfo_roundsDown() public {
        harness.exposeSetDefaultRoyalty(receiver, 1);
        (, uint256 a1) = harness.royaltyInfo(0, 1);
        assertEq(a1, 0);
        (, uint256 a2) = harness.royaltyInfo(0, 9_999);
        assertEq(a2, 0);
        (, uint256 a3) = harness.royaltyInfo(0, 10_000);
        assertEq(a3, 1);
        harness.exposeSetDefaultRoyalty(receiver, 5_000);
        (, uint256 a4) = harness.royaltyInfo(0, 10_001);
        assertEq(a4, 5_000);
    }

    function test_royaltyInfo_revert_overflow() public {
        harness.exposeSetDefaultRoyalty(receiver, 10_000);
        vm.expectRevert();
        harness.royaltyInfo(1, type(uint256).max);
    }

    function test_royaltyInfo_doesNotMoveValue() public {
        deal(address(harness), 1 ether);
        harness.royaltyInfo(0, 10_000);
        assertEq(address(harness).balance, 1 ether);
    }

    function test_setRoyalty_emitsNoEvents() public {
        vm.recordLogs();
        harness.exposeSetDefaultRoyalty(receiver, 1000);
        harness.exposeSetTokenRoyalty(1, overrideReceiver, 500);
        harness.exposeDeleteDefaultRoyalty();
        harness.exposeResetTokenRoyalty(1);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 0);
    }

    function test_customDenominator_enforcesItsOwnBound() public {
        ERC2981CustomDenomHarness custom = new ERC2981CustomDenomHarness();
        custom.exposeSetDefaultRoyalty(receiver, 100);
        (, uint256 full) = custom.royaltyInfo(0, 1_000);
        assertEq(full, 1_000);
        vm.expectRevert(abi.encodeWithSelector(ERC2981.ERC2981InvalidDefaultRoyalty.selector, 101, 100));
        custom.exposeSetDefaultRoyalty(receiver, 101);
        custom.exposeSetDefaultRoyalty(receiver, 25);
        (, uint256 quarter) = custom.royaltyInfo(0, 1_000);
        assertEq(quarter, 250);
    }

    function testFuzz_royaltyInfo_amountFlooredAndWithinSale(uint256 salePrice, uint96 feeNumerator) public {
        feeNumerator = uint96(bound(feeNumerator, 0, 10_000));
        if (feeNumerator != 0) {
            vm.assume(salePrice <= type(uint256).max / feeNumerator);
        }
        harness.exposeSetDefaultRoyalty(receiver, feeNumerator);
        (, uint256 amount) = harness.royaltyInfo(0, salePrice);
        assertEq(amount, salePrice * feeNumerator / 10_000);
        assertLe(amount, salePrice);
    }

    function testFuzz_tokenOverrideBeatsDefault(uint256 tokenId, uint96 defaultFee, uint96 tokenFee, uint128 salePrice)
        public
    {
        defaultFee = uint96(bound(defaultFee, 0, 10_000));
        tokenFee = uint96(bound(tokenFee, 0, 10_000));
        address defaultRecv = makeAddr("defaultRecv");
        address tokenRecv = makeAddr("tokenRecv");
        vm.assume(defaultRecv != tokenRecv);
        harness.exposeSetDefaultRoyalty(defaultRecv, defaultFee);
        harness.exposeSetTokenRoyalty(tokenId, tokenRecv, tokenFee);
        (, uint256 overrideAmount) = harness.royaltyInfo(tokenId, salePrice);
        assertEq(overrideAmount, uint256(salePrice) * tokenFee / 10_000);
        (, uint256 siblingAmount) = harness.royaltyInfo(tokenId ^ 1, salePrice);
        assertEq(siblingAmount, uint256(salePrice) * defaultFee / 10_000);
    }

    function test_upgradeable_proxyDefaultRoyalty() public {
        ERC2981UpgradeableHarness proxied = _deployProxy();
        proxied.exposeSetDefaultRoyalty(receiver, 1000);
        (, uint256 amount) = proxied.royaltyInfo(0, 10_000);
        assertEq(amount, 1_000);
        assertTrue(proxied.supportsInterface(0x2a55205a));
        assertTrue(proxied.supportsInterface(0x01ffc9a7));
    }

    function test_upgradeable_overrideThenReset() public {
        ERC2981UpgradeableHarness proxied = _deployProxy();
        proxied.exposeSetDefaultRoyalty(receiver, 1000);
        proxied.exposeSetTokenRoyalty(3, overrideReceiver, 250);
        (, uint256 overrideAmount) = proxied.royaltyInfo(3, 10_000);
        assertEq(overrideAmount, 250);
        proxied.exposeResetTokenRoyalty(3);
        (, uint256 defaultAmount) = proxied.royaltyInfo(3, 10_000);
        assertEq(defaultAmount, 1_000);
    }

    function test_upgradeable_revert_receiverFeeAndOverflow() public {
        ERC2981UpgradeableHarness proxied = _deployProxy();
        vm.expectRevert(abi.encodeWithSelector(ERC2981.ERC2981InvalidDefaultRoyaltyReceiver.selector, address(0)));
        proxied.exposeSetDefaultRoyalty(address(0), 0);
        vm.expectRevert(abi.encodeWithSelector(ERC2981.ERC2981InvalidDefaultRoyalty.selector, 10_001, 10_000));
        proxied.exposeSetDefaultRoyalty(receiver, 10_001);
        proxied.exposeSetDefaultRoyalty(receiver, 10_000);
        vm.expectRevert();
        proxied.royaltyInfo(1, type(uint256).max);
    }

    function test_upgradeable_cannotReinitialize() public {
        ERC2981UpgradeableHarness proxied = _deployProxy();
        vm.expectRevert();
        proxied.initialize();
    }

    function test_upgradeable_implementationInitializersDisabled() public {
        ERC2981UpgradeableHarness impl = new ERC2981UpgradeableHarness();
        vm.expectRevert();
        impl.initialize();
    }

    function test_storageSlot_matchesLibrary() public pure {
        bytes32 expected = StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC2981");
        assertEq(expected, bytes32(uint256(0x49c6bf61b63783ac2fcb2043e448d65dd96b9ee5eb0f22ac405edd915c76d100)));
    }
}
