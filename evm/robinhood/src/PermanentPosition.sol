// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";

/// @notice Passive custody for Uniswap v3 position NFTs. No exit, delegation or fee collection.
/// @dev Transfer with safeTransferFrom after minting. Verify position parameters, owner and
/// actual deposit amounts separately before recognizing the position as campaign liquidity.
contract PermanentPosition is IERC721Receiver {
    error InvalidPositionManager();

    address public immutable positionManager;

    event Received(uint256 indexed positionId);

    constructor(address manager) {
        if (block.chainid != 4663 || manager.code.length == 0) revert InvalidPositionManager();
        positionManager = manager;
    }

    function onERC721Received(address, address, uint256 id, bytes calldata) external returns (bytes4) {
        if (msg.sender != positionManager) revert InvalidPositionManager();
        emit Received(id);
        return IERC721Receiver.onERC721Received.selector;
    }
}
