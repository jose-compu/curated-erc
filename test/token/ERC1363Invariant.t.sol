// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {TestBase} from "forge-std/Base.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {MockERC1363, ValidReceiver} from "./ERC1363.t.sol";

contract ERC1363TransferHandler is TestBase, StdUtils {
    MockERC1363 internal immutable token;
    address[2] internal receivers;
    uint256[2] public expected;

    constructor(MockERC1363 token_, address[2] memory receivers_, uint256 startingBalance) {
        token = token_;
        receivers = receivers_;
        expected = [startingBalance, startingBalance];
    }

    function transfer(bool reverse, uint256 amountSeed) external {
        uint256 from = reverse ? 1 : 0;
        uint256 to = 1 - from;
        uint256 amount = bound(amountSeed, 0, expected[from]);

        vm.prank(receivers[from]);
        require(token.transferAndCall(receivers[to], amount), "transferAndCall returned false");
        expected[from] -= amount;
        expected[to] += amount;
    }
}

contract ERC1363InvariantTest is Test {
    MockERC1363 internal token;
    ERC1363TransferHandler internal handler;
    address[2] internal receivers;

    function setUp() public {
        token = new MockERC1363("Test1363", "T1363");
        receivers = [address(new ValidReceiver()), address(new ValidReceiver())];
        uint256 startingBalance = 1_000e18;
        token.mint(receivers[0], startingBalance);
        token.mint(receivers[1], startingBalance);
        handler = new ERC1363TransferHandler(token, receivers, startingBalance);
        targetContract(address(handler));
    }

    /// forge-config: default.invariant.fail-on-revert = true
    /// forge-config: ci.invariant.fail-on-revert = true
    function invariant_balancesMatchTransferHistory() public view {
        assertEq(token.balanceOf(receivers[0]), handler.expected(0));
        assertEq(token.balanceOf(receivers[1]), handler.expected(1));
        assertEq(token.totalSupply(), handler.expected(0) + handler.expected(1));
    }
}
