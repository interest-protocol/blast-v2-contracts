// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

/// @notice Immutable receipt of a single Sui to Robinhood deployment.
interface IRobinhoodMarket {
    /// @dev The Sui manager and Wormhole emitter are distinct 32-byte identities.
    ///      The daily limit uses the same atomic units on both chains.
    struct Config {
        string name;
        string symbol;
        uint8 decimals;
        bytes32 suiCoinTypeHash;
        bytes32 suiManager;
        bytes32 suiEmitter;
        uint64 dailyLimit;
    }

    error InvalidSuiPeer();
    error InvalidDailyLimit(uint64 amount);
    error WrongCore();
    error IncorrectMessageFee(uint256 supplied, uint256 required);
    error ManagerAddressMismatch(address actual, address predicted);
    error InvalidTransceiverSet();
    error UnsealedAuthority();
    error PeerMismatch();
    error LimitMismatch();
    error NonEmptyRoute();

    /// @notice The deployment transaction configured and sealed both local proxies.
    event MarketCreated(
        bytes32 indexed suiCoinTypeHash,
        address indexed coin,
        address indexed manager,
        address transceiver,
        bytes32 suiManager,
        bytes32 suiEmitter,
        uint64 dailyLimit
    );

    /// @notice ERC-20 paired with the Sui coin.
    function coin() external view returns (address);
    /// @notice Sealed NTT manager proxy.
    function manager() external view returns (address);
    /// @notice Sole Wormhole transceiver proxy.
    function transceiver() external view returns (address);
}
