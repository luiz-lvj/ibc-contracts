// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

/// @title IBC Gateway Adapter interface
/// @notice An ERC-7786 gateway that sends and receives messages through ICS27-GMP. Each message is one GMP call
/// from this adapter to the adapter on the destination chain, which then calls the ERC-7786 recipient.
interface IIBCGatewayAdapter {
    /// @notice A message as the adapters carry it inside a GMP call
    /// @param nonce Unique per source adapter. A resend keeps the nonce, so the receive ID doesn't change.
    /// @param sender The sender's address on the source chain, without the chain
    /// @param recipient The recipient's address on the destination chain, without the chain
    /// @param payload The ERC-7786 payload
    struct Message {
        uint64 nonce;
        bytes sender;
        bytes recipient;
        bytes payload;
    }

    /// @notice The route to a remote chain
    /// @param remoteAdapter The adapter on the remote chain, as the remote GMP formats senders
    /// @param clientId The client of the remote chain on this chain. Every message to and from the chain goes
    /// through it.
    struct Route {
        string remoteAdapter;
        string clientId;
    }

    /// @notice The route to a chain was set
    /// @param chain The ERC-7930 chain, without an address
    /// @param remoteAdapter The adapter on that chain
    /// @param clientId The client of that chain on this chain
    event RouteSet(bytes chain, string remoteAdapter, string clientId);

    /// @notice The route to a chain was removed
    /// @param chain The ERC-7930 chain, without an address
    event RouteRemoved(bytes chain);

    /// @notice The recipient accepted a message
    /// @param receiveId The ERC-7786 receive ID
    /// @param clientId The client that delivered the message
    event MessageExecuted(bytes32 indexed receiveId, string clientId);

    /// @notice The recipient rejected a message, which is kept for `retryMessage`
    /// @param receiveId The ERC-7786 receive ID
    /// @param clientId The client that delivered the message
    /// @param reason The recipient's revert data
    event MessageExecutionFailed(bytes32 indexed receiveId, string clientId, bytes reason);

    /// @notice A failed message was executed with `retryMessage`
    /// @param receiveId The ERC-7786 receive ID
    /// @param clientId The client that delivered the message
    event MessageRetried(bytes32 indexed receiveId, string clientId);

    /// @notice The destination chain acknowledged a message
    /// @param sendId The ERC-7786 send ID
    /// @param clientId The client the message was sent through
    /// @param executed False if the recipient rejected it and it waits for `retryMessage` on the destination chain
    event MessageDelivered(bytes32 indexed sendId, string clientId, bool executed);

    /// @notice A message didn't reach its recipient: the destination adapter rejected it, or it timed out
    /// @dev Anyone can send it again with `resendMessage`
    /// @param sendId The ERC-7786 send ID
    /// @param clientId The client the message was sent through
    /// @param timedOut True for a timeout, false for an error acknowledgement
    event MessageNotDelivered(bytes32 indexed sendId, string clientId, bool timedOut);

    /// @notice An undelivered message was sent again
    /// @param sendId The send ID of the undelivered message
    /// @param newSendId The send ID of the new packet
    event MessageResent(bytes32 indexed sendId, bytes32 indexed newSendId);

    /// @notice `sendMessage` was called with native value, which IBC can't carry
    error IBCGatewayAdapterValueNotSupported();

    /// @notice No route is registered for the chain
    /// @param chain The ERC-7930 chain
    error IBCGatewayAdapterUnknownChain(bytes chain);

    /// @notice The client isn't the client of any route
    /// @param clientId The client ID
    error IBCGatewayAdapterUnknownClient(string clientId);

    /// @notice The client was already used for another chain
    /// @param clientId The client ID
    /// @param chain The chain it was given for
    error IBCGatewayAdapterClientChainMismatch(string clientId, bytes chain);

    /// @notice The chain isn't an ERC-7930 chain without an address
    /// @param chain The value given
    error IBCGatewayAdapterInvalidChain(bytes chain);

    /// @notice The GMP account that called `deliverMessage` doesn't belong to the route's remote adapter
    /// @param clientId The client the call came through
    /// @param sender The remote sender of the call
    error IBCGatewayAdapterUnauthorizedSender(string clientId, string sender);

    /// @notice The recipient isn't a 20-byte address, on an EVM chain
    /// @param recipient The recipient given
    error IBCGatewayAdapterInvalidRecipient(bytes recipient);

    /// @notice The recipient reverted or didn't return the `receiveMessage` selector
    /// @param recipient The recipient
    error IBCGatewayAdapterRecipientFailed(address recipient);

    /// @notice The timeout is zero or longer than the router allows
    /// @param timeout The timeout given, in seconds
    error IBCGatewayAdapterInvalidTimeout(uint64 timeout);

    /// @notice No failed or undelivered message matches the arguments
    /// @param id The receive ID or send ID given
    error IBCGatewayAdapterUnknownMessage(bytes32 id);

    /// @notice Only ICS27-GMP can call this function
    /// @param caller The caller
    error IBCGatewayAdapterOnlyGMP(address caller);

    /// @notice The ICS27-GMP contract this adapter sends and receives through
    /// @return The ICS27-GMP address
    function gmp() external view returns (address);

    /// @notice The route to a chain
    /// @param chain The ERC-7930 chain, without an address
    /// @return The route, empty if none is registered
    function getRoute(bytes calldata chain) external view returns (Route memory);

    /// @notice The chain of a client that a route uses or used
    /// @param clientId The client ID
    /// @return The ERC-7930 chain, empty if no route ever used the client
    function getClientChain(string calldata clientId) external view returns (bytes memory);

    /// @notice Called by GMP accounts on this chain to deliver a message from a remote adapter
    /// @dev The caller must be the GMP account of a route's remote adapter, through that route's client. A recipient
    /// revert is caught and the message is kept for `retryMessage`, so the packet is still acknowledged as received.
    /// @param message The message
    /// @return executed Whether the recipient accepted the message
    function deliverMessage(Message calldata message) external returns (bool executed);

    /// @notice Executes a message the recipient rejected. Anyone can call it, as long as the client that delivered
    /// the message is still the route's client.
    /// @param receiveId The ERC-7786 receive ID
    /// @param clientId The client that delivered the message
    /// @param sender The ERC-7930 sender
    /// @param recipient The recipient
    /// @param payload The payload
    function retryMessage(
        bytes32 receiveId,
        string calldata clientId,
        bytes calldata sender,
        address recipient,
        bytes calldata payload
    )
        external;

    /// @notice Sends an undelivered message again, through the route's current client and with the default
    /// timeout. It keeps its nonce, so the recipient sees the same receive ID. Anyone can call it.
    /// @param sendId The send ID of the undelivered message
    /// @param clientId The client the message was sent through
    /// @param message The message
    /// @return newSendId The send ID of the new packet
    function resendMessage(
        bytes32 sendId,
        string calldata clientId,
        Message calldata message
    )
        external
        returns (bytes32 newSendId);
}
