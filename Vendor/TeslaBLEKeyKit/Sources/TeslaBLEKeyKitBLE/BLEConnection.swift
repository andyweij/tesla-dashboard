@preconcurrency import CoreBluetooth
import Foundation
#if !COCOAPODS
import TeslaBLEKeyKitCore
#endif

public final class BLEConnection: NSObject, VehicleConnector, @unchecked Sendable {
    public static let vehicleServiceUUID = CBUUID(string: "00000211-b2d1-43f0-9b88-960cebf8b91e")
    public static let toVehicleCharacteristicUUID = CBUUID(string: "00000212-b2d1-43f0-9b88-960cebf8b91e")
    public static let fromVehicleCharacteristicUUID = CBUUID(string: "00000213-b2d1-43f0-9b88-960cebf8b91e")

    public var vin: String
    public let localName: String
    public let retryInterval: TimeInterval
    public let allowedLatency: TimeInterval
    public let preferredAuthMethod: ConnectorAuthMethod = .aesGCM

    /// How long an unacknowledged write may take before the link is closed. A short radio gap can recover;
    /// iOS reports a link that is really gone by itself.
    private static let writeTimeout: TimeInterval = 8

    private let queue = DispatchQueue(label: "TeslaBLEKeyKit.BLEConnection")
    private var central: CBCentralManager?
    private var targetLocalName: String
    private var peripheral: CBPeripheral?
    private let knownPeripheral: UUID?
    private var txCharacteristic: CBCharacteristic?
    private var rxCharacteristic: CBCharacteristic?
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var pendingWriteID: UUID?
    private var writeContinuations: [CheckedContinuation<Void, Error>] = []
    private var framer = BLEFramer()
    private var blockLength = 20
    private var receiveContinuation: AsyncStream<Data>.Continuation?
    private var receiveStreamStorage: AsyncStream<Data>!

    public init(
        vin: String,
        knownPeripheral: UUID? = nil,
        retryInterval: TimeInterval = 1,
        allowedLatency: TimeInterval = 4
    ) throws {
        self.vin = vin
        self.knownPeripheral = knownPeripheral
        self.targetLocalName = try vehicleLocalName(forVIN: vin)
        self.localName = self.targetLocalName
        self.retryInterval = retryInterval
        self.allowedLatency = allowedLatency
        super.init()
        self.receiveStreamStorage = AsyncStream { [weak self] continuation in
            self?.queue.async {
                self?.receiveContinuation = continuation
            }
        }
    }

    public init(
        advertisement: VehicleAdvertisement,
        retryInterval: TimeInterval = 1,
        allowedLatency: TimeInterval = 4
    ) {
        self.vin = advertisement.localName
        self.knownPeripheral = advertisement.identifier
        self.localName = advertisement.localName
        self.targetLocalName = advertisement.localName
        self.retryInterval = retryInterval
        self.allowedLatency = allowedLatency
        super.init()
        self.receiveStreamStorage = AsyncStream { [weak self] continuation in
            self?.queue.async {
                self?.receiveContinuation = continuation
            }
        }
    }

    public init(
        localName: String,
        retryInterval: TimeInterval = 1,
        allowedLatency: TimeInterval = 4
    ) throws {
        guard localName.count == 18,
              localName.hasPrefix("S"),
              localName.hasSuffix("C") else {
            throw TeslaError.invalidVIN
        }
        self.vin = localName
        self.knownPeripheral = nil
        self.localName = localName
        self.targetLocalName = localName
        self.retryInterval = retryInterval
        self.allowedLatency = allowedLatency
        super.init()
        self.receiveStreamStorage = AsyncStream { [weak self] continuation in
            self?.queue.async {
                self?.receiveContinuation = continuation
            }
        }
    }

    /// The attached peripheral's identifier on this phone; pass it as `knownPeripheral` next time.
    public var peripheralIdentifier: UUID? {
        queue.sync { peripheral?.identifier }
    }

