// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

/// @notice Chain identifiers and canonical contracts shared by the market and token.
library Robinhood {
    uint256 internal constant CHAIN_ID = 4663;
    uint16 internal constant WORMHOLE_ID = 72;
    uint16 internal constant SUI_ID = 21;
    uint8 internal constant FINALIZED = 0;
    address internal constant CORE = 0x141fBa8AD5D61bdaB45A047cF60b5Ad9784987FB;
    bytes32 internal constant CORE_PROXY_HASH = 0xbc8fa8e742d94fefadf07dc4c91b0681bb69a67d6a92213041bae6fdbc0402af;
    address internal constant POSITION_MANAGER = 0x73991a25C818Bf1f1128dEAaB1492D45638DE0D3;
    bytes32 internal constant POSITION_MANAGER_HASH =
        0x0a493d1af3d0f25fed8efa205244ebee14114267a08647fc38c515c7cd6ead4f;

    error WrongChain(uint256 actual);

    function checkChain() internal view {
        if (block.chainid != CHAIN_ID) revert WrongChain(block.chainid);
    }
}
