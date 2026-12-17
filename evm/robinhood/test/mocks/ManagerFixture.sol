// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

import {RobinhoodCoin} from "../../src/RobinhoodCoin.sol";

/// @dev Exercises the coin in isolation. Full manager coverage lives in NttManager.t.sol.
contract ManagerFixture {
    address public token;
    address public owner;
    address public pauser;
    uint8 public getMode;
    uint16 public chainId;

    function configure(address coin, address admin, address pauseAuthority, uint8 mode, uint16 domain) external {
        token = coin;
        owner = admin;
        pauser = pauseAuthority;
        getMode = mode;
        chainId = domain;
    }

    function receiveTransfer(address to, uint256 amount) external {
        RobinhoodCoin(token).mint(to, amount);
    }

    function sendTransfer(uint256 amount) external {
        RobinhoodCoin coin = RobinhoodCoin(token);
        require(coin.transferFrom(msg.sender, address(this), amount));
        coin.burn(amount);
    }
}
