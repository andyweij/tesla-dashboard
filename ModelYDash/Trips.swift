import Foundation

/// One chart point of a trip.
struct TripPoint: Codable, Equatable {
    /// Seconds since the trip started.
    var t: Double
    /// Kilometres since the trip started.
    var km: Double
    var battery: Int?
    /// Average power (kW) since the previous point; negative while regenerating.
    var power: Double?
    /// The car's estimated range (km); nil in trips recorded before v0.9.11.
    var rangeKm: Int?
}

/// What Gemini answered about a trip or a period; kept with the trip on this phone.
struct TripAnalysis: Codable, Equatable {
    var date: Date
    var model: String
    var headline: String
    var status: String
    var findings: [String]
    var tips: [String]
    var caveat: String
    var inputTokens: Int?
    var outputTokens: Int?
}

struct Trip: Codable, Equatable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var distanceKm: Double = 0
    /// Energy drawn from the battery while driving (positive power), kWh.
    var usedKWh: Double = 0
    /// Energy put back by regenerative braking, kWh (positive number).
    var regenKWh: Double = 0
    var startBattery: Int?
    var endBattery: Int?
    var points: [TripPoint] = []
    /// Outside temperature (°C) at the first and last reading that had one; nil in older trips.
    var startTemp: Double?
    var endTemp: Double?
    /// Cabin temperature (°C), same rule; nil in trips recorded before v0.6.0.
    var startInside: Double?
    var endInside: Double?
    /// The driver's last temperature setting (°C).
    var tempSetting: Double?
    /// Driving seconds with the climate system on, out of the seconds where the car said on or off.
    var climateOnSeconds: Double?
    var climateKnownSeconds: Double?
    var analysis: TripAnalysis?

    var netKWh: Double { usedKWh - regenKWh }
    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Share of the drive (0–1) with the climate system on; nil with less than a minute of readings.
    var climateShare: Double? {
        guard let known = climateKnownSeconds, known >= 60 else { return nil }
        return (climateOnSeconds ?? 0) / known
    }

    /// Average consumption; nil for very short distances where it would be meaningless.
    var whPerKm: Int? {
        guard distanceKm >= 0.5 else { return nil }
        return Int((netKWh * 1000 / distanceKm).rounded())
    }

    var batteryUsed: Int? {
        guard let startBattery, let endBattery else { return nil }
        return startBattery - endBattery
    }
}

/// Battery % or estimated range over time across trips. The battery is only read while connected, so the stretch between two
/// trips is a separate line whose ends are known but whose shape (when it charged, how fast) is not.
struct BatteryTrend: Equatable {
    struct Point: Equatable {
        var time: Date
        var value: Int
    }

    struct Line: Equatable {
        var points: [Point]
        /// True for readings during a trip, false for the unread time between two trips.
        var recorded: Bool
    }

    private(set) var lines: [Line] = []
    var last: Point? { lines.last { $0.recorded }?.points.last }

    /// `value` picks the reading: `\.battery` (%) or `\.rangeKm`. Trips without it are left out.
    init(trips: [Trip] = [], value: KeyPath<TripPoint, Int?> = \.battery, since: Date = .distantPast) {
        var previous: Point?
        for trip in trips.sorted(by: { $0.start < $1.start }) {
            var points = Self.points(of: trip, value)
            // Overlap only happens when the phone's clock was changed.
            if let previous { points.removeAll { $0.time < previous.time } }
            guard let first = points.first, let end = points.last else { continue }
            // Lines that end before the window are left out; one crossing its edge is kept whole
            // and cut by the chart.
            if let previous, first.time >= since {
                lines.append(Line(points: [previous, first], recorded: false))
            }
            if end.time >= since { lines.append(Line(points: points, recorded: true)) }
            previous = end
        }
    }

    /// Top of the chart for range: the highest value shown, rounded up to a whole 100 km.
    var rangeTop: Int {
        let highest = lines.flatMap(\.points).map(\.value).max() ?? 0
        return max((highest + 99) / 100, 1) * 100
    }

    /// The reading nearest in time, for the value shown while touching the chart.
    func nearest(to time: Date) -> Point? {
        lines.filter(\.recorded).flatMap(\.points)
            .min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
    }

    /// First and last reading plus every change in between: whole numbers repeat for a while.
    private static func points(of trip: Trip, _ key: KeyPath<TripPoint, Int?>) -> [Point] {
        var result: [Point] = []
        var latest: Point?
        for p in trip.points {
            guard let value = p[keyPath: key] else { continue }
            let point = Point(time: trip.start.addingTimeInterval(p.t), value: value)
            if result.last?.value != value { result.append(point) }
            latest = point
        }
        if let latest, latest != result.last { result.append(latest) }
        return result
    }
}

/// Turns the once-a-second drive readings into trips.
///
/// A trip starts at the first reading in D, R or N. It ends after 3 minutes in P, or when no
/// reading arrives for 10 minutes (app closed, car left). Distance comes from the odometer when the
/// car reports it (so it also covers short gaps while the app was in the background), otherwise
/// from speed × time. Energy is power × time, only across gaps of 5 s or less, so time without
/// readings is not guessed.
struct TripRecorder: Codable, Equatable {
    static let parkedEnd: TimeInterval = 180
    static let gapEnd: TimeInterval = 600
    static let maxStep: TimeInterval = 5
    static let minDistanceKm = 0.2
    static let maxPoints = 1500

