// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ERC165} from "@openzeppelin/contracts/utils/introspection/ERC165.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ERC4626} from "../ERC4626/ERC4626.sol";
import {IERC4626} from "../ERC4626/IERC4626.sol";
import {IERC7540Deposit} from "./IERC7540.sol";
import {IERC7540Redeem} from "./IERC7540.sol";
import {IERC7540Operator} from "./IERC7540.sol";
import {IERC7575Share} from "../ERC7575/IERC7575.sol";

/**
 * @title ERC7540
 * @dev Abstract ERC-7540 asynchronous vault with self-share ERC-7575 `share()` and `vault(asset)`.
 * Synchronous ERC-4626 `deposit`/`mint` and all `preview*` paths revert. Claims use
 * controller-scoped operators and manager fulfillment.
 *
 * Fulfillment that would mint zero shares or reserve zero assets reverts. There is no cancel,
 * so a request whose quote rounds to zero stays pending until the rate can price it. Prefer
 * {_decimalsOffset} of at least 3 and a non-trivial seed deposit before user requests. A direct
 * donation increases {totalAssets}, as in {ERC4626}. Pending deposit assets and reserved redeem
 * assets are excluded from {totalAssets}; the view returns 0 when the balance is below that sum.
 *
 * {setManager} is immediate, rejects the zero address, and emits no event. Pending requests stay
 * locked if the new manager cannot fulfill them. An operator of the owner may name any controller,
 * including itself; a share allowance on {requestRedeem} may do the same. That is the trust model.
 */
