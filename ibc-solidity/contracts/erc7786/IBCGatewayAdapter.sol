// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IICS27GMPMsgs } from "../msgs/IICS27GMPMsgs.sol";
import { IIBCAppCallbacks } from "../msgs/IIBCAppCallbacks.sol";
import { IICS27GMP } from "../interfaces/IICS27GMP.sol";
import { IIBCSenderCallbacks } from "../interfaces/IIBCSenderCallbacks.sol";
import { IBCCallbackReceiver } from "../utils/IBCCallbackReceiver.sol";
import { IIBCGatewayAdapter } from "./interfaces/IIBCGatewayAdapter.sol";
import { IBCAttributes } from "./utils/IBCAttributes.sol";

import { IERC7786GatewaySource, IERC7786Recipient } from "@openzeppelin-contracts/interfaces/draft-IERC7786.sol";
import { InteroperableAddress } from "@openzeppelin-contracts/utils/draft-InteroperableAddress.sol";
import { Bytes } from "@openzeppelin-contracts/utils/Bytes.sol";
import { LowLevelCall } from "@openzeppelin-contracts/utils/LowLevelCall.sol";
import { Strings } from "@openzeppelin-contracts/utils/Strings.sol";
import { ReentrancyGuardTransient } from "@openzeppelin-contracts/utils/ReentrancyGuardTransient.sol";

