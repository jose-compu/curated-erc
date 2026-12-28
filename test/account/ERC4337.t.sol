// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

import {PackedUserOperation} from "../../src/account/ERC4337/PackedUserOperation.sol";
import {IAccount} from "../../src/account/ERC4337/IAccount.sol";
import {IAccountExecute} from "../../src/account/ERC4337/IAccountExecute.sol";
import {IPaymaster} from "../../src/account/ERC4337/IPaymaster.sol";
import {IAggregator} from "../../src/account/ERC4337/IAggregator.sol";
import {IStakeManager} from "../../src/account/ERC4337/IStakeManager.sol";
import {INonceManager} from "../../src/account/ERC4337/INonceManager.sol";
import {ISenderCreator} from "../../src/account/ERC4337/ISenderCreator.sol";
import {IEntryPoint} from "../../src/account/ERC4337/IEntryPoint.sol";
import {ERC4337Utils} from "../../src/account/ERC4337/ERC4337Utils.sol";
import {ERC4337Account} from "../../src/account/ERC4337/ERC4337Account.sol";
import {ERC4337AccountUpgradeable} from "../../src/account/ERC4337/ERC4337AccountUpgradeable.sol";
import {ERC4337Paymaster} from "../../src/account/ERC4337/ERC4337Paymaster.sol";
import {ERC4337PaymasterUpgradeable} from "../../src/account/ERC4337/ERC4337PaymasterUpgradeable.sol";

contract MockEntryPoint is IEntryPoint {
    mapping(address => DepositInfo) private _deposits;
    mapping(address => mapping(uint192 => uint64)) private _nonces;

    receive() external payable {}

    function getDepositInfo(address account) external view override returns (DepositInfo memory info) {
        return _deposits[account];
    }

    function balanceOf(address account) external view override returns (uint256) {
        return _deposits[account].deposit;
    }

    function depositTo(address account) external payable override {
        _deposits[account].deposit += msg.value;
        emit Deposited(account, _deposits[account].deposit);
    }

    function addStake(uint32 unstakeDelaySec) external payable override {
        DepositInfo storage info = _deposits[msg.sender];
        require(unstakeDelaySec > 0 && unstakeDelaySec >= info.unstakeDelaySec, "invalid delay");
        info.stake += uint112(msg.value);
        info.staked = true;
        info.unstakeDelaySec = unstakeDelaySec;
        info.withdrawTime = 0;
        emit StakeLocked(msg.sender, info.stake, unstakeDelaySec);
    }

    function unlockStake() external override {
        DepositInfo storage info = _deposits[msg.sender];
        require(info.staked, "not staked");
        info.staked = false;
        info.withdrawTime = uint48(block.timestamp) + info.unstakeDelaySec;
        emit StakeUnlocked(msg.sender, info.withdrawTime);
    }

    function withdrawStake(address payable withdrawAddress) external override {
        DepositInfo storage info = _deposits[msg.sender];
        uint256 stake = info.stake;
        require(stake > 0 && !info.staked && block.timestamp >= info.withdrawTime, "cannot withdraw");
        info.stake = 0;
        info.unstakeDelaySec = 0;
        info.withdrawTime = 0;
        emit StakeWithdrawn(msg.sender, withdrawAddress, stake);
        (bool ok,) = withdrawAddress.call{value: stake}("");
        require(ok, "withdraw failed");
    }

    function withdrawTo(address payable withdrawAddress, uint256 withdrawAmount) external override {
        DepositInfo storage info = _deposits[msg.sender];
        require(info.deposit >= withdrawAmount, "insufficient deposit");
        info.deposit -= withdrawAmount;
        emit Withdrawn(msg.sender, withdrawAddress, withdrawAmount);
        (bool ok,) = withdrawAddress.call{value: withdrawAmount}("");
        require(ok, "withdraw failed");
    }

    function getNonce(address sender, uint192 key) external view override returns (uint256 nonce) {
        return (uint256(key) << 64) | uint256(_nonces[sender][key]);
    }

    function incrementNonce(uint192 key) external override {
        _nonces[msg.sender][key]++;
    }

    function getUserOpHash(PackedUserOperation calldata userOp) public view override returns (bytes32) {
        return keccak256(
            abi.encode(
                userOp.sender,
                userOp.nonce,
                keccak256(userOp.initCode),
                keccak256(userOp.callData),
                userOp.accountGasLimits,
                userOp.preVerificationGas,
                userOp.gasFees,
                keccak256(userOp.paymasterAndData),
                address(this),
                block.chainid
            )
        );
    }

    function handleOps(PackedUserOperation[] calldata ops, address payable beneficiary) external override {
        for (uint256 i = 0; i < ops.length; ++i) {
            PackedUserOperation calldata op = ops[i];
            bytes32 opHash = getUserOpHash(op);
            uint192 key = uint192(op.nonce >> 64);
            uint64 seq = uint64(op.nonce);
            if (_nonces[op.sender][key] != seq) {
                revert FailedOp(i, "AA25 invalid account nonce");
            }
            _nonces[op.sender][key] = seq + 1;

            uint256 validationData = IAccount(op.sender).validateUserOp(op, opHash, 0);
            (address accAgg,,) = ERC4337Utils.parseValidationData(validationData);
            if (accAgg == address(1)) {
                revert FailedOp(i, "AA24 signature error");
            }

            address paymaster = address(0);
            bytes memory pmContext;
            if (op.paymasterAndData.length >= ERC4337Utils.PAYMASTER_DATA_OFFSET) {
                (paymaster,,,) = ERC4337Utils.parsePaymasterStatic(op.paymasterAndData);
                uint256 pmValidation;
                (pmContext, pmValidation) = IPaymaster(paymaster).validatePaymasterUserOp(op, opHash, 1e15);
                (address pmAgg,,) = ERC4337Utils.parseValidationData(pmValidation);
                if (pmAgg == address(1)) {
                    revert FailedOp(i, "AA34 signature error");
                }
            }

            bool execSuccess;
            if (op.callData.length >= 4 && bytes4(op.callData[:4]) == IAccountExecute.executeUserOp.selector) {
                (execSuccess,) = op.sender.call(abi.encodeCall(IAccountExecute.executeUserOp, (op, opHash)));
            } else {
                (execSuccess,) = op.sender.call(op.callData);
            }

            if (paymaster != address(0) && pmContext.length > 0) {
                IPaymaster.PostOpMode mode =
                    execSuccess ? IPaymaster.PostOpMode.opSucceeded : IPaymaster.PostOpMode.opReverted;
                IPaymaster(paymaster).postOp(mode, pmContext, 5e14, 1 gwei);
            }

            emit UserOperationEvent(opHash, op.sender, paymaster, op.nonce, execSuccess, 5e14, 50_000);
        }
        (beneficiary);
    }

    function handleAggregatedOps(UserOpsPerAggregator[] calldata, address payable) external pure override {
        revert("not implemented");
    }

    function getSenderAddress(bytes memory) external pure override {
        revert SenderAddressResult(address(0));
    }

    function delegateAndRevert(address, bytes memory) external pure override {
        revert DelegateAndRevert(false, "");
    }

    function senderCreator() external pure override returns (ISenderCreator) {
        return ISenderCreator(address(0));
    }
}

