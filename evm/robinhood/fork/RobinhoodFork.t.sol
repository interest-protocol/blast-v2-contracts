// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {IWormhole} from "wormhole-solidity-sdk/interfaces/IWormhole.sol";
import {NttManager} from "ntt/src/NttManager/NttManager.sol";
import {WormholeTransceiver} from "ntt/src/Transceiver/WormholeTransceiver/WormholeTransceiver.sol";
import {IWormholeTransceiver} from "ntt/src/interfaces/IWormholeTransceiver.sol";
import {TransceiverStructs} from "ntt/src/libraries/TransceiverStructs.sol";
import {packTrimmedAmount} from "ntt/src/libraries/TrimmedAmount.sol";

import {Robinhood} from "../src/libraries/Robinhood.sol";
import {RobinhoodMarket} from "../src/RobinhoodMarket.sol";
import {IRobinhoodMarket} from "../src/interfaces/IRobinhoodMarket.sol";
import {PermanentPosition} from "../src/PermanentPosition.sol";
import {RobinhoodCoin} from "../src/RobinhoodCoin.sol";

interface Wrapped {
    function deposit() external payable;
    function approve(address, uint256) external returns (bool);
}

interface Positions {
    struct Mint {
        address a;
        address b;
        uint24 fee;
        int24 lower;
        int24 upper;
        uint256 x;
        uint256 y;
        uint256 minX;
        uint256 minY;
        address owner;
        uint256 deadline;
    }
    function createAndInitializePoolIfNecessary(address, address, uint24, uint160) external payable returns (address);
    function mint(Mint calldata) external returns (uint256, uint128, uint256, uint256);
    function getApproved(uint256) external view returns (address);
    function transferFrom(address, address, uint256) external;
    function ownerOf(uint256) external view returns (address);
}

interface Router {
    struct Input {
        address input;
        address output;
        uint24 fee;
        address to;
        uint256 amount;
        uint256 minimum;
        uint160 limit;
    }
    function exactInputSingle(Input calldata) external payable returns (uint256);
}

