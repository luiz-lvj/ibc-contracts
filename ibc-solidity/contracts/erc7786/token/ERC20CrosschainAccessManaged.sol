// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { ERC20 } from "@openzeppelin-contracts/token/ERC20/ERC20.sol";
import { ERC20Crosschain } from "@openzeppelin-contracts/token/ERC20/extensions/ERC20Crosschain.sol";
import { CrosschainLinked } from "@openzeppelin-contracts/crosschain/CrosschainLinked.sol";
import { AccessManaged } from "@openzeppelin-contracts/access/manager/AccessManaged.sol";
import { Pausable } from "@openzeppelin-contracts/utils/Pausable.sol";

/// @title Crosschain ERC-20, AccessManaged
/// @notice A deployable ERC-20 that moves between chains by burning on send and minting on receive, like
/// OpenZeppelin's `ERC20Crosschain`. The same contract is deployed on every chain and linked to its counterparts.
/// The authority manages links, minting and pausing.
/// @dev Failed incoming transfers are kept by the gateway for retry, so a transfer is never lost or refunded, only
/// delayed. Pausing stops crosschain transfers only: local transfers and minting stay available.
contract ERC20CrosschainAccessManaged is ERC20Crosschain, AccessManaged, Pausable {
    /// @param name_ The token name
    /// @param symbol_ The token symbol
    /// @param authority The `AccessManager`
    constructor(
        string memory name_,
        string memory symbol_,
        address authority
    )
        ERC20(name_, symbol_)
        CrosschainLinked(new CrosschainLinked.Link[](0))
        AccessManaged(authority)
    { }

    /// @notice Mints tokens, e.g. the initial supply on the token's home chain
    /// @param to The receiver
    /// @param amount The amount
    function mint(address to, uint256 amount) external virtual restricted {
        _mint(to, amount);
    }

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
