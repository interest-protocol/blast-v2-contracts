// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

import {IERC721Receiver} from "openzeppelin-contracts/contracts/token/ERC721/IERC721Receiver.sol";
import {IERC721} from "openzeppelin-contracts/contracts/token/ERC721/IERC721.sol";

import {Robinhood} from "./libraries/Robinhood.sol";

/// @notice Permanent custody of Uniswap V3 positions, including uncollected fees.
/// @dev A direct mint can skip the ERC-721 callback. Verify ownerOf and position data independently.
abstract contract PermanentPosition is IERC721Receiver {
    error UnexpectedPositionManager(address caller);
    error UnexpectedPositionCode(bytes32 actual);
    error PositionNotReceived(uint256 tokenId);

    constructor() {
        Robinhood.checkChain();
        bytes32 actual = Robinhood.POSITION_MANAGER.codehash;
        if (actual != Robinhood.POSITION_MANAGER_HASH) revert UnexpectedPositionCode(actual);
    }

    /// @inheritdoc IERC721Receiver
    function onERC721Received(address, address, uint256 id, bytes calldata) external view returns (bytes4) {
        if (msg.sender != Robinhood.POSITION_MANAGER) revert UnexpectedPositionManager(msg.sender);
        if (IERC721(msg.sender).ownerOf(id) != address(this)) revert PositionNotReceived(id);
        return IERC721Receiver.onERC721Received.selector;
    }
}
