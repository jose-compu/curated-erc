// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title ERC7930
 * @notice Binary codec for ERC-7930 Interoperable Addresses (Version 1), including the CAIP-350 EVM (`eip155`) profile.
 * @dev ERC-7930 is currently in **Review** status on eips.ethereum.org (not yet Final) and is required by Final
 *      ERC-7786. Strict length and canonicalization checks reject truncated, trailing-byte, zero-component, and
 *      non-canonical EVM encodings.
 *
 *      Binary layout (Version 1):
 *      `[version: 2B][chainType: 2B][chainRefLen: 1B][chainRef: chainRefLen B][addrLen: 1B][addr: addrLen B]`
 */
library ERC7930 {
    /// @dev Interoperable Address format version 1 (`0x0001`).
    uint16 internal constant VERSION_1 = 0x0001;

    /// @dev CAIP-350 chain type for EVM (`eip155`) namespaces (`0x0000`).
    uint16 internal constant CHAIN_TYPE_EVM = 0x0000;

    /// @dev Canonical byte length of an EVM address.
    uint8 internal constant EVM_ADDRESS_LENGTH = 20;

    /// @dev Thrown when the encoded byte length does not match the v1 header and length prefixes.
    error ERC7930InvalidLength(uint256 actual, uint256 expected);

    /// @dev Thrown when the 2-byte version prefix is not `VERSION_1` (`0x0001`).
    error ERC7930UnsupportedVersion(uint16 version);

    /// @dev Thrown when `chainReference` or `address` exceeds 255 bytes.
    error ERC7930FieldTooLong(uint256 length);

    /// @dev Thrown when both `chainReference` and `address` are empty (forbidden by ERC-7930).
    error ERC7930EmptyComponents();

    /// @dev Thrown when an EVM-specific decoder receives a non-EVM `chainType`.
    error ERC7930UnsupportedChainType(uint16 chainType);

    /// @dev Thrown when an EVM `chainReference` has a leading zero byte or exceeds 32 bytes.
    error ERC7930NonCanonicalChainReference();

    /// @dev Thrown when an EVM `address` length is neither 20 nor 0.
    error ERC7930InvalidEvmAddressLength(uint8 length);

    /// @dev Thrown when an EVM `chainId` is zero or missing where required.
    error ERC7930InvalidEvmChainId();

    /// @dev Thrown when an EVM `address` is missing where a full `(chainId, address)` pair is required.
    error ERC7930MissingEvmAddress();

    /**
     * @notice Encode a generic Version 1 Interoperable Address.
     * @param chainType 2-byte CAIP-350 namespace identifier (e.g. `0x0000` for `eip155`, `0x0002` for Solana).
     * @param chainReference Binary chain reference (0..255 bytes).
     * @param addr Binary target address (0..255 bytes).
     * @return Encoded ERC-7930 v1 bytes.
     */
    function encodeV1(uint16 chainType, bytes memory chainReference, bytes memory addr)
        internal
        pure
        returns (bytes memory)
    {
        if (chainReference.length > type(uint8).max) revert ERC7930FieldTooLong(chainReference.length);
        if (addr.length > type(uint8).max) revert ERC7930FieldTooLong(addr.length);
        if (chainReference.length == 0 && addr.length == 0) revert ERC7930EmptyComponents();

        return
            abi.encodePacked(
                VERSION_1, chainType, uint8(chainReference.length), chainReference, uint8(addr.length), addr
            );
    }

    /**
     * @notice Decode a generic Version 1 Interoperable Address.
     * @dev Reverts on wrong version, truncated payload, trailing bytes, or empty components.
     * @param interoperableAddress Encoded ERC-7930 v1 bytes.
     * @return chainType 2-byte CAIP-350 namespace identifier.
     * @return chainReference Binary chain reference bytes.
     * @return addr Binary target address bytes.
     */
    function decodeV1(bytes memory interoperableAddress)
        internal
        pure
        returns (uint16 chainType, bytes memory chainReference, bytes memory addr)
    {
        uint256 len = interoperableAddress.length;
        if (len < 6) revert ERC7930InvalidLength(len, 6);

        uint16 version = (uint16(uint8(interoperableAddress[0])) << 8) | uint16(uint8(interoperableAddress[1]));
        if (version != VERSION_1) revert ERC7930UnsupportedVersion(version);

        chainType = (uint16(uint8(interoperableAddress[2])) << 8) | uint16(uint8(interoperableAddress[3]));
        uint256 chainRefLen = uint8(interoperableAddress[4]);

        uint256 addrLenOffset = 5 + chainRefLen;
        if (addrLenOffset >= len) revert ERC7930InvalidLength(len, addrLenOffset + 1);

        uint256 addrLen = uint8(interoperableAddress[addrLenOffset]);
        uint256 expectedLen = addrLenOffset + 1 + addrLen;
        if (len != expectedLen) revert ERC7930InvalidLength(len, expectedLen);

        if (chainRefLen == 0 && addrLen == 0) revert ERC7930EmptyComponents();

        chainReference = _slice(interoperableAddress, 5, chainRefLen);
        addr = _slice(interoperableAddress, addrLenOffset + 1, addrLen);
    }

    /**
     * @notice Encode a canonical EVM (`eip155`) Version 1 Interoperable Address with both `chainId` and `addr`.
     * @param chainId Non-zero EVM chain ID (serialized as minimal big-endian bytes without leading zeros).
     * @param addr 20-byte EVM address.
     * @return Encoded ERC-7930 v1 bytes.
     */
    function encodeEvmV1(uint256 chainId, address addr) internal pure returns (bytes memory) {
        if (chainId == 0) revert ERC7930InvalidEvmChainId();
        return encodeV1(CHAIN_TYPE_EVM, _encodeMinimalUint(chainId), abi.encodePacked(addr));
    }

    /**
     * @notice Encode a canonical EVM (`eip155`) Version 1 Interoperable Address without a chain reference.
     * @param addr 20-byte EVM address.
     * @return Encoded ERC-7930 v1 bytes with `chainReferenceLength == 0`.
     */
    function encodeEvmV1NoChain(address addr) internal pure returns (bytes memory) {
        return encodeV1(CHAIN_TYPE_EVM, "", abi.encodePacked(addr));
    }

    /**
     * @notice Encode a canonical EVM (`eip155`) Version 1 Chain Identifier (zero-length address).
     * @param chainId Non-zero EVM chain ID.
     * @return Encoded ERC-7930 v1 bytes with `addressLength == 0`.
     */
    function encodeEvmChainV1(uint256 chainId) internal pure returns (bytes memory) {
        if (chainId == 0) revert ERC7930InvalidEvmChainId();
        return encodeV1(CHAIN_TYPE_EVM, _encodeMinimalUint(chainId), "");
    }

    /**
     * @notice Decode a canonical EVM (`eip155`) Version 1 Interoperable Address requiring both `chainId` and `addr`.
     * @param interoperableAddress Encoded ERC-7930 v1 bytes.
     * @return chainId Decoded non-zero EVM chain ID.
     * @return addr Decoded 20-byte EVM address.
     */
    function decodeEvmV1(bytes memory interoperableAddress) internal pure returns (uint256 chainId, address addr) {
        bool hasChainId;
        bool hasAddress;
        (hasChainId, chainId, hasAddress, addr) = decodeEvmV1Flexible(interoperableAddress);
        if (!hasChainId) revert ERC7930InvalidEvmChainId();
        if (!hasAddress) revert ERC7930MissingEvmAddress();
    }

    /**
     * @notice Decode any valid canonical EVM (`eip155`) Version 1 Interoperable Address, including address-only
     *         (no chain reference) and chain-identifier (no address) forms.
     * @dev Strictly rejects non-EVM `chainType`, leading zero bytes in `chainReference`, `chainReference` longer
     *      than 32 bytes, and `address` lengths other than 0 or 20.
     * @param interoperableAddress Encoded ERC-7930 v1 bytes.
     * @return hasChainId True when a non-empty canonical EVM chain reference is present.
     * @return chainId Decoded EVM chain ID (0 when `hasChainId` is false).
     * @return hasAddress True when a 20-byte EVM address is present.
     * @return addr Decoded EVM address (`address(0)` when `hasAddress` is false).
     */
    function decodeEvmV1Flexible(bytes memory interoperableAddress)
        internal
        pure
        returns (bool hasChainId, uint256 chainId, bool hasAddress, address addr)
    {
        (uint16 chainType, bytes memory chainRef, bytes memory addrBytes) = decodeV1(interoperableAddress);
        if (chainType != CHAIN_TYPE_EVM) revert ERC7930UnsupportedChainType(chainType);

        uint256 chainRefLen = chainRef.length;
        if (chainRefLen > 0) {
            if (chainRefLen > 32 || chainRef[0] == 0x00) revert ERC7930NonCanonicalChainReference();
            uint256 parsedChainId;
            for (uint256 i = 0; i < chainRefLen; ++i) {
                parsedChainId = (parsedChainId << 8) | uint8(chainRef[i]);
            }
            hasChainId = true;
            chainId = parsedChainId;
        }

        uint256 addrLen = addrBytes.length;
        if (addrLen > 0) {
            // casting to 'uint8' is safe because decodeV1 read addrLen from a single byte (0..255)
            // forge-lint: disable-next-line(unsafe-typecast)
            if (addrLen != EVM_ADDRESS_LENGTH) revert ERC7930InvalidEvmAddressLength(uint8(addrLen));
            uint160 parsedAddr;
            for (uint256 i = 0; i < EVM_ADDRESS_LENGTH; ++i) {
                parsedAddr = (parsedAddr << 8) | uint8(addrBytes[i]);
            }
            hasAddress = true;
            addr = address(parsedAddr);
        }
    }

    /**
     * @notice Return true if `interoperableAddress` is empty or consists solely of zero bytes.
     * @dev Useful for ERC-7786 gateways handling unspecified/broadcast recipients.
     */
    function isZeroed(bytes memory interoperableAddress) internal pure returns (bool) {
        uint256 len = interoperableAddress.length;
        for (uint256 i = 0; i < len; ++i) {
            if (interoperableAddress[i] != 0x00) return false;
        }
        return true;
    }

    function _encodeMinimalUint(uint256 value) private pure returns (bytes memory out) {
        uint256 temp = value;
        uint256 byteLen = 0;
        while (temp != 0) {
            ++byteLen;
            temp >>= 8;
        }
        out = new bytes(byteLen);
        for (uint256 i = byteLen; i > 0; --i) {
            // casting to 'uint8' is safe because we intentionally extract the least significant byte
            // forge-lint: disable-next-line(unsafe-typecast)
            out[i - 1] = bytes1(uint8(value));
            value >>= 8;
        }
    }

    function _slice(bytes memory data, uint256 start, uint256 length) private pure returns (bytes memory out) {
        out = new bytes(length);
        for (uint256 i = 0; i < length; ++i) {
            out[i] = data[start + i];
        }
    }
}
