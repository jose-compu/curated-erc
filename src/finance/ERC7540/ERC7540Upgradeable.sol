// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ERC165Upgradeable} from "@openzeppelin/contracts-upgradeable/utils/introspection/ERC165Upgradeable.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ERC4626Upgradeable} from "../ERC4626/ERC4626Upgradeable.sol";
import {IERC4626} from "../ERC4626/IERC4626.sol";
import {IERC7540Deposit} from "./IERC7540.sol";
import {IERC7540Redeem} from "./IERC7540.sol";
import {IERC7540Operator} from "./IERC7540.sol";
import {IERC7575Share} from "../ERC7575/IERC7575.sol";

/**
 * @dev Upgradeable {ERC7540}. Fulfillment that rounds to zero shares or assets reverts, and there
 * is no cancel, so that request stays pending. Prefer {_decimalsOffset} of at least 3 and a seed
 * deposit. {setManager} is immediate, rejects the zero address, and emits no event.
 * An operator, or a {requestRedeem} allowance, may choose the controller.
 */
abstract contract ERC7540Upgradeable is
    Initializable,
    ERC4626Upgradeable,
    ERC165Upgradeable,
    IERC7540Deposit,
    IERC7540Redeem,
    IERC7540Operator,
    IERC7575Share
{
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

    /// @custom:storage-location erc7201:curatedcontracts.storage.ERC7540
    struct ERC7540Storage {
        address manager;
        uint256 pendingDepositAssets;
        uint256 unclaimedShares;
        uint256 reservedRedeemAssets;
        mapping(address controller => uint256) pendingDeposit;
        mapping(address controller => uint256) claimableDeposit;
        mapping(address controller => uint256) claimableDepositShares;
        mapping(address controller => uint256) pendingRedeem;
        mapping(address controller => uint256) claimableRedeemShares;
        mapping(address controller => uint256) claimableRedeemAssets;
        mapping(address controller => mapping(address operator => bool)) operators;
    }

    bytes32 private constant ERC7540StorageLocation =
        0x49652d7d923854830c631019d2d3045f023a47b01f6521845231c73736281900;

    function _erc7540Storage() private pure returns (ERC7540Storage storage $) {
        assembly {
            $.slot := ERC7540StorageLocation
        }
    }

    event DepositFulfilled(address indexed controller, uint256 assets, uint256 shares);
    event RedeemFulfilled(address indexed controller, uint256 shares, uint256 assets);

    constructor() {
        _disableInitializers();
    }

    function __ERC7540_init(IERC20 asset_, string memory name_, string memory symbol_, address manager_)
        internal
        onlyInitializing
    {
        __ERC4626_init(asset_, name_, symbol_);
        __ERC165_init();
        __ERC7540_init_unchained(asset_, manager_);
    }

    function __ERC7540_init_unchained(IERC20 asset_, address manager_) internal onlyInitializing {
        if (manager_ == address(0)) {
            revert ERC7540InvalidManager(address(0));
        }
        _erc7540Storage().manager = manager_;
        emit VaultUpdate(address(asset_), address(this));
    }

    function manager() public view returns (address) {
        ERC7540Storage storage $ = _erc7540Storage();
        return $.manager;
    }

    /// @dev Immediate rotation. Rejects `address(0)` and emits no event.
    function setManager(address next) external {
        ERC7540Storage storage $ = _erc7540Storage();
        if (msg.sender != $.manager) {
            revert ERC7540NotManager(msg.sender);
        }
        if (next == address(0)) {
            revert ERC7540InvalidManager(address(0));
        }
        $.manager = next;
    }

    /// @inheritdoc IERC7575Share
    function vault(address asset_) public view returns (address vault_) {
        return asset_ == asset() ? address(this) : address(0);
    }

    function share() public view returns (address) {
        return address(this);
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual override(ERC165Upgradeable) returns (bool) {
        return interfaceId == type(IERC7540Deposit).interfaceId || interfaceId == type(IERC7540Redeem).interfaceId
            || interfaceId == type(IERC7540Operator).interfaceId || interfaceId == 0x2f0a18c5
            || interfaceId == type(IERC7575Share).interfaceId || interfaceId == type(IERC4626).interfaceId
            || super.supportsInterface(interfaceId);
    }

    /// @inheritdoc ERC4626Upgradeable
    function totalAssets() public view virtual override returns (uint256) {
        ERC7540Storage storage $ = _erc7540Storage();
        uint256 balance = IERC20(asset()).balanceOf(address(this));
        uint256 excluded = $.pendingDepositAssets + $.reservedRedeemAssets;
        if (balance <= excluded) {
            return 0;
        }
        return balance - excluded;
    }

    /// @inheritdoc ERC4626Upgradeable
    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view virtual override returns (uint256) {
        ERC7540Storage storage $ = _erc7540Storage();
        return assets.mulDiv(totalSupply() + $.unclaimedShares + 10 ** _decimalsOffset(), totalAssets() + 1, rounding);
    }

    /// @inheritdoc ERC4626Upgradeable
    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view virtual override returns (uint256) {
        ERC7540Storage storage $ = _erc7540Storage();
        return shares.mulDiv(totalAssets() + 1, totalSupply() + $.unclaimedShares + 10 ** _decimalsOffset(), rounding);
    }

    /// @inheritdoc ERC4626Upgradeable
    function maxDeposit(address controller) public view virtual override returns (uint256) {
        ERC7540Storage storage $ = _erc7540Storage();
        return $.claimableDeposit[controller];
    }

    /// @inheritdoc ERC4626Upgradeable
    function maxMint(address controller) public view virtual override returns (uint256) {
        ERC7540Storage storage $ = _erc7540Storage();
        return $.claimableDepositShares[controller];
    }

    /// @inheritdoc ERC4626Upgradeable
    function maxWithdraw(address controller) public view virtual override returns (uint256) {
        ERC7540Storage storage $ = _erc7540Storage();
        return $.claimableRedeemAssets[controller];
    }

    /// @inheritdoc ERC4626Upgradeable
    function maxRedeem(address controller) public view virtual override returns (uint256) {
        ERC7540Storage storage $ = _erc7540Storage();
        return $.claimableRedeemShares[controller];
    }

    /// @inheritdoc ERC4626Upgradeable
    function previewDeposit(uint256) public pure virtual override returns (uint256) {
        revert ERC7540PreviewDisabled();
    }

    /// @inheritdoc ERC4626Upgradeable
    function previewMint(uint256) public pure virtual override returns (uint256) {
        revert ERC7540PreviewDisabled();
    }

    /// @inheritdoc ERC4626Upgradeable
    function previewWithdraw(uint256) public pure virtual override returns (uint256) {
        revert ERC7540PreviewDisabled();
    }

    /// @inheritdoc ERC4626Upgradeable
    function previewRedeem(uint256) public pure virtual override returns (uint256) {
        revert ERC7540PreviewDisabled();
    }

    /// @inheritdoc ERC4626Upgradeable
    function deposit(uint256, address) public virtual override nonReentrant returns (uint256) {
        revert ERC7540SyncDisabled();
    }

    /// @inheritdoc ERC4626Upgradeable
    function mint(uint256, address) public virtual override nonReentrant returns (uint256) {
        revert ERC7540SyncDisabled();
    }

    /// @inheritdoc IERC7540Deposit
    function pendingDepositRequest(uint256 requestId, address controller) public view returns (uint256 assets) {
        ERC7540Storage storage $ = _erc7540Storage();
        if (requestId != REQUEST_ID) {
            return 0;
        }
        return $.pendingDeposit[controller];
    }

    /// @inheritdoc IERC7540Deposit
    function claimableDepositRequest(uint256 requestId, address controller) public view returns (uint256 assets) {
        ERC7540Storage storage $ = _erc7540Storage();
        if (requestId != REQUEST_ID) {
            return 0;
        }
        return $.claimableDeposit[controller];
    }

    /// @inheritdoc IERC7540Redeem
    function pendingRedeemRequest(uint256 requestId, address controller) public view returns (uint256 shares) {
        ERC7540Storage storage $ = _erc7540Storage();
        if (requestId != REQUEST_ID) {
            return 0;
        }
        return $.pendingRedeem[controller];
    }

    /// @inheritdoc IERC7540Redeem
    function claimableRedeemRequest(uint256 requestId, address controller) public view returns (uint256 shares) {
        ERC7540Storage storage $ = _erc7540Storage();
        if (requestId != REQUEST_ID) {
            return 0;
        }
        return $.claimableRedeemShares[controller];
    }

    /// @inheritdoc IERC7540Deposit
    function requestDeposit(uint256 assets, address controller, address owner)
        public
        virtual
        nonReentrant
        returns (uint256 requestId)
    {
        ERC7540Storage storage $ = _erc7540Storage();
        if (assets == 0) {
            revert ERC7540ZeroAmount();
        }
        if (controller == address(0)) {
            revert ERC7540InvalidController(address(0));
        }
        address caller = _msgSender();
        if (caller != owner && !$.operators[owner][caller]) {
            revert ERC7540NotOperator(caller, owner);
        }
        IERC20 token = IERC20(asset());
        uint256 balanceBefore = token.balanceOf(address(this));
        token.safeTransferFrom(owner, address(this), assets);
        uint256 received = token.balanceOf(address(this)) - balanceBefore;
        if (received != assets) {
            revert ERC4626AssetTransferMismatch(assets, received);
        }
        $.pendingDeposit[controller] += assets;
        $.pendingDepositAssets += assets;
        emit DepositRequest(controller, owner, REQUEST_ID, caller, assets);
        return REQUEST_ID;
    }

    function fulfillDeposit(address controller, uint256 assets) public virtual nonReentrant {
        ERC7540Storage storage $ = _erc7540Storage();
        if (msg.sender != $.manager) {
            revert ERC7540NotManager(msg.sender);
        }
        uint256 pending = $.pendingDeposit[controller];
        if (assets == 0 || assets > pending) {
            revert ERC7540ExceededPending(controller, assets, pending);
        }
        uint256 shares = _convertToShares(assets, Math.Rounding.Floor);
        if (shares == 0) {
            revert ERC4626ZeroShares();
        }
        $.pendingDeposit[controller] = pending - assets;
        $.pendingDepositAssets -= assets;
        $.claimableDeposit[controller] += assets;
        $.claimableDepositShares[controller] += shares;
        $.unclaimedShares += shares;
        emit DepositFulfilled(controller, assets, shares);
    }

    /// @inheritdoc IERC7540Deposit
    function deposit(uint256 assets, address receiver, address controller)
        public
        virtual
        nonReentrant
        returns (uint256 shares)
    {
        ERC7540Storage storage $ = _erc7540Storage();
        address caller = _msgSender();
        if (caller != controller && !$.operators[controller][caller]) {
            revert ERC7540NotOperator(caller, controller);
        }
        if (assets == 0) {
            revert ERC7540ZeroAmount();
        }
        uint256 claimableAssets = $.claimableDeposit[controller];
        if (assets > claimableAssets) {
            revert ERC7540ExceededClaimable(controller, assets, claimableAssets);
        }
        uint256 claimableShares = $.claimableDepositShares[controller];
        if (assets == claimableAssets) {
            shares = claimableShares;
        } else {
            shares = claimableShares.mulDiv(assets, claimableAssets, Math.Rounding.Floor);
        }
        if (shares == 0) {
            revert ERC4626ZeroShares();
        }
        $.claimableDeposit[controller] = claimableAssets - assets;
        $.claimableDepositShares[controller] = claimableShares - shares;
        $.unclaimedShares -= shares;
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
        ERC7540Storage storage $ = _erc7540Storage();
        address caller = _msgSender();
        if (caller != controller && !$.operators[controller][caller]) {
            revert ERC7540NotOperator(caller, controller);
        }
        if (shares == 0) {
            revert ERC7540ZeroAmount();
        }
        uint256 claimableShares = $.claimableDepositShares[controller];
        if (shares > claimableShares) {
            revert ERC7540ExceededClaimable(controller, shares, claimableShares);
        }
        uint256 claimableAssets = $.claimableDeposit[controller];
        if (shares == claimableShares) {
            assets = claimableAssets;
        } else {
            assets = claimableAssets.mulDiv(shares, claimableShares, Math.Rounding.Ceil);
        }
        $.claimableDepositShares[controller] = claimableShares - shares;
        $.claimableDeposit[controller] = claimableAssets - assets;
        $.unclaimedShares -= shares;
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
        ERC7540Storage storage $ = _erc7540Storage();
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
        if (caller != owner && !$.operators[owner][caller]) {
            _spendAllowance(owner, caller, shares);
        }
        _transfer(owner, address(this), shares);
        $.pendingRedeem[controller] += shares;
        emit RedeemRequest(controller, owner, REQUEST_ID, caller, shares);
        return REQUEST_ID;
    }

    function fulfillRedeem(address controller, uint256 shares) public virtual nonReentrant {
        ERC7540Storage storage $ = _erc7540Storage();
        if (msg.sender != $.manager) {
            revert ERC7540NotManager(msg.sender);
        }
        uint256 pending = $.pendingRedeem[controller];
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
        $.pendingRedeem[controller] = pending - shares;
        $.claimableRedeemShares[controller] += shares;
        $.claimableRedeemAssets[controller] += assets;
        $.reservedRedeemAssets += assets;
        emit RedeemFulfilled(controller, shares, assets);
    }

    /// @inheritdoc ERC4626Upgradeable
    function withdraw(uint256 assets, address receiver, address controller)
        public
        virtual
        override
        nonReentrant
        returns (uint256 shares)
    {
        ERC7540Storage storage $ = _erc7540Storage();
        address caller = _msgSender();
        if (caller != controller && !$.operators[controller][caller]) {
            revert ERC7540NotOperator(caller, controller);
        }
        if (assets == 0) {
            revert ERC7540ZeroAmount();
        }
        uint256 claimableAssets = $.claimableRedeemAssets[controller];
        if (assets > claimableAssets) {
            revert ERC7540ExceededClaimable(controller, assets, claimableAssets);
        }
        uint256 claimableShares = $.claimableRedeemShares[controller];
        if (assets == claimableAssets) {
            shares = claimableShares;
        } else {
            shares = claimableShares.mulDiv(assets, claimableAssets, Math.Rounding.Floor);
        }
        if (shares == 0) {
            revert ERC4626ZeroShares();
        }
        $.claimableRedeemAssets[controller] = claimableAssets - assets;
        $.claimableRedeemShares[controller] = claimableShares - shares;
        $.reservedRedeemAssets -= assets;
        IERC20(asset()).safeTransfer(receiver, assets);
        emit Withdraw(caller, receiver, controller, assets, shares);
    }

    /// @inheritdoc ERC4626Upgradeable
    function redeem(uint256 shares, address receiver, address controller)
        public
        virtual
        override
        nonReentrant
        returns (uint256 assets)
    {
        ERC7540Storage storage $ = _erc7540Storage();
        address caller = _msgSender();
        if (caller != controller && !$.operators[controller][caller]) {
            revert ERC7540NotOperator(caller, controller);
        }
        if (shares == 0) {
            revert ERC7540ZeroAmount();
        }
        uint256 claimableShares = $.claimableRedeemShares[controller];
        if (shares > claimableShares) {
            revert ERC7540ExceededClaimable(controller, shares, claimableShares);
        }
        uint256 claimableAssets = $.claimableRedeemAssets[controller];
        if (shares == claimableShares) {
            assets = claimableAssets;
        } else {
            assets = shares.mulDiv(claimableAssets, claimableShares, Math.Rounding.Floor);
        }
        $.claimableRedeemShares[controller] = claimableShares - shares;
        $.claimableRedeemAssets[controller] = claimableAssets - assets;
        $.reservedRedeemAssets -= assets;
        IERC20(asset()).safeTransfer(receiver, assets);
        emit Withdraw(caller, receiver, controller, assets, shares);
    }

    /// @inheritdoc IERC7540Operator
    function setOperator(address operator, bool approved) public returns (bool) {
        ERC7540Storage storage $ = _erc7540Storage();
        $.operators[msg.sender][operator] = approved;
        emit OperatorSet(msg.sender, operator, approved);
        return true;
    }

    /// @inheritdoc IERC7540Operator
    function isOperator(address controller, address operator) public view returns (bool) {
        ERC7540Storage storage $ = _erc7540Storage();
        return $.operators[controller][operator];
    }
}
