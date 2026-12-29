import Foundation
import Combine
import TeslaBLEKeyKit

@MainActor
final class DashModel: ObservableObject {
    enum State: Equatable { case idle, pairing, confirmKey, connecting, live, demo, failed }
    @Published var state: State = .idle
    @Published var sample = DashSample()
    @Published var message = "請停車後設定。"
    private var job: Task<Void, Never>?
    private var link: VehicleBLE?
    private var generation = UUID()
    /// Connection events, kept on this phone (Settings › 連線紀錄).
    let log = ConnectionLog()
    /// Trips recorded from live readings, and sample trips shown in demo mode.
    let trips = TripStore()
    private(set) lazy var demoTrips = TripStore.demo()
    private var connectedSince: Date?
    /// Progress on the car's navigation route. Survives reconnects; demo mode has its own.
    private var liveJourney = Journey()
    private var demoJourney = Journey()
    /// Camera shown on part of the demo drive.
    private(set) var demoAlert: CameraAlert?
    var journey: Journey {
        switch state {
        case .demo: return demoJourney
        case .live, .connecting: return liveJourney
        default: return Journey()
        }
    }

    var busy: Bool { [.pairing, .connecting, .live, .demo].contains(state) }

    static func validatedVIN(_ value: String) throws -> String {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let alphabet = Set("0123456789ABCDEFGHJKLMNPRSTUVWXYZ")
        guard raw.count == 17, raw.allSatisfy(alphabet.contains) else { throw DashError.invalidVIN }
        return raw
    }

    func stop(_ reason: String = "已中斷；不顯示舊讀數。") {
        if state == .live || state == .connecting { record(.stopped, reason) }
        trips.flush()
        connectedSince = nil
        generation = UUID()
        job?.cancel()
        job = nil
        link?.close()
        link = nil
        sample = DashSample()
        state = .idle
        message = reason
    }

    func pair(_ value: String) {
        run(.pairing, value: value, initial: "正在送出唯讀配對請求…") { [weak self] vin, link, id in
            let key = try VehicleKey.forPairing(vin)
            let result = try await link.requestMonitorPairing(key: key) { [weak self] in
                guard let self, generation == id else { return }
                message = "請求已送出。請在中控感應原廠卡片並依提示確認，App 最多等 40 秒。"
            }
            guard let self, generation == id else { return }
            endLink()
            switch result {
            case .reportedSuccess:
                state = .confirmKey
                message = "車機回報接受。請按「連線讀車況」驗證。"
            case .reportedFailure(let operation, let detail):
                state = .failed
                message = "車機回報未接受配對（代碼 \(operation)/\(detail)）。不改用其他權限。"
            case .alreadyPaired:
                state = .confirmKey
                message = "車上已有這支手機的唯讀金鑰（代碼 13）。請按「連線讀車況」驗證。"
            case .noFinalReply:
                state = .confirmKey
                message = "沒收到車機最終回覆，不代表拒絕。若中控已確認，可按「連線讀車況」驗證。"
            }
        }
    }

    func connect(_ value: String) {
        run(.connecting, value: value, initial: "正在驗證唯讀金鑰…") { [weak self] vin, first, id in
            guard let key = try VehicleKey.load(vin) else { throw DashError.missingKey }
            var link = first
            var failures = 0
            // When the run of failures began, and whether the car was moving just before it.
            var lostAt: Date?
            var lostWhileDriving = false
            self?.connectedSince = Date()
            while true {
                var logged = false
                do {
                    try await link.connect(key: key)
                    guard let self, generation == id else { return }
                    try await poll(link, id: id) {
                        if !logged {
                            self.record(.connected, failures > 0 ? "自動重連成功（第 \(failures) 次）" : "")
                            logged = true
                        }
                        failures = 0
                        lostAt = nil
                    }
                    return
                } catch {
                    // A dropped link or a missed reply (for example while waiting at a light) reconnects
                    // on its own; permanent problems (no key, Bluetooth off, refused) still stop here.
                    guard let self, generation == id, !Task.isCancelled else { return }
                    if failures == 0 {
                        lostAt = Date()
                        lostWhileDriving = ReconnectPolicy.driving(gear: sample.gear)
                    }
                    failures += 1
                    let elapsed = Date().timeIntervalSince(lostAt ?? Date())
                    guard Self.isTransient(error),
                          ReconnectPolicy.keepTrying(failures: failures, elapsed: elapsed, driving: lostWhileDriving)
                    else { throw error }
                    let reason = Self.vehicleMessage(error).trimmingCharacters(in: CharacterSet(charactersIn: "。"))
                    record(.reconnecting, "\(reason)（第 \(failures) 次重連）")
                    link.close()
                    sample = DashSample()
                    state = .connecting
                    message = "連線中斷（\(reason)），自動重新連線中（第 \(failures) 次）…"
                    try await Task.sleep(nanoseconds: UInt64(ReconnectPolicy.delay(failures: failures) * 1_000_000_000))
                    guard generation == id else { return }
                    link = try VehicleBLE(vin: vin, timeout: ReconnectPolicy.timeout(driving: lostWhileDriving))
                    self.link = link
                }
            }
        }
    }

