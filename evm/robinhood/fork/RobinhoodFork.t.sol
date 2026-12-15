// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

import {NttManagerTest, TransceiverStructs, packTrimmedAmount} from "../test/NttManager.t.sol";
import {PermanentPosition} from "../src/PermanentPosition.sol";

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

/// Local fork only. Simulated inbound attestation and outbound transport.
/// No claim about Sui custody, Guardian signatures or redemption.
contract RobinhoodFork is NttManagerTest {
    Positions constant pm = Positions(0x73991a25C818Bf1f1128dEAaB1492D45638DE0D3);
    Router constant router = Router(0xCaf681a66D020601342297493863E78C959E5cb2);
    Wrapped constant weth = Wrapped(0x0Bd7D308f8E1639FAb988df18A8011f41EAcAD73);

    function setUp() public override {
        assertEq(block.number, 138495937);
        assertEq(block.chainid, 4663);
        super.setUp();
    }

    function testForkBuyAndInitiateReturn() external {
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
        vm.prank(address(transport));
        manager.attestationReceived(21, PEER, message);
        assertEq(coin.totalSupply(), 1e12);
        seed();

        address trader = makeAddr("fork trader");
        vm.deal(trader, 1e14);
        vm.startPrank(trader);
        weth.deposit{value: 1e14}();
        weth.approve(address(router), 1e14);
        uint256 received =
            router.exactInputSingle(Router.Input(address(weth), address(coin), 10000, trader, 1e14, 9e9, 0));
        assertEq(coin.balanceOf(trader), received);
        uint256 transferable = received - received % 10;
        coin.approve(address(manager), transferable);
        manager.transfer(transferable, 21, keccak256("sui-recipient"));
        vm.stopPrank();
        assertEq(received, 9_802_950_787);
        assertEq(coin.balanceOf(trader), received % 10);
        assertEq(coin.totalSupply(), 1e12 - transferable);
        assertEq(coin.allowance(trader, address(manager)), 0);
        emit log_named_uint("Received", received);
        emit log_named_uint("Burned", transferable);
        emit log_named_uint("Dust retained", received % 10);
        manager.executeMsg(21, PEER, message);
        assertEq(coin.totalSupply(), 1e12 - transferable);
    }

    function seed() private {
        PermanentPosition holder = new PermanentPosition(address(pm));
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
                a, b, 10000, -887200, 887200, x, y, x * 99 / 100, y * 99 / 100, address(holder), block.timestamp + 100
            )
        );
        assertGt(liquidity, 0);
        assertEq(pm.ownerOf(id), address(holder));
    }
}
