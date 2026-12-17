// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.39;

import {LibRLP} from "solady/utils/LibRLP.sol";
import {ERC1967Proxy} from "openzeppelin-contracts/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {IManagerBase} from "ntt/src/interfaces/IManagerBase.sol";
import {NttManager} from "ntt/src/NttManager/NttManager.sol";
import {WormholeTransceiver} from "ntt/src/Transceiver/WormholeTransceiver/WormholeTransceiver.sol";
import {IWormhole} from "wormhole-solidity-sdk/interfaces/IWormhole.sol";

import {IRobinhoodMarket} from "./interfaces/IRobinhoodMarket.sol";
import {Robinhood} from "./libraries/Robinhood.sol";
import {PermanentPosition} from "./PermanentPosition.sol";
import {RobinhoodCoin} from "./RobinhoodCoin.sol";

/// @notice Deploy and seal the NTT route in one transaction. The market itself holds the LP NFT.
/// @dev No EOA ever owns a proxy. The coin cannot exercise the ownership or pause capabilities.
///      Verify the Sui custody, type, peers and limits independently before deployment.
contract RobinhoodMarket is PermanentPosition, IRobinhoodMarket {
    /// @inheritdoc IRobinhoodMarket
    address public immutable coin;
    /// @inheritdoc IRobinhoodMarket
    address public immutable manager;
    /// @inheritdoc IRobinhoodMarket
    address public immutable transceiver;

    constructor(Config memory config) payable {
        if (
            config.suiManager == bytes32(0) || config.suiEmitter == bytes32(0) || config.suiManager == config.suiEmitter
        ) revert InvalidSuiPeer();
        IWormhole core = IWormhole(Robinhood.CORE);
        if (
            Robinhood.CORE.codehash != Robinhood.CORE_PROXY_HASH || core.chainId() != Robinhood.WORMHOLE_ID
                || core.evmChainId() != block.chainid
        ) revert WrongCore();
        uint256 fee = core.messageFee();
        if (msg.value != 2 * fee) revert IncorrectMessageFee(msg.value, 2 * fee);

        // A new contract starts at nonce 1. Create the coin, implementation and proxy in this order.
        address predicted = LibRLP.computeAddress(address(this), 3);
        coin =
            address(new RobinhoodCoin(config.name, config.symbol, config.decimals, config.suiCoinTypeHash, predicted));
        uint256 quantum = config.decimals > 8 ? 10 ** (config.decimals - 8) : 1;
        if (
            config.dailyLimit == 0 || config.dailyLimit > RobinhoodCoin(coin).maxSupply()
                || config.dailyLimit % quantum != 0
        ) revert InvalidDailyLimit(config.dailyLimit);

        NttManager implementation =
            new NttManager(coin, IManagerBase.Mode.BURNING, Robinhood.WORMHOLE_ID, 1 days, false);
        manager = address(new ERC1967Proxy(address(implementation), ""));
        if (manager != predicted) revert ManagerAddressMismatch(manager, predicted);
        NttManager ntt = NttManager(manager);
        ntt.initialize();
        ntt.setPeer(Robinhood.SUI_ID, config.suiManager, config.decimals, config.dailyLimit);
        ntt.setOutboundLimit(config.dailyLimit);

        WormholeTransceiver adapter =
            new WormholeTransceiver(manager, Robinhood.CORE, Robinhood.FINALIZED, 0, 0, address(0));
        transceiver = address(new ERC1967Proxy(address(adapter), ""));
        WormholeTransceiver transport = WormholeTransceiver(transceiver);
        transport.initialize{value: fee}();
        transport.setWormholePeer{value: fee}(Robinhood.SUI_ID, config.suiEmitter);
        ntt.setTransceiver(transceiver);

        // Ownership transfer also transfers ownership of every registered transceiver.
        transport.transferPauserCapability(coin);
        ntt.transferPauserCapability(coin);
        ntt.transferOwnership(coin);
        _verify(config, ntt, transport);
        emit MarketCreated(
            config.suiCoinTypeHash, coin, manager, transceiver, config.suiManager, config.suiEmitter, config.dailyLimit
        );
    }

    function _verify(Config memory config, NttManager ntt, WormholeTransceiver transport) private view {
        address[] memory enabled = ntt.getTransceivers();
        if (enabled.length != 1 || enabled[0] != transceiver || ntt.getThreshold() != 1) {
            revert InvalidTransceiverSet();
        }
        if (
            ntt.owner() != coin || ntt.pauser() != coin || ntt.isPaused() || transport.owner() != coin
                || transport.pauser() != coin || transport.isPaused()
        ) revert UnsealedAuthority();
        if (
            ntt.getPeer(Robinhood.SUI_ID).peerAddress != config.suiManager
                || ntt.getPeer(Robinhood.SUI_ID).tokenDecimals != config.decimals
                || transport.getWormholePeer(Robinhood.SUI_ID) != config.suiEmitter
        ) revert PeerMismatch();
        if (
            ntt.getCurrentInboundCapacity(Robinhood.SUI_ID) != config.dailyLimit
                || ntt.getCurrentOutboundCapacity() != config.dailyLimit
        ) revert LimitMismatch();
        if (ntt.nextMessageSequence() != 0 || RobinhoodCoin(coin).totalSupply() != 0) revert NonEmptyRoute();
    }
}