    struct Reading {
        var time: Date
        var gear: String?
        var speed: Int?
        var powerKW: Int?
        var odometerKm: Double?
        var battery: Int?
        var outsideTemp: Double? = nil
        var insideTemp: Double? = nil
        var climateOn: Bool? = nil
        var tempSetting: Double? = nil
        var rangeKm: Int? = nil
    }

    private(set) var trip: Trip?
    private var lastTime: Date?
    private var lastOdometer: Double?
    private var parkedSince: Date?
    private var pointInterval: TimeInterval = 5
    private var lastPointTime: Date?
    private var pendingKWh = 0.0
    private var pendingSeconds = 0.0

    init() {}

    /// Adds one reading. Returns a trip when this reading ended one (too-short trips are dropped).
    mutating func ingest(_ r: Reading) -> Trip? {
        var finished = expire(at: r.time)
        let moving = r.gear != nil && r.gear != "P"
        guard var current = trip else {
            guard moving else { return finished }
            trip = Trip(start: r.time, end: r.time, startBattery: r.battery, endBattery: r.battery,
                        points: [TripPoint(t: 0, km: 0, battery: r.battery, power: r.powerKW.map(Double.init),
                                           rangeKm: r.rangeKm)],
                        startTemp: r.outsideTemp, endTemp: r.outsideTemp,
                        startInside: r.insideTemp, endInside: r.insideTemp, tempSetting: r.tempSetting)
            lastTime = r.time
            lastOdometer = r.odometerKm
            lastPointTime = r.time
            parkedSince = nil
            pointInterval = 5
            pendingKWh = 0
            pendingSeconds = 0
            return finished
        }
        // Keep the points array uniquely owned so appending does not copy it every second.
        trip = nil

        let dt = r.time.timeIntervalSince(lastTime ?? r.time)
        if let odometer = r.odometerKm, let previous = lastOdometer {
            let delta = odometer - previous
            if delta >= 0 && delta < 50 { current.distanceKm += delta }
        } else if let speed = r.speed, dt > 0 && dt <= Self.maxStep {
            current.distanceKm += Double(speed) * dt / 3600
        }
        if let power = r.powerKW, dt > 0 && dt <= Self.maxStep {
            let kWh = Double(power) * dt / 3600
            if kWh >= 0 { current.usedKWh += kWh } else { current.regenKWh -= kWh }
            pendingKWh += kWh
            pendingSeconds += dt
        }
        if r.odometerKm != nil { lastOdometer = r.odometerKm }
        lastTime = r.time
        current.end = r.time
        if let battery = r.battery {
            current.endBattery = battery
            if current.startBattery == nil { current.startBattery = battery }
        }

        if let temp = r.outsideTemp {
            current.endTemp = temp
            if current.startTemp == nil { current.startTemp = temp }
        }
        if let temp = r.insideTemp {
            current.endInside = temp
            if current.startInside == nil { current.startInside = temp }
        }
        if let setting = r.tempSetting { current.tempSetting = setting }
        if let on = r.climateOn, moving, dt > 0 && dt <= Self.maxStep {
            current.climateKnownSeconds = (current.climateKnownSeconds ?? 0) + dt
            if on { current.climateOnSeconds = (current.climateOnSeconds ?? 0) + dt }
        }

        if r.time.timeIntervalSince(lastPointTime ?? current.start) >= pointInterval {
            let power = pendingSeconds > 0 ? pendingKWh * 3600 / pendingSeconds : r.powerKW.map(Double.init)
            current.points.append(TripPoint(t: r.time.timeIntervalSince(current.start), km: current.distanceKm,
                                            battery: r.battery, power: power, rangeKm: r.rangeKm))
            lastPointTime = r.time
            pendingKWh = 0
            pendingSeconds = 0
            if current.points.count > Self.maxPoints {
                // Long trip: keep every other point and record half as often from now on.
                current.points = current.points.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
                pointInterval *= 2
            }
        }
        trip = current

        if r.gear == "P" {
            let since = parkedSince ?? r.time
            parkedSince = since
            if r.time.timeIntervalSince(since) >= Self.parkedEnd { finished = finish() }
        } else if moving {
            parkedSince = nil
        }
        return finished
    }

    /// Ends a trip that has had no readings for `gapEnd` (e.g. on the next app launch).
    mutating func expire(at now: Date) -> Trip? {
        guard trip != nil, let lastTime, now.timeIntervalSince(lastTime) > Self.gapEnd else { return nil }
        return finish()
    }

    private mutating func finish() -> Trip? {
        guard var done = trip else { return nil }
        // Time spent waiting in P before the trip ended is not part of the drive.
        if let parkedSince, parkedSince < done.end { done.end = parkedSince }
        trip = nil
        lastTime = nil
        lastOdometer = nil
        parkedSince = nil
        lastPointTime = nil
        return done.distanceKm >= Self.minDistanceKm ? done : nil
    }
}
