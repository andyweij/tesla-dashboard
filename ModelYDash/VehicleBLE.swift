import Foundation
import Security
import TeslaBLEKeyKit

enum DashError: LocalizedError {
    case invalidVIN, missingKey, secureStorage, invalidPacket
    var errorDescription: String? {
        switch self {
        case .invalidVIN: return "請在本機輸入 17 碼 VIN。"
        case .missingKey: return "這支手機還沒有儀表板金鑰。請在 P 檔配對。"
        case .secureStorage: return "無法讀寫此手機的安全鑰匙圈。"
        case .invalidPacket: return "車輛沒有回傳可讀取的車況。"
        }
    }
}

enum VehicleStage: String, Sendable {
    case bluetooth = "藍牙連線"
    case write = "送出配對請求"
    case authenticate = "車機驗證唯讀金鑰"
    case read = "讀取車速檔位"
    case readCharge = "讀取電量"
    case readExtra = "讀取附加資訊"
}

struct VehicleStageError: Error {
    let stage: VehicleStage
    let cause: Error
}

enum VehicleKey {
    private static func item(_ vin: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.modelydash.local-monitor",
         kSecAttrAccount as String: vin,
         kSecAttrSynchronizable as String: false]
    }

    static func load(_ vin: String) throws -> TeslaPrivateKey? {
        var q = item(vin)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw DashError.secureStorage }
        return try TeslaPrivateKey(rawRepresentation: data)
    }

    static func forPairing(_ vin: String) throws -> TeslaPrivateKey {
        if let key = try load(vin) { return key }
        let key = TeslaPrivateKey.generate()
        var q = item(vin)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        q[kSecValueData as String] = key.rawRepresentation
        let status = SecItemAdd(q as CFDictionary, nil)
        if status == errSecDuplicateItem, let existing = try load(vin) { return existing }
        guard status == errSecSuccess else { throw DashError.secureStorage }
        return key
    }
}

// The only vehicle write is the explicit owner's enrollment request, using a read-only role.
@MainActor
final class VehicleBLE {
    private let link: BLEConnection
    private let timeout: TimeInterval
    private var session: TeslaVehicle?

    init(vin: String, timeout: TimeInterval = 12) throws {
        self.timeout = timeout
        link = try BLEConnection(vin: vin, knownPeripheral: Self.savedPeripheral(try vehicleLocalName(forVIN: vin)))
    }

    /// iOS's identifier for the car on this phone, kept so a reconnect in the background, where iOS
    /// does not report scan results, can go straight to the car. Keyed by the car's Bluetooth name.
    private static func peripheralKey(_ localName: String) -> String { "vehiclePeripheral." + localName }

    private static func savedPeripheral(_ localName: String) -> UUID? {
        UserDefaults.standard.string(forKey: peripheralKey(localName)).flatMap(UUID.init(uuidString:))
    }

    private func connectBluetooth() async throws {
        do { try await link.connect(timeout: timeout) }
        catch { throw VehicleStageError(stage: .bluetooth, cause: error) }
        if let id = link.peripheralIdentifier {
            UserDefaults.standard.set(id.uuidString, forKey: Self.peripheralKey(link.localName))
        }
    }

    func requestMonitorPairing(key: TeslaPrivateKey, onSent: () -> Void) async throws -> MonitorPairingResult {
        try await connectBluetooth()
        try Task.checkCancellation()
        let request = try MonitorPairingRequest.bytes(publicKey: key.publicKey)
        // The connection buffers early replies; capture its stream before writing.
        let responses = link.receiveMessages()
        do { try await link.send(request) }
        catch { throw VehicleStageError(stage: .write, cause: error) }
        try Task.checkCancellation()
        onSent()
        do {
            return try await withTimeout(seconds: 40) {
                for await bytes in responses {
                    try Task.checkCancellation()
                    if let result = MonitorPairingRequest.outcome(of: bytes) { return result }
                }
                return .noFinalReply
            }
        } catch TeslaError.timeout {
            return .noFinalReply
        }
    }

    func connect(key: TeslaPrivateKey) async throws {
        try await connectBluetooth()
        try Task.checkCancellation()
        do {
            let client = try TeslaVehicle(connector: link, privateKey: key,
                                          configuration: .init(commandTimeout: 2.5, sessionTimeout: 15))
            session = client
            try await client.connect()
            try await client.startInfotainmentSession()
        } catch { throw VehicleStageError(stage: .authenticate, cause: error) }
    }

    func read(_ category: TeslaVehicle.DashboardCategory) async throws -> CarServer_VehicleData {
        guard let session else { throw DashError.invalidPacket }
        let response: CarServer_Response
        do { response = try await session.readDashboard(category) }
        catch {
            let stage: VehicleStage
            switch category {
            case .drive: stage = .read
            case .charge: stage = .readCharge
            case .climate, .tires: stage = .readExtra
            }
            throw VehicleStageError(stage: stage, cause: error)
        }
        guard case .vehicleData(let data)? = response.responseMsg else { throw DashError.invalidPacket }
        return data
    }

    func close() {
        if let session { session.disconnect() } else { link.close() }
        session = nil
    }
}
