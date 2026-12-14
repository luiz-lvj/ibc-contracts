// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IERC20 } from "@openzeppelin-contracts/token/ERC20/IERC20.sol";
import { BridgeERC20 } from "@openzeppelin-contracts/crosschain/bridges/BridgeERC20.sol";
import { CrosschainLinked } from "@openzeppelin-contracts/crosschain/CrosschainLinked.sol";
import { AccessManaged } from "@openzeppelin-contracts/access/manager/AccessManaged.sol";
import { Pausable } from "@openzeppelin-contracts/utils/Pausable.sol";

/// @title ERC-20 bridge, AccessManaged
/// @notice A deployable bridge for an existing ERC-20, like OpenZeppelin's `BridgeERC20`: it locks tokens on send and
/// releases them on receive. Its counterparts are usually `ERC20CrosschainAccessManaged` tokens on other chains. The
/// authority manages links and pausing.
contract BridgeERC20AccessManaged is BridgeERC20, AccessManaged, Pausable {
    /// @param token_ The ERC-20 to bridge
    /// @param authority The `AccessManager`
    constructor(
        IERC20 token_,
        address authority
    )
        BridgeERC20(token_)
        CrosschainLinked(new CrosschainLinked.Link[](0))
        AccessManaged(authority)
    { }

    /// @notice Links the counterpart on another chain, replacing any previous link to that chain
    /// @param gateway The ERC-7786 gateway, e.g. an IBC gateway adapter, whose route sets the light client
    /// @param counterpart The counterpart, as an ERC-7930 address
    function setLink(address gateway, bytes calldata counterpart) external virtual restricted {
        _setLink(gateway, counterpart, true);
    }

    /// @notice Pauses crosschain transfers in both directions. Incoming transfers fail and the adapter keeps them for
    /// retry, so they complete once unpaused.
    function pause() external virtual restricted {
        _pause();
    }

    /// @notice Resumes crosschain transfers
    function unpause() external virtual restricted {
        _unpause();
    }

    /// @notice Reverts while paused
    /// @param from The sender
    /// @param amount The amount
    function _onSend(address from, uint256 amount) internal virtual override whenNotPaused {
        super._onSend(from, amount);
    }

    /// @notice Reverts while paused
    /// @param to The receiver
    /// @param amount The amount
    function _onReceive(address to, uint256 amount) internal virtual override whenNotPaused {
        super._onReceive(to, amount);
    }
}
