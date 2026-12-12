import Foundation
import TeslaBLEKeyKit

enum MonitorPairingResult: Sendable, Equatable {
    case reportedSuccess
    case alreadyPaired
    case reportedFailure(operation: Int, detail: Int)
    case noFinalReply
}

// The unsigned, card-confirmed add-key request for a read-only Vehicle Monitor key.
// Sent as a bare ToVCSECMessage, as teslamotors/vehicle-command SendAddKeyRequestWithRole does.
enum MonitorPairingRequest {
    // WhitelistOperation_information: the key is already on the vehicle's whitelist.
    static let alreadyOnWhitelist = 13

    static func bytes(publicKey: Data) throws -> Data {
        var permission = VCSEC_PermissionChange()
        permission.key.publicKeyRaw = publicKey
        permission.keyRole = .vehicleMonitor
        var operation = VCSEC_WhitelistOperation()
        operation.addKeyToWhitelistAndAddPermissions = permission
        operation.metadataForKey.keyFormFactor = .iosDevice
        var payload = VCSEC_UnsignedMessage()
        payload.whitelistOperation = operation
        var signed = VCSEC_SignedMessage()
        signed.signatureType = .presentKey
        signed.protobufMessageAsBytes = try payload.serializedData()
        var envelope = VCSEC_ToVCSECMessage()
        envelope.signedMessage = signed
        return try envelope.serializedData()
    }

    // Treat only a final whitelist-operation status as a pairing outcome.
    // The result is not a substitute for the authenticated data handshake.
    // Accepts a bare FromVCSECMessage or one carried in a RoutableMessage from the VCSEC domain.
    // Their field numbers do not overlap, so one format never decodes as the other.
    static func outcome(of bytes: Data) -> MonitorPairingResult? {
        if let result = outcome(ofVCSEC: bytes) { return result }
        guard let message = try? UniversalMessage_RoutableMessage(serializedBytes: bytes),
              message.fromDestination.domain == .vehicleSecurity,
              case .protobufMessageAsBytes(let payload)? = message.payload else { return nil }
        return outcome(ofVCSEC: payload)
    }

    private static func outcome(ofVCSEC bytes: Data) -> MonitorPairingResult? {
        guard let response = try? VCSEC_FromVCSECMessage(serializedBytes: bytes),
              case .commandStatus(let command)? = response.subMessage,
              case .whitelistOperationStatus(let result)? = command.subMessage else { return nil }
        if command.operationStatus == .operationstatusWait || result.operationStatus == .operationstatusWait {
            return nil
        }
        let detail = result.whitelistOperationInformation.rawValue
        if detail == alreadyOnWhitelist { return .alreadyPaired }
        let operation = command.operationStatus == .operationstatusOk
            ? result.operationStatus.rawValue : command.operationStatus.rawValue
        return operation == 0 && detail == 0 ? .reportedSuccess : .reportedFailure(operation: operation, detail: detail)
    }
}
