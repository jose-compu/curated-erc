// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ERC7930} from "../../src/utils/ERC7930.sol";

/// @dev External harness so Foundry's vm.expectRevert catches internal library reverts cleanly.
contract ERC7930Harness {
    function encodeV1(uint16 chainType, bytes memory chainReference, bytes memory addr)
        external
        pure
        returns (bytes memory)
    {
        return ERC7930.encodeV1(chainType, chainReference, addr);
    }

    function decodeV1(bytes memory interoperableAddress)
        external
        pure
        returns (uint16 chainType, bytes memory chainReference, bytes memory addr)
    {
        return ERC7930.decodeV1(interoperableAddress);
    }

    function encodeEvmV1(uint256 chainId, address addr) external pure returns (bytes memory) {
        return ERC7930.encodeEvmV1(chainId, addr);
    }

    function encodeEvmV1NoChain(address addr) external pure returns (bytes memory) {
        return ERC7930.encodeEvmV1NoChain(addr);
    }

    function encodeEvmChainV1(uint256 chainId) external pure returns (bytes memory) {
        return ERC7930.encodeEvmChainV1(chainId);
    }

    function decodeEvmV1(bytes memory interoperableAddress) external pure returns (uint256 chainId, address addr) {
        return ERC7930.decodeEvmV1(interoperableAddress);
    }

    function decodeEvmV1Flexible(bytes memory interoperableAddress)
        external
        pure
        returns (bool hasChainId, uint256 chainId, bool hasAddress, address addr)
    {
        return ERC7930.decodeEvmV1Flexible(interoperableAddress);
    }

    function isZeroed(bytes memory interoperableAddress) external pure returns (bool) {
        return ERC7930.isZeroed(interoperableAddress);
    }
}

