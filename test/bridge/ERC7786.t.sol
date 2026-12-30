// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC7786GatewaySource} from "../../src/bridge/ERC7786/IERC7786GatewaySource.sol";
import {IERC7786Recipient} from "../../src/bridge/ERC7786/IERC7786Recipient.sol";
import {ERC7786Recipient} from "../../src/bridge/ERC7786/ERC7786Recipient.sol";
import {ERC7786RecipientUpgradeable} from "../../src/bridge/ERC7786/ERC7786RecipientUpgradeable.sol";
import {ERC7930} from "../../src/utils/ERC7930.sol";

/// @dev Test-only mock ERC-7786 source/destination gateway (does not wrap a live bridge).
contract MockERC7786Gateway is IERC7786GatewaySource {
    bytes4 public constant ATTR_MIN_GAS_LIMIT = bytes4(keccak256("minGasLimit(uint256)"));

    error ValueNotSupported();
    error InvalidAttributeLength();
    error InvalidRecipientMagic(bytes4 returned);

    bool public allowValue;
    uint256 public nonce;
    mapping(bytes4 => bool) private _supportedAttributes;

    constructor(bool allowValue_) {
        allowValue = allowValue_;
        _supportedAttributes[ATTR_MIN_GAS_LIMIT] = true;
    }

    function setSupportedAttribute(bytes4 selector, bool supported) external {
        _supportedAttributes[selector] = supported;
    }

    function supportsAttribute(bytes4 selector) external view override returns (bool) {
        return _supportedAttributes[selector];
    }

    function sendMessage(bytes calldata recipient, bytes calldata payload, bytes[] calldata attributes)
        external
        payable
        override
        returns (bytes32 sendId)
    {
        if (msg.value > 0 && !allowValue) revert ValueNotSupported();

        // Reject non-canonical ERC-7930 recipient unless empty or zeroed (broadcast/unspecified per ERC-7786).
        if (!ERC7930.isZeroed(recipient)) {
            (uint16 chainType,,) = ERC7930.decodeV1(recipient);
            if (chainType == ERC7930.CHAIN_TYPE_EVM) {
                ERC7930.decodeEvmV1Flexible(recipient);
            }
        }

        for (uint256 i = 0; i < attributes.length; ++i) {
            if (attributes[i].length < 4) revert InvalidAttributeLength();
            bytes4 selector = bytes4(attributes[i][:4]);
            if (!_supportedAttributes[selector]) revert UnsupportedAttribute(selector);
        }

        sendId = keccak256(abi.encode(block.chainid, address(this), ++nonce));
        bytes memory sender = ERC7930.encodeEvmV1(block.chainid, msg.sender);

        emit MessageSent(sendId, sender, recipient, payload, msg.value, attributes);
    }

    /// @dev Simulate destination gateway delivery and enforce the ERC-7786 magic return check.
    function deliver(IERC7786Recipient target, bytes32 receiveId, bytes calldata sender, bytes calldata payload)
        external
        payable
    {
        bytes4 magic = target.receiveMessage{value: msg.value}(receiveId, sender, payload);
        if (magic != IERC7786Recipient.receiveMessage.selector) {
            revert InvalidRecipientMagic(magic);
        }
    }
}

/// @dev Test-only concrete non-upgradeable ERC-7786 recipient.
contract MockERC7786Recipient is ERC7786Recipient {
    mapping(address => bool) public trustedGateways;
    bytes32 public trustedRemoteSenderHash; // bytes32(0) means accept any remote sender from trusted gateway

    bytes32 public lastReceiveId;
    bytes public lastSender;
    bytes public lastPayload;
    uint256 public lastValue;
    uint256 public receivedCount;

    constructor(address gateway_, bytes memory trustedSender_) {
        trustedGateways[gateway_] = true;
        if (trustedSender_.length > 0) {
            trustedRemoteSenderHash = keccak256(trustedSender_);
        }
    }

    function addGateway(address gateway_) external {
        trustedGateways[gateway_] = true;
    }

    function _isAuthorizedGateway(address gateway, bytes calldata sender) internal view override returns (bool) {
        if (!trustedGateways[gateway]) return false;
        if (trustedRemoteSenderHash != bytes32(0) && keccak256(sender) != trustedRemoteSenderHash) {
            return false;
        }
        return true;
    }

    function _processMessage(address, bytes32 receiveId, bytes calldata sender, bytes calldata payload)
        internal
        override
    {
        lastReceiveId = receiveId;
        lastSender = sender;
        lastPayload = payload;
        lastValue = msg.value;
        ++receivedCount;
    }
}