abstract contract ERC7540 is ERC4626, ERC165, IERC7540Deposit, IERC7540Redeem, IERC7540Operator, IERC7575Share {
    using Math for uint256;
    using SafeERC20 for IERC20;

    error ERC7540InvalidManager(address manager);
    error ERC7540NotManager(address caller);
    error ERC7540InvalidController(address controller);
    error ERC7540ZeroAmount();
    error ERC7540NotOperator(address caller, address account);
    error ERC7540SyncDisabled();
    error ERC7540PreviewDisabled();
    error ERC7540ExceededPending(address controller, uint256 amount, uint256 pending);
    error ERC7540ExceededClaimable(address controller, uint256 amount, uint256 claimable);

    uint256 public constant REQUEST_ID = 0;

    address private _manager;
    uint256 private _pendingDepositAssets;
    uint256 private _unclaimedShares;
    uint256 private _reservedRedeemAssets;
    mapping(address controller => uint256) private _pendingDeposit;
    mapping(address controller => uint256) private _claimableDeposit;
    mapping(address controller => uint256) private _claimableDepositShares;
    mapping(address controller => uint256) private _pendingRedeem;
    mapping(address controller => uint256) private _claimableRedeemShares;
    mapping(address controller => uint256) private _claimableRedeemAssets;
    mapping(address controller => mapping(address operator => bool)) private _operators;

    event DepositFulfilled(address indexed controller, uint256 assets, uint256 shares);
    event RedeemFulfilled(address indexed controller, uint256 shares, uint256 assets);

    constructor(IERC20 asset_, address manager_) ERC4626(asset_) {
        if (manager_ == address(0)) {
            revert ERC7540InvalidManager(address(0));
        }
        _manager = manager_;
        emit VaultUpdate(address(asset_), address(this));
    }

    function manager() public view returns (address) {
        return _manager;
    }

    /// @dev Immediate rotation. Rejects `address(0)` and emits no event.
    function setManager(address next) external {
        if (msg.sender != _manager) {
            revert ERC7540NotManager(msg.sender);
        }
        if (next == address(0)) {
            revert ERC7540InvalidManager(address(0));
        }
        _manager = next;
    }

    /// @inheritdoc IERC7575Share
    function vault(address asset_) public view returns (address vault_) {
        return asset_ == asset() ? address(this) : address(0);
    }

    function share() public view returns (address) {
        return address(this);
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual override(ERC165) returns (bool) {
        return interfaceId == type(IERC7540Deposit).interfaceId || interfaceId == type(IERC7540Redeem).interfaceId
            || interfaceId == type(IERC7540Operator).interfaceId || interfaceId == 0x2f0a18c5
            || interfaceId == type(IERC7575Share).interfaceId || interfaceId == type(IERC4626).interfaceId
            || super.supportsInterface(interfaceId);
    }

    /// @inheritdoc ERC4626
    function totalAssets() public view virtual override returns (uint256) {
        uint256 balance = IERC20(asset()).balanceOf(address(this));
        uint256 excluded = _pendingDepositAssets + _reservedRedeemAssets;
        if (balance <= excluded) {
            return 0;
        }
        return balance - excluded;
    }

    /// @inheritdoc ERC4626
    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view virtual override returns (uint256) {
        return assets.mulDiv(totalSupply() + _unclaimedShares + 10 ** _decimalsOffset(), totalAssets() + 1, rounding);
    }

    /// @inheritdoc ERC4626
    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view virtual override returns (uint256) {
        return shares.mulDiv(totalAssets() + 1, totalSupply() + _unclaimedShares + 10 ** _decimalsOffset(), rounding);
    }

    /// @inheritdoc ERC4626
    function maxDeposit(address controller) public view virtual override returns (uint256) {
        return _claimableDeposit[controller];
    }

    /// @inheritdoc ERC4626
    function maxMint(address controller) public view virtual override returns (uint256) {
        return _claimableDepositShares[controller];
    }

    /// @inheritdoc ERC4626
    function maxWithdraw(address controller) public view virtual override returns (uint256) {
        return _claimableRedeemAssets[controller];
    }

    /// @inheritdoc ERC4626
    function maxRedeem(address controller) public view virtual override returns (uint256) {
        return _claimableRedeemShares[controller];
    }

    /// @inheritdoc ERC4626
    function previewDeposit(uint256) public pure virtual override returns (uint256) {
        revert ERC7540PreviewDisabled();
    }

    /// @inheritdoc ERC4626
    function previewMint(uint256) public pure virtual override returns (uint256) {
        revert ERC7540PreviewDisabled();
    }

    /// @inheritdoc ERC4626
    function previewWithdraw(uint256) public pure virtual override returns (uint256) {
        revert ERC7540PreviewDisabled();
    }

    /// @inheritdoc ERC4626
    function previewRedeem(uint256) public pure virtual override returns (uint256) {
        revert ERC7540PreviewDisabled();
    }

    /// @inheritdoc ERC4626
    function deposit(uint256, address) public virtual override nonReentrant returns (uint256) {
        revert ERC7540SyncDisabled();
    }

    /// @inheritdoc ERC4626
    function mint(uint256, address) public virtual override nonReentrant returns (uint256) {
        revert ERC7540SyncDisabled();
    }

    /// @inheritdoc IERC7540Deposit
    function pendingDepositRequest(uint256 requestId, address controller) public view returns (uint256 assets) {
        if (requestId != REQUEST_ID) {
            return 0;
        }
        return _pendingDeposit[controller];
    }

    /// @inheritdoc IERC7540Deposit
    function claimableDepositRequest(uint256 requestId, address controller) public view returns (uint256 assets) {
        if (requestId != REQUEST_ID) {
            return 0;
        }
        return _claimableDeposit[controller];
    }

    /// @inheritdoc IERC7540Redeem
    function pendingRedeemRequest(uint256 requestId, address controller) public view returns (uint256 shares) {
        if (requestId != REQUEST_ID) {
            return 0;
        }
        return _pendingRedeem[controller];
    }

    /// @inheritdoc IERC7540Redeem
    function claimableRedeemRequest(uint256 requestId, address controller) public view returns (uint256 shares) {
        if (requestId != REQUEST_ID) {
            return 0;
        }
        return _claimableRedeemShares[controller];
    }

    /// @inheritdoc IERC7540Deposit
    function requestDeposit(uint256 assets, address controller, address owner)
        public
        virtual
        nonReentrant
        returns (uint256 requestId)
    {
        if (assets == 0) {
            revert ERC7540ZeroAmount();
        }
        if (controller == address(0)) {
            revert ERC7540InvalidController(address(0));
        }
        address caller = _msgSender();
        if (caller != owner && !_operators[owner][caller]) {
            revert ERC7540NotOperator(caller, owner);
        }
        IERC20 token = IERC20(asset());
        uint256 balanceBefore = token.balanceOf(address(this));
        token.safeTransferFrom(owner, address(this), assets);
        uint256 received = token.balanceOf(address(this)) - balanceBefore;
        if (received != assets) {
            revert ERC4626AssetTransferMismatch(assets, received);
        }
        _pendingDeposit[controller] += assets;
        _pendingDepositAssets += assets;
        emit DepositRequest(controller, owner, REQUEST_ID, caller, assets);
        return REQUEST_ID;
    }

    function fulfillDeposit(address controller, uint256 assets) public virtual nonReentrant {
        if (msg.sender != _manager) {
            revert ERC7540NotManager(msg.sender);
        }
        uint256 pending = _pendingDeposit[controller];
        if (assets == 0 || assets > pending) {
            revert ERC7540ExceededPending(controller, assets, pending);
        }
        uint256 shares = _convertToShares(assets, Math.Rounding.Floor);
        if (shares == 0) {
            revert ERC4626ZeroShares();
        }
        _pendingDeposit[controller] = pending - assets;
        _pendingDepositAssets -= assets;
        _claimableDeposit[controller] += assets;
        _claimableDepositShares[controller] += shares;
        _unclaimedShares += shares;
        emit DepositFulfilled(controller, assets, shares);
    }

    /// @inheritdoc IERC7540Deposit
    function deposit(uint256 assets, address receiver, address controller)
        public
        virtual
        nonReentrant
        returns (uint256 shares)
    {
        address caller = _msgSender();
        if (caller != controller && !_operators[controller][caller]) {
            revert ERC7540NotOperator(caller, controller);
        }
        if (assets == 0) {
            revert ERC7540ZeroAmount();
        }
        uint256 claimableAssets = _claimableDeposit[controller];
        if (assets > claimableAssets) {
            revert ERC7540ExceededClaimable(controller, assets, claimableAssets);
        }
        uint256 claimableShares = _claimableDepositShares[controller];
        if (assets == claimableAssets) {
            shares = claimableShares;
        } else {
            shares = claimableShares.mulDiv(assets, claimableAssets, Math.Rounding.Floor);
        }
        if (shares == 0) {
            revert ERC4626ZeroShares();
        }
        _claimableDeposit[controller] = claimableAssets - assets;
        _claimableDepositShares[controller] = claimableShares - shares;
        _unclaimedShares -= shares;
        _mint(receiver, shares);
        emit Deposit(controller, receiver, assets, shares);
    }

    /// @inheritdoc IERC7540Deposit
    function mint(uint256 shares, address receiver, address controller)
        public
        virtual
        nonReentrant
        returns (uint256 assets)
    {
        address caller = _msgSender();
        if (caller != controller && !_operators[controller][caller]) {
            revert ERC7540NotOperator(caller, controller);
        }
        if (shares == 0) {
            revert ERC7540ZeroAmount();
        }
        uint256 claimableShares = _claimableDepositShares[controller];
        if (shares > claimableShares) {
            revert ERC7540ExceededClaimable(controller, shares, claimableShares);
        }
        uint256 claimableAssets = _claimableDeposit[controller];
        if (shares == claimableShares) {
            assets = claimableAssets;
        } else {
            assets = claimableAssets.mulDiv(shares, claimableShares, Math.Rounding.Ceil);
        }
        _claimableDepositShares[controller] = claimableShares - shares;
        _claimableDeposit[controller] = claimableAssets - assets;
        _unclaimedShares -= shares;
        _mint(receiver, shares);
        emit Deposit(controller, receiver, assets, shares);
    }

    /// @inheritdoc IERC7540Redeem
    function requestRedeem(uint256 shares, address controller, address owner)
        public
        virtual
        nonReentrant
        returns (uint256 requestId)
    {
        if (shares == 0) {
            revert ERC7540ZeroAmount();
        }
        if (controller == address(0)) {
            revert ERC7540InvalidController(address(0));
        }
        address caller = _msgSender();
        if (balanceOf(owner) < shares) {
            revert ERC20InsufficientBalance(owner, balanceOf(owner), shares);
        }
        if (caller != owner && !_operators[owner][caller]) {
            _spendAllowance(owner, caller, shares);
        }
        _transfer(owner, address(this), shares);
        _pendingRedeem[controller] += shares;
        emit RedeemRequest(controller, owner, REQUEST_ID, caller, shares);
        return REQUEST_ID;
    }

    function fulfillRedeem(address controller, uint256 shares) public virtual nonReentrant {
        if (msg.sender != _manager) {
            revert ERC7540NotManager(msg.sender);
        }
        uint256 pending = _pendingRedeem[controller];
        if (shares == 0 || shares > pending) {
            revert ERC7540ExceededPending(controller, shares, pending);
        }
        uint256 assets = _convertToAssets(shares, Math.Rounding.Floor);
        if (assets == 0) {
            revert ERC4626ZeroAssets();
        }
        if (assets > totalAssets()) {
            revert ERC7540ExceededClaimable(controller, assets, totalAssets());
        }
        _burn(address(this), shares);
        _pendingRedeem[controller] = pending - shares;
        _claimableRedeemShares[controller] += shares;
        _claimableRedeemAssets[controller] += assets;
        _reservedRedeemAssets += assets;
        emit RedeemFulfilled(controller, shares, assets);
    }

    /// @inheritdoc ERC4626
    function withdraw(uint256 assets, address receiver, address controller)
        public
        virtual
        override
        nonReentrant
        returns (uint256 shares)
    {
        address caller = _msgSender();
        if (caller != controller && !_operators[controller][caller]) {
            revert ERC7540NotOperator(caller, controller);
        }
        if (assets == 0) {
            revert ERC7540ZeroAmount();
        }
        uint256 claimableAssets = _claimableRedeemAssets[controller];
        if (assets > claimableAssets) {
            revert ERC7540ExceededClaimable(controller, assets, claimableAssets);
        }
        uint256 claimableShares = _claimableRedeemShares[controller];
        if (assets == claimableAssets) {
            shares = claimableShares;
        } else {
            shares = claimableShares.mulDiv(assets, claimableAssets, Math.Rounding.Floor);
        }
        if (shares == 0) {
            revert ERC4626ZeroShares();
        }
        _claimableRedeemAssets[controller] = claimableAssets - assets;
        _claimableRedeemShares[controller] = claimableShares - shares;
        _reservedRedeemAssets -= assets;
        IERC20(asset()).safeTransfer(receiver, assets);
        emit Withdraw(caller, receiver, controller, assets, shares);
    }

    /// @inheritdoc ERC4626
    function redeem(uint256 shares, address receiver, address controller)
        public
        virtual
        override
        nonReentrant
        returns (uint256 assets)
    {
        address caller = _msgSender();
        if (caller != controller && !_operators[controller][caller]) {
            revert ERC7540NotOperator(caller, controller);
        }
        if (shares == 0) {
            revert ERC7540ZeroAmount();
        }
        uint256 claimableShares = _claimableRedeemShares[controller];
        if (shares > claimableShares) {
            revert ERC7540ExceededClaimable(controller, shares, claimableShares);
        }
        uint256 claimableAssets = _claimableRedeemAssets[controller];
        if (shares == claimableShares) {
            assets = claimableAssets;
        } else {
            assets = shares.mulDiv(claimableAssets, claimableShares, Math.Rounding.Floor);
        }
        _claimableRedeemShares[controller] = claimableShares - shares;
        _claimableRedeemAssets[controller] = claimableAssets - assets;
        _reservedRedeemAssets -= assets;
        IERC20(asset()).safeTransfer(receiver, assets);
        emit Withdraw(caller, receiver, controller, assets, shares);
    }

    /// @inheritdoc IERC7540Operator
    function setOperator(address operator, bool approved) public returns (bool) {
        _operators[msg.sender][operator] = approved;
        emit OperatorSet(msg.sender, operator, approved);
        return true;
    }

    /// @inheritdoc IERC7540Operator
    function isOperator(address controller, address operator) public view returns (bool) {
        return _operators[controller][operator];
    }
}
