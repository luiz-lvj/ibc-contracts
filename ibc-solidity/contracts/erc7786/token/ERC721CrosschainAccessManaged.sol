// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { ERC721 } from "@openzeppelin-contracts/token/ERC721/ERC721.sol";
import { ERC721Crosschain } from "@openzeppelin-contracts/token/ERC721/extensions/ERC721Crosschain.sol";
import { CrosschainLinked } from "@openzeppelin-contracts/crosschain/CrosschainLinked.sol";
import { AccessManaged } from "@openzeppelin-contracts/access/manager/AccessManaged.sol";
import { Pausable } from "@openzeppelin-contracts/utils/Pausable.sol";

/// @title Crosschain ERC-721, AccessManaged
/// @notice A deployable ERC-721 that moves between chains by burning on send and minting on receive, like
/// OpenZeppelin's `ERC721Crosschain`. The authority manages links, minting and pausing.
contract ERC721CrosschainAccessManaged is ERC721Crosschain, AccessManaged, Pausable {
    /// @param name_ The collection name
    /// @param symbol_ The collection symbol
    /// @param authority The `AccessManager`
    constructor(
        string memory name_,
        string memory symbol_,
        address authority
    )
        ERC721(name_, symbol_)
        CrosschainLinked(new CrosschainLinked.Link[](0))
        AccessManaged(authority)
    { }

    /// @notice Mints a token
    /// @param to The receiver
    /// @param tokenId The token ID
    function mint(address to, uint256 tokenId) external virtual restricted {
        _mint(to, tokenId);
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