/// @dev Test-only concrete upgradeable ERC-7786 recipient (ERC-7201 + UUPS).
contract MockERC7786RecipientUpgradeable is ERC7786RecipientUpgradeable, UUPSUpgradeable {
    address public admin;
    address public trustedGateway;
    uint256 public receivedCount;
    bytes public lastPayload;

    function initialize(address admin_, address gateway_) external initializer {
        __ERC7786Recipient_init();
        admin = admin_;
        trustedGateway = gateway_;
    }

    function _authorizeUpgrade(address) internal view override {
        require(msg.sender == admin, "not admin");
    }

    function _isAuthorizedGateway(address gateway, bytes calldata) internal view override returns (bool) {
        return gateway == trustedGateway;
    }

    function _processMessage(address, bytes32, bytes calldata, bytes calldata payload) internal override {
        lastPayload = payload;
        ++receivedCount;
    }
}

contract MockERC7786RecipientUpgradeableV2 is MockERC7786RecipientUpgradeable {
    function version() external pure returns (uint256) {
        return 2;
    }
}

/// @dev Recipient returning wrong magic value to verify gateway rejection.
contract BadMagicRecipient is IERC7786Recipient {
    function receiveMessage(bytes32, bytes calldata, bytes calldata) external payable override returns (bytes4) {
        return 0xdeadbeef;
    }
}

/// @dev Recipient that attempts to re-enter receiveMessage with the same receiveId inside _processMessage.
contract ReenteringRecipient is ERC7786Recipient {
    address public immutable GATEWAY;
    bool public attemptedReentry;

    constructor(address gateway_) {
        GATEWAY = gateway_;
    }

    function _isAuthorizedGateway(address gateway, bytes calldata) internal view override returns (bool) {
        return gateway == GATEWAY;
    }

    function _processMessage(address, bytes32 receiveId, bytes calldata sender, bytes calldata payload)
        internal
        override
    {
        if (!attemptedReentry) {
            attemptedReentry = true;
            // Re-enter via the trusted gateway (msg.sender == GATEWAY) with the same receiveId.
            MockReenteringGateway(GATEWAY).reenter(this, receiveId, sender, payload);
        }
    }
}

contract MockReenteringGateway {
    function deliver(IERC7786Recipient target, bytes32 receiveId, bytes calldata sender, bytes calldata payload)
        external
    {
        target.receiveMessage(receiveId, sender, payload);
    }

    function reenter(IERC7786Recipient target, bytes32 receiveId, bytes calldata sender, bytes calldata payload)
        external
    {
        target.receiveMessage(receiveId, sender, payload);
    }
}

