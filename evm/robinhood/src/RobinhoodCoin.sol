// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

interface INttManagerView {
    function token() external view returns (address);
    function getMode() external view returns (uint8);
    function pauser() external view returns (address);
    function owner() external view returns (address);
}

/// @notice Direct deployment only. No owner, initial supply, minter setter or arbitrary calls.
/// @dev The manager address must be precomputed. Validate the proxy, implementation, peer,
/// transceiver and Sui custody before sealing. Interface checks alone cannot authenticate code.
contract RobinhoodCoin is ERC20 {
    error InvalidConfiguration();
    error UnauthorizedManager();
    error UnsealedManager();

    address public immutable manager;
    bytes32 public immutable suiCoinTypeHash;
    uint8 private immutable coinDecimals;

    constructor(string memory name_, string memory symbol_, uint8 decimals_, bytes32 origin_, address manager_)
        ERC20(name_, symbol_)
    {
        if (
            block.chainid != 4663 || manager_ == address(0) || manager_ == address(this) || origin_ == bytes32(0)
                || decimals_ > 18
        ) revert InvalidConfiguration();
        manager = manager_;
        suiCoinTypeHash = origin_;
        coinDecimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return coinDecimals;
    }

    function mint(address recipient, uint256 amount) external {
        _requireManager();
        _mint(recipient, amount);
    }

    /// NTT first transfers the sender's approved amount into its own balance.
    function burn(uint256 amount) external {
        _requireManager();
        _burn(msg.sender, amount);
    }

    function _requireManager() private view {
        if (msg.sender != manager) revert UnauthorizedManager();
        INttManagerView ntt = INttManagerView(manager);
        // The coin has no path for exercising ownership. Mode 1 is NTT BURNING.
        if (
            ntt.token() != address(this) || ntt.getMode() != 1 || ntt.owner() != address(this)
                || ntt.pauser() != address(this)
        ) {
            revert UnsealedManager();
        }
    }
}
