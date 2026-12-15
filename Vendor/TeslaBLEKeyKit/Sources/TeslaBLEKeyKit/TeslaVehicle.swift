import Foundation
import SwiftProtobuf
#if !COCOAPODS
import TeslaBLEKeyKitCore
#endif
#if !COCOAPODS
import TeslaBLEKeyKitCrypto
#endif

public struct TeslaVehicleConfiguration: Sendable, Equatable {
    public var nonceMode: AESGCMNonceMode
    public var commandTimeout: TimeInterval
    public var sessionTimeout: TimeInterval
    
    public init(
        nonceMode: AESGCMNonceMode = .standard12Byte,
        commandTimeout: TimeInterval = 10,
        sessionTimeout: TimeInterval = 15
    ) {
        self.nonceMode = nonceMode
        self.commandTimeout = commandTimeout
        self.sessionTimeout = sessionTimeout
    }
    
    public static let standard = TeslaVehicleConfiguration()
    public static let fourByteNonceBLE = TeslaVehicleConfiguration(nonceMode: .teslaBLE4Byte)
}

public final class TeslaVehicle {
    public static let defaultFlags = UInt32(1 << UniversalMessage_Flags.flagEncryptResponse.rawValue)
    
    private var flags: UInt32
    private let vin: String
    
    private let connector: VehicleConnector
    private let dispatcher: TeslaDispatcher
    private let configuration: TeslaVehicleConfiguration
    
    public init(
        connector: VehicleConnector,
        privateKey: TeslaPrivateKey?,
        configuration: TeslaVehicleConfiguration = .standard
    ) throws {
        self.connector = connector
        self.dispatcher = try TeslaDispatcher(
            connector: connector,
            privateKey: privateKey,
            nonceMode: configuration.nonceMode
        )
        self.configuration = configuration
        self.vin = connector.vin
        self.flags = Self.defaultFlags
    }
    
    public func connect() async throws {
        Log.info("TeslaVehicle connecting, VIN=\(vin)")
        dispatcher.start()
    }

    public func disconnect() {
        Log.info("TeslaVehicle disconnecting, VIN=\(vin)")
        dispatcher.stop()
        connector.close()
    }

    public func startInfotainmentSession() async throws {
        Log.info("Starting Infotainment session")
        try await dispatcher.startSession(
            domain: .infotainment,
            timeout: configuration.sessionTimeout
        )
    }

    public enum DashboardCategory: Sendable { case drive, charge, climate, tires }

    // One category per request, as Tesla's Go SDK GetState does over BLE: a combined
    // drive+charge reply can exceed the 1024-byte BLE frame limit.
    public func readDashboard(_ category: DashboardCategory) async throws -> CarServer_Response {
        var read = CarServer_GetVehicleData()
        switch category {
        case .drive: read.getDriveState = CarServer_GetDriveState()
        case .charge: read.getChargeState = CarServer_GetChargeState()
        case .climate: read.getClimateState = CarServer_GetClimateState()
        case .tires: read.getTirePressureState = CarServer_GetTirePressureState()
        }
        var action = CarServer_VehicleAction()
        action.getVehicleData = read
        // Offer a zlib-compressed reply: an uncompressed drive or charge reply can exceed the car's
        // BLE response cap and come back as fault 25 (RESPONSE_MTU_EXCEEDED). See ZlibReply.
        return try await sendVehicleAction(action, extraFlags: ZlibReply.requestFlags)
    }

    private func sendVehicleAction(_ action: CarServer_VehicleAction,
                                   extraFlags: UInt32 = 0) async throws -> CarServer_Response {
        var carAction = CarServer_Action()
        carAction.vehicleAction = action
        let bytes = try carAction.serializedData()
        return try await getInfotainmentResult(payload: bytes, auth: connector.preferredAuthMethod.internalAuthMethod,
                                               extraFlags: extraFlags)
    }

    private func getInfotainmentResult(
        payload: Data,
        auth: AuthMethod,
        extraFlags: UInt32
    ) async throws -> CarServer_Response {
        let deadline = ProcessInfo.processInfo.systemUptime + configuration.commandTimeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            do {
                let receiver = try await getReceiver(
                    domain: .infotainment,
                    payload: payload,
                    auth: auth,
                    extraFlags: extraFlags
                )
                defer { receiver.close() }
                return try await readInfotainmentResponse(receiver: receiver)
            } catch {
                guard shouldRetry(error) else {
                    throw error
                }
                Log.debug("Infotainment command retrying:", Log.errorSummary(error))
                try await Task.sleep(nanoseconds: UInt64(connector.retryInterval * 1_000_000_000))
            }
        }
        throw TeslaError.timeout
    }

    private func readInfotainmentResponse(
        receiver: ResponseReceiver
    ) async throws -> CarServer_Response {
        try await withTimeout(seconds: configuration.commandTimeout) {
            for await message in receiver.messages() {
                return try carServerResponse(from: message)
            }
            throw TeslaError.notConnected
        }
    }

    private func getReceiver(
        domain: TeslaDomain,
        payload: Data,
        auth: AuthMethod,
        extraFlags: UInt32
    ) async throws -> ResponseReceiver {
        var message = UniversalMessage_RoutableMessage()
        message.toDestination.domain = domain
        message.protobufMessageAsBytes = payload
        message.flags = flags | extraFlags
        return try await dispatcher.send(
            message,
            auth: auth,
            timeout: configuration.commandTimeout
        )
    }
}
