// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IERC3668
 * @dev CCIP Read — offchain lookup and signed callback (EIP-3668).
 *
 * https://eips.ethereum.org/EIPS/eip-3668
 *
 * Client rules:
 * - Reject the error unless `sender` is the contract that was called.
 * - Substitute `{sender}` (lowercase `0x` address) and `{data}` (`0x` callData) in each URL.
 * - GET when the template contains `{data}`, otherwise POST `application/json` `{"data","sender"}`.
 * - Gateway success body is `{"data":"0x..."}`.
 * - Call `callbackFunction` with `(response, extraData)`.
 */
interface IERC3668 {
    /// @dev Revert data for offchain lookup. Selector `0x556f1830`.
    error OffchainLookup(address sender, string[] urls, bytes callData, bytes4 callbackFunction, bytes extraData);

    error ERC3668ZeroSigner();
    error ERC3668BadSignature();
    error ERC3668Expired(uint256 expiry);
    error ERC3668InvalidSender(address sender, address target);

    /// @notice Attestation signer for `ccipReadCallback`.
    function signer() external view returns (address);

    /**
     * @notice Verify a signed gateway response and return the attested result bytes.
     * @dev Selector `0xef46c0b8`. Ignores `msg.sender`; the ECDSA attestation is the authorization.
     */
    function ccipReadCallback(bytes calldata response, bytes calldata extraData) external view returns (bytes memory);
}
