// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {ERC5007} from "../../src/token/ERC5007/ERC5007.sol";
import {ERC5007Upgradeable} from "../../src/token/ERC5007/ERC5007Upgradeable.sol";
import {ERC5007Composable} from "../../src/token/ERC5007/ERC5007Composable.sol";
import {ERC5007ComposableUpgradeable} from "../../src/token/ERC5007/ERC5007ComposableUpgradeable.sol";
import {IERC5007} from "../../src/token/ERC5007/IERC5007.sol";
import {IERC5007Composable} from "../../src/token/ERC5007/IERC5007Composable.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {StorageSlot7201} from "../../src/utils/StorageSlot7201.sol";

contract MockTimeNFT is ERC5007 {
    constructor() ERC721("Time", "TIME") {}

    function mint(address to, uint256 tokenId, uint64 start, uint64 end) external {
        _mintTimeNft(to, tokenId, start, end);
    }

    function burn(uint256 tokenId) external {
        _burn(tokenId);
    }
}

contract MockComposable is ERC5007Composable {
    constructor() ERC721("Comp", "COMP") {}

    function mint(address to, uint256 tokenId, uint256 assetId_, uint64 start, uint64 end) external {
        _mintTimeNftWithAssetId(to, tokenId, assetId_, start, end);
    }

    function mintTimeOnly(address to, uint256 tokenId, uint64 start, uint64 end) external {
        _mintTimeNft(to, tokenId, start, end);
    }

    function burn(uint256 tokenId) external {
        _burn(tokenId);
    }
}

contract OrderHarness is ERC5007Composable {
    uint256 internal _watchSourceId;
    uint256 internal _mintHookCount;
    bool internal _watchOwnerZeroOnMint;
    bool internal _watchStartTimeReadableOnMint;

    constructor() ERC721("Order", "ORD") {}

    function watchSourceId() external view returns (uint256) {
        return _watchSourceId;
    }

    function setWatchSourceId(uint256 id) external {
        _watchSourceId = id;
    }

    function mintHookCount() external view returns (uint256) {
        return _mintHookCount;
    }

    function resetMintHookCount() external {
        _mintHookCount = 0;
    }

    function watchOwnerZeroOnMint() external view returns (bool) {
        return _watchOwnerZeroOnMint;
    }

    function watchStartTimeReadableOnMint() external view returns (bool) {
        return _watchStartTimeReadableOnMint;
    }

    function mint(address to, uint256 tokenId, uint256 assetId_, uint64 start, uint64 end) external {
        _mintTimeNftWithAssetId(to, tokenId, assetId_, start, end);
    }

    function _update(address to, uint256 tokenId, address auth) internal override returns (address) {
        address from = _ownerOf(tokenId);
        if (from == address(0) && to != address(0) && _watchSourceId != 0) {
            _mintHookCount++;
            _watchOwnerZeroOnMint = _ownerOf(_watchSourceId) == address(0);
            try this.startTime(_watchSourceId) returns (uint64) {
                _watchStartTimeReadableOnMint = true;
            } catch {
                _watchStartTimeReadableOnMint = false;
            }
        }
        return super._update(to, tokenId, auth);
    }
}

contract MockTimeNFTUpgradeable is ERC5007Upgradeable {
    function initialize(string memory name_, string memory symbol_) external initializer {
        __ERC721_init(name_, symbol_);
        __ERC5007_init();
    }

    function mint(address to, uint256 tokenId, uint64 start, uint64 end) external {
        _mintTimeNft(to, tokenId, start, end);
    }
}

contract MockComposableUpgradeable is ERC5007ComposableUpgradeable {
    function initialize(string memory name_, string memory symbol_) external initializer {
        __ERC721_init(name_, symbol_);
        __ERC5007Composable_init();
    }

    function mint(address to, uint256 tokenId, uint256 assetId_, uint64 start, uint64 end) external {
        _mintTimeNftWithAssetId(to, tokenId, assetId_, start, end);
    }
}

