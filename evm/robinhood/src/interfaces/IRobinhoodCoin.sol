// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

/// @notice Bridge-specific extension to ERC-20 and ERC-2612. All amounts are local atoms.
interface IRobinhoodCoin {
    error InvalidMetadata();
    error InvalidDecimals(uint8 decimals);
    error MissingOrigin();
    error InvalidManager(address manager);
    error UnauthorizedManager(address caller);
    error UnsealedManager();
    error InvalidRecipient(address recipient);
    error InvalidSender();
    error SuiSupplyExceeded(uint256 amount);

    /// @notice Absolute ceiling from the original Blast V2 issuance, in atomic units.
    function maxSupply() external view returns (uint256);

    /// @notice The only contract allowed to change supply.
    function manager() external view returns (address);

    /// @notice Keccak-256 of the fully qualified, canonical Sui coin type.
    function suiCoinTypeHash() external view returns (bytes32);

    /// @notice Called by NTT on release of an authenticated transfer or queue cancellation.
    function mint(address recipient, uint256 amount) external;

    /// @notice Destroy tokens pulled into the manager with the sender's approval.
    function burn(uint256 amount) external;
}
