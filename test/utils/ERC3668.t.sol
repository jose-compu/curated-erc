// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {ERC3668} from "../../src/utils/ERC3668/ERC3668.sol";
import {ERC3668Upgradeable} from "../../src/utils/ERC3668/ERC3668Upgradeable.sol";
import {IERC3668} from "../../src/utils/ERC3668/IERC3668.sol";
import {StorageSlot7201} from "../../src/utils/StorageSlot7201.sol";

contract ERC3668Harness is ERC3668 {
    constructor(address signer_) ERC3668(signer_) {}

    function exposeOffchainLookup(string[] memory urls, bytes calldata callData, bytes memory extraData) external view {
        _offchainLookup(urls, callData, extraData);
    }

    function exposeOffchainLookupWithSelector(
        string[] memory urls,
        bytes calldata callData,
        bytes4 callbackFunction,
        bytes memory extraData
    ) external view {
        _offchainLookup(urls, callData, callbackFunction, extraData);
    }

    function exposeBubble(
        address target,
        address sender,
        string[] memory urls,
        bytes calldata callData,
        bytes4 innerCallback,
        bytes memory innerExtraData,
        bytes4 outerCallback
    ) external view {
        _bubbleOffchainLookup(target, sender, urls, callData, innerCallback, innerExtraData, outerCallback);
    }

    function exposeCallInner(bytes calldata response, bytes calldata extraData) external view returns (bytes memory) {
        return _callInnerCallback(response, extraData);
    }
}

contract ERC3668UpgradeableHarness is ERC3668Upgradeable {
    function initialize(address signer_) external initializer {
        __ERC3668_init(signer_);
    }

    function exposeOffchainLookup(string[] memory urls, bytes calldata callData, bytes memory extraData) external view {
        _offchainLookup(urls, callData, extraData);
    }

    function exposeCallInner(bytes calldata response, bytes calldata extraData) external view returns (bytes memory) {
        return _callInnerCallback(response, extraData);
    }
}

contract ERC3668InnerMock {
    error InnerCustom();

    function innerReturnsBytes(bytes calldata response, bytes calldata) external pure returns (bytes memory) {
        return response;
    }

    function innerReverts(bytes calldata, bytes calldata) external pure {
        revert InnerCustom();
    }
}

interface IERC3668Probe {
    function exposeOffchainLookup(string[] memory urls, bytes calldata callData, bytes memory extraData) external view;

    function exposeCallInner(bytes calldata response, bytes calldata extraData) external view returns (bytes memory);
}

/// @dev Non-CCIP callee that propagates a nested `OffchainLookup` unchanged (EIP-3668 relay attack).
contract ERC3668BubblingRelay {
    function forward(bytes calldata, bytes calldata extraData) external view {
        (address target, bytes memory callData) = abi.decode(extraData, (address, bytes));
        (bool ok, bytes memory returndata) = target.staticcall(callData);
        if (!ok) {
            assembly {
                revert(add(returndata, 0x20), mload(returndata))
            }
        }
    }
}

contract ERC3668DirectLookup {
    function lookup(bytes calldata, bytes calldata) external view {
        string[] memory urls = new string[](1);
        urls[0] = "https://inner.example/{sender}";
        revert IERC3668.OffchainLookup(address(this), urls, hex"aa", bytes4(0x11111111), hex"bb");
    }
}

contract ERC3668TruncatedLookup {
    function truncated(bytes calldata, bytes calldata) external pure {
        bytes memory data = abi.encodePacked(IERC3668.OffchainLookup.selector, uint256(1));
        assembly {
            revert(add(data, 0x20), mload(data))
        }
    }
}