contract MockTarget {
    error CustomTargetError(uint256 code);

    uint256 public value;
    uint256 public receivedEth;

    function setValue(uint256 newValue) external payable returns (uint256) {
        value = newValue;
        receivedEth += msg.value;
        return newValue * 2;
    }

    function failWithReason(uint256 code) external pure {
        revert CustomTargetError(code);
    }

    function failSilent() external pure {
        assembly {
            revert(0, 0)
        }
    }
}

contract MockAccount is ERC4337Account {
    address public signer;
    uint48 public validUntil;
    uint48 public validAfter;

    constructor(IEntryPoint entryPoint_, address signer_) ERC4337Account(entryPoint_) {
        signer = signer_;
    }

    function setValidityWindow(uint48 validUntil_, uint48 validAfter_) external {
        validUntil = validUntil_;
        validAfter = validAfter_;
    }

    function _validateSignature(PackedUserOperation calldata userOp, bytes32 userOpHash)
        internal
        view
        override
        returns (uint256 validationData)
    {
        bytes32 digest = MessageHashUtils.toEthSignedMessageHash(userOpHash);
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, userOp.signature);
        bool failed = err != ECDSA.RecoverError.NoError || recovered != signer;
        return ERC4337Utils.packValidationData(failed, validUntil, validAfter);
    }
}

contract MockAccountWithExecuteUserOp is MockAccount {
    bytes32 public lastExecutedHash;

    constructor(IEntryPoint entryPoint_, address signer_) MockAccount(entryPoint_, signer_) {}

    function _executeUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash) internal override {
        lastExecutedHash = userOpHash;
        (address target, uint256 value, bytes memory data) = abi.decode(userOp.callData[4:], (address, uint256, bytes));
        _call(target, value, data);
    }
}

contract MockAccountUpgradeable is ERC4337AccountUpgradeable {
    address public signer;

    function initialize(IEntryPoint entryPoint_, address signer_) external initializer {
        __ERC4337Account_init(entryPoint_);
        signer = signer_;
    }

    function _validateSignature(PackedUserOperation calldata userOp, bytes32 userOpHash)
        internal
        view
        override
        returns (uint256 validationData)
    {
        bytes32 digest = MessageHashUtils.toEthSignedMessageHash(userOpHash);
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, userOp.signature);
        bool failed = err != ECDSA.RecoverError.NoError || recovered != signer;
        return ERC4337Utils.packValidationData(failed, 0, 0);
    }
}

contract MockPaymaster is ERC4337Paymaster {
    bool public sponsorAll = true;
    bytes public nextContext = hex"c0ffee";
    uint256 public postOpCount;
    PostOpMode public lastMode;
    bytes public lastContext;
    uint256 public lastActualGasCost;
    uint256 public lastFeePerGas;

    constructor(IEntryPoint entryPoint_, address initialOwner) ERC4337Paymaster(entryPoint_, initialOwner) {}

    function setSponsorConfig(bool sponsorAll_, bytes calldata nextContext_) external {
        sponsorAll = sponsorAll_;
        nextContext = nextContext_;
    }

    function _validatePaymasterUserOp(PackedUserOperation calldata, bytes32, uint256)
        internal
        view
        override
        returns (bytes memory context, uint256 validationData)
    {
        if (!sponsorAll) {
            return ("", ERC4337Utils.SIG_VALIDATION_FAILED);
        }
        return (nextContext, ERC4337Utils.SIG_VALIDATION_SUCCESS);
    }

    function _postOp(PostOpMode mode, bytes calldata context, uint256 actualGasCost, uint256 actualUserOpFeePerGas)
        internal
        override
    {
        postOpCount++;
        lastMode = mode;
        lastContext = context;
        lastActualGasCost = actualGasCost;
        lastFeePerGas = actualUserOpFeePerGas;
    }
}

contract MockPaymasterDefaultPostOp is ERC4337Paymaster {
    constructor(IEntryPoint entryPoint_, address initialOwner) ERC4337Paymaster(entryPoint_, initialOwner) {}

    function _validatePaymasterUserOp(PackedUserOperation calldata, bytes32, uint256)
        internal
        pure
        override
        returns (bytes memory, uint256)
    {
        return ("", ERC4337Utils.SIG_VALIDATION_SUCCESS);
    }
}