contract ERC7786Test is Test {
    bytes32 internal constant ERC7201_SLOT = 0xdc9af1c1511f7f016b1891684025d75672464a11a0bc7a29d5f8a85913fa6b00;

    MockERC7786Gateway internal gateway;
    MockERC7786Gateway internal gateway2;
    MockERC7786Gateway internal noValueGateway;
    MockERC7786Recipient internal recipient;
    MockERC7786RecipientUpgradeable internal proxyRecipient;
    MockERC7786RecipientUpgradeable internal impl;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal attacker = makeAddr("attacker");

    bytes internal remoteSender;
    bytes internal remoteRecipient;

    function setUp() public {
        gateway = new MockERC7786Gateway(true);
        gateway2 = new MockERC7786Gateway(true);
        noValueGateway = new MockERC7786Gateway(false);

        remoteSender = ERC7930.encodeEvmV1(1, alice);
        remoteRecipient = ERC7930.encodeEvmV1(42161, bob);

        recipient = new MockERC7786Recipient(address(gateway), remoteSender);

        impl = new MockERC7786RecipientUpgradeable();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(impl), abi.encodeCall(MockERC7786RecipientUpgradeable.initialize, (address(this), address(gateway)))
        );
        proxyRecipient = MockERC7786RecipientUpgradeable(address(proxy));
    }

    // --- Interface IDs & ERC-165 ---

    function test_InterfaceIdsAndMagicValue() public view {
        assertEq(IERC7786Recipient.receiveMessage.selector, bytes4(0x2432ef26));
        assertEq(type(IERC7786Recipient).interfaceId, bytes4(0x2432ef26));
        assertEq(type(IERC7786GatewaySource).interfaceId, bytes4(0x11967553));
    }

    function test_ERC165SupportsInterface() public view {
        assertTrue(recipient.supportsInterface(type(IERC7786Recipient).interfaceId));
        assertTrue(recipient.supportsInterface(type(IERC165).interfaceId));
        assertFalse(recipient.supportsInterface(bytes4(0xffffffff)));
        assertFalse(recipient.supportsInterface(bytes4(0x12345678)));

        assertTrue(proxyRecipient.supportsInterface(type(IERC7786Recipient).interfaceId));
        assertTrue(proxyRecipient.supportsInterface(type(IERC165).interfaceId));
        assertFalse(proxyRecipient.supportsInterface(bytes4(0xffffffff)));
    }

    // --- Source Gateway sendMessage ---

    function test_SendMessage_EmptyAttributesEmitsEvent() public {
        bytes[] memory attrs = new bytes[](0);
        bytes memory payload = hex"deadbeef";
        bytes memory expectedSender = ERC7930.encodeEvmV1(block.chainid, alice);
        bytes32 expectedSendId = keccak256(abi.encode(block.chainid, address(gateway), uint256(1)));

        vm.expectEmit(true, false, false, true, address(gateway));
        emit IERC7786GatewaySource.MessageSent(expectedSendId, expectedSender, remoteRecipient, payload, 0, attrs);

        vm.prank(alice);
        bytes32 sendId = gateway.sendMessage(remoteRecipient, payload, attrs);
        assertEq(sendId, expectedSendId);
    }

    function test_SendMessage_SupportedAttributeAndValue() public {
        assertTrue(gateway.supportsAttribute(gateway.ATTR_MIN_GAS_LIMIT()));
        assertFalse(gateway.supportsAttribute(bytes4(0x12345678)));

        bytes[] memory attrs = new bytes[](1);
        attrs[0] = abi.encodeWithSignature("minGasLimit(uint256)", 200_000);
        bytes memory payload = abi.encode("hello");

        vm.deal(alice, 1 ether);
        vm.prank(alice);
        bytes32 sendId = gateway.sendMessage{value: 0.25 ether}(remoteRecipient, payload, attrs);
        assertTrue(sendId != bytes32(0));
        assertEq(address(gateway).balance, 0.25 ether);
    }

    function test_SendMessage_BroadcastEmptyOrZeroedRecipient() public {
        bytes[] memory attrs = new bytes[](0);
        vm.startPrank(alice);
        bytes32 id1 = gateway.sendMessage("", hex"01", attrs);
        bytes32 id2 = gateway.sendMessage(hex"000000000000", hex"02", attrs);
        vm.stopPrank();
        assertTrue(id1 != bytes32(0) && id2 != bytes32(0) && id1 != id2);
    }

    function test_SendMessage_RevertWhen_UnsupportedAttribute() public {
        bytes4 badSelector = bytes4(keccak256("unknownAttr(uint256)"));
        bytes[] memory attrs = new bytes[](1);
        attrs[0] = abi.encodeWithSelector(badSelector, uint256(42));

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IERC7786GatewaySource.UnsupportedAttribute.selector, badSelector));
        gateway.sendMessage(remoteRecipient, hex"01", attrs);
    }

    function test_SendMessage_RevertWhen_ValueNotSupported() public {
        bytes[] memory attrs = new bytes[](0);
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        vm.expectRevert(MockERC7786Gateway.ValueNotSupported.selector);
        noValueGateway.sendMessage{value: 1 wei}(remoteRecipient, hex"01", attrs);
    }

    function test_SendMessage_RevertWhen_NonCanonicalRecipient() public {
        bytes[] memory attrs = new bytes[](0);
        // Leading zero in EVM chainRef
        bytes memory badRecipient = abi.encodePacked(uint16(1), uint16(0), uint8(2), hex"0001", uint8(20), bob);
        vm.prank(alice);
        vm.expectRevert(ERC7930.ERC7930NonCanonicalChainReference.selector);
        gateway.sendMessage(badRecipient, hex"01", attrs);
    }

    // --- Recipient receiveMessage, Auth & Replay Protection ---

    function test_ReceiveMessage_SuccessAndMagicReturn() public {
        bytes32 receiveId = keccak256("msg-1");
        bytes memory payload = abi.encode("payload-1");

        vm.deal(address(this), 1 ether);
        gateway.deliver{value: 0.1 ether}(recipient, receiveId, remoteSender, payload);

        assertTrue(recipient.isMessageProcessed(address(gateway), receiveId));
        assertEq(recipient.lastReceiveId(), receiveId);
        assertEq(recipient.lastSender(), remoteSender);
        assertEq(recipient.lastPayload(), payload);
        assertEq(recipient.lastValue(), 0.1 ether);
        assertEq(recipient.receivedCount(), 1);
    }

    function test_ReceiveMessage_RevertWhen_UntrustedGateway() public {
        bytes32 receiveId = keccak256("msg-untrusted");
        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(
                ERC7786Recipient.ERC7786RecipientUnauthorizedGateway.selector, attacker, remoteSender
            )
        );
        recipient.receiveMessage(receiveId, remoteSender, hex"aa");
    }

    function test_ReceiveMessage_RevertWhen_UntrustedRemoteSender() public {
        bytes32 receiveId = keccak256("msg-bad-sender");
        bytes memory wrongSender = ERC7930.encodeEvmV1(1, attacker);

        vm.expectRevert(
            abi.encodeWithSelector(
                ERC7786Recipient.ERC7786RecipientUnauthorizedGateway.selector, address(gateway), wrongSender
            )
        );
        gateway.deliver(recipient, receiveId, wrongSender, hex"aa");
    }

    function test_ReceiveMessage_RevertWhen_DuplicateDelivery() public {
        bytes32 receiveId = keccak256("msg-dup");
        gateway.deliver(recipient, receiveId, remoteSender, hex"01");

        vm.expectRevert(
            abi.encodeWithSelector(
                ERC7786Recipient.ERC7786RecipientAlreadyProcessed.selector, address(gateway), receiveId
            )
        );
        gateway.deliver(recipient, receiveId, remoteSender, hex"01");
    }

    function test_ReceiveMessage_RevertWhen_EmptyReceiveId() public {
        vm.expectRevert(ERC7786Recipient.ERC7786RecipientInvalidReceiveId.selector);
        gateway.deliver(recipient, bytes32(0), remoteSender, hex"01");
    }

    function test_ReceiveMessage_SameReceiveIdAllowedAcrossDistinctGateways() public {
        recipient.addGateway(address(gateway2));
        bytes32 receiveId = keccak256("shared-id");

        gateway.deliver(recipient, receiveId, remoteSender, hex"01");
        gateway2.deliver(recipient, receiveId, remoteSender, hex"02");

        assertTrue(recipient.isMessageProcessed(address(gateway), receiveId));
        assertTrue(recipient.isMessageProcessed(address(gateway2), receiveId));
        assertEq(recipient.receivedCount(), 2);
    }

    function test_ReceiveMessage_ReentrancyReplayBlockedByCEI() public {
        MockReenteringGateway reenterGw = new MockReenteringGateway();
        ReenteringRecipient reenterRecipient = new ReenteringRecipient(address(reenterGw));
        bytes32 receiveId = keccak256("reenter-id");

        vm.expectRevert(
            abi.encodeWithSelector(
                ERC7786Recipient.ERC7786RecipientAlreadyProcessed.selector, address(reenterGw), receiveId
            )
        );
        reenterGw.deliver(reenterRecipient, receiveId, remoteSender, hex"cafe");
    }

    function test_GatewayRejectsWrongMagicReturn() public {
        BadMagicRecipient bad = new BadMagicRecipient();
        vm.expectRevert(abi.encodeWithSelector(MockERC7786Gateway.InvalidRecipientMagic.selector, bytes4(0xdeadbeef)));
        gateway.deliver(bad, keccak256("bad-magic"), remoteSender, hex"01");
    }

    // --- Upgradeable Lifecycle & ERC-7201 Slot Verification ---

    function test_Upgradeable_ImplementationDisabledInitializers() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize(address(this), address(gateway));
    }

    function test_Upgradeable_CannotReinitializeProxy() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        proxyRecipient.initialize(address(this), address(gateway));
    }

    function test_Upgradeable_ERC7201SlotPinnedAndVerified() public {
        bytes32 computed = keccak256(abi.encode(uint256(keccak256("curatedcontracts.storage.ERC7786Recipient")) - 1))
            & ~bytes32(uint256(0xff));
        assertEq(computed, ERC7201_SLOT);

        bytes32 receiveId = keccak256("proxy-msg-1");
        gateway.deliver(proxyRecipient, receiveId, remoteSender, hex"beef");
        assertTrue(proxyRecipient.isMessageProcessed(address(gateway), receiveId));

        // Mapping slot for processedMessages[gateway][receiveId] at offset 0 of ERC7201_SLOT
        bytes32 innerSlot = keccak256(abi.encode(address(gateway), ERC7201_SLOT));
        bytes32 entrySlot = keccak256(abi.encode(receiveId, innerSlot));
        assertEq(vm.load(address(proxyRecipient), entrySlot), bytes32(uint256(1)));
    }

    function test_Upgradeable_ReplayStatePersistsAcrossUpgrade() public {
        bytes32 receiveId = keccak256("pre-upgrade-msg");
        gateway.deliver(proxyRecipient, receiveId, remoteSender, hex"1122");
        assertEq(proxyRecipient.receivedCount(), 1);

        MockERC7786RecipientUpgradeableV2 implV2 = new MockERC7786RecipientUpgradeableV2();
        proxyRecipient.upgradeToAndCall(address(implV2), "");

        MockERC7786RecipientUpgradeableV2 v2 = MockERC7786RecipientUpgradeableV2(address(proxyRecipient));
        assertEq(v2.version(), 2);
        assertTrue(v2.isMessageProcessed(address(gateway), receiveId));

        // Replaying the pre-upgrade message MUST still revert after upgrade
        vm.expectRevert(
            abi.encodeWithSelector(
                ERC7786RecipientUpgradeable.ERC7786RecipientAlreadyProcessed.selector, address(gateway), receiveId
            )
        );
        gateway.deliver(v2, receiveId, remoteSender, hex"1122");

        // New message succeeds
        bytes32 receiveId2 = keccak256("post-upgrade-msg");
        gateway.deliver(v2, receiveId2, remoteSender, hex"3344");
        assertEq(v2.receivedCount(), 2);
        assertEq(v2.lastPayload(), hex"3344");
    }

    function test_Upgradeable_RejectsUntrustedGatewayAndEmptyReceiveId() public {
        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(
                ERC7786RecipientUpgradeable.ERC7786RecipientUnauthorizedGateway.selector, attacker, remoteSender
            )
        );
        proxyRecipient.receiveMessage(keccak256("x"), remoteSender, hex"01");

        vm.expectRevert(ERC7786RecipientUpgradeable.ERC7786RecipientInvalidReceiveId.selector);
        gateway.deliver(proxyRecipient, bytes32(0), remoteSender, hex"01");
    }

    // --- Fuzz Tests ---

    function testFuzz_ReceiveMessage(bytes32 receiveId, bytes calldata payload, uint96 value) public {
        vm.assume(receiveId != bytes32(0));
        vm.deal(address(this), value);
        gateway.deliver{value: value}(recipient, receiveId, remoteSender, payload);

        assertTrue(recipient.isMessageProcessed(address(gateway), receiveId));
        assertEq(recipient.lastReceiveId(), receiveId);
        assertEq(recipient.lastPayload(), payload);
        assertEq(recipient.lastValue(), value);

        vm.expectRevert(
            abi.encodeWithSelector(
                ERC7786Recipient.ERC7786RecipientAlreadyProcessed.selector, address(gateway), receiveId
            )
        );
        gateway.deliver(recipient, receiveId, remoteSender, payload);
    }

    function testFuzz_SendMessage(uint256 destChainId, address destAddr, bytes calldata payload) public {
        vm.assume(destChainId != 0);
        bytes memory dest = ERC7930.encodeEvmV1(destChainId, destAddr);
        bytes[] memory attrs = new bytes[](0);

        vm.prank(alice);
        bytes32 sendId = gateway.sendMessage(dest, payload, attrs);
        assertTrue(sendId != bytes32(0));
    }
}
