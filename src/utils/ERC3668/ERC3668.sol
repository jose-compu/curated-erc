// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {IERC3668} from "./IERC3668.sol";

/**
 * @title ERC3668
 * @dev CCIP Read mixin with signed `ccipReadCallback` and nested sender checks (EIP-3668).
 */
abstract contract ERC3668 is IERC3668 {
    address private immutable _signer;

    constructor(address signer_) {
        if (signer_ == address(0)) revert ERC3668ZeroSigner();
        _signer = signer_;
    }

    /// @inheritdoc IERC3668
    function signer() public view virtual returns (address) {
        return _signer;
    }

    /// @inheritdoc IERC3668
    function ccipReadCallback(bytes calldata response, bytes calldata extraData)
        external
        view
        virtual
        returns (bytes memory)
    {
        return _verifyCcipResponse(response, extraData);
    }

    /// @dev Revert with `OffchainLookup` using `ccipReadCallback` as the callback selector.
    function _offchainLookup(string[] memory urls, bytes memory callData, bytes memory extraData) internal view {
        _offchainLookup(urls, callData, this.ccipReadCallback.selector, extraData);
    }

    /// @dev Revert with `OffchainLookup` using an explicit callback selector.
    function _offchainLookup(
        string[] memory urls,
        bytes memory callData,
        bytes4 callbackFunction,
        bytes memory extraData
    ) internal view {
        revert OffchainLookup(address(this), urls, callData, callbackFunction, extraData);
    }

    /// @dev Bubble an inner offchain lookup; reverts unless `sender == target`.
    function _bubbleOffchainLookup(
        address target,
        address sender,
        string[] memory urls,
        bytes memory callData,
        bytes4 innerCallback,
        bytes memory innerExtraData,
        bytes4 outerCallback
    ) internal view {
        if (sender != target) revert ERC3668InvalidSender(sender, target);
        revert OffchainLookup(
            address(this), urls, callData, outerCallback, abi.encode(target, innerCallback, innerExtraData)
        );
    }

    /// @dev Staticcall the inner callback encoded in `extraData`.
    ///      `extraData` is not authenticated here; verify it before treating the result as attested.
    ///      A nested `OffchainLookup` is re-emitted for this contract only when its `sender` equals `target`.
    function _callInnerCallback(bytes memory response, bytes memory extraData) internal view returns (bytes memory) {
        (address target, bytes4 innerCallback, bytes memory innerExtraData) =
            abi.decode(extraData, (address, bytes4, bytes));
        (bool ok, bytes memory returndata) =
            target.staticcall(abi.encodeWithSelector(innerCallback, response, innerExtraData));
        if (!ok) _propagateInnerRevert(target, returndata);
        return abi.decode(returndata, (bytes));
    }

    /// @dev EIP-3668: do not bubble an `OffchainLookup` whose sender is not the callee.
    function _propagateInnerRevert(address target, bytes memory returndata) private view {
        if (returndata.length >= 4 && bytes4(returndata) == OffchainLookup.selector) {
            (
                address sender,
                string[] memory urls,
                bytes memory callData,
                bytes4 innerCallback,
                bytes memory innerExtraData
            ) = abi.decode(_dropSelector(returndata), (address, string[], bytes, bytes4, bytes));
            _bubbleOffchainLookup(target, sender, urls, callData, innerCallback, innerExtraData, msg.sig);
        }
        assembly {
            revert(add(returndata, 0x20), mload(returndata))
        }
    }

    function _dropSelector(bytes memory data) private pure returns (bytes memory args) {
        uint256 len = data.length - 4;
        args = new bytes(len);
        assembly ("memory-safe") {
            mcopy(add(args, 0x20), add(data, 0x24), len)
        }
    }

    function _verifyCcipResponse(bytes calldata response, bytes calldata extraData)
        internal
        view
        returns (bytes memory result)
    {
        bytes memory signature;
        uint256 expiry;
        (result, expiry, signature) = abi.decode(response, (bytes, uint256, bytes));

        if (expiry != 0 && block.timestamp > expiry) {
            revert ERC3668Expired(expiry);
        }

        bytes32 digest =
            keccak256(abi.encode(address(this), block.chainid, keccak256(extraData), keccak256(result), expiry));

        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, signature);
        if (err != ECDSA.RecoverError.NoError || recovered != _signer) {
            revert ERC3668BadSignature();
        }
    }
}
