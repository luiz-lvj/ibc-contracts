// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IERC1155 } from "@openzeppelin-contracts/token/ERC1155/IERC1155.sol";
import { BridgeERC1155 } from "@openzeppelin-contracts/crosschain/bridges/BridgeERC1155.sol";
import { CrosschainLinked } from "@openzeppelin-contracts/crosschain/CrosschainLinked.sol";
import { AccessManaged } from "@openzeppelin-contracts/access/manager/AccessManaged.sol";
import { Pausable } from "@openzeppelin-contracts/utils/Pausable.sol";

/// @title ERC-1155 bridge, AccessManaged
/// @notice A deployable bridge for an existing ERC-1155, like OpenZeppelin's `BridgeERC1155`: it locks tokens on send
/// and releases them on receive. The authority manages links and pausing.
contract BridgeERC1155AccessManaged is BridgeERC1155, AccessManaged, Pausable {
    /// @param token_ The ERC-1155 to bridge
    /// @param authority The `AccessManager`
    constructor(
        IERC1155 token_,
        address authority
    )
        BridgeERC1155(token_)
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