    static func isTransient(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        let cause = (error as? VehicleStageError)?.cause ?? error
        if let local = cause as? DashError { return local == .invalidPacket }
        guard let ble = cause as? TeslaError else { return true }
        switch ble {
        case .bluetoothUnauthorized, .bluetoothPoweredOff, .bluetoothUnsupported, .bluetoothUnavailable,
             .keyNotPaired, .invalidVIN, .missingPrivateKey, .maxBLEConnectionsExceeded, .whitelistError:
            return false
        case .protocolFault(let code):
            return code == responseMTUExceeded
        default:
            return true
        }
    }

    /// Reads until cancelled. Throws after two drive reads in a row fail, so one missed reply
    /// does not end the connection. Calls `succeeded` after every good drive read.
    private func poll(_ link: VehicleBLE, id: UUID, succeeded: () -> Void) async throws {
        var missed = 0
        // Slower categories: at most one of these per loop, so speed keeps its ~1 s cadence.
        var slow = SlowReads()
        while !Task.isCancelled && generation == id {
            let now = Date()
            var oversized = false
            do {
                let data = try await link.read(.drive)
                guard generation == id else { return }
                missed = 0
                succeeded()
                if data.hasDriveState {
                    let d = data.driveState
                    let mph = d.optionalSpeedFloat != nil ? Double(d.speedFloat)
                            : d.optionalSpeed != nil ? Double(d.speed) : nil
                    sample.speed = DashSample.kmh(mph)
                    switch d.shiftState.type {
                    case .p?: sample.gear = "P"
                    case .r?: sample.gear = "R"
                    case .n?: sample.gear = "N"
                    case .d?: sample.gear = "D"
                    default: sample.gear = nil
                    }
                    sample.powerKW = DashSample.power(d.optionalPower != nil ? Int(d.power) : nil)
                    let minutes = d.optionalActiveRouteMinutesToArrival != nil
                        ? Double(d.activeRouteMinutesToArrival) : nil
                    sample.navMinutes = minutes.flatMap { $0.isFinite && (0...6000).contains($0) ? Int($0.rounded()) : nil }
                    sample.navKm = DashSample.km(d.optionalActiveRouteMilesToArrival != nil
                                                 ? Double(d.activeRouteMilesToArrival) : nil)
                    sample.navArrivalPercent = DashSample.arrivalPercent(d.optionalActiveRouteEnergyAtArrival != nil
                                                                         ? Double(d.activeRouteEnergyAtArrival) : nil)
                    sample.navDelayMinutes = DashSample.delayMinutes(d.optionalActiveRouteTrafficMinutesDelay != nil
                                                                     ? Double(d.activeRouteTrafficMinutesDelay) : nil)
                    let end = d.hasActiveRouteCoordinates && sample.navKm != nil
                        ? HomePlace(latitude: Double(d.activeRouteCoordinates.latitude),
                                    longitude: Double(d.activeRouteCoordinates.longitude)) : nil
                    sample.navLatitude = end?.latitude
                    sample.navLongitude = end?.longitude
                    let destination = d.optionalActiveRouteDestination != nil ? d.activeRouteDestination : nil
                    sample.odometerKm = DashSample.odometerKm(d.optionalOdometerInHundredthsOfAMile != nil
                                                              ? Int(d.odometerInHundredthsOfAMile) : nil)
                    // Phone receive time: the car's own timestamp can lag or differ from the phone clock,
                    // which would make fresh readings look stale.
                    sample.driveTime = Date()
                    // Climate values that stopped updating must not count as still current.
                    let climate = sample.display(at: Date())
                    trips.ingest(.init(time: sample.driveTime ?? Date(), gear: sample.gear, speed: sample.speed,
                                       powerKW: sample.powerKW, odometerKm: sample.odometerKm,
                                       battery: sample.battery, outsideTemp: climate.outsideTemp,
                                       insideTemp: climate.insideTemp, climateOn: climate.climateOn,
                                       tempSetting: climate.tempSetting, rangeKm: sample.rangeKm))
                    liveJourney.ingest(.init(time: sample.driveTime ?? Date(), gear: sample.gear, speed: sample.speed,
                                             odometerKm: sample.odometerKm, navKm: sample.navKm,
                                             navMinutes: sample.navMinutes, destination: destination,
                                             home: sample.navKm != nil
                                                && HomePlace.isHome(name: destination, latitude: end?.latitude,
                                                                    longitude: end?.longitude, saved: HomePlace.load())))
                } else {
                    sample.speed = nil
                    sample.gear = nil
                    sample.powerKW = nil
                    sample.clearRoute()
                    sample.odometerKm = nil
                    sample.driveTime = nil
                }
            } catch where Self.isOversizedReply(error) {
                // The car still refused the drive reply as too large (even with compression offered).
                // Blank speed/gear, but keep reading the rest and keep retrying.
                guard generation == id else { return }
                oversized = true
                sample.speed = nil
                sample.gear = nil
                sample.powerKW = nil
                sample.clearRoute()
                sample.odometerKm = nil
                sample.driveTime = nil
            } catch where Self.isTransient(error) && missed < 1 {
                // One missed reply: try again shortly instead of dropping the connection.
                guard generation == id else { return }
                record(.missed, Self.vehicleMessage(error).trimmingCharacters(in: CharacterSet(charactersIn: "。")))
                missed += 1
                try await Task.sleep(nanoseconds: 300_000_000)
                continue
            }
            // A failure only blanks that card; it is retried later with a longer wait.
            if let category = slow.next(at: now) {
                let data = try? await link.read(category)
                guard generation == id else { return }
                let ok = data.map { self.apply(category, $0) } ?? false
                slow.finished(category, at: Date(), ok: ok)
            }
            if oversized {
                if sample.battery != nil { state = .live }
                message = Self.oversizedMessage
            } else {
                guard sample.gear != nil || sample.speed != nil || sample.battery != nil else {
                    throw DashError.invalidPacket
                }
                state = .live
                message = "車輛資料 · 藍牙直連"
            }
            try await Task.sleep(nanoseconds: 950_000_000)
        }
    }