contract ERC5007Test is Test {
    MockTimeNFT internal timeNft;
    MockComposable internal comp;
    OrderHarness internal order;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");
    address internal stranger = makeAddr("stranger");

    function setUp() public {
        timeNft = new MockTimeNFT();
        comp = new MockComposable();
        order = new OrderHarness();
        vm.warp(1_000_000);
    }

    function test_supportsInterface() public view {
        assertTrue(type(IERC5007).interfaceId == 0x7a0cdf92);
        assertTrue(timeNft.supportsInterface(0x7a0cdf92));
        assertTrue(timeNft.supportsInterface(0x80ac58cd));
        assertTrue(timeNft.supportsInterface(0x01ffc9a7));
        assertFalse(timeNft.supportsInterface(0x75cf3842));
        assertFalse(timeNft.supportsInterface(0xf140be0d));
        assertFalse(timeNft.supportsInterface(0x7bf31635));
        assertFalse(timeNft.supportsInterface(0xffffffff));
        assertFalse(timeNft.supportsInterface(bytes4(0)));
    }

    function test_mint_setsWindow() public {
        timeNft.mint(alice, 1, 100, 200);
        assertEq(timeNft.startTime(1), 100);
        assertEq(timeNft.endTime(1), 200);
        assertEq(timeNft.ownerOf(1), alice);

        timeNft.mint(alice, 2, 50, 50);
        assertEq(timeNft.startTime(2), 50);
        assertEq(timeNft.endTime(2), 50);
    }

    function test_mint_revert_startAfterEnd() public {
        vm.expectRevert(abi.encodeWithSelector(ERC5007.ERC5007InvalidTimeRange.selector, uint64(200), uint64(100)));
        timeNft.mint(alice, 9, 200, 100);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 9));
        timeNft.ownerOf(9);
    }

    function test_mint_revert_zeroReceiver() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        timeNft.mint(address(0), 3, 1, 2);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 3));
        timeNft.ownerOf(3);
    }

    function test_mint_revert_existingId() public {
        timeNft.mint(alice, 4, 10, 20);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidSender.selector, address(0)));
        timeNft.mint(bob, 4, 30, 40);
        assertEq(timeNft.startTime(4), 10);
        assertEq(timeNft.endTime(4), 20);
    }

    function test_views_revert_nonexistent() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 99));
        timeNft.startTime(99);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 99));
        timeNft.endTime(99);
    }

    function test_burn_clearsWindow_andRemint() public {
        timeNft.mint(alice, 5, 1, 2);
        timeNft.burn(5);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 5));
        timeNft.startTime(5);
        timeNft.mint(bob, 5, 7, 8);
        assertEq(timeNft.ownerOf(5), bob);
        assertEq(timeNft.startTime(5), 7);
        assertEq(timeNft.endTime(5), 8);
    }

    function test_transfer_keepsWindow() public {
        timeNft.mint(alice, 6, 11, 22);
        vm.prank(alice);
        timeNft.transferFrom(alice, bob, 6);
        assertEq(timeNft.ownerOf(6), bob);
        assertEq(timeNft.startTime(6), 11);
        assertEq(timeNft.endTime(6), 22);
    }

    function test_uint64_max_roundTrip() public {
        timeNft.mint(alice, 7, type(uint64).max, type(uint64).max);
        assertEq(timeNft.startTime(7), type(uint64).max);
        assertEq(timeNft.endTime(7), type(uint64).max);
    }

    function testFuzz_mintWindow(uint64 start, uint64 end) public {
        uint256 id = 8000 + uint256(start) + uint256(end);
        if (start > end) {
            vm.expectRevert(abi.encodeWithSelector(ERC5007.ERC5007InvalidTimeRange.selector, start, end));
            timeNft.mint(alice, id, start, end);
        } else {
            timeNft.mint(alice, id, start, end);
            assertEq(timeNft.startTime(id), start);
            assertEq(timeNft.endTime(id), end);
        }
    }

    function test_storageSlot_matchesLibrary() public pure {
        bytes32 slot = StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC5007");
        assertEq(slot, 0x2eefda5b4708e1e7bcc6f66385ff578c7b2d99ce5cd039bf875e6e698660ca00);
        assertTrue(slot != StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC4907"));
        assertTrue(slot != 0x80bb2b638cc20bc4d0a60d66940f3ab4a00c1d7b313497ca82fb0b4ab0079300);
        assertTrue(slot != 0xf0c57e16840df040f15088dc2f81fe391c3923bec73e23a9662efc9c229c6a00);
    }

    function test_upgradeable_initAndMint() public {
        MockTimeNFTUpgradeable impl = new MockTimeNFTUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockTimeNFTUpgradeable.initialize, ("Proxy Time", "pTIME")));
        MockTimeNFTUpgradeable proxied = MockTimeNFTUpgradeable(address(proxy));
        assertEq(proxied.name(), "Proxy Time");
        assertEq(proxied.symbol(), "pTIME");
        proxied.mint(alice, 1, 5, 6);
        assertEq(proxied.startTime(1), 5);
        assertTrue(proxied.supportsInterface(0x7a0cdf92));
        vm.expectRevert();
        impl.initialize("x", "y");
    }

    function test_upgradeable_cannotReinitialize() public {
        MockTimeNFTUpgradeable impl = new MockTimeNFTUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockTimeNFTUpgradeable.initialize, ("Proxy Time", "pTIME")));
        vm.expectRevert();
        MockTimeNFTUpgradeable(address(proxy)).initialize("x", "y");
    }

    function test_upgradeable_implementationDisabled() public {
        MockTimeNFTUpgradeable impl = new MockTimeNFTUpgradeable();
        vm.expectRevert();
        impl.initialize("x", "y");
    }

    function test_composable_supportsInterface() public view {
        assertTrue(type(IERC5007Composable).interfaceId == 0x75cf3842);
        assertTrue(comp.supportsInterface(0x75cf3842));
        assertTrue(comp.supportsInterface(0x7a0cdf92));
        assertFalse(comp.supportsInterface(0x0fc3e7d0));
        assertFalse(comp.supportsInterface(0x7430f1e5));
        assertFalse(comp.supportsInterface(0xf140be0d));
        assertFalse(comp.supportsInterface(0xffffffff));
        assertFalse(comp.supportsInterface(bytes4(0)));
    }

    function test_assetId_revert_nonexistent() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 1));
        comp.assetId(1);
    }

    function test_mintWithAssetId() public {
        comp.mint(alice, 10, 42, 1, 9);
        assertEq(comp.assetId(10), 42);
        comp.mint(alice, 11, 0, 3, 4);
        assertEq(comp.assetId(11), 0);
    }

    function test_composable_timeOnlyMint_reverts() public {
        vm.expectRevert(ERC5007Composable.ERC5007MissingAssetId.selector);
        comp.mintTimeOnly(alice, 12, 1, 2);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 12));
        comp.ownerOf(12);
    }

    function test_split_partitionsClosedRange() public {
        comp.mint(alice, 100, 42, 1000, 5000);
        vm.prank(alice);
        comp.split(100, 101, bob, 102, carol, 3000);
        assertEq(comp.startTime(101), 1000);
        assertEq(comp.endTime(101), 3000);
        assertEq(comp.startTime(102), 3001);
        assertEq(comp.endTime(102), 5000);
        assertEq(comp.assetId(101), 42);
        assertEq(comp.assetId(102), 42);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 100));
        comp.ownerOf(100);
        assertEq(comp.ownerOf(101), bob);
        assertEq(comp.ownerOf(102), carol);
    }

    function test_split_pointPair() public {
        comp.mint(alice, 200, 1, 100, 101);
        vm.prank(alice);
        comp.split(200, 201, bob, 202, bob, 100);
        assertEq(comp.startTime(201), 100);
        assertEq(comp.endTime(201), 100);
        assertEq(comp.startTime(202), 101);
        assertEq(comp.endTime(202), 101);
    }

    function test_split_differentOwners() public {
        comp.mint(alice, 300, 1, 10, 20);
        vm.prank(alice);
        comp.split(300, 301, bob, 302, carol, 15);
        assertEq(comp.ownerOf(301), bob);
        assertEq(comp.ownerOf(302), carol);
    }

    function test_split_byApproved() public {
        comp.mint(alice, 400, 1, 0, 10);
        vm.prank(alice);
        comp.approve(carol, 400);
        vm.prank(carol);
        comp.split(400, 401, bob, 402, bob, 5);
        assertEq(comp.ownerOf(401), bob);
    }

    function test_split_byOperator() public {
        comp.mint(alice, 500, 1, 0, 100);
        vm.prank(alice);
        comp.setApprovalForAll(carol, true);
        vm.prank(carol);
        comp.split(500, 501, alice, 502, alice, 50);
        vm.prank(carol);
        comp.split(501, 503, alice, 504, alice, 25);
        assertEq(comp.getApproved(503), address(0));
        assertEq(comp.getApproved(504), address(0));
        vm.prank(carol);
        comp.transferFrom(alice, bob, 503);
        assertEq(comp.ownerOf(503), bob);
    }

    function test_split_revert_unauthorized() public {
        comp.mint(alice, 600, 1, 10, 20);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InsufficientApproval.selector, stranger, 600));
        comp.split(600, 601, bob, 602, bob, 15);
        assertEq(comp.startTime(600), 10);
    }

    function test_split_revert_beforeStart() public {
        comp.mint(alice, 700, 1, 100, 200);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007InvalidSplitTime.selector, 700, uint64(99)));
        comp.split(700, 701, bob, 702, bob, 99);
    }

    function test_split_revert_atEnd() public {
        comp.mint(alice, 710, 1, 100, 200);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007InvalidSplitTime.selector, 710, uint64(200)));
        comp.split(710, 711, bob, 712, bob, 200);
    }

    function test_split_revert_pointToken() public {
        comp.mint(alice, 720, 1, 50, 50);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007InvalidSplitTime.selector, 720, uint64(50)));
        comp.split(720, 721, bob, 722, bob, 50);
    }

    function test_split_revert_zeroOwner() public {
        comp.mint(alice, 730, 1, 1, 10);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        comp.split(730, 731, address(0), 732, bob, 5);
        assertEq(comp.ownerOf(730), alice);
    }

    function test_split_revert_newIdExists() public {
        comp.mint(alice, 740, 1, 1, 10);
        comp.mint(bob, 741, 1, 1, 5);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007TokenExists.selector, 741));
        comp.split(740, 741, bob, 742, bob, 5);
        assertEq(comp.startTime(740), 1);
        assertEq(comp.startTime(741), 1);
    }

    function test_split_revert_reusesOldId() public {
        comp.mint(alice, 750, 1, 1, 10);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007TokenExists.selector, 750));
        comp.split(750, 750, bob, 751, bob, 5);
        assertEq(comp.ownerOf(750), alice);
    }

    function test_split_revert_duplicateNewIds() public {
        comp.mint(alice, 760, 1, 1, 10);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007TokenExists.selector, 761));
        comp.split(760, 761, bob, 761, bob, 5);
    }

    function test_split_burnsBeforeMint() public {
        order.mint(alice, 770, 1, 1000, 5000);
        order.setWatchSourceId(770);
        vm.prank(alice);
        order.split(770, 771, bob, 772, bob, 3000);
        assertEq(order.mintHookCount(), 2);
        assertTrue(order.watchOwnerZeroOnMint());
        assertFalse(order.watchStartTimeReadableOnMint());
    }

    function test_split_tokenApprovalDoesNotFollowSlice() public {
        comp.mint(alice, 780, 1, 1, 100);
        comp.mint(carol, 999, 1, 1, 5);
        vm.prank(alice);
        comp.approve(stranger, 780);
        vm.prank(alice);
        comp.split(780, 781, carol, 782, carol, 50);
        assertEq(comp.getApproved(781), address(0));
        vm.prank(stranger);
        vm.expectRevert();
        comp.transferFrom(carol, stranger, 781);
    }

    function test_merge_rejoinsSplit() public {
        comp.mint(alice, 800, 7, 1000, 5000);
        vm.prank(alice);
        comp.split(800, 801, alice, 802, alice, 3000);
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(ERC5007Composable.ERC5007NotAdjacent.selector, uint64(5000), uint64(1000))
        );
        comp.merge(802, 801, bob, 803);
        vm.prank(alice);
        comp.merge(801, 802, bob, 804);
        assertEq(comp.startTime(804), 1000);
        assertEq(comp.endTime(804), 5000);
        assertEq(comp.assetId(804), 7);
        assertEq(comp.ownerOf(804), bob);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 801));
        comp.ownerOf(801);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 802));
        comp.ownerOf(802);
    }

    function test_merge_revert_gap() public {
        comp.mint(alice, 810, 1, 0, 100);
        comp.mint(alice, 811, 1, 102, 200);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007NotAdjacent.selector, uint64(100), uint64(102)));
        comp.merge(810, 811, bob, 812);
        assertEq(comp.ownerOf(810), alice);
        assertEq(comp.ownerOf(811), alice);
    }

    function test_merge_revert_overlap() public {
        comp.mint(alice, 820, 1, 0, 100);
        comp.mint(alice, 821, 1, 100, 200);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007NotAdjacent.selector, uint64(100), uint64(100)));
        comp.merge(820, 821, bob, 822);
    }

    function test_merge_revert_assetMismatch() public {
        comp.mint(alice, 830, 1, 0, 100);
        comp.mint(alice, 831, 2, 101, 200);
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(ERC5007Composable.ERC5007AssetIdMismatch.selector, uint256(830), uint256(831))
        );
        comp.merge(830, 831, bob, 832);
    }

    function test_merge_revert_sameId() public {
        comp.mint(alice, 840, 1, 1, 5);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007SameToken.selector, 840));
        comp.merge(840, 840, bob, 841);
        assertEq(comp.ownerOf(840), alice);
    }

    function test_merge_revert_onlyOneApproved() public {
        comp.mint(alice, 850, 1, 0, 100);
        comp.mint(bob, 851, 1, 101, 200);
        vm.prank(alice);
        comp.approve(carol, 850);
        vm.prank(carol);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InsufficientApproval.selector, carol, 851));
        comp.merge(850, 851, alice, 852);
    }

    function test_merge_twoOwners_withOperator() public {
        comp.mint(alice, 860, 1, 0, 100);
        comp.mint(bob, 861, 1, 101, 200);
        vm.prank(alice);
        comp.setApprovalForAll(carol, true);
        vm.prank(bob);
        comp.setApprovalForAll(carol, true);
        vm.prank(carol);
        comp.merge(860, 861, stranger, 862);
        assertEq(comp.ownerOf(862), stranger);
    }

    function test_merge_revert_zeroOwner() public {
        comp.mint(alice, 870, 1, 0, 100);
        comp.mint(alice, 871, 1, 101, 200);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        comp.merge(870, 871, address(0), 872);
        assertEq(comp.ownerOf(870), alice);
        assertEq(comp.ownerOf(871), alice);
    }

    function test_merge_revert_newIdExists() public {
        comp.mint(alice, 880, 1, 0, 100);
        comp.mint(alice, 881, 1, 101, 200);
        comp.mint(bob, 882, 1, 1, 2);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007TokenExists.selector, 882));
        comp.merge(880, 881, bob, 882);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007TokenExists.selector, 880));
        comp.merge(880, 881, bob, 880);
    }

    function test_merge_revert_uint64MaxEnd() public {
        comp.mint(alice, 890, 1, 0, type(uint64).max);
        comp.mint(alice, 891, 1, 100, 200);
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(ERC5007Composable.ERC5007NotAdjacent.selector, type(uint64).max, uint64(100))
        );
        comp.merge(890, 891, bob, 892);
        comp.mint(alice, 893, 1, 50, 60);
        comp.mint(alice, 894, 1, 0, 10);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ERC5007Composable.ERC5007NotAdjacent.selector, uint64(60), uint64(0)));
        comp.merge(893, 894, bob, 895);
    }

    function test_merge_burnsBeforeMint() public {
        order.mint(alice, 900, 1, 1000, 5000);
        vm.prank(alice);
        order.split(900, 901, alice, 902, alice, 3000);
        order.setWatchSourceId(901);
        order.resetMintHookCount();
        vm.prank(alice);
        order.merge(901, 902, bob, 903);
        assertEq(order.mintHookCount(), 1);
        assertTrue(order.watchOwnerZeroOnMint());
    }

    function test_burn_clearsAssetId() public {
        comp.mint(alice, 910, 5, 1, 2);
        comp.burn(910);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 910));
        comp.assetId(910);
        comp.mint(bob, 910, 9, 3, 4);
        assertEq(comp.assetId(910), 9);
    }

    function test_composable_storageSlot_matchesLibrary() public pure {
        bytes32 slot = StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC5007Composable");
        assertEq(slot, 0xdda1cee22a0d32eb0bbfba4794f586304391224e71010a690d75419161885e00);
        assertTrue(slot != StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC5007"));
        assertTrue(slot != 0x80bb2b638cc20bc4d0a60d66940f3ab4a00c1d7b313497ca82fb0b4ab0079300);
    }

    function test_composable_upgradeable_splitMerge() public {
        MockComposableUpgradeable impl = new MockComposableUpgradeable();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(impl), abi.encodeCall(MockComposableUpgradeable.initialize, ("Proxy Comp", "pCOMP"))
        );
        MockComposableUpgradeable proxied = MockComposableUpgradeable(address(proxy));
        assertEq(proxied.name(), "Proxy Comp");
        proxied.mint(alice, 1, 3, 10, 100);
        vm.prank(alice);
        proxied.split(1, 2, alice, 3, alice, 50);
        vm.prank(alice);
        proxied.merge(2, 3, bob, 4);
        assertEq(proxied.ownerOf(4), bob);
        assertTrue(proxied.supportsInterface(0x7a0cdf92));
        assertTrue(proxied.supportsInterface(0x75cf3842));
        vm.expectRevert();
        impl.initialize("x", "y");
    }

    function test_composable_upgradeable_cannotReinitialize() public {
        MockComposableUpgradeable impl = new MockComposableUpgradeable();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(impl), abi.encodeCall(MockComposableUpgradeable.initialize, ("Proxy Comp", "pCOMP"))
        );
        vm.expectRevert();
        MockComposableUpgradeable(address(proxy)).initialize("x", "y");
    }

    function test_composable_upgradeable_implementationDisabled() public {
        MockComposableUpgradeable impl = new MockComposableUpgradeable();
        vm.expectRevert();
        impl.initialize("x", "y");
    }

    function testFuzz_splitMerge_roundTrip(uint64 start, uint64 span, uint64 cut) public {
        span = uint64(bound(span, 1, 10_000));
        vm.assume(uint256(start) + uint256(span) <= type(uint64).max);
        cut = uint64(bound(cut, 0, span - 1));
        uint64 end = start + span;
        uint256 root = 10_000;
        comp.mint(alice, root, 99, start, end);
        vm.prank(alice);
        comp.split(root, root + 1, alice, root + 2, alice, start + cut);
        vm.prank(alice);
        comp.merge(root + 1, root + 2, bob, root + 3);
        assertEq(comp.startTime(root + 3), start);
        assertEq(comp.endTime(root + 3), end);
        assertEq(comp.assetId(root + 3), 99);
        assertEq(comp.ownerOf(root + 3), bob);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, root + 1));
        comp.ownerOf(root + 1);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, root + 2));
        comp.ownerOf(root + 2);
    }
}
