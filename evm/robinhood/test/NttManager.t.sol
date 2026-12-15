// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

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

    function setUp() public virtual {
        vm.chainId(4663);
        // This contract deploys the coin, implementation and then manager proxy.
        address proxy = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 2);
        coin = new RobinhoodCoin("Pilot", "PILOT", 9, keccak256("sui-type"), proxy);
        NttManager implementation = new NttManager(address(coin), IManagerBase.Mode.BURNING, 72, 1 days, false);
        manager = NttManager(address(new ERC1967Proxy(address(implementation), "")));
        assertEq(address(manager), proxy);
        manager.initialize();
        transport = DummyTransceiver(address(new ERC1967Proxy(address(new DummyTransceiver(proxy)), "")));
        transport.initialize();
        manager.setTransceiver(address(transport));
        manager.setPeer(21, PEER, 9, 1_000_000_000_000);
        transport.transferPauserCapability(address(coin));
        manager.transferPauserCapability(address(coin));
        manager.transferOwnership(address(coin));
        assertEq(transport.owner(), address(coin));
        assertEq(transport.pauser(), address(coin));
    }

    function inbound() private view returns (TransceiverStructs.NttManagerMessage memory) {
        bytes memory payload = TransceiverStructs.encodeNativeTokenTransfer(
            TransceiverStructs.NativeTokenTransfer(
                packTrimmedAmount(500, 8), keccak256("origin"), bytes32(uint256(uint160(address(this)))), 72, ""
            )
        );
        return TransceiverStructs.NttManagerMessage(bytes32(uint256(1)), keccak256("sender"), payload);
    }

    function testManagerMintsOnceAndBurnsOnlyApprovedBalance() public {
        TransceiverStructs.NttManagerMessage memory message = inbound();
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

    function testSealedDeployerCannotReplacePeer() public {
        vm.expectRevert();
        manager.setPeer(21, keccak256("other"), 9, 10000);
        assertEq(manager.getPeer(21).peerAddress, PEER);
    }
}