contract ERC7930Test is Test {
    ERC7930Harness internal h;

    address internal constant VITALIK = 0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045;

    // Official ERC-7930 spec test vectors
    bytes internal constant VECTOR_ETH_MAINNET = hex"00010000010114d8da6bf26964af9d7eed9e03e53415d37aa96045";
    bytes internal constant VECTOR_SOLANA_MAINNET =
        hex"000100022045296998a6f8e2a784db5d9f95e18fc23f70441a1039446801089879b08c7ef02005333498d5aea4ae009585c43f7b8c30df8e70187d4a713d134f977fc8dfe0b5";
    bytes internal constant VECTOR_EVM_NO_CHAIN = hex"000100000014d8da6bf26964af9d7eed9e03e53415d37aa96045";
    bytes internal constant VECTOR_SOLANA_CHAIN_ID =
        hex"000100022045296998a6f8e2a784db5d9f95e18fc23f70441a1039446801089879b08c7ef000";

    function setUp() public {
        h = new ERC7930Harness();
    }

    // --- Spec Test Vectors ---

    function test_SpecVector1_EthereumMainnet() public view {
        bytes memory encoded = h.encodeEvmV1(1, VITALIK);
        assertEq(encoded, VECTOR_ETH_MAINNET);

        (uint256 chainId, address addr) = h.decodeEvmV1(VECTOR_ETH_MAINNET);
        assertEq(chainId, 1);
        assertEq(addr, VITALIK);
    }

    function test_SpecVector2_SolanaMainnet() public view {
        (uint16 chainType, bytes memory chainRef, bytes memory addr) = h.decodeV1(VECTOR_SOLANA_MAINNET);
        assertEq(chainType, 0x0002);
        assertEq(chainRef, hex"45296998a6f8e2a784db5d9f95e18fc23f70441a1039446801089879b08c7ef0");
        assertEq(addr, hex"05333498d5aea4ae009585c43f7b8c30df8e70187d4a713d134f977fc8dfe0b5");

        bytes memory reencoded = h.encodeV1(chainType, chainRef, addr);
        assertEq(reencoded, VECTOR_SOLANA_MAINNET);
    }

    function test_SpecVector3_EvmNoChainReference() public view {
        bytes memory encoded = h.encodeEvmV1NoChain(VITALIK);
        assertEq(encoded, VECTOR_EVM_NO_CHAIN);

        (bool hasChainId, uint256 chainId, bool hasAddress, address addr) = h.decodeEvmV1Flexible(VECTOR_EVM_NO_CHAIN);
        assertFalse(hasChainId);
        assertEq(chainId, 0);
        assertTrue(hasAddress);
        assertEq(addr, VITALIK);
    }

    function test_SpecVector4_SolanaChainIdentifier() public view {
        (uint16 chainType, bytes memory chainRef, bytes memory addr) = h.decodeV1(VECTOR_SOLANA_CHAIN_ID);
        assertEq(chainType, 0x0002);
        assertEq(chainRef, hex"45296998a6f8e2a784db5d9f95e18fc23f70441a1039446801089879b08c7ef0");
        assertEq(addr.length, 0);

        bytes memory reencoded = h.encodeV1(chainType, chainRef, addr);
        assertEq(reencoded, VECTOR_SOLANA_CHAIN_ID);
    }

    // --- EVM Profile & Multi-byte Chain IDs ---

    function test_EvmChainOnlyIdentifier() public view {
        bytes memory encoded = h.encodeEvmChainV1(42161);
        assertEq(encoded, hex"0001000002a4b100");

        (bool hasChainId, uint256 chainId, bool hasAddress, address addr) = h.decodeEvmV1Flexible(encoded);
        assertTrue(hasChainId);
        assertEq(chainId, 42161);
        assertFalse(hasAddress);
        assertEq(addr, address(0));
    }

    function test_EvmMultiByteChainIds() public view {
        uint256[7] memory chainIds = [uint256(10), 255, 256, 8453, 42161, 11155111, type(uint256).max];
        for (uint256 i = 0; i < chainIds.length; ++i) {
            bytes memory encoded = h.encodeEvmV1(chainIds[i], VITALIK);
            (uint256 decodedChainId, address decodedAddr) = h.decodeEvmV1(encoded);
            assertEq(decodedChainId, chainIds[i]);
            assertEq(decodedAddr, VITALIK);
        }
    }

    function test_IsZeroed() public view {
        assertTrue(h.isZeroed(""));
        assertTrue(h.isZeroed(hex"00"));
        assertTrue(h.isZeroed(hex"000000000000"));
        assertFalse(h.isZeroed(VECTOR_ETH_MAINNET));
        assertFalse(h.isZeroed(hex"000001"));
    }

    // --- Fuzz Round-Trips ---

    function testFuzz_EncodeDecodeV1(uint16 chainType, bytes calldata chainRef, bytes calldata addr) public view {
        vm.assume(chainRef.length <= 255 && addr.length <= 255);
        vm.assume(chainRef.length > 0 || addr.length > 0);

        bytes memory encoded = h.encodeV1(chainType, chainRef, addr);
        (uint16 decodedType, bytes memory decodedRef, bytes memory decodedAddr) = h.decodeV1(encoded);

        assertEq(decodedType, chainType);
        assertEq(decodedRef, chainRef);
        assertEq(decodedAddr, addr);
    }

    function testFuzz_EncodeDecodeEvmV1(uint256 chainId, address addr) public view {
        vm.assume(chainId != 0);
        bytes memory encoded = h.encodeEvmV1(chainId, addr);
        (uint256 decodedChainId, address decodedAddr) = h.decodeEvmV1(encoded);
        assertEq(decodedChainId, chainId);
        assertEq(decodedAddr, addr);
    }

    function testFuzz_EncodeDecodeEvmV1NoChain(address addr) public view {
        bytes memory encoded = h.encodeEvmV1NoChain(addr);
        (bool hasChainId, uint256 chainId, bool hasAddress, address decodedAddr) = h.decodeEvmV1Flexible(encoded);
        assertFalse(hasChainId);
        assertEq(chainId, 0);
        assertTrue(hasAddress);
        assertEq(decodedAddr, addr);
    }

    function testFuzz_EncodeDecodeEvmChainV1(uint256 chainId) public view {
        vm.assume(chainId != 0);
        bytes memory encoded = h.encodeEvmChainV1(chainId);
        (bool hasChainId, uint256 decodedChainId, bool hasAddress, address decodedAddr) = h.decodeEvmV1Flexible(encoded);
        assertTrue(hasChainId);
        assertEq(decodedChainId, chainId);
        assertFalse(hasAddress);
        assertEq(decodedAddr, address(0));
    }

    // --- Malformed & Non-Canonical Rejections ---

    function test_RevertWhen_TooShort() public {
        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930InvalidLength.selector, 0, 6));
        h.decodeV1("");

        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930InvalidLength.selector, 5, 6));
        h.decodeV1(hex"0001000000");
    }

    function test_RevertWhen_UnsupportedVersion() public {
        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930UnsupportedVersion.selector, uint16(0x0000)));
        h.decodeV1(hex"00000000010100");

        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930UnsupportedVersion.selector, uint16(0x0002)));
        h.decodeV1(hex"00020000010100");

        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930UnsupportedVersion.selector, uint16(0x8001)));
        h.decodeV1(hex"80010000010100");
    }

    function test_RevertWhen_BothComponentsEmpty() public {
        vm.expectRevert(ERC7930.ERC7930EmptyComponents.selector);
        h.encodeV1(0x0000, "", "");

        vm.expectRevert(ERC7930.ERC7930EmptyComponents.selector);
        h.decodeV1(hex"000100000000");
    }

    function test_RevertWhen_FieldExceeds255Bytes() public {
        bytes memory tooLong = new bytes(256);
        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930FieldTooLong.selector, 256));
        h.encodeV1(0x0000, tooLong, "");

        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930FieldTooLong.selector, 256));
        h.encodeV1(0x0000, "", tooLong);
    }

    function test_RevertWhen_TruncatedChainRef() public {
        // Claims chainRefLen = 4, but only 1 byte follows
        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930InvalidLength.selector, 6, 10));
        h.decodeV1(hex"000100000401");
    }

    function test_RevertWhen_TruncatedAddress() public {
        // Claims addrLen = 20, only 2 address bytes present
        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930InvalidLength.selector, 9, 27));
        h.decodeV1(hex"00010000010114aabb");
    }

    function test_RevertWhen_TrailingBytes() public {
        bytes memory withTrailing = abi.encodePacked(VECTOR_ETH_MAINNET, bytes1(0x00));
        vm.expectRevert(
            abi.encodeWithSelector(
                ERC7930.ERC7930InvalidLength.selector, VECTOR_ETH_MAINNET.length + 1, VECTOR_ETH_MAINNET.length
            )
        );
        h.decodeV1(withTrailing);
    }

    function test_RevertWhen_NonEvmChainTypeOnEvmDecode() public {
        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930UnsupportedChainType.selector, uint16(0x0002)));
        h.decodeEvmV1(VECTOR_SOLANA_MAINNET);

        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930UnsupportedChainType.selector, uint16(0x0002)));
        h.decodeEvmV1Flexible(VECTOR_SOLANA_CHAIN_ID);
    }

    function test_RevertWhen_NonCanonicalEvmLeadingZeroChainRef() public {
        // Leading 0x00 in chainRef (0x0001 for chainId 1)
        bytes memory leadingZero = abi.encodePacked(uint16(1), uint16(0), uint8(2), hex"0001", uint8(20), VITALIK);
        vm.expectRevert(ERC7930.ERC7930NonCanonicalChainReference.selector);
        h.decodeEvmV1(leadingZero);

        // Single 0x00 byte for chainId 0
        bytes memory zeroByte = abi.encodePacked(uint16(1), uint16(0), uint8(1), hex"00", uint8(20), VITALIK);
        vm.expectRevert(ERC7930.ERC7930NonCanonicalChainReference.selector);
        h.decodeEvmV1Flexible(zeroByte);
    }

    function test_RevertWhen_EvmChainRefExceeds32Bytes() public {
        bytes memory ref33 = new bytes(33);
        ref33[0] = 0x01;
        bytes memory encoded = h.encodeV1(ERC7930.CHAIN_TYPE_EVM, ref33, abi.encodePacked(VITALIK));

        vm.expectRevert(ERC7930.ERC7930NonCanonicalChainReference.selector);
        h.decodeEvmV1(encoded);
    }

    function test_RevertWhen_InvalidEvmAddressLength() public {
        bytes memory shortAddr = h.encodeV1(ERC7930.CHAIN_TYPE_EVM, hex"01", new bytes(19));
        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930InvalidEvmAddressLength.selector, uint8(19)));
        h.decodeEvmV1(shortAddr);

        bytes memory longAddr = h.encodeV1(ERC7930.CHAIN_TYPE_EVM, hex"01", new bytes(21));
        vm.expectRevert(abi.encodeWithSelector(ERC7930.ERC7930InvalidEvmAddressLength.selector, uint8(21)));
        h.decodeEvmV1Flexible(longAddr);
    }

    function test_RevertWhen_ZeroEvmChainIdOnEncode() public {
        vm.expectRevert(ERC7930.ERC7930InvalidEvmChainId.selector);
        h.encodeEvmV1(0, VITALIK);

        vm.expectRevert(ERC7930.ERC7930InvalidEvmChainId.selector);
        h.encodeEvmChainV1(0);
    }

    function test_RevertWhen_StrictDecodeMissingComponent() public {
        vm.expectRevert(ERC7930.ERC7930InvalidEvmChainId.selector);
        h.decodeEvmV1(VECTOR_EVM_NO_CHAIN);

        bytes memory chainOnly = h.encodeEvmChainV1(1);
        vm.expectRevert(ERC7930.ERC7930MissingEvmAddress.selector);
        h.decodeEvmV1(chainOnly);
    }
}
