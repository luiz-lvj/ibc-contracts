// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IERC7786GatewaySource } from "@openzeppelin-contracts/interfaces/draft-IERC7786.sol";

/// @title IBC attributes
/// @notice The ERC-7786 attributes the IBC gateway adapter supports. Each attribute is encoded like a call to the
/// function of the same name. There is no attribute to pick a light client: the route's client is the only one.
interface IIBCAttributes {
    /// @notice Timeout of the message, in seconds from now. At most 1 day, the router's limit.
    /// @param duration The timeout in seconds
    function ibcTimeout(uint64 duration) external;
}

/// @title IBC attributes library
/// @notice Encodes and parses the attributes of the IBC gateway adapter
library IBCAttributes {
    /// @notice The options a sender set with attributes
    /// @param timeout The timeout in seconds, 0 for the adapter's default
    struct Options {
        uint64 timeout;
    }

    /// @notice The same attribute was given twice
    /// @param selector The attribute's selector
    error IBCAttributesDuplicate(bytes4 selector);

    /// @notice Encodes `ibcTimeout`
    /// @param duration The timeout in seconds
    /// @return The attribute
    function ibcTimeout(uint64 duration) internal pure returns (bytes memory) {
        return abi.encodeCall(IIBCAttributes.ibcTimeout, (duration));
    }

    /// @notice Whether the adapter supports an attribute
    /// @param selector The attribute's selector
    /// @return True if supported
    function isSupported(bytes4 selector) internal pure returns (bool) {
        return selector == IIBCAttributes.ibcTimeout.selector;
    }

    /// @notice Parses the attributes of a `sendMessage` call
    /// @dev Reverts with `UnsupportedAttribute` on an unknown attribute, and on a duplicate
    /// @param attributes The attributes
    /// @return options The options they set
    function parse(bytes[] calldata attributes) internal pure returns (Options memory options) {
        bool hasTimeout;
        for (uint256 i = 0; i < attributes.length; ++i) {
            bytes calldata attribute = attributes[i];
            bytes4 selector = bytes4(attribute);
            if (selector == IIBCAttributes.ibcTimeout.selector) {
                require(!hasTimeout, IBCAttributesDuplicate(selector));
                hasTimeout = true;
                options.timeout = abi.decode(attribute[4:], (uint64));
            } else {
                revert IERC7786GatewaySource.UnsupportedAttribute(selector);
            }
        }
    }
}
