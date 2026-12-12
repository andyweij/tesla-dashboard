import Foundation
import TeslaBLEKeyKit

@main
struct PairingTests {
    static func reply(command: VCSEC_OperationStatus_E = .operationstatusOk,
                      result: VCSEC_OperationStatus_E = .operationstatusOk, info: Int = 0) -> Data {
        var status = VCSEC_WhitelistOperation_status()
        status.operationStatus = result
        status.whitelistOperationInformation = VCSEC_WhitelistOperation_information_E(rawValue: info)!
        var commandStatus = VCSEC_CommandStatus()
        commandStatus.operationStatus = command
        commandStatus.whitelistOperationStatus = status
        var vcsec = VCSEC_FromVCSECMessage()
        vcsec.commandStatus = commandStatus
        return try! vcsec.serializedData()
    }

    static func main() throws {
        let key = Data([0x04] + Array(repeating: UInt8(7), count: 64))

        // Outgoing: bare ToVCSECMessage, present-key, Vehicle Monitor role (as the official SDK).
        let vcsec = try VCSEC_ToVCSECMessage(serializedBytes: MonitorPairingRequest.bytes(publicKey: key))
        precondition(vcsec.signedMessage.signatureType == .presentKey)
        let unsigned = try VCSEC_UnsignedMessage(serializedBytes: vcsec.signedMessage.protobufMessageAsBytes)
        let add = unsigned.whitelistOperation.addKeyToWhitelistAndAddPermissions
        precondition(add.keyRole == .vehicleMonitor && add.key.publicKeyRaw == key)
        precondition(unsigned.whitelistOperation.metadataForKey.keyFormFactor == .iosDevice)

        // Incoming.
        precondition(MonitorPairingRequest.outcome(of: reply()) == .reportedSuccess)
        precondition(MonitorPairingRequest.outcome(of: reply(command: .operationstatusWait)) == nil)
        precondition(MonitorPairingRequest.outcome(of: reply(result: .operationstatusWait)) == nil)
        precondition(MonitorPairingRequest.outcome(of: reply(command: .rror, info: 13)) == .alreadyPaired,
                     "code 13 means the key is already enrolled")
        precondition(MonitorPairingRequest.outcome(of: reply(result: .rror, info: 13)) == .alreadyPaired)
        precondition(MonitorPairingRequest.outcome(of: reply(command: .rror, info: 5))
                     == .reportedFailure(operation: 2, detail: 5))
        // The same replies carried in a RoutableMessage from VCSEC.
        func routed(_ inner: Data, from domain: UniversalMessage_Domain = .vehicleSecurity) -> Data {
            var message = UniversalMessage_RoutableMessage()
            message.fromDestination.domain = domain
            message.toDestination.routingAddress = Data(repeating: 0xA1, count: 16)
            message.protobufMessageAsBytes = inner
            return try! message.serializedData()
        }
        precondition(MonitorPairingRequest.outcome(of: routed(reply())) == .reportedSuccess)
        precondition(MonitorPairingRequest.outcome(of: routed(reply(command: .rror, info: 13))) == .alreadyPaired)
        precondition(MonitorPairingRequest.outcome(of: routed(reply(command: .operationstatusWait))) == nil)
        precondition(MonitorPairingRequest.outcome(of: routed(reply(), from: .infotainment)) == nil)
        let empty = try VCSEC_FromVCSECMessage().serializedData()
        precondition(MonitorPairingRequest.outcome(of: empty) == nil)
        print("PASS: add-key request format, WAIT handling, already-paired code 13, failures, bare and routed replies")
    }
}