contract ERC3668Test is Test {
    ERC3668Harness internal harness;
    ERC3668InnerMock internal inner;

    uint256 internal signerKey = 0xA11CE;
    address internal signer;

    bytes4 internal constant CCIP_READ_CALLBACK_SELECTOR = 0xef46c0b8;

    function setUp() public {
        signer = vm.addr(signerKey);
        harness = new ERC3668Harness(signer);
        inner = new ERC3668InnerMock();
    }

    function _attestedResponse(bytes memory result, bytes memory extraData, uint256 expiry)
        internal
        returns (bytes memory response)
    {
        bytes32 digest = keccak256(
            abi.encode(address(harness), block.chainid, keccak256(extraData), keccak256(result), expiry)
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKey, digest);
        bytes memory signature = abi.encodePacked(r, s, v);
        response = abi.encode(result, expiry, signature);
    }

    function _attestedResponseFor(address target, bytes memory result, bytes memory extraData, uint256 expiry)
        internal
        returns (bytes memory response)
    {
        bytes32 digest = keccak256(
            abi.encode(address(target), block.chainid, keccak256(extraData), keccak256(result), expiry)
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKey, digest);
        bytes memory signature = abi.encodePacked(r, s, v);
        response = abi.encode(result, expiry, signature);
    }

    function test_offchainLookup_senderIsThisAndCallbackIsCcipRead() public {
        string[] memory urls = new string[](1);
        urls[0] = "https://example.com/{sender}/{data}";
        bytes memory callData = hex"abcd";
        bytes memory extraData = hex"01";

        vm.expectRevert(
            abi.encodeWithSelector(
                IERC3668.OffchainLookup.selector,
                address(harness),
                urls,
                callData,
                CCIP_READ_CALLBACK_SELECTOR,
                extraData
            )
        );
        harness.exposeOffchainLookup(urls, callData, extraData);
    }

    function test_offchainLookup_explicitCallbackSelector() public {
        string[] memory urls = new string[](1);
        urls[0] = "u";
        bytes memory callData = hex"01";
        bytes memory extraData = hex"02";
        bytes4 customSelector = 0x12345678;

        vm.expectRevert(
            abi.encodeWithSelector(
                IERC3668.OffchainLookup.selector, address(harness), urls, callData, customSelector, extraData
            )
        );
        harness.exposeOffchainLookupWithSelector(urls, callData, customSelector, extraData);
    }

    function test_offchainLookup_allowsEmptyUrls() public {
        string[] memory urls = new string[](0);
        bytes memory callData = "";
        bytes memory extraData = "";

        vm.expectRevert(
            abi.encodeWithSelector(
                IERC3668.OffchainLookup.selector,
                address(harness),
                urls,
                callData,
                CCIP_READ_CALLBACK_SELECTOR,
                extraData
            )
        );
        harness.exposeOffchainLookup(urls, callData, extraData);
    }

    function test_constructor_revert_zeroSigner() public {
        vm.expectRevert(IERC3668.ERC3668ZeroSigner.selector);
        new ERC3668Harness(address(0));
    }

    function test_ccipReadCallback_returnsAttestedResult() public {
        bytes memory result = hex"cafe";
        bytes memory extraData = hex"beef";
        bytes memory response = _attestedResponse(result, extraData, 0);
        assertEq(harness.ccipReadCallback(response, extraData), result);
    }

    function test_ccipReadCallback_exactExpiryIsValid() public {
        uint256 expiry = block.timestamp;
        bytes memory result = hex"aa";
        bytes memory extraData = hex"bb";
        bytes memory response = _attestedResponse(result, extraData, expiry);
        assertEq(harness.ccipReadCallback(response, extraData), result);
    }

    function test_ccipReadCallback_expiryZeroDoesNotExpire() public {
        bytes memory result = hex"11";
        bytes memory extraData = hex"22";
        bytes memory response = _attestedResponse(result, extraData, 0);
        vm.warp(block.timestamp + 1 days);
        assertEq(harness.ccipReadCallback(response, extraData), result);
    }

    function test_ccipReadCallback_revert_expired() public {
        uint256 expiry = 100;
        vm.warp(expiry);
        bytes memory result = hex"aa";
        bytes memory extraData = hex"bb";
        bytes memory response = _attestedResponse(result, extraData, expiry);
        vm.warp(expiry + 1);
        vm.expectRevert(abi.encodeWithSelector(IERC3668.ERC3668Expired.selector, expiry));
        harness.ccipReadCallback(response, extraData);
    }

    function test_ccipReadCallback_revert_wrongSigner() public {
        bytes memory result = hex"aa";
        bytes memory extraData = hex"bb";
        bytes32 digest =
            keccak256(abi.encode(address(harness), block.chainid, keccak256(extraData), keccak256(result), uint256(0)));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(0xB0B, digest);
        bytes memory signature = abi.encodePacked(r, s, v);
        bytes memory response = abi.encode(result, uint256(0), signature);

        vm.expectRevert(IERC3668.ERC3668BadSignature.selector);
        harness.ccipReadCallback(response, extraData);
    }

    function test_ccipReadCallback_revert_tamperedResult() public {
        bytes memory result = hex"aa";
        bytes memory extraData = hex"bb";
        bytes memory response = _attestedResponse(result, extraData, 0);
        (, uint256 expiry, bytes memory signature) = abi.decode(response, (bytes, uint256, bytes));
        response = abi.encode(hex"ab", expiry, signature);

        vm.expectRevert(IERC3668.ERC3668BadSignature.selector);
        harness.ccipReadCallback(response, extraData);
    }

    function test_ccipReadCallback_revert_tamperedExtraData() public {
        bytes memory result = hex"aa";
        bytes memory extraData = hex"bb";
        bytes memory response = _attestedResponse(result, extraData, 0);

        vm.expectRevert(IERC3668.ERC3668BadSignature.selector);
        harness.ccipReadCallback(response, hex"cc");
    }

    function test_ccipReadCallback_revert_wrongChainId() public {
        bytes memory result = hex"aa";
        bytes memory extraData = hex"bb";
        bytes memory response = _attestedResponse(result, extraData, 0);
        vm.chainId(block.chainid + 1);
        vm.expectRevert(IERC3668.ERC3668BadSignature.selector);
        harness.ccipReadCallback(response, extraData);
    }

    function test_ccipReadCallback_revert_replayedOnOtherContract() public {
        ERC3668Harness other = new ERC3668Harness(signer);
        bytes memory result = hex"aa";
        bytes memory extraData = hex"bb";
        bytes memory response = _attestedResponse(result, extraData, 0);
        vm.expectRevert(IERC3668.ERC3668BadSignature.selector);
        other.ccipReadCallback(response, extraData);
    }

    function test_ccipReadCallback_revert_emptySignature() public {
        bytes memory result = hex"aa";
        bytes memory response = abi.encode(result, uint256(0), hex"");
        vm.expectRevert(IERC3668.ERC3668BadSignature.selector);
        harness.ccipReadCallback(response, hex"bb");
    }

    function test_ccipReadCallback_revert_malformedResponse() public {
        vm.expectRevert();
        harness.ccipReadCallback(hex"01", hex"");
    }

    function testFuzz_ccipReadCallback_roundTrip(bytes calldata result, bytes calldata extraData, bool useExpiry)
        public
    {
        vm.assume(result.length <= 128);
        vm.assume(extraData.length <= 128);
        uint256 expiry = useExpiry ? block.timestamp + 1 : 0;
        bytes memory response = _attestedResponse(result, extraData, expiry);
        assertEq(harness.ccipReadCallback(response, extraData), result);
    }

    function test_bubble_senderMatchesTarget_revertsOffchainLookupForThis() public {
        string[] memory urls = new string[](1);
        urls[0] = "https://x";
        bytes memory callData = hex"01";
        bytes memory innerExtra = hex"02";
        bytes4 innerSelector = ERC3668InnerMock.innerReturnsBytes.selector;
        bytes4 outerSelector = CCIP_READ_CALLBACK_SELECTOR;

        bytes memory bubbledExtra = abi.encode(address(harness), innerSelector, innerExtra);

        vm.expectRevert(
            abi.encodeWithSelector(
                IERC3668.OffchainLookup.selector, address(harness), urls, callData, outerSelector, bubbledExtra
            )
        );
        harness.exposeBubble(
            address(harness), address(harness), urls, callData, innerSelector, innerExtra, outerSelector
        );
    }

    function test_bubble_revert_senderMismatch() public {
        vm.expectRevert(
            abi.encodeWithSelector(IERC3668.ERC3668InvalidSender.selector, address(0xBEEF), address(harness))
        );
        harness.exposeBubble(address(harness), address(0xBEEF), new string[](0), hex"", bytes4(0), hex"", bytes4(0));
    }

    function test_callInnerCallback_returnsInnerBytes() public view {
        bytes memory response = hex"dead";
        bytes memory extraData = abi.encode(address(inner), ERC3668InnerMock.innerReturnsBytes.selector, hex"");
        assertEq(harness.exposeCallInner(response, extraData), response);
    }

    function test_callInnerCallback_bubblesInnerRevert() public {
        bytes memory extraData = abi.encode(address(inner), ERC3668InnerMock.innerReverts.selector, hex"");
        vm.expectRevert(ERC3668InnerMock.InnerCustom.selector);
        harness.exposeCallInner(hex"", extraData);
    }

    function test_callInnerCallback_revert_relayedOffchainLookup() public {
        _assertRelayedOffchainLookupRejected(address(harness));
        _assertRelayedOffchainLookupRejected(address(new ERC3668UpgradeableHarness()));
    }

    function test_callInnerCallback_rewritesCompliantInnerOffchainLookup() public {
        _assertCompliantInnerOffchainLookupRewritten(address(harness));
        _assertCompliantInnerOffchainLookupRewritten(address(new ERC3668UpgradeableHarness()));
    }

    function test_callInnerCallback_doesNotBubbleTruncatedOffchainLookup() public {
        _assertTruncatedOffchainLookupNotBubbled(address(harness));
        _assertTruncatedOffchainLookupNotBubbled(address(new ERC3668UpgradeableHarness()));
    }

    function _assertRelayedOffchainLookupRejected(address caller) internal {
        ERC3668BubblingRelay relay = new ERC3668BubblingRelay();
        string[] memory urls = new string[](1);
        urls[0] = "https://example.com/{sender}/{data}.json";
        bytes memory innerCall =
            abi.encodeWithSelector(IERC3668Probe.exposeOffchainLookup.selector, urls, hex"01", hex"02");
        bytes memory extraData =
            abi.encode(address(relay), ERC3668BubblingRelay.forward.selector, abi.encode(caller, innerCall));

        vm.expectRevert(abi.encodeWithSelector(IERC3668.ERC3668InvalidSender.selector, caller, address(relay)));
        IERC3668Probe(caller).exposeCallInner(hex"", extraData);
    }

    function _assertCompliantInnerOffchainLookupRewritten(address caller) internal {
        ERC3668DirectLookup lookup = new ERC3668DirectLookup();
        string[] memory urls = new string[](1);
        urls[0] = "https://inner.example/{sender}";
        bytes memory extraData = abi.encode(address(lookup), ERC3668DirectLookup.lookup.selector, hex"");

        vm.expectRevert(
            abi.encodeWithSelector(
                IERC3668.OffchainLookup.selector,
                caller,
                urls,
                hex"aa",
                IERC3668Probe.exposeCallInner.selector,
                abi.encode(address(lookup), bytes4(0x11111111), hex"bb")
            )
        );
        IERC3668Probe(caller).exposeCallInner(hex"", extraData);
    }

    function _assertTruncatedOffchainLookupNotBubbled(address caller) internal {
        ERC3668TruncatedLookup lookup = new ERC3668TruncatedLookup();
        bytes memory extraData = abi.encode(address(lookup), ERC3668TruncatedLookup.truncated.selector, hex"");
        (bool ok, bytes memory ret) =
            caller.staticcall(abi.encodeWithSelector(IERC3668Probe.exposeCallInner.selector, bytes(""), extraData));
        assertFalse(ok);
        assertTrue(ret.length < 4 || bytes4(ret) != IERC3668.OffchainLookup.selector);
    }

    function test_upgradeable_proxy_signerAndCallback() public {
        ERC3668UpgradeableHarness impl = new ERC3668UpgradeableHarness();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(ERC3668UpgradeableHarness.initialize, (signer)));
        ERC3668UpgradeableHarness proxied = ERC3668UpgradeableHarness(address(proxy));
        assertEq(proxied.signer(), signer);

        bytes memory result = hex"01";
        bytes memory extraData = hex"02";
        bytes memory response = _attestedResponseFor(address(proxy), result, extraData, 0);
        assertEq(proxied.ccipReadCallback(response, extraData), result);
    }

    function test_upgradeable_offchainLookup_senderIsProxy() public {
        ERC3668UpgradeableHarness impl = new ERC3668UpgradeableHarness();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(ERC3668UpgradeableHarness.initialize, (signer)));
        ERC3668UpgradeableHarness proxied = ERC3668UpgradeableHarness(address(proxy));

        string[] memory urls = new string[](1);
        urls[0] = "u";
        bytes memory callData = hex"11";
        bytes memory extraData = hex"22";

        vm.expectRevert(
            abi.encodeWithSelector(
                IERC3668.OffchainLookup.selector, address(proxy), urls, callData, CCIP_READ_CALLBACK_SELECTOR, extraData
            )
        );
        proxied.exposeOffchainLookup(urls, callData, extraData);
    }

    function test_upgradeable_cannotReinitialize() public {
        ERC3668UpgradeableHarness impl = new ERC3668UpgradeableHarness();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(ERC3668UpgradeableHarness.initialize, (signer)));
        vm.expectRevert();
        ERC3668UpgradeableHarness(address(proxy)).initialize(signer);
    }

    function test_upgradeable_implementation_initializeReverts() public {
        ERC3668UpgradeableHarness impl = new ERC3668UpgradeableHarness();
        vm.expectRevert();
        impl.initialize(signer);
    }

    function test_storageSlot_matchesLibrary() public pure {
        bytes32 expected = StorageSlot7201.erc7201Slot("curatedcontracts.storage.ERC3668");
        assertEq(expected, bytes32(uint256(0xfb19718cceb6b85d53d0368b5f7029826519f3712b37aef0f03fd4ec2e67b200)));
    }
}
