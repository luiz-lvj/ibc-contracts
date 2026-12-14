// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { ERC1155 } from "@openzeppelin-contracts/token/ERC1155/ERC1155.sol";
import { ERC1155Crosschain } from "@openzeppelin-contracts/token/ERC1155/extensions/ERC1155Crosschain.sol";
import { CrosschainLinked } from "@openzeppelin-contracts/crosschain/CrosschainLinked.sol";
import { AccessManaged } from "@openzeppelin-contracts/access/manager/AccessManaged.sol";
import { Pausable } from "@openzeppelin-contracts/utils/Pausable.sol";

/// @title Crosschain ERC-1155, AccessManaged
/// @notice A deployable ERC-1155 that moves between chains by burning on send and minting on receive, like
/// OpenZeppelin's `ERC1155Crosschain`. The authority manages links, minting and pausing.
contract ERC1155CrosschainAccessManaged is ERC1155Crosschain, AccessManaged, Pausable {
    /// @param uri_ The metadata URI
    /// @param authority The `AccessManager`
    constructor(
        string memory uri_,
        address authority
    )
        ERC1155(uri_)
        CrosschainLinked(new CrosschainLinked.Link[](0))
        AccessManaged(authority)
    { }

    /// @notice Mints tokens
    /// @param to The receiver
    /// @param id The token ID
    /// @param value The amount
    /// @param data The data for the receiver
    function mint(address to, uint256 id, uint256 value, bytes calldata data) external virtual restricted {
        _mint(to, id, value, data);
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
    /// @param ids The token IDs
    /// @param values The amounts
    function _onSend(
        address from,
        uint256[] memory ids,
        uint256[] memory values
    )
        internal
        virtual
        override
        whenNotPaused
    {
        super._onSend(from, ids, values);
    }

    /// @notice Reverts while paused
    /// @param to The receiver
    /// @param ids The token IDs
    /// @param values The amounts
    /// @param data The data for the receiver
    function _onReceive(
        address to,
        uint256[] memory ids,
        uint256[] memory values,
        bytes memory data
    )
        internal
        virtual
        override
        whenNotPaused
    {
        super._onReceive(to, ids, values, data);
    }
}