contract MockPaymasterUpgradeable is ERC4337PaymasterUpgradeable {
    uint256 public postOpCount;
    PostOpMode public lastMode;

    function initialize(IEntryPoint entryPoint_, address initialOwner) external initializer {
        __ERC4337Paymaster_init(entryPoint_, initialOwner);
    }

    function _validatePaymasterUserOp(PackedUserOperation calldata, bytes32, uint256)
        internal
        pure
        override
        returns (bytes memory, uint256)
    {
        return (hex"01", ERC4337Utils.SIG_VALIDATION_SUCCESS);
    }

    function _postOp(PostOpMode mode, bytes calldata, uint256, uint256) internal override {
        postOpCount++;
        lastMode = mode;
    }
}

contract UtilsHarness {
    function verificationGasLimit(PackedUserOperation calldata userOp) external pure returns (uint128) {
        return ERC4337Utils.verificationGasLimit(userOp);
    }

    function callGasLimit(PackedUserOperation calldata userOp) external pure returns (uint128) {
        return ERC4337Utils.callGasLimit(userOp);
    }

    function maxPriorityFeePerGas(PackedUserOperation calldata userOp) external pure returns (uint128) {
        return ERC4337Utils.maxPriorityFeePerGas(userOp);
    }

    function maxFeePerGas(PackedUserOperation calldata userOp) external pure returns (uint128) {
        return ERC4337Utils.maxFeePerGas(userOp);
    }

    function parsePaymasterStatic(bytes calldata paymasterAndData)
        external
        pure
        returns (address, uint128, uint128, bytes calldata)
    {
        return ERC4337Utils.parsePaymasterStatic(paymasterAndData);
    }
}

