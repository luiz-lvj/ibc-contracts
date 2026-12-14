// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IERC721 } from "@openzeppelin-contracts/token/ERC721/IERC721.sol";
import { BridgeERC721 } from "@openzeppelin-contracts/crosschain/bridges/BridgeERC721.sol";
import { CrosschainLinked } from "@openzeppelin-contracts/crosschain/CrosschainLinked.sol";
import { AccessManaged } from "@openzeppelin-contracts/access/manager/AccessManaged.sol";
import { Pausable } from "@openzeppelin-contracts/utils/Pausable.sol";

/// @title ERC-721 bridge, AccessManaged
/// @notice A deployable bridge for an existing ERC-721, like OpenZeppelin's `BridgeERC721`: it locks tokens on send
/// and releases them on receive. The authority manages links and pausing.
contract BridgeERC721AccessManaged is BridgeERC721, AccessManaged, Pausable {
    /// @param token_ The ERC-721 to bridge
    /// @param authority The `AccessManager`
    constructor(
        IERC721 token_,
        address authority
    )
        BridgeERC721(token_)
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
    /// @param tokenId The token ID
    function _onSend(address from, uint256 tokenId) internal virtual override whenNotPaused {
        super._onSend(from, tokenId);
    }

    /// @notice Reverts while paused
    /// @param to The receiver
    /// @param tokenId The token ID
    function _onReceive(address to, uint256 tokenId) internal virtual override whenNotPaused {
        super._onReceive(to, tokenId);
    }
}
