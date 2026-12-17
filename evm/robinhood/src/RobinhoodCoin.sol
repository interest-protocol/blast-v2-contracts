// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

import {ERC20} from "solady/tokens/ERC20.sol";
import {NttManager} from "ntt/src/NttManager/NttManager.sol";
import {IManagerBase} from "ntt/src/interfaces/IManagerBase.sol";

import {IRobinhoodCoin} from "./interfaces/IRobinhoodCoin.sol";
import {Robinhood} from "./libraries/Robinhood.sol";

/// @notice Robinhood representation of a single Sui coin. No initial allocation or admin.
/// @dev Only recognize instances created as part of the verified RobinhoodMarket deployment.
///      The manager address is determined before its proxy is created.
contract RobinhoodCoin is ERC20, IRobinhoodCoin {
    /// @inheritdoc IRobinhoodCoin
    address public immutable manager;
    /// @inheritdoc IRobinhoodCoin
    bytes32 public immutable suiCoinTypeHash;

    /// @inheritdoc IRobinhoodCoin
    uint256 public immutable maxSupply;

    uint8 private immutable _decimals;
    string private _name;
    string private _symbol;

    constructor(string memory name_, string memory symbol_, uint8 decimals_, bytes32 origin_, address manager_) {
        Robinhood.checkChain();
        if (
            bytes(name_).length == 0 || bytes(name_).length > 256 || bytes(symbol_).length == 0
                || bytes(symbol_).length > 64
        ) revert InvalidMetadata();
        if (decimals_ == 0 || decimals_ > 10) revert InvalidDecimals(decimals_);
        if (origin_ == bytes32(0)) revert MissingOrigin();
        if (manager_ == address(0) || manager_ == address(this)) revert InvalidManager(manager_);
        manager = manager_;
        suiCoinTypeHash = origin_;
        // Blast V2 issues one billion whole units. At 11 decimals this would exceed Sui u64.
        maxSupply = 1_000_000_000 * (10 ** uint256(decimals_));
        _decimals = decimals_;
        _name = name_;
        _symbol = symbol_;
    }

    /// @inheritdoc IRobinhoodCoin
    function mint(address recipient, uint256 amount) external {
        _requireManager();
        _checkRecipient(recipient);
        if (amount > maxSupply - totalSupply()) revert SuiSupplyExceeded(amount);
        _mint(recipient, amount);
    }

    /// @inheritdoc IRobinhoodCoin
    function burn(uint256 amount) external {
        _requireManager();
        _burn(msg.sender, amount);
    }

    /// @inheritdoc ERC20
    function name() public view override returns (string memory) {
        return _name;
    }

    /// @inheritdoc ERC20
    function symbol() public view override returns (string memory) {
        return _symbol;
    }

    /// @inheritdoc ERC20
    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    /// @inheritdoc ERC20
    function transfer(address to, uint256 amount) public override returns (bool) {
        _checkRecipient(to);
        return super.transfer(to, amount);
    }

    /// @inheritdoc ERC20
    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (from == address(0)) revert InvalidSender();
        if (to != manager || msg.sender != manager) _checkRecipient(to);
        return super.transferFrom(from, to, amount);
    }

    /// @dev Even Permit2 needs an explicit allowance from each holder.
    function _givePermit2InfiniteAllowance() internal pure override returns (bool) {
        return false;
    }

    function _checkRecipient(address to) private view {
        if (to == address(0) || to == address(this) || to == manager) revert InvalidRecipient(to);
    }

    function _requireManager() private view {
        if (msg.sender != manager) revert UnauthorizedManager(msg.sender);
        NttManager ntt = NttManager(manager);
        if (
            ntt.token() != address(this) || ntt.getMode() != uint8(IManagerBase.Mode.BURNING)
                || ntt.chainId() != Robinhood.WORMHOLE_ID || ntt.owner() != address(this)
                || ntt.pauser() != address(this)
        ) revert UnsealedManager();
    }
}