    private func record(_ kind: ConnectionEvent.Kind, _ detail: String) {
        let now = Date()
        log.add(ConnectionEvent(time: now, kind: kind, detail: detail,
                                speed: sample.speed, gear: sample.gear,
                                sinceConnect: connectedSince.map { now.timeIntervalSince($0) }))
    }

    /// Stores one slower reply. Returns false when the reply had none of the fields we show.
    private func apply(_ category: TeslaVehicle.DashboardCategory, _ data: CarServer_VehicleData) -> Bool {
        switch category {
        case .charge:
            guard data.hasChargeState else { return false }
            let c = data.chargeState
            let battery = DashSample.percent(c.optionalBatteryLevel != nil ? Int(c.batteryLevel) : nil)
            let range = DashSample.km(c.optionalBatteryRange != nil ? Double(c.batteryRange) : nil)
            guard battery != nil || range != nil else { return false }
            sample.battery = battery
            sample.rangeKm = range.map { Int($0.rounded()) }
            sample.chargeTime = Date()
        case .climate:
            guard data.hasClimateState else { return false }
            let c = data.climateState
            let outside = DashSample.celsius(c.optionalOutsideTempCelsius != nil ? Double(c.outsideTempCelsius) : nil)
            let inside = DashSample.celsius(c.optionalInsideTempCelsius != nil ? Double(c.insideTempCelsius) : nil)
            guard outside != nil || inside != nil else { return false }
            sample.outsideTemp = outside
            sample.insideTemp = inside
            sample.climateOn = c.optionalIsClimateOn != nil ? c.isClimateOn : nil
            sample.tempSetting = DashSample.celsius(c.optionalDriverTempSetting != nil
                                                    ? Double(c.driverTempSetting) : nil)
            sample.climateTime = Date()
        case .tires:
            guard data.hasTirePressureState else { return false }
            let t = data.tirePressureState
            let tires = DashSample.TirePressure(
                frontLeft: DashSample.bar(t.optionalTpmsPressureFl != nil ? Double(t.tpmsPressureFl) : nil),
                frontRight: DashSample.bar(t.optionalTpmsPressureFr != nil ? Double(t.tpmsPressureFr) : nil),
                rearLeft: DashSample.bar(t.optionalTpmsPressureRl != nil ? Double(t.tpmsPressureRl) : nil),
                rearRight: DashSample.bar(t.optionalTpmsPressureRr != nil ? Double(t.tpmsPressureRr) : nil))
            guard !tires.isEmpty else { return false }
            sample.tires = tires
            sample.tireTime = Date()
        case .drive:
            return false
        }
        return true
    }