/// @dev Only the inbound Guardian verification result is simulated.
///      The outbound return publishes to the actual Core contract on the local fork.
contract RobinhoodFork is Test {
    IWormhole constant CORE = IWormhole(Robinhood.CORE);
    bytes32 constant PEER = keccak256("sui-manager");
    bytes32 constant EMITTER = keccak256("sui-emitter");
    bytes32 constant HASH = keccak256("synthetic VAA");
    RobinhoodMarket market;
    RobinhoodCoin coin;
    NttManager manager;
    WormholeTransceiver transport;
    Positions constant pm = Positions(0x73991a25C818Bf1f1128dEAaB1492D45638DE0D3);
    Router constant router = Router(0xCaf681a66D020601342297493863E78C959E5cb2);
    Wrapped constant weth = Wrapped(0x0Bd7D308f8E1639FAb988df18A8011f41EAcAD73);

    function config() private pure returns (IRobinhoodMarket.Config memory) {
        return IRobinhoodMarket.Config("Blast", "BLT", 9, keccak256("sui-type"), PEER, EMITTER, 1e12);
    }

    function setUp() public {
        assertEq(block.chainid, 4663);
        market = new RobinhoodMarket{value: CORE.messageFee() * 2}(config());
        coin = RobinhoodCoin(market.coin());
        manager = NttManager(market.manager());
        transport = WormholeTransceiver(market.transceiver());
    }

    function testForkMaxInitcodeSize() external pure {
        IRobinhoodMarket.Config memory c = config();
        c.name = string(new bytes(256));
        c.symbol = string(new bytes(64));
        require(type(RobinhoodMarket).creationCode.length + abi.encode(c).length <= 49_152);
    }

    function testForkDeployment() external {
        assertEq(coin.manager(), address(manager));
        assertEq(coin.totalSupply(), 0);
        assertEq(manager.owner(), address(coin));
        assertEq(manager.pauser(), address(coin));
        assertEq(transport.pauser(), address(coin));
        assertEq(transport.owner(), address(coin));
        assertEq(transport.nttManager(), address(manager));
        assertEq(manager.getPeer(21).peerAddress, PEER);
        assertEq(transport.getWormholePeer(21), EMITTER);
        assertEq(CORE.nextSequence(address(transport)), 2);
        bytes memory unauthorized = abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", address(this));
        vm.expectRevert(unauthorized);
        manager.upgrade(address(this));
        vm.expectRevert(unauthorized);
        transport.upgrade(address(this));
        vm.expectRevert(unauthorized);
        manager.setPeer(21, EMITTER, 9, 10);
        vm.expectRevert(abi.encodeWithSelector(PermanentPosition.UnexpectedPositionManager.selector, address(this)));
        market.onERC721Received(address(this), address(this), 1, "");
    }

    function testForkRejectInvalidConfiguration() external {
        IRobinhoodMarket.Config memory c = config();
        uint256 fee = CORE.messageFee() * 2;
        vm.expectRevert(abi.encodeWithSelector(IRobinhoodMarket.IncorrectMessageFee.selector, fee + 1, fee));
        new RobinhoodMarket{value: fee + 1}(c);
        c.dailyLimit = 101;
        vm.expectRevert(abi.encodeWithSelector(IRobinhoodMarket.InvalidDailyLimit.selector, 101));
        new RobinhoodMarket{value: fee}(c);
        c.suiEmitter = c.suiManager;
        vm.expectRevert(IRobinhoodMarket.InvalidSuiPeer.selector);
        new RobinhoodMarket{value: fee}(c);
    }

    function testForkRejectWrongEmitter() external {
        mockInbound(PEER);
        vm.expectRevert(abi.encodeWithSelector(IWormholeTransceiver.InvalidWormholePeer.selector, 21, PEER));
        transport.receiveMessage(hex"1234");
        assertEq(coin.totalSupply(), 0);
    }

    function mockInbound(bytes32 emitter) private {
        bytes memory payload = TransceiverStructs.encodeNativeTokenTransfer(
            TransceiverStructs.NativeTokenTransfer(
                packTrimmedAmount(100_000_000_000, 8),
                keccak256("origin"),
                bytes32(uint256(uint160(address(this)))),
                72,
                ""
            )
        );
        TransceiverStructs.NttManagerMessage memory message =
            TransceiverStructs.NttManagerMessage(bytes32(uint256(1)), keccak256("sender"), payload);
        IWormhole.VM memory attestation;
        attestation.emitterChainId = 21;
        attestation.emitterAddress = emitter;
        attestation.hash = HASH;
        (, attestation.payload) = TransceiverStructs.buildAndEncodeTransceiverMessage(
            0x9945ff10,
            PEER,
            bytes32(uint256(uint160(address(manager)))),
            TransceiverStructs.encodeNttManagerMessage(message),
            ""
        );
        vm.mockCall(
            address(CORE), abi.encodeCall(IWormhole.parseAndVerifyVM, (hex"1234")), abi.encode(attestation, true, "")
        );
    }

    function testForkBuyAndInitiateReturn() external {
        mockInbound(EMITTER);
        transport.receiveMessage(hex"1234");
        assertEq(coin.totalSupply(), 1e12);
        seed();

        address trader = makeAddr("fork trader");
        uint256 fee = CORE.messageFee();
        vm.deal(trader, 1e14 + fee);
        vm.startPrank(trader);
        weth.deposit{value: 1e14}();
        weth.approve(address(router), 1e14);
        uint256 received =
            router.exactInputSingle(Router.Input(address(weth), address(coin), 10000, trader, 1e14, 9e9, 0));
        assertEq(coin.balanceOf(trader), received);
        uint256 transferable = received - received % 10;
        coin.approve(address(manager), transferable);
        manager.transfer{value: fee}(transferable, 21, keccak256("sui-recipient"));
        vm.stopPrank();
        assertEq(received, 9_802_950_787);
        assertEq(coin.balanceOf(trader), received % 10);
        assertEq(coin.totalSupply(), 1e12 - transferable);
        assertEq(coin.allowance(trader, address(manager)), 0);
        emit log_named_uint("Received", received);
        emit log_named_uint("Burned", transferable);
        emit log_named_uint("Dust retained", received % 10);
        assertEq(CORE.nextSequence(address(transport)), 3);
        vm.expectRevert(abi.encodeWithSelector(IWormholeTransceiver.TransferAlreadyCompleted.selector, HASH));
        transport.receiveMessage(hex"1234");
        assertEq(coin.totalSupply(), 1e12 - transferable);
    }

    function seed() private {
        bool first = address(coin) < address(weth);
        (address a, address b) = first ? (address(coin), address(weth)) : (address(weth), address(coin));
        uint256 x = first ? 1e12 : 1e16;
        uint256 y = first ? 1e16 : 1e12;
        uint160 price = first ? uint160(100 << 96) : uint160(1 << 96) / 100;
        weth.deposit{value: 1e16}();
        coin.approve(address(pm), 1e12);
        weth.approve(address(pm), 1e16);
        pm.createAndInitializePoolIfNecessary(a, b, 10000, price);
        (uint256 id, uint128 liquidity,,) = pm.mint(
            Positions.Mint(
                a, b, 10000, -887200, 887200, x, y, x * 99 / 100, y * 99 / 100, address(market), block.timestamp + 100
            )
        );
        assertGt(liquidity, 0);
        assertEq(pm.ownerOf(id), address(market));
        assertEq(pm.getApproved(id), address(0));
        vm.expectRevert(bytes("ERC721: transfer caller is not owner nor approved"));
        pm.transferFrom(address(market), address(this), id);
    }
}