/// @title IBC Gateway Adapter
/// @notice An ERC-7786 gateway, for both sending and receiving, built on ICS27-GMP.
///
/// Routes: for each remote chain, the admin sets the remote adapter and the one IBC client that connects to it. That
/// client is the gateway's whole trust in the chain: every message to the chain is sent through it, and only messages
/// it delivered are accepted from the chain. Senders and recipients can't choose another one. An app that needs a
/// different client uses another adapter, as it would choose any other ERC-7786 gateway.
///
/// Sending: `sendMessage` makes one GMP call to the remote adapter's `deliverMessage`, through the route's client.
///
/// Receiving: GMP executes the call from the account it keeps for the remote adapter. `deliverMessage` checks that the
/// account belongs to the remote adapter, through the client of that adapter's route, then calls `receiveMessage` on
/// the recipient. The sender's chain comes from the route, never from the payload.
///
/// Failures: a recipient revert is caught and the message is kept for `retryMessage`. A message that times out, or
/// that the destination adapter rejects, can be sent again by anyone with `resendMessage`. Every message is
/// eventually delivered, as ERC-7786 expects, and nothing is undone on the source chain.
///
/// @dev Abstract: the deployable version must expose `_setRoute` and `_removeRoute` behind access control, see
/// `IBCGatewayAdapterAccessManaged`.
abstract contract IBCGatewayAdapter is
    IERC7786GatewaySource,
    IIBCGatewayAdapter,
    IBCCallbackReceiver,
    ReentrancyGuardTransient
{
    using InteroperableAddress for bytes;

    /// @notice The route to a chain, with the hashes incoming calls are compared against
    /// @param remoteAdapter The adapter on the remote chain, as the remote GMP formats senders
    /// @param remoteAdapterHash keccak256 of `remoteAdapter`
    /// @param clientId The client of the remote chain on this chain
    /// @param clientHash keccak256 of `clientId`
    struct RouteData {
        string remoteAdapter;
        bytes32 remoteAdapterHash;
        string clientId;
        bytes32 clientHash;
    }

    /// @notice Timeout used when the sender doesn't set one with `ibcTimeout`
    uint64 public constant DEFAULT_TIMEOUT = 1 hours;

    /// @notice The longest timeout `ICS26Router` accepts
    uint64 public constant MAX_TIMEOUT = 1 days;

    /// @notice Like `ICS27Account`, a call that fails without revert data and leaves less than 1/8 of its gas is
    /// treated as running out of gas
    uint256 private constant OUT_OF_GAS_DIVISOR = 8;

    /// @notice The ICS27-GMP contract
    IICS27GMP private immutable _gmp;

    /// @notice Routes by ERC-7930 chain
    mapping(bytes chain => RouteData route) private _routes;

    /// @notice The chain of every client a route has used. An IBC client tracks one chain for good, so the entry is
    /// kept when the route moves to another client, for acknowledgements and timeouts of packets still in flight.
    mapping(string clientId => bytes chain) private _clientChains;

    /// @notice Hashes of messages the recipient rejected, waiting for `retryMessage`
    mapping(bytes32 receiveId => bytes32 messageHash) private _failedMessages;

    /// @notice Hashes of messages that timed out or were rejected, waiting for `resendMessage`
    mapping(bytes32 sendId => bytes32 messageHash) private _undeliveredMessages;

    /// @notice The nonce of the last message sent
    uint64 private _nonce;

    /// @notice Only ICS27-GMP can call the function
    modifier onlyGMP() {
        require(msg.sender == address(_gmp), IBCGatewayAdapterOnlyGMP(msg.sender));
        _;
    }

    /// @param gmp_ The ICS27-GMP contract on this chain
    constructor(IICS27GMP gmp_) {
        _gmp = gmp_;
    }

    // ============================================ ERC-7786 source ============================================

    /// @inheritdoc IERC7786GatewaySource
    function supportsAttribute(bytes4 selector) public view virtual returns (bool) {
        return IBCAttributes.isSupported(selector);
    }

    /// @inheritdoc IERC7786GatewaySource
    function sendMessage(
        bytes calldata recipient,
        bytes calldata payload,
        bytes[] calldata attributes
    )
        external
        payable
        virtual
        returns (bytes32 sendId)
    {
        require(msg.value == 0, IBCGatewayAdapterValueNotSupported());
        IBCAttributes.Options memory options = IBCAttributes.parse(attributes);

        (bytes2 chainType, bytes calldata chainReference, bytes calldata recipientAddress) = recipient.parseV1Calldata();
        RouteData storage route = _getRoute(InteroperableAddress.formatV1(chainType, chainReference, ""));
        // The destination adapter runs on an EVM chain, so catch a malformed recipient before it is sent
        require(
            chainType != 0x0000 || recipientAddress.length == 20, IBCGatewayAdapterInvalidRecipient(recipientAddress)
        );

        uint64 timeout = options.timeout == 0 ? DEFAULT_TIMEOUT : options.timeout;
        require(timeout <= MAX_TIMEOUT, IBCGatewayAdapterInvalidTimeout(timeout));

        Message memory message = Message({
            nonce: ++_nonce, sender: abi.encodePacked(msg.sender), recipient: recipientAddress, payload: payload
        });
        sendId = _send(route, message, timeout);

        emit MessageSent(
            sendId, InteroperableAddress.formatEvmV1(block.chainid, msg.sender), recipient, payload, 0, attributes
        );
    }

    /// @inheritdoc IIBCGatewayAdapter
    function resendMessage(
        bytes32 sendId,
        string calldata clientId,
        Message calldata message
    )
        external
        virtual
        returns (bytes32 newSendId)
    {
        bytes32 messageHash = _undeliveredMessages[sendId];
        require(
            messageHash != 0 && messageHash == _hashUndelivered(clientId, message),
            IBCGatewayAdapterUnknownMessage(sendId)
        );
        delete _undeliveredMessages[sendId];

        // Through the route's current client, which may have changed since the first send
        newSendId = _send(_getRoute(_clientChains[clientId]), message, DEFAULT_TIMEOUT);
        emit MessageResent(sendId, newSendId);
    }

    // ========================================== ERC-7786 destination ==========================================

    /// @inheritdoc IIBCGatewayAdapter
    function deliverMessage(Message calldata message) external virtual nonReentrant returns (bool executed) {
        IICS27GMPMsgs.AccountIdentifier memory accountId = _gmp.getAccountIdentifier(msg.sender);
        (bytes memory chain, RouteData storage route) = _getRouteOfClient(accountId.clientId);
        require(
            keccak256(bytes(accountId.sender)) == route.remoteAdapterHash && accountId.salt.length == 0,
            IBCGatewayAdapterUnauthorizedSender(accountId.clientId, accountId.sender)
        );
        require(message.recipient.length == 20, IBCGatewayAdapterInvalidRecipient(message.recipient));

        (bytes2 chainType, bytes memory chainReference,) = chain.parseV1();
        bytes memory sender = InteroperableAddress.formatV1(chainType, chainReference, message.sender);
        address recipient = address(bytes20(message.recipient));
        bytes32 receiveId = keccak256(abi.encode(chain, route.remoteAdapterHash, message.nonce));

        uint256 gasBefore = gasleft();
        (bool success, bytes memory reason) = _execute(receiveId, sender, recipient, message.payload);
        if (success) {
            emit MessageExecuted(receiveId, accountId.clientId);
            return true;
        }

        // Out of gas fails the relay, so the relayer can try again with more gas, instead of failing the message
        if (reason.length == 0 && gasleft() < gasBefore / OUT_OF_GAS_DIVISOR) {
            // solhint-disable-next-line gas-custom-errors, reason-string
            revert();
        }

        _failedMessages[receiveId] = _hashFailed(accountId.clientId, sender, recipient, message.payload);
        emit MessageExecutionFailed(receiveId, accountId.clientId, reason);
        return false;
    }

    /// @inheritdoc IIBCGatewayAdapter
    function retryMessage(
        bytes32 receiveId,
        string calldata clientId,
        bytes calldata sender,
        address recipient,
        bytes calldata payload
    )
        external
        virtual
        nonReentrant
    {
        bytes32 messageHash = _failedMessages[receiveId];
        require(
            messageHash != 0 && messageHash == _hashFailed(clientId, sender, recipient, payload),
            IBCGatewayAdapterUnknownMessage(receiveId)
        );
        // A client the route moved away from, e.g. because it was compromised, can't deliver anymore
        _getRouteOfClient(clientId);
        delete _failedMessages[receiveId];

        (bool success, bytes memory reason) = _execute(receiveId, sender, recipient, payload);
        if (!success) {
            LowLevelCall.bubbleRevert(
                reason.length == 0
                    ? abi.encodeWithSelector(IBCGatewayAdapterRecipientFailed.selector, recipient)
                    : reason
            );
        }
        emit MessageRetried(receiveId, clientId);
    }

    // ============================================ GMP callbacks ============================================

    /// @inheritdoc IIBCSenderCallbacks
    function onAckPacket(
        bool success,
        IIBCAppCallbacks.OnAcknowledgementPacketCallback calldata msg_
    )
        external
        virtual
        onlyGMP
    {
        bytes32 sendId = _sendId(msg_.sourceClient, msg_.sequence);
        if (!success) {
            _onNotDelivered(sendId, msg_.sourceClient, _decodeMessage(msg_.payload.value), false);
            return;
        }

        IICS27GMPMsgs.GMPAcknowledgement memory ack =
            abi.decode(msg_.acknowledgement, (IICS27GMPMsgs.GMPAcknowledgement));
        bool executed = abi.decode(ack.result, (bool));
        emit MessageDelivered(sendId, msg_.sourceClient, executed);
    }

    /// @inheritdoc IIBCSenderCallbacks
    function onTimeoutPacket(IIBCAppCallbacks.OnTimeoutPacketCallback calldata msg_) external virtual onlyGMP {
        _onNotDelivered(
            _sendId(msg_.sourceClient, msg_.sequence), msg_.sourceClient, _decodeMessage(msg_.payload.value), true
        );
    }

    // =============================================== Views ===============================================

    /// @inheritdoc IIBCGatewayAdapter
    function gmp() external view virtual returns (address) {
        return address(_gmp);
    }

    /// @inheritdoc IIBCGatewayAdapter
    function getRoute(bytes calldata chain) external view virtual returns (Route memory) {
        RouteData storage route = _routes[chain];
        return Route({ remoteAdapter: route.remoteAdapter, clientId: route.clientId });
    }

    /// @inheritdoc IIBCGatewayAdapter
    function getClientChain(string calldata clientId) external view virtual returns (bytes memory) {
        return _clientChains[clientId];
    }

    // =========================================== Administration ===========================================

    /// @notice Sets the route to a chain: the remote adapter and the client that connects to it
    /// @dev Changes what every app on this adapter trusts, so expose it behind access control with an execution
    /// delay. Moving a route to another client stops the previous one from delivering or retrying messages. To
    /// upgrade a light client without changing its ID, use `migrateClient` on the router instead.
    ///
    /// If `remoteAdapter` is a hex address, it is stored checksummed, which is how GMP on EVM chains formats senders.
    /// Other formats, like bech32, must be given exactly as the remote GMP formats them.
    /// @param chain The ERC-7930 chain, without an address
    /// @param remoteAdapter The adapter on that chain
    /// @param clientId The client of that chain on this chain. It can't have been used for another chain.
    function _setRoute(bytes memory chain, string memory remoteAdapter, string memory clientId) internal virtual {
        (bool valid,,, bytes memory addr) = chain.tryParseV1();
        require(valid && addr.length == 0, IBCGatewayAdapterInvalidChain(chain));
        require(bytes(clientId).length != 0, IBCGatewayAdapterUnknownClient(clientId));
        bytes memory clientChain = _clientChains[clientId];
        require(
            clientChain.length == 0 || keccak256(clientChain) == keccak256(chain),
            IBCGatewayAdapterClientChainMismatch(clientId, chain)
        );

        (bool isHexAddress, address remoteAddress) = Strings.tryParseAddress(remoteAdapter);
        if (isHexAddress) {
            remoteAdapter = Strings.toChecksumHexString(remoteAddress);
        }
        _clientChains[clientId] = chain;
        _routes[chain] = RouteData({
            remoteAdapter: remoteAdapter,
            remoteAdapterHash: keccak256(bytes(remoteAdapter)),
            clientId: clientId,
            clientHash: keccak256(bytes(clientId))
        });
        emit RouteSet(chain, remoteAdapter, clientId);
    }

    /// @notice Removes the route to a chain. Messages can't be sent to it, delivered from it or retried anymore.
    /// @param chain The ERC-7930 chain
    function _removeRoute(bytes memory chain) internal virtual {
        _getRoute(chain);
        delete _routes[chain];
        emit RouteRemoved(chain);
    }

    // =============================================== Internal ===============================================

    /// @notice Sends a message to the remote adapter of a route, through the route's client
    /// @param route The route
    /// @param message The message
    /// @param timeout The timeout in seconds
    /// @return The send ID
    function _send(RouteData storage route, Message memory message, uint64 timeout) internal virtual returns (bytes32) {
        string memory clientId = route.clientId;
        uint64 sequence = _gmp.sendCall(
            IICS27GMPMsgs.SendCallMsg({
                sourceClient: clientId,
                receiver: route.remoteAdapter,
                salt: "",
                payload: abi.encodeCall(IIBCGatewayAdapter.deliverMessage, (message)),
                timeoutTimestamp: uint64(block.timestamp) + timeout,
                memo: ""
            })
        );
        return _sendId(clientId, sequence);
    }

    /// @notice Calls `receiveMessage` on the recipient
    /// @param receiveId The receive ID
    /// @param sender The ERC-7930 sender
    /// @param recipient The recipient
    /// @param payload The payload
    /// @return success Whether the recipient returned the `receiveMessage` selector
    /// @return reason The recipient's revert data, empty on success
    function _execute(
        bytes32 receiveId,
        bytes memory sender,
        address recipient,
        bytes memory payload
    )
        internal
        virtual
        returns (bool success, bytes memory reason)
    {
        bytes32 result;
        (success, result,) = LowLevelCall.callReturn64Bytes(
            recipient, abi.encodeCall(IERC7786Recipient.receiveMessage, (receiveId, sender, payload))
        );
        if (!success) {
            reason = LowLevelCall.returnData();
        } else if (LowLevelCall.returnDataSize() < 32 || bytes4(result) != IERC7786Recipient.receiveMessage.selector) {
            success = false;
        }
    }

    /// @notice Keeps a message that didn't reach its recipient for `resendMessage`
    /// @param sendId The send ID
    /// @param clientId The client it was sent through
    /// @param message The message
    /// @param timedOut Whether it timed out
    function _onNotDelivered(
        bytes32 sendId,
        string calldata clientId,
        Message memory message,
        bool timedOut
    )
        internal
        virtual
    {
        _undeliveredMessages[sendId] = _hashUndelivered(clientId, message);
        emit MessageNotDelivered(sendId, clientId, timedOut);
    }

    /// @notice The route to a chain, reverting if there is none
    /// @param chain The ERC-7930 chain
    /// @return route The route
    function _getRoute(bytes memory chain) internal view virtual returns (RouteData storage route) {
        route = _routes[chain];
        require(route.remoteAdapterHash != 0, IBCGatewayAdapterUnknownChain(chain));
    }

    /// @notice The chain and route a client belongs to, reverting unless it is the route's current client
    /// @param clientId The client ID
    /// @return chain The ERC-7930 chain
    /// @return route The route
    function _getRouteOfClient(string memory clientId)
        internal
        view
        virtual
        returns (bytes memory chain, RouteData storage route)
    {
        chain = _clientChains[clientId];
        route = _routes[chain];
        require(
            chain.length != 0 && route.clientHash == keccak256(bytes(clientId)),
            IBCGatewayAdapterUnknownClient(clientId)
        );
    }

    /// @notice Decodes the message from the value of a GMP packet this adapter sent
    /// @param value The packet's `payload.value`
    /// @return The message
    function _decodeMessage(bytes calldata value) internal pure virtual returns (Message memory) {
        IICS27GMPMsgs.GMPPacketData memory packetData = abi.decode(value, (IICS27GMPMsgs.GMPPacketData));
        return abi.decode(Bytes.slice(packetData.payload, 4), (Message));
    }

    /// @notice The send ID of a packet
    /// @param clientId The source client
    /// @param sequence The packet sequence
    /// @return The send ID
    function _sendId(string memory clientId, uint64 sequence) internal pure virtual returns (bytes32) {
        return keccak256(abi.encode(clientId, sequence));
    }

    /// @notice Hash of a message waiting for `retryMessage`
    /// @param clientId The client that delivered it
    /// @param sender The ERC-7930 sender
    /// @param recipient The recipient
    /// @param payload The payload
    /// @return The hash
    function _hashFailed(
        string memory clientId,
        bytes memory sender,
        address recipient,
        bytes memory payload
    )
        internal
        pure
        virtual
        returns (bytes32)
    {
        return keccak256(abi.encode(clientId, sender, recipient, payload));
    }

    /// @notice Hash of a message waiting for `resendMessage`
    /// @param clientId The client it was sent through
    /// @param message The message
    /// @return The hash
    function _hashUndelivered(string memory clientId, Message memory message) internal pure virtual returns (bytes32) {
        return keccak256(abi.encode(clientId, message));
    }
}