contract ERC4337Test is Test {
    MockEntryPoint internal ep;
    MockTarget internal target;
    MockAccount internal account;
    MockPaymaster internal paymaster;
    UtilsHarness internal utils;

    uint256 internal signerPk = 0xA11CE;
    address internal signer;
    address internal pmOwner = makeAddr("pmOwner");
    address internal stranger = makeAddr("stranger");
    address payable internal beneficiary = payable(makeAddr("beneficiary"));

    function setUp() public {
        signer = vm.addr(signerPk);
        ep = new MockEntryPoint();
        target = new MockTarget();
        account = new MockAccount(ep, signer);
        paymaster = new MockPaymaster(ep, pmOwner);
        utils = new UtilsHarness();
        vm.deal(address(account), 10 ether);
        vm.deal(pmOwner, 10 ether);
    }

    function _emptyOp(address sender) internal pure returns (PackedUserOperation memory op) {
        op.sender = sender;
    }

    function _signOp(PackedUserOperation memory op) internal view returns (bytes memory) {
        bytes32 opHash = ep.getUserOpHash(op);
        bytes32 digest = MessageHashUtils.toEthSignedMessageHash(opHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerPk, digest);
        return abi.encodePacked(r, s, v);
    }

    // -------------------------------------------------------------------------
    // 1. Interface IDs, canonical constants, and ERC-7201 storage slots
    // -------------------------------------------------------------------------

    function test_interfaceIds_matchSpec() public pure {
        assertEq(type(IAccount).interfaceId, bytes4(0x19822f7c));
        assertEq(type(IAccountExecute).interfaceId, bytes4(0x8dd7712f));
        assertEq(type(IPaymaster).interfaceId, IPaymaster.validatePaymasterUserOp.selector ^ IPaymaster.postOp.selector);
        assertEq(
            type(IAggregator).interfaceId,
            IAggregator.validateSignatures.selector ^ IAggregator.validateUserOpSignature.selector
                ^ IAggregator.aggregateSignatures.selector
        );
        assertEq(
            type(INonceManager).interfaceId, INonceManager.getNonce.selector ^ INonceManager.incrementNonce.selector
        );
        assertEq(
            type(ISenderCreator).interfaceId,
            ISenderCreator.createSender.selector ^ ISenderCreator.initEip7702Sender.selector
        );
        assertEq(
            type(IEntryPoint).interfaceId ^ type(IStakeManager).interfaceId ^ type(INonceManager).interfaceId,
            bytes4(0x6930d3ee)
        );
    }

    function test_canonicalEntryPointConstants() public pure {
        assertEq(ERC4337Utils.ENTRYPOINT_V07, 0x0000000071727De22E5E9d8BAf0edAc6f37da032);
        assertEq(ERC4337Utils.ENTRYPOINT_V08, 0x4337084D9E255Ff0702461CF8895CE9E3b5Ff108);
        assertEq(ERC4337Utils.ENTRYPOINT_V09, 0x433709009B8330FDa32311DF1C2AFA402eD8D009);
    }

    function test_erc7201StorageSlots_matchFormula() public pure {
        bytes32 accSlot = keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC4337Account")) - 1))
            & ~bytes32(uint256(0xff));
        bytes32 pmSlot = keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC4337Paymaster")) - 1))
            & ~bytes32(uint256(0xff));

        assertEq(accSlot, 0x1269356c98970a986f814f0ddb7f864268665657407edc42a034451db6104b00);
        assertEq(pmSlot, 0x262d232477aca8b1978385419ed936fcda9b9d064a792c296312819c22f7a500);
    }

    // -------------------------------------------------------------------------
    // 2. ERC4337Utils packing & unpacking
    // -------------------------------------------------------------------------

    function test_packAndParseValidationData_bool() public pure {
        uint256 ok = ERC4337Utils.packValidationData(false, 2000, 1000);
        (address agg, uint48 until, uint48 after_) = ERC4337Utils.parseValidationData(ok);
        assertEq(agg, address(0));
        assertEq(until, 2000);
        assertEq(after_, 1000);

        uint256 bad = ERC4337Utils.packValidationData(true, 2000, 1000);
        (agg, until, after_) = ERC4337Utils.parseValidationData(bad);
        assertEq(agg, address(1));
        assertEq(until, 2000);
        assertEq(after_, 1000);
    }

    function test_packAndParseValidationData_aggregator() public pure {
        address aggregator = address(0xBEEF);
        uint256 packed = ERC4337Utils.packValidationData(aggregator, 5000, 100);
        (address agg, uint48 until, uint48 after_) = ERC4337Utils.parseValidationData(packed);
        assertEq(agg, aggregator);
        assertEq(until, 5000);
        assertEq(after_, 100);
    }

    function test_parseValidationData_zeroValidUntilNormalizesToMax() public pure {
        uint256 packed = ERC4337Utils.packValidationData(false, 0, 42);
        (address agg, uint48 until, uint48 after_) = ERC4337Utils.parseValidationData(packed);
        assertEq(agg, address(0));
        assertEq(until, type(uint48).max);
        assertEq(after_, 42);
    }

    function test_validationData_blockRangeFlagPreserved() public pure {
        uint48 startBlock = ERC4337Utils.VALIDITY_BLOCK_RANGE_FLAG | 100;
        uint48 endBlock = ERC4337Utils.VALIDITY_BLOCK_RANGE_FLAG | 200;
        uint256 packed = ERC4337Utils.packValidationData(false, endBlock, startBlock);
        (, uint48 until, uint48 after_) = ERC4337Utils.parseValidationData(packed);
        assertEq(until, endBlock);
        assertEq(after_, startBlock);
    }

    function testFuzz_packAndParseValidationData(address aggregator, uint48 validUntil, uint48 validAfter) public pure {
        uint256 packed = ERC4337Utils.packValidationData(aggregator, validUntil, validAfter);
        (address agg, uint48 until, uint48 after_) = ERC4337Utils.parseValidationData(packed);
        assertEq(agg, aggregator);
        assertEq(until, validUntil == 0 ? type(uint48).max : validUntil);
        assertEq(after_, validAfter);
    }

    function test_intersectTimeRange_narrowsWindowAndPreservesAggregator() public pure {
        address customAgg = address(0x1234);
        uint256 accData = ERC4337Utils.packValidationData(customAgg, 500, 100);
        uint256 pmData = ERC4337Utils.packValidationData(false, 400, 200);
        uint256 combined = ERC4337Utils.intersectTimeRange(accData, pmData);

        (address agg, uint48 until, uint48 after_) = ERC4337Utils.parseValidationData(combined);
        assertEq(agg, customAgg);
        assertEq(until, 400);
        assertEq(after_, 200);
    }

    function test_intersectTimeRange_propagatesSigFailureFromEitherSide() public pure {
        uint256 accFail = ERC4337Utils.packValidationData(true, 500, 100);
        uint256 pmOk = ERC4337Utils.packValidationData(false, 600, 50);
        (address agg1,,) = ERC4337Utils.parseValidationData(ERC4337Utils.intersectTimeRange(accFail, pmOk));
        assertEq(agg1, address(1));

        uint256 accOk = ERC4337Utils.packValidationData(address(0x9999), 500, 100);
        uint256 pmFail = ERC4337Utils.packValidationData(true, 600, 50);
        (address agg2,,) = ERC4337Utils.parseValidationData(ERC4337Utils.intersectTimeRange(accOk, pmFail));
        assertEq(agg2, address(1));
    }

    function testFuzz_intersectTimeRange(uint48 aUntil, uint48 aAfter, uint48 pUntil, uint48 pAfter) public pure {
        uint256 combined = ERC4337Utils.intersectTimeRange(
            ERC4337Utils.packValidationData(false, aUntil, aAfter),
            ERC4337Utils.packValidationData(false, pUntil, pAfter)
        );
        (address agg, uint48 until, uint48 after_) = ERC4337Utils.parseValidationData(combined);
        assertEq(agg, address(0));
        uint48 normA = aUntil == 0 ? type(uint48).max : aUntil;
        uint48 normP = pUntil == 0 ? type(uint48).max : pUntil;
        assertEq(until, normA < normP ? normA : normP);
        assertEq(after_, aAfter > pAfter ? aAfter : pAfter);
    }

    function testFuzz_gasLimitsAndFeesUnpacking(uint128 vgl, uint128 cgl, uint128 mpfpg, uint128 mfpg) public view {
        PackedUserOperation memory op;
        op.accountGasLimits = bytes32((uint256(vgl) << 128) | uint256(cgl));
        op.gasFees = bytes32((uint256(mpfpg) << 128) | uint256(mfpg));

        assertEq(utils.verificationGasLimit(op), vgl);
        assertEq(utils.callGasLimit(op), cgl);
        assertEq(utils.maxPriorityFeePerGas(op), mpfpg);
        assertEq(utils.maxFeePerGas(op), mfpg);
    }

    function test_parsePaymasterStatic_validAndShort() public view {
        (address pm0, uint128 v0, uint128 p0, bytes memory d0) = utils.parsePaymasterStatic(hex"1234");
        assertEq(pm0, address(0));
        assertEq(v0, 0);
        assertEq(p0, 0);
        assertEq(d0.length, 0);

        bytes memory raw = abi.encodePacked(address(paymaster), uint128(100_000), uint128(50_000), hex"deadbeef");
        (address pm1, uint128 v1, uint128 p1, bytes memory d1) = utils.parsePaymasterStatic(raw);
        assertEq(pm1, address(paymaster));
        assertEq(v1, 100_000);
        assertEq(p1, 50_000);
        assertEq(d1, hex"deadbeef");
    }

    function testFuzz_parsePaymasterStatic(address pm, uint128 vgl, uint128 pgl, bytes calldata data) public view {
        bytes memory raw = abi.encodePacked(pm, vgl, pgl, data);
        (address outPm, uint128 outV, uint128 outP, bytes memory outData) = utils.parsePaymasterStatic(raw);
        assertEq(outPm, pm);
        assertEq(outV, vgl);
        assertEq(outP, pgl);
        assertEq(outData, data);
    }

    // -------------------------------------------------------------------------
    // 3. ERC4337Account (non-upgradeable)
    // -------------------------------------------------------------------------

    function test_account_constructorRevertsZeroEntryPoint() public {
        vm.expectRevert(ERC4337Account.ERC4337ZeroEntryPoint.selector);
        new MockAccount(IEntryPoint(address(0)), signer);
    }

    function test_account_entryPointAndReceiveEth() public {
        assertEq(address(account.entryPoint()), address(ep));
        uint256 beforeBal = address(account).balance;
        vm.deal(stranger, 1 ether);
        vm.prank(stranger);
        (bool ok,) = address(account).call{value: 0.5 ether}("");
        assertTrue(ok);
        assertEq(address(account).balance, beforeBal + 0.5 ether);
    }

    function test_account_getNonceAndDepositForwarding() public {
        assertEq(account.getNonce(), 0);
        assertEq(account.getNonce(7), uint256(7) << 64);

        account.addDeposit{value: 1 ether}();
        assertEq(account.getDeposit(), 1 ether);
        assertEq(ep.balanceOf(address(account)), 1 ether);
    }

    function test_account_validateUserOp_onlyEntryPoint() public {
        PackedUserOperation memory op = _emptyOp(address(account));
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ERC4337Account.ERC4337UnauthorizedCaller.selector, stranger));
        account.validateUserOp(op, bytes32(0), 0);
    }

    function test_account_validateUserOp_validSignatureReturnsSuccess() public {
        PackedUserOperation memory op = _emptyOp(address(account));
        op.signature = _signOp(op);
        bytes32 opHash = ep.getUserOpHash(op);

        vm.prank(address(ep));
        uint256 vd = account.validateUserOp(op, opHash, 0);
        assertEq(vd, ERC4337Utils.SIG_VALIDATION_SUCCESS);
    }

    function test_account_validateUserOp_invalidSignatureReturnsFailedWithoutRevert() public {
        PackedUserOperation memory op = _emptyOp(address(account));
        op.signature = hex"deadbeef";
        bytes32 opHash = ep.getUserOpHash(op);

        vm.prank(address(ep));
        uint256 vd = account.validateUserOp(op, opHash, 0);
        assertEq(vd, ERC4337Utils.SIG_VALIDATION_FAILED);
    }

    function test_account_validateUserOp_returnsCustomTimeRange() public {
        account.setValidityWindow(5000, 1000);
        PackedUserOperation memory op = _emptyOp(address(account));
        op.signature = _signOp(op);
        bytes32 opHash = ep.getUserOpHash(op);

        vm.prank(address(ep));
        uint256 vd = account.validateUserOp(op, opHash, 0);
        (address agg, uint48 until, uint48 after_) = ERC4337Utils.parseValidationData(vd);
        assertEq(agg, address(0));
        assertEq(until, 5000);
        assertEq(after_, 1000);
    }

    function test_account_validateUserOp_paysMissingFundsToEntryPoint() public {
        PackedUserOperation memory op = _emptyOp(address(account));
        op.signature = _signOp(op);
        bytes32 opHash = ep.getUserOpHash(op);

        uint256 epBefore = address(ep).balance;
        vm.prank(address(ep));
        account.validateUserOp(op, opHash, 0.25 ether);
        assertEq(address(ep).balance, epBefore + 0.25 ether);
    }

    function test_account_validateUserOp_ignoresPrefundFailureWhenUnderfunded() public {
        MockAccount broke = new MockAccount(ep, signer);
        PackedUserOperation memory op = _emptyOp(address(broke));
        op.signature = _signOp(op);
        bytes32 opHash = ep.getUserOpHash(op);

        vm.prank(address(ep));
        uint256 vd = broke.validateUserOp(op, opHash, 1 ether);
        assertEq(vd, ERC4337Utils.SIG_VALIDATION_SUCCESS);
    }

    function testFuzz_account_validateUserOp_prefund(uint96 prefund) public {
        vm.deal(address(account), uint256(prefund) + 1 ether);
        PackedUserOperation memory op = _emptyOp(address(account));
        op.signature = _signOp(op);
        bytes32 opHash = ep.getUserOpHash(op);

        uint256 epBefore = address(ep).balance;
        vm.prank(address(ep));
        uint256 vd = account.validateUserOp(op, opHash, prefund);
        assertEq(vd, ERC4337Utils.SIG_VALIDATION_SUCCESS);
        assertEq(address(ep).balance, epBefore + prefund);
    }

    function testFuzz_account_validateUserOp_arbitrarySignatureDoesNotRevert(bytes calldata sig) public {
        PackedUserOperation memory op = _emptyOp(address(account));
        op.signature = sig;
        bytes32 opHash = ep.getUserOpHash(op);

        vm.prank(address(ep));
        uint256 vd = account.validateUserOp(op, opHash, 0);
        assertTrue(vd == ERC4337Utils.SIG_VALIDATION_SUCCESS || vd == ERC4337Utils.SIG_VALIDATION_FAILED);
    }

    function test_account_execute_onlyEntryPointOrSelf() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ERC4337Account.ERC4337UnauthorizedCaller.selector, stranger));
        account.execute(address(target), 0, abi.encodeCall(MockTarget.setValue, (1)));
    }

    function test_account_execute_forwardsCallAndValueAndReturnsData() public {
        vm.prank(address(ep));
        bytes memory ret = account.execute(address(target), 0.1 ether, abi.encodeCall(MockTarget.setValue, (21)));
        assertEq(abi.decode(ret, (uint256)), 42);
        assertEq(target.value(), 21);
        assertEq(target.receivedEth(), 0.1 ether);
    }

    function test_account_execute_selfCallAllowed() public {
        vm.prank(address(account));
        bytes memory ret = account.execute(address(target), 0, abi.encodeCall(MockTarget.setValue, (7)));
        assertEq(abi.decode(ret, (uint256)), 14);
        assertEq(target.value(), 7);
    }

    function test_account_execute_bubblesRevertReasonAndHandlesSilentRevert() public {
        vm.prank(address(ep));
        vm.expectRevert(abi.encodeWithSelector(MockTarget.CustomTargetError.selector, 777));
        account.execute(address(target), 0, abi.encodeCall(MockTarget.failWithReason, (777)));

        vm.prank(address(ep));
        vm.expectRevert(abi.encodeWithSelector(ERC4337Account.ERC4337ExecuteFailed.selector, bytes("")));
        account.execute(address(target), 0, abi.encodeCall(MockTarget.failSilent, ()));
    }

    function test_account_executeBatch_executesAllAndRejectsLengthMismatch() public {
        address[] memory targets = new address[](2);
        uint256[] memory values = new uint256[](2);
        bytes[] memory datas = new bytes[](2);
        targets[0] = address(target);
        targets[1] = address(target);
        values[0] = 0.05 ether;
        values[1] = 0.15 ether;
        datas[0] = abi.encodeCall(MockTarget.setValue, (3));
        datas[1] = abi.encodeCall(MockTarget.setValue, (9));

        vm.prank(address(ep));
        bytes[] memory results = account.executeBatch(targets, values, datas);
        assertEq(abi.decode(results[0], (uint256)), 6);
        assertEq(abi.decode(results[1], (uint256)), 18);
        assertEq(target.value(), 9);
        assertEq(target.receivedEth(), 0.2 ether);

        uint256[] memory badValues = new uint256[](1);
        vm.prank(address(ep));
        vm.expectRevert(ERC4337Account.ERC4337BatchLengthMismatch.selector);
        account.executeBatch(targets, badValues, datas);
    }

    function test_account_executeUserOp_defaultRevertsMustOverrideAndRejectsUnauthorized() public {
        PackedUserOperation memory op = _emptyOp(address(account));

        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ERC4337Account.ERC4337UnauthorizedCaller.selector, stranger));
        account.executeUserOp(op, bytes32(0));

        vm.prank(address(ep));
        vm.expectRevert(ERC4337Account.ERC4337MustOverride.selector);
        account.executeUserOp(op, bytes32(0));
    }

    function test_account_executeUserOp_overrideExecutesFromEntryPoint() public {
        MockAccountWithExecuteUserOp execAcc = new MockAccountWithExecuteUserOp(ep, signer);
        PackedUserOperation memory op = _emptyOp(address(execAcc));
        op.callData = abi.encodePacked(
            IAccountExecute.executeUserOp.selector,
            abi.encode(address(target), uint256(0), abi.encodeCall(MockTarget.setValue, (55)))
        );
        bytes32 opHash = ep.getUserOpHash(op);

        vm.prank(address(ep));
        execAcc.executeUserOp(op, opHash);
        assertEq(target.value(), 55);
        assertEq(execAcc.lastExecutedHash(), opHash);
    }

    // -------------------------------------------------------------------------
    // 4. ERC4337Paymaster (non-upgradeable)
    // -------------------------------------------------------------------------

    function test_paymaster_constructorRevertsZeroEntryPointOrZeroOwner() public {
        vm.expectRevert(ERC4337Paymaster.ERC4337ZeroEntryPoint.selector);
        new MockPaymaster(IEntryPoint(address(0)), pmOwner);

        vm.expectRevert(ERC4337Paymaster.ERC4337ZeroOwner.selector);
        new MockPaymaster(ep, address(0));
    }

    function test_paymaster_ownershipTransferAndZeroGuard() public {
        assertEq(paymaster.owner(), pmOwner);

        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ERC4337Paymaster.ERC4337UnauthorizedCaller.selector, stranger));
        paymaster.transferOwnership(stranger);

        vm.prank(pmOwner);
        vm.expectRevert(ERC4337Paymaster.ERC4337ZeroOwner.selector);
        paymaster.transferOwnership(address(0));

        address newOwner = makeAddr("newOwner");
        vm.prank(pmOwner);
        paymaster.transferOwnership(newOwner);
        assertEq(paymaster.owner(), newOwner);
    }

    function test_paymaster_validatePaymasterUserOp_onlyEntryPoint() public {
        PackedUserOperation memory op = _emptyOp(address(account));
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ERC4337Paymaster.ERC4337UnauthorizedCaller.selector, stranger));
        paymaster.validatePaymasterUserOp(op, bytes32(0), 1e15);
    }

    function test_paymaster_validatePaymasterUserOp_sponsorsAndRejects() public {
        PackedUserOperation memory op = _emptyOp(address(account));

        vm.prank(address(ep));
        (bytes memory ctx, uint256 vd) = paymaster.validatePaymasterUserOp(op, bytes32(0), 1e15);
        assertEq(ctx, hex"c0ffee");
        assertEq(vd, ERC4337Utils.SIG_VALIDATION_SUCCESS);

        paymaster.setSponsorConfig(false, "");
        vm.prank(address(ep));
        (ctx, vd) = paymaster.validatePaymasterUserOp(op, bytes32(0), 1e15);
        assertEq(ctx.length, 0);
        assertEq(vd, ERC4337Utils.SIG_VALIDATION_FAILED);
    }

    function test_paymaster_postOp_onlyEntryPoint() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ERC4337Paymaster.ERC4337UnauthorizedCaller.selector, stranger));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, hex"01", 100, 1);
    }

    function test_paymaster_postOp_acceptsOpSucceededAndOpReverted() public {
        vm.prank(address(ep));
        paymaster.postOp(IPaymaster.PostOpMode.opSucceeded, hex"aa", 1000, 2 gwei);
        assertEq(paymaster.postOpCount(), 1);
        assertEq(uint8(paymaster.lastMode()), uint8(IPaymaster.PostOpMode.opSucceeded));
        assertEq(paymaster.lastContext(), hex"aa");
        assertEq(paymaster.lastActualGasCost(), 1000);
        assertEq(paymaster.lastFeePerGas(), 2 gwei);

        vm.prank(address(ep));
        paymaster.postOp(IPaymaster.PostOpMode.opReverted, hex"bb", 2000, 3 gwei);
        assertEq(paymaster.postOpCount(), 2);
        assertEq(uint8(paymaster.lastMode()), uint8(IPaymaster.PostOpMode.opReverted));
    }

    function test_paymaster_postOp_revertsOnPostOpRevertedMode() public {
        vm.prank(address(ep));
        vm.expectRevert(
            abi.encodeWithSelector(
                ERC4337Paymaster.ERC4337UnexpectedPostOpMode.selector, IPaymaster.PostOpMode.postOpReverted
            )
        );
        paymaster.postOp(IPaymaster.PostOpMode.postOpReverted, hex"aa", 1000, 1 gwei);
    }

    function test_paymaster_postOp_defaultNoOpDoesNotRevert() public {
        MockPaymasterDefaultPostOp bare = new MockPaymasterDefaultPostOp(ep, pmOwner);
        vm.prank(address(ep));
        bare.postOp(IPaymaster.PostOpMode.opSucceeded, hex"01", 100, 1);
    }

    function test_paymaster_depositAndWithdrawTo_ownerOnlyAndZeroGuard() public {
        paymaster.deposit{value: 2 ether}();
        assertEq(paymaster.getDeposit(), 2 ether);

        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ERC4337Paymaster.ERC4337UnauthorizedCaller.selector, stranger));
        paymaster.withdrawTo(beneficiary, 1 ether);

        vm.prank(pmOwner);
        vm.expectRevert(ERC4337Paymaster.ERC4337ZeroAddress.selector);
        paymaster.withdrawTo(payable(address(0)), 1 ether);

        uint256 beforeBal = beneficiary.balance;
        vm.prank(pmOwner);
        paymaster.withdrawTo(beneficiary, 1.5 ether);
        assertEq(beneficiary.balance, beforeBal + 1.5 ether);
        assertEq(paymaster.getDeposit(), 0.5 ether);
    }

    function test_paymaster_stakeLifecycle_ownerOnlyAndZeroGuard() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ERC4337Paymaster.ERC4337UnauthorizedCaller.selector, stranger));
        paymaster.addStake(86_400);

        vm.prank(pmOwner);
        paymaster.addStake{value: 1 ether}(86_400);
        IStakeManager.DepositInfo memory info = ep.getDepositInfo(address(paymaster));
        assertTrue(info.staked);
        assertEq(info.stake, 1 ether);

        vm.prank(pmOwner);
        paymaster.unlockStake();

        vm.warp(block.timestamp + 86_400);

        vm.prank(pmOwner);
        vm.expectRevert(ERC4337Paymaster.ERC4337ZeroAddress.selector);
        paymaster.withdrawStake(payable(address(0)));

        uint256 beforeBal = beneficiary.balance;
        vm.prank(pmOwner);
        paymaster.withdrawStake(beneficiary);
        assertEq(beneficiary.balance, beforeBal + 1 ether);
    }

    function testFuzz_paymaster_postOp_validModes(
        bool opReverted,
        bytes calldata ctx,
        uint256 gasCost,
        uint256 feePerGas
    ) public {
        IPaymaster.PostOpMode mode = opReverted ? IPaymaster.PostOpMode.opReverted : IPaymaster.PostOpMode.opSucceeded;
        vm.prank(address(ep));
        paymaster.postOp(mode, ctx, gasCost, feePerGas);
        assertEq(uint8(paymaster.lastMode()), uint8(mode));
        assertEq(paymaster.lastContext(), ctx);
        assertEq(paymaster.lastActualGasCost(), gasCost);
        assertEq(paymaster.lastFeePerGas(), feePerGas);
    }

    // -------------------------------------------------------------------------
    // 5. MockEntryPoint end-to-end integration
    // -------------------------------------------------------------------------

    function test_integration_handleOps_executesAccountCallAndIncrementsNonce() public {
        PackedUserOperation memory op = _emptyOp(address(account));
        op.nonce = account.getNonce();
        op.callData = abi.encodeCall(
            ERC4337Account.execute, (address(target), 0.1 ether, abi.encodeCall(MockTarget.setValue, (100)))
        );
        op.signature = _signOp(op);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        ep.handleOps(ops, beneficiary);

        assertEq(target.value(), 100);
        assertEq(target.receivedEth(), 0.1 ether);
        assertEq(account.getNonce(), 1);
    }

    function test_integration_handleOps_rejectsBadSignatureAndSkipsExecution() public {
        PackedUserOperation memory op = _emptyOp(address(account));
        op.callData =
            abi.encodeCall(ERC4337Account.execute, (address(target), 0, abi.encodeCall(MockTarget.setValue, (999))));
        op.signature = hex"1234";

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        vm.expectRevert(abi.encodeWithSelector(IEntryPoint.FailedOp.selector, 0, "AA24 signature error"));
        ep.handleOps(ops, beneficiary);
        assertEq(target.value(), 0);
    }

    function test_integration_handleOps_paymasterSponsorsAndCallsPostOp() public {
        PackedUserOperation memory op = _emptyOp(address(account));
        op.callData =
            abi.encodeCall(ERC4337Account.execute, (address(target), 0, abi.encodeCall(MockTarget.setValue, (77))));
        op.paymasterAndData = abi.encodePacked(address(paymaster), uint128(100_000), uint128(50_000));
        op.signature = _signOp(op);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        ep.handleOps(ops, beneficiary);

        assertEq(target.value(), 77);
        assertEq(paymaster.postOpCount(), 1);
        assertEq(uint8(paymaster.lastMode()), uint8(IPaymaster.PostOpMode.opSucceeded));
    }

    function test_integration_handleOps_paymasterEmptyContextSkipsPostOp() public {
        paymaster.setSponsorConfig(true, "");
        PackedUserOperation memory op = _emptyOp(address(account));
        op.callData =
            abi.encodeCall(ERC4337Account.execute, (address(target), 0, abi.encodeCall(MockTarget.setValue, (88))));
        op.paymasterAndData = abi.encodePacked(address(paymaster), uint128(100_000), uint128(50_000));
        op.signature = _signOp(op);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        ep.handleOps(ops, beneficiary);

        assertEq(target.value(), 88);
        assertEq(paymaster.postOpCount(), 0);
    }

    function test_integration_handleOps_executeUserOpFlow() public {
        MockAccountWithExecuteUserOp execAcc = new MockAccountWithExecuteUserOp(ep, signer);
        PackedUserOperation memory op = _emptyOp(address(execAcc));
        op.callData = abi.encodePacked(
            IAccountExecute.executeUserOp.selector,
            abi.encode(address(target), uint256(0), abi.encodeCall(MockTarget.setValue, (33)))
        );
        op.signature = _signOp(op);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        ep.handleOps(ops, beneficiary);

        assertEq(target.value(), 33);
        assertEq(execAcc.lastExecutedHash(), ep.getUserOpHash(op));
    }

    // -------------------------------------------------------------------------
    // 6. Upgradeable lifecycle & ERC-7201 storage guards
    // -------------------------------------------------------------------------

    function test_accountUpgradeable_implementationDisablesInitializers() public {
        MockAccountUpgradeable impl = new MockAccountUpgradeable();
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize(ep, signer);
    }

    function test_accountUpgradeable_proxyInitAndReinitGuard() public {
        MockAccountUpgradeable impl = new MockAccountUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockAccountUpgradeable.initialize, (ep, signer)));
        MockAccountUpgradeable upg = MockAccountUpgradeable(payable(address(proxy)));

        assertEq(address(upg.entryPoint()), address(ep));
        assertEq(upg.signer(), signer);

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        upg.initialize(ep, signer);
    }

    function test_accountUpgradeable_revertsZeroEntryPoint() public {
        MockAccountUpgradeable impl = new MockAccountUpgradeable();
        vm.expectRevert(ERC4337AccountUpgradeable.ERC4337ZeroEntryPoint.selector);
        new ERC1967Proxy(
            address(impl), abi.encodeCall(MockAccountUpgradeable.initialize, (IEntryPoint(address(0)), signer))
        );
    }

    function test_accountUpgradeable_validateAndExecuteAndStorageSlot() public {
        MockAccountUpgradeable impl = new MockAccountUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockAccountUpgradeable.initialize, (ep, signer)));
        MockAccountUpgradeable upg = MockAccountUpgradeable(payable(address(proxy)));

        bytes32 storedEp = vm.load(address(upg), 0x1269356c98970a986f814f0ddb7f864268665657407edc42a034451db6104b00);
        assertEq(address(uint160(uint256(storedEp))), address(ep));

        PackedUserOperation memory op = _emptyOp(address(upg));
        op.callData = abi.encodeCall(
            ERC4337AccountUpgradeable.execute, (address(target), 0, abi.encodeCall(MockTarget.setValue, (123)))
        );
        op.signature = _signOp(op);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        ep.handleOps(ops, beneficiary);
        assertEq(target.value(), 123);
    }

    function test_paymasterUpgradeable_implementationDisablesInitializers() public {
        MockPaymasterUpgradeable impl = new MockPaymasterUpgradeable();
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize(ep, pmOwner);
    }

    function test_paymasterUpgradeable_proxyInitAndReinitGuard() public {
        MockPaymasterUpgradeable impl = new MockPaymasterUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockPaymasterUpgradeable.initialize, (ep, pmOwner)));
        MockPaymasterUpgradeable upg = MockPaymasterUpgradeable(address(proxy));

        assertEq(address(upg.entryPoint()), address(ep));
        assertEq(upg.owner(), pmOwner);

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        upg.initialize(ep, pmOwner);
    }

    function test_paymasterUpgradeable_revertsZeroEntryPointOrOwner() public {
        MockPaymasterUpgradeable impl = new MockPaymasterUpgradeable();

        vm.expectRevert(ERC4337PaymasterUpgradeable.ERC4337ZeroEntryPoint.selector);
        new ERC1967Proxy(
            address(impl), abi.encodeCall(MockPaymasterUpgradeable.initialize, (IEntryPoint(address(0)), pmOwner))
        );

        vm.expectRevert(ERC4337PaymasterUpgradeable.ERC4337ZeroOwner.selector);
        new ERC1967Proxy(address(impl), abi.encodeCall(MockPaymasterUpgradeable.initialize, (ep, address(0))));
    }

    function test_paymasterUpgradeable_validatePostOpDepositAndStorageSlot() public {
        MockPaymasterUpgradeable impl = new MockPaymasterUpgradeable();
        ERC1967Proxy proxy =
            new ERC1967Proxy(address(impl), abi.encodeCall(MockPaymasterUpgradeable.initialize, (ep, pmOwner)));
        MockPaymasterUpgradeable upg = MockPaymasterUpgradeable(address(proxy));

        bytes32 baseSlot = 0x262d232477aca8b1978385419ed936fcda9b9d064a792c296312819c22f7a500;
        assertEq(address(uint160(uint256(vm.load(address(upg), baseSlot)))), address(ep));
        assertEq(address(uint160(uint256(vm.load(address(upg), bytes32(uint256(baseSlot) + 1))))), pmOwner);

        upg.deposit{value: 1 ether}();
        assertEq(upg.getDeposit(), 1 ether);

        vm.prank(address(ep));
        upg.postOp(IPaymaster.PostOpMode.opSucceeded, hex"01", 500, 1 gwei);
        assertEq(upg.postOpCount(), 1);
    }
}
