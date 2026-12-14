// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IICS27GMP } from "../interfaces/IICS27GMP.sol";
import { IBCGatewayAdapter } from "./IBCGatewayAdapter.sol";

import { AccessManaged } from "@openzeppelin-contracts/access/manager/AccessManaged.sol";

/// @title IBC Gateway Adapter, AccessManaged
/// @notice The deployable adapter. Route changes are `restricted`, so the IBC stack's `AccessManager` governs them,
/// ideally with an execution delay, since a route's client is what every app on the adapter trusts.
contract IBCGatewayAdapterAccessManaged is IBCGatewayAdapter, AccessManaged {
    /// @param gmp_ The ICS27-GMP contract on this chain
    /// @param authority The `AccessManager`
    constructor(IICS27GMP gmp_, address authority) IBCGatewayAdapter(gmp_) AccessManaged(authority) { }

    /// @notice Sets the route to a chain: the remote adapter and the client that connects to it
    /// @param chain The ERC-7930 chain, without an address
    /// @param remoteAdapter The adapter on that chain
    /// @param clientId The client of that chain on this chain
    function setRoute(
        bytes calldata chain,
        string calldata remoteAdapter,
        string calldata clientId
    )
        external
        restricted
    {
        _setRoute(chain, remoteAdapter, clientId);
    }

    /// @notice Removes the route to a chain
    /// @param chain The ERC-7930 chain, without an address
    function removeRoute(bytes calldata chain) external restricted {
        _removeRoute(chain);
    }
}
