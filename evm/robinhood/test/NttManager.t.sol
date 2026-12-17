// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

import {IRateLimiter} from "ntt/src/interfaces/IRateLimiter.sol";
import {INttManager} from "ntt/src/interfaces/INttManager.sol";
import {Test} from "forge-std/Test.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {NttManager} from "ntt/src/NttManager/NttManager.sol";
import {IManagerBase} from "ntt/src/interfaces/IManagerBase.sol";
import {TransceiverStructs} from "ntt/src/libraries/TransceiverStructs.sol";
import {packTrimmedAmount} from "ntt/src/libraries/TrimmedAmount.sol";
import {DummyTransceiver} from "ntt/test/mocks/DummyTransceiver.sol";
import {RobinhoodCoin} from "../src/RobinhoodCoin.sol";

/// Exercise the pinned manager implementation behind its proxy. Only the message
/// transport is simulated. This cannot prove a real Guardian or Sui attestation.
contract NttManagerTest is Test {
    bytes32 constant PEER = bytes32(uint256(1));
    RobinhoodCoin coin;
    NttManager manager;
    DummyTransceiver transport;

    // NTT refunds the delivery fee when a user explicitly allows a queued return.
    receive() external payable {}

    function setUp() public {
        vm.chainId(4663);
        // This contract deploys the coin, implementation and then manager proxy.
        address proxy = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 2);
        coin = new RobinhoodCoin("Blast", "BLT", 9, keccak256("sui-type"), proxy);
        NttManager implementation = new NttManager(address(coin), IManagerBase.Mode.BURNING, 72, 1 days, false);
        manager = NttManager(address(new ERC1967Proxy(address(implementation), "")));
        assertEq(address(manager), proxy);
        manager.initialize();
        transport = DummyTransceiver(address(new ERC1967Proxy(address(new DummyTransceiver(proxy)), "")));
        transport.initialize();
        manager.setTransceiver(address(transport));
        manager.setPeer(21, PEER, 9, 5000);
        manager.setOutboundLimit(5000);
        transport.transferPauserCapability(address(coin));
        manager.transferPauserCapability(address(coin));
        manager.transferOwnership(address(coin));
        assertEq(transport.owner(), address(coin));
        assertEq(transport.pauser(), address(coin));
    }

    function inbound(uint64 units) private view returns (TransceiverStructs.NttManagerMessage memory) {
        bytes memory payload = TransceiverStructs.encodeNativeTokenTransfer(
            TransceiverStructs.NativeTokenTransfer(
                packTrimmedAmount(units, 8), keccak256("origin"), bytes32(uint256(uint160(address(this)))), 72, ""
            )
        );
        return TransceiverStructs.NttManagerMessage(bytes32(uint256(1)), keccak256("sender"), payload);
    }

    function testManagerMintsOnceAndBurnsOnlyApprovedBalance() public {
        TransceiverStructs.NttManagerMessage memory message = inbound(500);
        vm.prank(address(transport));
        manager.attestationReceived(21, PEER, message);
        assertEq(coin.balanceOf(address(this)), 5000);
        manager.executeMsg(21, PEER, message);
        assertEq(coin.totalSupply(), 5000);
        coin.approve(address(manager), 5000);
        manager.transfer(5000, 21, keccak256("recipient"));
        assertEq(coin.totalSupply(), 0);
        assertEq(coin.balanceOf(address(manager)), 0);
    }

    function testDustRevertsTheEntireBurn() public {
        TransceiverStructs.NttManagerMessage memory message = inbound(500);
        vm.prank(address(transport));
        manager.attestationReceived(21, PEER, message);
        coin.approve(address(manager), 5000);
        vm.expectRevert(abi.encodeWithSelector(INttManager.TransferAmountHasDust.selector, 4999, 9));
        manager.transfer(4999, 21, keccak256("recipient"));
        assertEq(coin.balanceOf(address(this)), 5000);
        assertEq(coin.totalSupply(), 5000);
        assertEq(coin.allowance(address(this), address(manager)), 5000);
        assertEq(manager.nextMessageSequence(), 0);
    }

    function testDelayedInboundAndCancelledReturnSettleOnlyOnce() public {
        TransceiverStructs.NttManagerMessage memory message = inbound(501);
        bytes32 digest = TransceiverStructs.nttManagerMessageDigest(21, message);
        vm.prank(address(transport));
        manager.attestationReceived(21, PEER, message);
        assertEq(coin.totalSupply(), 0);
        vm.expectRevert(
            abi.encodeWithSelector(IRateLimiter.InboundQueuedTransferStillQueued.selector, digest, block.timestamp)
        );
        manager.completeInboundQueuedTransfer(digest);
        vm.warp(block.timestamp + 1 days);
        manager.completeInboundQueuedTransfer(digest);
        assertEq(coin.totalSupply(), 5010);
        vm.expectRevert(abi.encodeWithSelector(IRateLimiter.InboundQueuedTransferNotFound.selector, digest));
        manager.completeInboundQueuedTransfer(digest);

        assertTrue(coin.approve(address(manager), 5010));
        vm.expectRevert(abi.encodeWithSelector(IRateLimiter.NotEnoughCapacity.selector, 5000, 5010));
        manager.transfer(5010, 21, PEER);
        assertEq(coin.totalSupply(), 5010);
        uint256 beforeQueue = address(this).balance;
        uint64 sequence = manager.transfer{value: 1}(5010, 21, PEER, PEER, true, hex"00");
        assertEq(address(this).balance, beforeQueue);
        assertEq(coin.totalSupply(), 0);
        address other = address(0xBEEF);
        vm.expectRevert(abi.encodeWithSelector(INttManager.CancellerNotSender.selector, other, address(this)));
        vm.prank(other);
        manager.cancelOutboundQueuedTransfer(sequence);
        manager.cancelOutboundQueuedTransfer(sequence);
        assertEq(coin.totalSupply(), 5010);
        assertEq(coin.balanceOf(address(this)), 5010);
        vm.expectRevert(abi.encodeWithSelector(IRateLimiter.OutboundQueuedTransferNotFound.selector, sequence));
        manager.cancelOutboundQueuedTransfer(sequence);
    }

    function testSealedDeployerCannotReplacePeer() public {
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this)));
        manager.setPeer(21, keccak256("other"), 9, 10000);
        assertEq(manager.getPeer(21).peerAddress, PEER);
    }
}