    private func run(_ newState: State, value: String, initial: String,
                     operation: @escaping @MainActor (String, VehicleBLE, UUID) async throws -> Void) {
        stop()
        let id = generation
        do {
            let vin = try Self.validatedVIN(value)
            let fresh = try VehicleBLE(vin: vin)
            link = fresh
            state = newState
            message = initial
            job = Task { [weak self] in
                do {
                    try await operation(vin, fresh, id)
                } catch {
                    guard let self, generation == id else { return }
                    let failedMessage = Self.vehicleMessage(error)
                    if newState == .connecting { record(.failed, failedMessage) }
                    connectedSince = nil
                    endLink()
                    sample = DashSample()
                    state = .failed
                    message = failedMessage
                }
            }
        } catch {
            state = .failed
            message = (error as? DashError)?.errorDescription ?? "無法開始藍牙操作。"
        }
    }

    /// Schedules the slower categories: battery every 15 s, outside temperature every 30 s,
    /// tyre pressure every 60 s. A failed category waits four times as long before retrying.
    struct SlowReads {
        private static let intervals: [(TeslaVehicle.DashboardCategory, TimeInterval)] =
            [(.charge, 15), (.climate, 30), (.tires, 60)]
        private var due: [TeslaVehicle.DashboardCategory: Date] = [:]

        func next(at now: Date) -> TeslaVehicle.DashboardCategory? {
            Self.intervals.first { (due[$0.0] ?? .distantPast) <= now }?.0
        }

        mutating func finished(_ category: TeslaVehicle.DashboardCategory, at now: Date, ok: Bool) {
            let interval = Self.intervals.first { $0.0 == category }?.1 ?? 30
            due[category] = now.addingTimeInterval(ok ? interval : interval * 4)
        }
    }

    static let responseMTUExceeded = 25
    static let oversizedMessage = "車速檔位回覆超過車機藍牙大小上限（代碼 25），已要求壓縮仍未通過，重試中。"

    private static func isOversizedReply(_ error: Error) -> Bool {
        let cause = (error as? VehicleStageError)?.cause ?? error
        return (cause as? TeslaError) == .protocolFault(responseMTUExceeded)
    }

    private static func vehicleMessage(_ error: Error) -> String {
        if let staged = error as? VehicleStageError {
            if let ble = staged.cause as? TeslaError {
                switch ble {
                case .timeout, .scanTimedOut: return "\(staged.stage.rawValue)逾時。"
                default: break
                }
            }
            return "\(staged.stage.rawValue)：\(vehicleMessage(staged.cause))"
        }
        if let local = error as? DashError { return local.errorDescription ?? "無法讀取車況。" }
        guard let ble = error as? TeslaError else {
            // Usually iOS ending the link (CBErrorDomain 6: timed out, 7: closed by the car).
            let system = error as NSError
            return "藍牙讀取失敗（\(system.domain) \(system.code)）。"
        }
        switch ble {
        case .bluetoothUnauthorized: return "此 App 沒有藍牙權限，請到 iPhone 設定開啟。"
        case .bluetoothPoweredOff: return "藍牙尚未開啟。"
        case .notConnected: return "藍牙連線已中斷，或車子沒有確認收到請求。"
        case .keyNotPaired: return "車輛尚未接受這支手機的唯讀金鑰。請查看中控。"
        case .maxBLEConnectionsExceeded: return "車輛藍牙連線已滿。先停止另一支手機的儀表板。"
        case .protocolFault(responseMTUExceeded): return oversizedMessage
        case .protocolFault(let code): return "車輛拒絕讀取（代碼 \(code)）。不會改用車主權限。"
        case .timeout, .scanTimedOut: return "連線或讀取逾時。確認 VIN、車輛清醒及配對後再試。"
        default: return "藍牙未能回傳可用車況。請停車後重新連線。"
        }
    }

