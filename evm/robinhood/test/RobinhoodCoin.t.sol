// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "solady/tokens/ERC20.sol";

import {RobinhoodCoin} from "../src/RobinhoodCoin.sol";
import {IRobinhoodCoin} from "../src/interfaces/IRobinhoodCoin.sol";
import {Robinhood} from "../src/libraries/Robinhood.sol";
import {ManagerFixture} from "./mocks/ManagerFixture.sol";

contract RobinhoodCoinTest is Test {
    address private constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;
    bytes32 private constant ORIGIN = keccak256("sui-type");
    ManagerFixture private manager;
    RobinhoodCoin private coin;

    function setUp() public {
        vm.chainId(4663);
        manager = new ManagerFixture();
        coin = new RobinhoodCoin("Blast", "BLT", 9, ORIGIN, address(manager));
        manager.configure(address(coin), address(coin), address(coin), 1, 72);
    }

    function testFuzzRoundTrip(uint64 raw) public {
        uint256 amount = bound(raw, 0, 1e18);
        assertEq(coin.totalSupply(), 0);
        assertEq(coin.decimals(), 9);
        assertEq(coin.name(), "Blast");
        assertEq(coin.symbol(), "BLT");
        assertEq(coin.suiCoinTypeHash(), ORIGIN);
        manager.receiveTransfer(address(this), amount);
        assertEq(coin.balanceOf(address(this)), amount);
        assertTrue(coin.approve(address(manager), amount));
        manager.sendTransfer(amount);
        assertEq(coin.totalSupply(), 0);
        assertEq(coin.balanceOf(address(manager)), 0);
        assertEq(coin.allowance(address(this), address(manager)), 0);
    }

    function testDeployerCannotIssueBurnOrChangeMinter() public {
        bytes memory reason = abi.encodeWithSelector(IRobinhoodCoin.UnauthorizedManager.selector, address(this));
        vm.expectRevert(reason);
        coin.mint(address(this), 1);
        vm.expectRevert(reason);
        coin.burn(1);
        (bool success,) = address(coin).call(abi.encodeWithSignature("setMinter(address)", address(this)));
        assertFalse(success);
    }

    function testUnsealedOrMisconfiguredManager() public {
        address c = address(coin);
        _reject(address(this), c, c, 1, 72);
        _reject(c, address(this), c, 1, 72);
        _reject(c, c, address(this), 1, 72);
        _reject(c, c, c, 0, 72);
        _reject(c, c, c, 1, 21);
    }

    function testExplicitApprovalRequiredEvenForPermit2() public {
        manager.receiveTransfer(address(this), 100);
        assertEq(coin.allowance(address(this), PERMIT2), 0);
        vm.expectRevert(ERC20.InsufficientAllowance.selector);
        vm.prank(PERMIT2);
        coin.transferFrom(address(this), PERMIT2, 1);
        vm.expectRevert(ERC20.InsufficientAllowance.selector);
        manager.sendTransfer(100);
        assertEq(coin.balanceOf(address(this)), 100);
    }

    function testPermitCannotBeReplayed() public {
        uint256 key = 123456;
        address holder = vm.addr(key);
        bytes32 typeHash =
            keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");
        bytes32 permit = keccak256(abi.encode(typeHash, holder, address(manager), 100, 0, block.timestamp));
        bytes32 digest = keccak256(abi.encodePacked(hex"1901", coin.DOMAIN_SEPARATOR(), permit));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        coin.permit(holder, address(manager), 100, block.timestamp, v, r, s);
        assertEq(coin.allowance(holder, address(manager)), 100);
        assertEq(coin.nonces(holder), 1);
        vm.expectRevert(ERC20.InvalidPermit.selector);
        coin.permit(holder, address(manager), 100, block.timestamp, v, r, s);
    }

    function testRejectAccidentalDeposits() public {
        manager.receiveTransfer(address(this), 10);
        _unreachable(address(0));
        _unreachable(address(manager));
        _unreachable(address(coin));
        vm.expectRevert(IRobinhoodCoin.InvalidSender.selector);
        coin.transferFrom(address(0), address(this), 0);
    }

    function testSuiSupplyBound() public {
        manager.receiveTransfer(address(this), 1e18);
        vm.expectRevert(abi.encodeWithSelector(IRobinhoodCoin.SuiSupplyExceeded.selector, 1));
        manager.receiveTransfer(address(this), 1);
        assertEq(coin.totalSupply(), 1e18);
    }

    function testBlastSupplyByPrecision() public {
        for (uint8 d = 1; d <= 10; ++d) {
            RobinhoodCoin token = new RobinhoodCoin("Blast", "BLT", d, ORIGIN, address(manager));
            assertEq(token.maxSupply(), 1_000_000_000 * 10 ** uint256(d));
        }
    }

    function testInvalidConstructorInputs() public {
        vm.expectRevert(IRobinhoodCoin.InvalidMetadata.selector);
        new RobinhoodCoin("", "BLT", 9, ORIGIN, address(manager));
        vm.expectRevert(IRobinhoodCoin.MissingOrigin.selector);
        new RobinhoodCoin("Blast", "BLT", 9, bytes32(0), address(manager));
        vm.expectRevert(abi.encodeWithSelector(IRobinhoodCoin.InvalidDecimals.selector, 0));
        new RobinhoodCoin("Blast", "BLT", 0, ORIGIN, address(manager));
        vm.expectRevert(abi.encodeWithSelector(IRobinhoodCoin.InvalidDecimals.selector, 11));
        new RobinhoodCoin("Blast", "BLT", 11, ORIGIN, address(manager));
        vm.expectRevert(abi.encodeWithSelector(IRobinhoodCoin.InvalidManager.selector, address(0)));
        new RobinhoodCoin("Blast", "BLT", 9, ORIGIN, address(0));
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(Robinhood.WrongChain.selector, 1));
        new RobinhoodCoin("Blast", "BLT", 9, ORIGIN, address(manager));
    }

    function _reject(address token, address owner, address pauser, uint8 mode, uint16 domain) private {
        manager.configure(token, owner, pauser, mode, domain);
        vm.expectRevert(IRobinhoodCoin.UnsealedManager.selector);
        vm.prank(address(manager));
        coin.mint(address(this), 1);
    }

    function _unreachable(address to) private {
        bytes memory reason = abi.encodeWithSelector(IRobinhoodCoin.InvalidRecipient.selector, to);
        vm.expectRevert(reason);
        coin.transfer(to, 1);
        vm.expectRevert(reason);
        coin.transferFrom(address(this), to, 1);
        vm.expectRevert(reason);
        manager.receiveTransfer(to, 1);
    }
}