    public func connect(timeout: TimeInterval = 20) async throws {
        Log.info("Connecting to \(targetLocalName), timeout=\(timeout)s")
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async {
                    self.connectContinuation = continuation
                    self.queue.asyncAfter(deadline: .now() + timeout) {
                        guard self.connectContinuation != nil else { return }
                        self.resumeConnect(with: TeslaError.timeout)
                        self.close()
                    }
                    if self.central == nil {
                        self.central = CBCentralManager(delegate: self, queue: self.queue)
                    } else if let central = self.central {
                        self.handleCentralState(central.state)
                    }
                }
            }
        }, onCancel: {
            self.close()
        })
    }

    public func receiveMessages() -> AsyncStream<Data> {
        receiveStreamStorage
    }

    public func send(_ message: Data) async throws {
        Log.debug("TX \(Log.dataSummary(message)), blockLength=\(blockLength)")
        let framed = try BLEFramer.encode(message)
        var chunks: [Data] = []
        var offset = 0
        while offset < framed.count {
            let end = min(offset + blockLength, framed.count)
            chunks.append(Data(framed[framed.index(framed.startIndex, offsetBy: offset)..<framed.index(framed.startIndex, offsetBy: end)]))
            offset = end
        }

        for chunk in chunks {
            try await write(chunk)
        }
    }

    public func close() {
        Log.info("Closing BLE connection to \(targetLocalName)")
        queue.async {
            self.central?.stopScan()
            if let peripheral = self.peripheral {
                self.central?.cancelPeripheralConnection(peripheral)
            }
            self.receiveContinuation?.finish()
            self.receiveContinuation = nil
            self.resumeConnect(with: TeslaError.notConnected)
            for continuation in self.writeContinuations {
                continuation.resume(throwing: TeslaError.notConnected)
            }
            self.writeContinuations.removeAll()
            self.pendingWriteID = nil
            self.peripheral = nil
            self.txCharacteristic = nil
            self.rxCharacteristic = nil
        }
    }

    private func write(_ chunk: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let peripheral = self.peripheral, let tx = self.txCharacteristic else {
                    continuation.resume(throwing: TeslaError.notConnected)
                    return
                }
                guard self.pendingWriteID == nil else {
                    continuation.resume(throwing: TeslaError.notConnected)
                    return
                }
                let id = UUID()
                self.pendingWriteID = id
                self.writeContinuations.append(continuation)
                self.queue.asyncAfter(deadline: .now() + Self.writeTimeout) {
                    guard self.pendingWriteID == id else { return }
                    self.close()
                }
                peripheral.writeValue(chunk, for: tx, type: .withResponse)
            }
        }
    }

    private func startScan() {
        guard let central, peripheral == nil else { return }
        // The phone may already hold a link to the car (e.g. the Tesla app's phone key);
        // iOS does not report such a peripheral in scan results, so look for it first.
        if let connected = central.retrieveConnectedPeripherals(withServices: [Self.vehicleServiceUUID])
            .first(where: { $0.identifier == knownPeripheral || $0.name == targetLocalName }) {
            Log.debug("Vehicle already connected at system level, attaching")
            attach(connected, using: central)
            return
        }
        // In the background iOS reports nothing for a scan without service UUIDs, so a car seen before is
        // connected to directly: iOS completes that request when the car is in range, also in the background.
        // The scan below still runs in case the car's identifier changed.
        if let knownPeripheral,
           let known = central.retrievePeripherals(withIdentifiers: [knownPeripheral]).first {
            Log.debug("Connecting to the known vehicle without waiting for a scan result")
            attach(known, using: central)
        }
        // Duplicates allowed: the local name may only arrive in a later packet or scan response.
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    private func attach(_ peripheral: CBPeripheral, using central: CBCentralManager) {
        central.stopScan()
        self.peripheral = peripheral
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    private func handleCentralState(_ state: CBManagerState) {
        Log.debug("Central state: \(state.rawValue)")
        switch state {
        case .poweredOn:
            startScan()
        case .unauthorized:
            resumeConnect(with: TeslaError.bluetoothUnauthorized)
        case .poweredOff:
            resumeConnect(with: TeslaError.bluetoothPoweredOff)
        case .unsupported:
            resumeConnect(with: TeslaError.bluetoothUnsupported)
        case .resetting, .unknown:
            break
        @unknown default:
            resumeConnect(with: TeslaError.bluetoothUnavailable)
        }
    }

    private func resumeConnect() {
        guard let continuation = connectContinuation else { return }
        connectContinuation = nil
        continuation.resume()
    }

    private func resumeConnect(with error: Error) {
        guard let continuation = connectContinuation else { return }
        connectContinuation = nil
        continuation.resume(throwing: error)
    }
}

extension BLEConnection: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        queue.async {
            self.handleCentralState(central.state)
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        queue.async {
            guard self.connectContinuation != nil, self.peripheral?.state != .connected else { return }
            let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
            guard localName == self.targetLocalName else { return }

            let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true
            Log.debug("Discovered \(localName ?? "nil"), RSSI=\(RSSI), connectable=\(connectable)")
            guard connectable else {
                Log.error("Device not connectable (max BLE connections exceeded)")
                self.resumeConnect(with: TeslaError.maxBLEConnectionsExceeded)
                return
            }

            if let pending = self.peripheral {
                // Already being connected to; a different identifier means the remembered one is out of date.
                guard pending.identifier != peripheral.identifier else { return }
                central.cancelPeripheralConnection(pending)
            }
            self.attach(peripheral, using: central)
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Log.debug("Peripheral connected, discovering services")
        queue.async {
            guard peripheral.identifier == self.peripheral?.identifier else { return }
            central.stopScan()
            peripheral.discoverServices([Self.vehicleServiceUUID])
        }
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Log.error("Failed to connect peripheral:", error.map { Log.errorSummary($0) } ?? "unknown")
        queue.async {
            guard peripheral.identifier == self.peripheral?.identifier else { return }
            self.resumeConnect(with: error ?? TeslaError.notConnected)
        }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Log.info("Peripheral disconnected:", error.map { Log.errorSummary($0) } ?? "clean")
        queue.async {
            guard peripheral.identifier == self.peripheral?.identifier else { return }
            for continuation in self.writeContinuations {
                continuation.resume(throwing: error ?? TeslaError.notConnected)
            }
            self.writeContinuations.removeAll()
            self.pendingWriteID = nil
            self.receiveContinuation?.finish()
            self.resumeConnect(with: error ?? TeslaError.notConnected)
        }
    }
}

extension BLEConnection: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        queue.async {
            if let error {
                self.resumeConnect(with: error)
                return
            }
            guard let service = peripheral.services?.first(where: { $0.uuid == Self.vehicleServiceUUID }) else {
                self.resumeConnect(with: TeslaError.missingCharacteristic)
                return
            }
            peripheral.discoverCharacteristics(
                [Self.toVehicleCharacteristicUUID, Self.fromVehicleCharacteristicUUID],
                for: service
            )
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        queue.async {
            if let error {
                Log.error("Characteristic discovery failed:", Log.errorSummary(error))
                self.resumeConnect(with: error)
                return
            }
            for characteristic in service.characteristics ?? [] {
                if characteristic.uuid == Self.toVehicleCharacteristicUUID {
                    self.txCharacteristic = characteristic
                } else if characteristic.uuid == Self.fromVehicleCharacteristicUUID {
                    self.rxCharacteristic = characteristic
                }
            }
            guard let rx = self.rxCharacteristic, self.txCharacteristic != nil else {
                Log.error("Missing TX/RX characteristics")
                self.resumeConnect(with: TeslaError.missingCharacteristic)
                return
            }
            self.blockLength = max(1, min(peripheral.maximumWriteValueLength(for: .withResponse), BLEFramer.maximumMessageSize))
            Log.debug("Characteristics ready, blockLength=\(self.blockLength)")
            peripheral.setNotifyValue(true, for: rx)
        }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        queue.async {
            if let error {
                self.resumeConnect(with: error)
                return
            }
            guard characteristic.uuid == Self.fromVehicleCharacteristicUUID, characteristic.isNotifying else {
                self.resumeConnect(with: TeslaError.missingCharacteristic)
                return
            }
            self.resumeConnect()
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        queue.async {
            guard !self.writeContinuations.isEmpty else { return }
            self.pendingWriteID = nil
            let continuation = self.writeContinuations.removeFirst()
            if let error {
                continuation.resume(throwing: error)
            } else {
                continuation.resume()
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        queue.async {
            guard error == nil, characteristic.uuid == Self.fromVehicleCharacteristicUUID, let value = characteristic.value else {
                if let error { Log.error("RX notification error:", Log.errorSummary(error)) }
                return
            }
            do {
                let messages = try self.framer.receive(value)
                for message in messages {
                    Log.debug("RX \(Log.dataSummary(message))")
                    self.receiveContinuation?.yield(message)
                }
            } catch {
                // A bad frame must not end the stream: later replies would be lost and every read would time out.
                Log.error("Framer error:", Log.errorSummary(error))
            }
        }
    }
}