    private func endLink() {
        link?.close()
        link = nil
        job = nil
    }

    func demo() {
        stop()
        state = .demo
        message = "示範資料 · 未連車"
        let id = generation
        // "uiJourney" (0–1) can be passed as a launch argument to start part-way (automated screenshots).
        let skipped = Int(UserDefaults.standard.double(forKey: "uiJourney") * Double(DemoDrive.drivingSteps))
        demoJourney = Journey()
        if skipped > 0 {
            for step in 0..<(DemoDrive.parkedSteps + skipped) {
                let time = Date().addingTimeInterval(Double(step - DemoDrive.parkedSteps - skipped))
                demoJourney.ingest(DemoDrive.reading(step, at: time))
            }
        }
        job = Task { [weak self] in
            var step = skipped > 0 ? DemoDrive.parkedSteps + skipped : 0
            // Every other drive in the demo goes home.
            var lap = 0
            while let self, !Task.isCancelled, generation == id {
                let now = Date()
                if step == 0 { demoJourney = Journey() }
                let r = DemoDrive.reading(step, at: now, home: lap % 2 == 1)
                demoJourney.ingest(r)
                demoAlert = DemoDrive.cameraDistance(step).map(CameraAlert.demo)
                sample = DashSample(speed: r.speed, gear: r.gear,
                                    battery: 72, driveTime: now, chargeTime: now,
                                    powerKW: DemoDrive.power(step),
                                    navMinutes: r.navMinutes, navKm: r.navKm,
                                    navArrivalPercent: r.navKm == nil ? nil : 63,
                                    navDelayMinutes: r.navKm == nil ? nil : lap % 2 == 1 ? 0 : 4, rangeKm: 341,
                                    outsideTemp: 21.5, insideTemp: 24, climateOn: true,
                                    tempSetting: 23.5, climateTime: now,
                                    tires: .init(frontLeft: 2.9, frontRight: 2.9, rearLeft: 2.8, rearRight: 2.9),
                                    tireTime: now, odometerKm: r.odometerKm)
                step = (step + 1) % DemoDrive.steps
                if step == 0 { lap += 1 }
                do { try await Task.sleep(nanoseconds: 950_000_000) } catch { break }
            }
        }
    }
}

/// Sample drive for demo mode, about a minute long and repeating: set off, drive with stops, arrive.
private enum DemoDrive {
    static let parkedSteps = 4, drivingSteps = 56, arrivedSteps = 10
    static var steps: Int { parkedSteps + drivingSteps + arrivedSteps }
    private static let km = 9.6
    private static let speeds = [0, 18, 32, 49, 55, 52, 40, 22, 0, 0, 0, 0, 0, 0]
    private static let powers = [0, 38, 22, 15, 9, 6, -12, -18, 0, 0, 0, 0, 0, 0]

    private static func driving(_ step: Int) -> Int? {
        (parkedSteps..<parkedSteps + drivingSteps).contains(step) ? step - parkedSteps : nil
    }

    static func power(_ step: Int) -> Int { driving(step).map { powers[$0 % powers.count] } ?? 0 }

    /// Metres to the camera on the middle part of the drive; it only comes closer while moving.
    static func cameraDistance(_ step: Int) -> Double? {
        let last = 21
        guard let i = driving(step), (14...last).contains(i) else { return nil }
        func travelled(_ range: Range<Int>) -> Double { Double(range.reduce(0) { $0 + speeds[$1 % speeds.count] }) }
        return 500 * travelled(i..<last) / travelled(14..<last)
    }

    static func reading(_ step: Int, at time: Date, home: Bool = false) -> Journey.Reading {
        let i = driving(step)
        // Distance follows the speed, so the figure stands still at the stops.
        let total = speeds.reduce(0, +) * drivingSteps / speeds.count
        let sofar = (0..<min(max(step - parkedSteps + 1, 0), drivingSteps)).reduce(0) { $0 + speeds[$1 % speeds.count] }
        let done = Double(sofar) / Double(total)
        return .init(time: time, gear: i == nil ? "P" : "D", speed: i.map { speeds[$0 % speeds.count] } ?? 0,
                     odometerKm: 12_345.6 + km * done, navKm: km * (1 - done),
                     navMinutes: Int((14 * (1 - done)).rounded(.up)), destination: home ? "住家" : "demo", home: home)
    }
}
