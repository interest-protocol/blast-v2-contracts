// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

import {RobinhoodCoin} from "../src/RobinhoodCoin.sol";
import {PermanentPosition} from "../src/PermanentPosition.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";

interface Vm {
    function chainId(uint256) external;
    function expectRevert(bytes4) external;
}

contract ManagerFixture {
    address public token;
    address public owner;
    address public pauser;
    uint8 public getMode;

    function configure(address coin, address admin, uint8 mode) external {
        token = coin;
        owner = admin;
        pauser = admin;
        getMode = mode;
    }

    function setPauser(address account) external {
        pauser = account;
    }

    function receiveTransfer(RobinhoodCoin coin, uint256 amount) external {
        coin.mint(msg.sender, amount);
    }

    function sendTransfer(RobinhoodCoin coin, uint256 amount) external {
        require(coin.transferFrom(msg.sender, address(this), amount));
        coin.burn(amount);
    }
}

contract PositionFixture is ERC721("Position", "LP") {
    function issue() external {
        _mint(msg.sender, 1);
    }
}

contract RobinhoodCoinTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    ManagerFixture private manager;
    RobinhoodCoin private coin;

    function setUp() public {
        vm.chainId(4663);
        manager = new ManagerFixture();
        coin = new RobinhoodCoin("Pilot", "PILOT", 9, keccak256("sui-type"), address(manager));
        manager.configure(address(coin), address(coin), 1);
    }

    function testFuzzRoundTrip(uint128 amount) public {
        require(coin.totalSupply() == 0 && coin.decimals() == 9);
        manager.receiveTransfer(coin, amount);
        require(coin.balanceOf(address(this)) == amount);
        require(coin.approve(address(manager), amount));
        manager.sendTransfer(coin, amount);
        require(coin.totalSupply() == 0 && coin.balanceOf(address(manager)) == 0);
    }

    function testDeployerCannotIssueBurnOrChangeMinter() public {
        vm.expectRevert(RobinhoodCoin.UnauthorizedManager.selector);
        coin.mint(address(this), 1);
        vm.expectRevert(RobinhoodCoin.UnauthorizedManager.selector);
        coin.burn(1);
        (bool success,) = address(coin).call(abi.encodeWithSignature("setMinter(address)", address(this)));
        require(!success);
    }

    function testRejectMutableOwnerWrongModeAndWrongAsset() public {
        manager.configure(address(coin), address(this), 1);
        vm.expectRevert(RobinhoodCoin.UnsealedManager.selector);
        manager.receiveTransfer(coin, 1);
        manager.configure(address(coin), address(coin), 0);
        vm.expectRevert(RobinhoodCoin.UnsealedManager.selector);
        manager.receiveTransfer(coin, 1);
        manager.configure(address(this), address(coin), 1);
        vm.expectRevert(RobinhoodCoin.UnsealedManager.selector);
        manager.receiveTransfer(coin, 1);
    }

    function testRejectExternalPauser() public {
        manager.setPauser(address(this));
        vm.expectRevert(RobinhoodCoin.UnsealedManager.selector);
        manager.receiveTransfer(coin, 1);
    }

    function testPositionCustody() public {
        PositionFixture nft = new PositionFixture();
        PermanentPosition locker = new PermanentPosition(address(nft));
        nft.issue();
        nft.safeTransferFrom(address(this), address(locker), 1);
        require(nft.ownerOf(1) == address(locker));
        vm.expectRevert(PermanentPosition.InvalidPositionManager.selector);
        locker.onERC721Received(address(this), address(this), 2, "");
    }

    function testWrongChain() public {
        vm.chainId(1);
        vm.expectRevert(RobinhoodCoin.InvalidConfiguration.selector);
        new RobinhoodCoin("Pilot", "PILOT", 9, keccak256("sui-type"), address(manager));
    }
}
