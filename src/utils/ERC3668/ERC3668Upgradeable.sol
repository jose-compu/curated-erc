// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {IERC3668} from "./IERC3668.sol";

/**
 * @title ERC3668Upgradeable
 * @dev Upgradeable CCIP Read mixin (EIP-3668) with ERC-7201 namespaced storage.
 */
abstract contract ERC3668Upgradeable is Initializable, IERC3668 {
    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC3668
    struct ERC3668Storage {
        address signer;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC3668")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC3668StorageLocation =
        0xfb19718cceb6b85d53d0368b5f7029826519f3712b37aef0f03fd4ec2e67b200;

    function _getERC3668Storage() private pure returns (ERC3668Storage storage $) {
        assembly {
            $.slot := ERC3668StorageLocation
        }
    }

    constructor() {
        _disableInitializers();
    }

    function __ERC3668_init(address signer_) internal onlyInitializing {
        __ERC3668_init_unchained(signer_);
    }

    function __ERC3668_init_unchained(address signer_) internal onlyInitializing {
        if (signer_ == address(0)) revert ERC3668ZeroSigner();
        ERC3668Storage storage $ = _getERC3668Storage();
        $.signer = signer_;
    }

    /// @inheritdoc IERC3668
    function signer() public view virtual returns (address) {
        return _getERC3668Storage().signer;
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

    function _offchainLookup(string[] memory urls, bytes memory callData, bytes memory extraData) internal view {
        _offchainLookup(urls, callData, this.ccipReadCallback.selector, extraData);
    }

    function _offchainLookup(
        string[] memory urls,
        bytes memory callData,
        bytes4 callbackFunction,
        bytes memory extraData
    ) internal view {
        revert OffchainLookup(address(this), urls, callData, callbackFunction, extraData);
    }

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

        address storedSigner = _getERC3668Storage().signer;
        bytes32 digest =
            keccak256(abi.encode(address(this), block.chainid, keccak256(extraData), keccak256(result), expiry));

        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, signature);
        if (err != ECDSA.RecoverError.NoError || recovered != storedSigner) {
            revert ERC3668BadSignature();
        }
    }
}
