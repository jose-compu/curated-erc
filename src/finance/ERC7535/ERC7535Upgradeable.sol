// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {ERC165Upgradeable} from "@openzeppelin/contracts-upgradeable/utils/introspection/ERC165Upgradeable.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC4626} from "../ERC4626/IERC4626.sol";
import {IERC7535} from "./IERC7535.sol";

/**
 * @title ERC7535Upgradeable
 * @dev Upgradeable ERC-7535 native-asset vault. Conversion, rounding, and security
 * rules match {ERC7535}. ERC-7201 namespaced storage holds only the reentrancy guard.
 * Implementation constructors call `_disableInitializers()`.
 */
abstract contract ERC7535Upgradeable is Initializable, ERC20Upgradeable, ERC165Upgradeable, IERC7535 {
    using Math for uint256;

    address internal constant NATIVE_ASSET = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;

    error ERC7535ExceededMaxDeposit(address receiver, uint256 assets, uint256 maxAssets);
    error ERC7535ExceededMaxMint(address receiver, uint256 shares, uint256 maxShares);
    error ERC7535ExceededMaxWithdraw(address owner, uint256 assets, uint256 maxAssets);
    error ERC7535ExceededMaxRedeem(address owner, uint256 shares, uint256 maxShares);
    error ERC7535ZeroShares();
    error ERC7535ZeroAssets();
    error ERC7535MsgValueMismatch(uint256 assets, uint256 value);
    error ERC7535InsufficientValue(uint256 assets, uint256 value);
    error ERC7535RefundFailed();
    error ERC7535EthTransferFailed();
    error ERC7535InvalidReceiver(address receiver);
    error ERC7535ReentrantCall();

    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC7535
    struct ERC7535Storage {
        uint256 reentrancyStatus;
    }

    // keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC7535")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ERC7535StorageLocation =
        0xbb7a4f723a761ad7aff90a081e136aeeef6fd6e03f4e775b7aeef0391367a800;

    uint256 private constant _NOT_ENTERED = 1;
    uint256 private constant _ENTERED = 2;

    function _getERC7535Storage() private pure returns (ERC7535Storage storage $) {
        assembly {
            $.slot := ERC7535StorageLocation
        }
    }

    constructor() {
        _disableInitializers();
    }

    function __ERC7535_init(string memory name_, string memory symbol_) internal onlyInitializing {
        __ERC20_init(name_, symbol_);
        __ERC165_init();
        __ERC7535_init_unchained();
    }

    function __ERC7535_init_unchained() internal onlyInitializing {
        _getERC7535Storage().reentrancyStatus = _NOT_ENTERED;
    }

    modifier nonReentrant() {
        ERC7535Storage storage $ = _getERC7535Storage();
        if ($.reentrancyStatus == _ENTERED) {
            revert ERC7535ReentrantCall();
        }
        $.reentrancyStatus = _ENTERED;
        _;
        $.reentrancyStatus = _NOT_ENTERED;
    }

    /// @inheritdoc ERC20Upgradeable
    function decimals() public view virtual override returns (uint8) {
        return 18 + _decimalsOffset();
    }

    /// @inheritdoc IERC7535
    function asset() public view virtual returns (address) {
        return NATIVE_ASSET;
    }

    /// @inheritdoc IERC7535
    function totalAssets() public view virtual returns (uint256) {
        return _totalAssetsManaged();
    }

    /// @dev ETH balance excluding in-flight `msg.value`. Default body of {totalAssets}.
    ///      An override of {totalAssets} that counts this balance must keep that exclusion.
    function _totalAssetsManaged() internal view virtual returns (uint256) {
        return address(this).balance - msg.value;
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual override(ERC165Upgradeable) returns (bool) {
        return interfaceId == type(IERC4626).interfaceId || super.supportsInterface(interfaceId);
    }

    /// @inheritdoc IERC7535
    function convertToShares(uint256 assets) public view virtual returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7535
    function convertToAssets(uint256 shares) public view virtual returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7535
    function maxDeposit(address) public view virtual returns (uint256) {
        return type(uint256).max;
    }

    /// @inheritdoc IERC7535
    function maxMint(address) public view virtual returns (uint256) {
        return type(uint256).max;
    }

    /// @inheritdoc IERC7535
    function maxWithdraw(address owner) public view virtual returns (uint256) {
        return _convertToAssets(maxRedeem(owner), Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7535
    function maxRedeem(address owner) public view virtual returns (uint256) {
        return balanceOf(owner);
    }

    /// @inheritdoc IERC7535
    function previewDeposit(uint256 assets) public view virtual returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7535
    function previewMint(uint256 shares) public view virtual returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Ceil);
    }

    /// @inheritdoc IERC7535
    function previewWithdraw(uint256 assets) public view virtual returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Ceil);
    }

    /// @inheritdoc IERC7535
    function previewRedeem(uint256 shares) public view virtual returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

    /// @inheritdoc IERC7535
    function deposit(uint256 assets, address receiver) public payable virtual nonReentrant returns (uint256 shares) {
        if (msg.value != assets) {
            revert ERC7535MsgValueMismatch(assets, msg.value);
        }
        uint256 maxAssets = maxDeposit(receiver);
        if (assets > maxAssets) {
            revert ERC7535ExceededMaxDeposit(receiver, assets, maxAssets);
        }
        shares = previewDeposit(assets);
        if (assets != 0 && shares == 0) {
            revert ERC7535ZeroShares();
        }
        _deposit(msg.sender, receiver, assets, shares);
    }

    /// @inheritdoc IERC7535
    function mint(uint256 shares, address receiver) public payable virtual nonReentrant returns (uint256 assets) {
        uint256 maxShares = maxMint(receiver);
        if (shares > maxShares) {
            revert ERC7535ExceededMaxMint(receiver, shares, maxShares);
        }
        assets = previewMint(shares);
        if (shares != 0 && assets == 0) {
            revert ERC7535ZeroAssets();
        }
        if (msg.value < assets) {
            revert ERC7535InsufficientValue(assets, msg.value);
        }
        _deposit(msg.sender, receiver, assets, shares);
        uint256 refund = msg.value - assets;
        if (refund != 0) {
            (bool ok,) = msg.sender.call{value: refund}("");
            if (!ok) {
                revert ERC7535RefundFailed();
            }
        }
    }

    /// @inheritdoc IERC7535
    function withdraw(uint256 assets, address receiver, address owner)
        public
        virtual
        nonReentrant
        returns (uint256 shares)
    {
        uint256 maxAssets = maxWithdraw(owner);
        if (assets > maxAssets) {
            revert ERC7535ExceededMaxWithdraw(owner, assets, maxAssets);
        }
        shares = previewWithdraw(assets);
        if (assets != 0 && shares == 0) {
            revert ERC7535ZeroShares();
        }
        _withdraw(msg.sender, receiver, owner, assets, shares);
    }

    /// @inheritdoc IERC7535
    function redeem(uint256 shares, address receiver, address owner)
        public
        virtual
        nonReentrant
        returns (uint256 assets)
    {
        uint256 maxShares = maxRedeem(owner);
        if (shares > maxShares) {
            revert ERC7535ExceededMaxRedeem(owner, shares, maxShares);
        }
        assets = previewRedeem(shares);
        if (shares != 0 && assets == 0) {
            revert ERC7535ZeroAssets();
        }
        _withdraw(msg.sender, receiver, owner, assets, shares);
    }

    function _decimalsOffset() internal view virtual returns (uint8) {
        return 0;
    }

    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view virtual returns (uint256) {
        return assets.mulDiv(totalSupply() + 10 ** _decimalsOffset(), totalAssets() + 1, rounding);
    }

    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view virtual returns (uint256) {
        return shares.mulDiv(totalAssets() + 1, totalSupply() + 10 ** _decimalsOffset(), rounding);
    }

    function _deposit(address caller, address receiver, uint256 assets, uint256 shares) internal virtual {
        _mint(receiver, shares);
        emit Deposit(caller, receiver, assets, shares);
    }

    function _withdraw(address caller, address receiver, address owner, uint256 assets, uint256 shares)
        internal
        virtual
    {
        if (receiver == address(0)) {
            revert ERC7535InvalidReceiver(address(0));
        }
        if (caller != owner) {
            _spendAllowance(owner, caller, shares);
        }
        _burn(owner, shares);
        (bool ok,) = receiver.call{value: assets}("");
        if (!ok) {
            revert ERC7535EthTransferFailed();
        }
        emit Withdraw(caller, receiver, owner, assets, shares);
    }
}
