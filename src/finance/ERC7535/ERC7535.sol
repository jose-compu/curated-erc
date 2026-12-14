// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC165} from "@openzeppelin/contracts/utils/introspection/ERC165.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC4626} from "../ERC4626/IERC4626.sol";
import {IERC7535} from "./IERC7535.sol";

/**
 * @title ERC7535
 * @dev Abstract ERC-20 share token implementing ERC-7535 native-asset ERC-4626 vaults.
 *
 * Conversion uses a virtual offset (`10 ** _decimalsOffset()` extra shares and
 * `+ 1` extra asset) so an empty vault cannot be inflated by a first-depositor
 * donation. Deposit and mint round shares down; withdraw and redeem round
 * shares or assets in the vault's favor.
 *
 * `asset()` returns the ERC-7528 native-asset sentinel. There is no `receive` or
 * `fallback`; plain ETH transfers fail. Forced ETH increases {totalAssets} and
 * accrues to existing shareholders.
 *
 * `deposit` and `mint` require matching `msg.value`. `mint` refunds surplus wei to
 * `msg.sender` with `call`, reverting the whole mint if the refund fails. Entry
 * points use `msg.sender`, not `_msgSender()`, so they are not ERC-2771 safe: a
 * forwarder would pay ether and receive refunds.
 *
 * Prefer `_decimalsOffset() >= 3` and a non-trivial seed deposit on empty vaults.
 * Subclasses may override {_decimalsOffset}, {totalAssets}, {_deposit}, and
 * {_withdraw}. Conversion reads {totalAssets}, so an override prices deposits
 * and withdrawals. An override that includes this contract's ETH balance must
 * exclude in-flight `msg.value`, which {_totalAssetsManaged} does. A subclass
 * payable function must not leave unintended ETH on the contract, because any
 * balance change affects {totalAssets}.
 */
abstract contract ERC7535 is ERC20, ReentrancyGuard, ERC165, IERC7535 {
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

    /// @inheritdoc ERC20
    function decimals() public view virtual override returns (uint8) {
        return 18 + _decimalsOffset();
    }

    /// @inheritdoc IERC7535
    function asset() public view virtual returns (address) {
        return NATIVE_ASSET;
    }

    /// @dev External views see the full balance (`msg.value == 0`), including forced ETH.
    ///      Deposit and mint run in a value call, so the default subtracts in-flight value.
    ///      An override that counts this contract's balance must do the same.
    /// @inheritdoc IERC7535
    function totalAssets() public view virtual returns (uint256) {
        return _totalAssetsManaged();
    }

    /// @dev In payable entry points, excludes in-flight `msg.value` from pricing.
    function _totalAssetsManaged() internal view virtual returns (uint256) {
        return address(this).balance - msg.value;
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual override(ERC165) returns (bool) {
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

    /// @dev Extra share decimals used as a virtual supply offset. Default 0.
    function _decimalsOffset() internal view virtual returns (uint8) {
        return 0;
    }

    /// @dev `assets * (supply + 10 ** offset) / (totalAssets + 1)` with `rounding`.
    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view virtual returns (uint256) {
        return assets.mulDiv(totalSupply() + 10 ** _decimalsOffset(), totalAssets() + 1, rounding);
    }

    /// @dev `shares * (totalAssets + 1) / (supply + 10 ** offset)` with `rounding`.
    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view virtual returns (uint256) {
        return shares.mulDiv(totalAssets() + 1, totalSupply() + 10 ** _decimalsOffset(), rounding);
    }

    /// @dev Mint `shares` to `receiver`, emit {Deposit}. Ether is already on the contract.
    function _deposit(address caller, address receiver, uint256 assets, uint256 shares) internal virtual {
        _mint(receiver, shares);
        emit Deposit(caller, receiver, assets, shares);
    }

    /// @dev Burn `shares` from `owner`, send `assets` to `receiver`, emit {Withdraw}.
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
