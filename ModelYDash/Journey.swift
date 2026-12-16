import Foundation

/// Progress towards the car's navigation destination.
///
/// The car reports only what is left, so progress is driven ÷ (driven + left), counted from when the
/// app first saw the route. It never moves backwards, so a detour slows the figure down but does not
/// push it back. Kept in memory only; the destination is used just to notice a new route.
struct Journey: Equatable {
    enum Phase: Equatable { case none, travelling, arrived }

    struct Reading {
        var time: Date
        var gear: String?
        var speed: Int?
        var odometerKm: Double?
        var navKm: Double?
        var navMinutes: Int?
        var destination: String?
    }

    /// Closer than this counts as having reached the destination (a car park is rarely on the pin).
    static let arrivalKm = 0.3
    /// The route must be missing this long before the journey is dropped (single replies can lack it).
    static let routeLostAfter: TimeInterval = 15
    static let gapEnd: TimeInterval = 600
    /// The arrival scene stays this long, unless the car drives off first.
    static let arrivedFor: TimeInterval = 120

    private(set) var phase = Phase.none
    /// When the current phase began; times the opening and closing movements.
    private(set) var since = Date.distantPast
    private(set) var fraction = 0.0
    private(set) var remainingKm: Double?
    private(set) var remainingMinutes: Int?
    private var drivenKm = 0.0
    private var destination: String?
    private var lastTime: Date?
    private var lastOdometer: Double?
    private var routeSeen: Date?

    mutating func ingest(_ r: Reading) {
        if let lastTime, r.time.timeIntervalSince(lastTime) > Self.gapEnd { self = Journey() }
        let moved = distance(to: r)
        lastTime = r.time
        if let odometer = r.odometerKm { lastOdometer = odometer }

        switch phase {
        case .none:
            begin(r)
        case .travelling:
            drivenKm += moved
            travel(r)
        case .arrived:
            let newRoute = r.navKm.map { $0 > Self.arrivalKm } ?? false
            let drivingOff = r.gear != "P" && (r.speed ?? 0) >= 15
            if newRoute || drivingOff || r.time.timeIntervalSince(since) > Self.arrivedFor {
                phase = .none
                begin(r)
            }
        }
    }

    private mutating func begin(_ r: Reading) {
        guard let left = r.navKm, left > Self.arrivalKm else { return }
        phase = .travelling
        since = r.time
        fraction = 0
        drivenKm = 0
        destination = r.destination
        routeSeen = r.time
        remainingKm = left
        remainingMinutes = r.navMinutes
    }

    private mutating func travel(_ r: Reading) {
        guard let left = r.navKm else {
            // Navigation ends by itself at the destination; elsewhere it was cancelled.
            if (remainingKm ?? .infinity) <= Self.arrivalKm {
                arrive(r)
            } else if r.time.timeIntervalSince(routeSeen ?? r.time) >= Self.routeLostAfter {
                phase = .none
                remainingKm = nil
                remainingMinutes = nil
            }
            return
        }
        let renamed = r.destination != nil && destination != nil && r.destination != destination
        let previous = remainingKm ?? left
        // Without a name to compare, a sudden large jump in what is left means another destination.
        let jumped = (r.destination == nil || destination == nil) && left > previous + 3 && left > previous * 1.5
        if renamed || jumped {
            if left > Self.arrivalKm { begin(r) }
            return
        }
        if destination == nil { destination = r.destination }
        routeSeen = r.time
        remainingKm = left
        remainingMinutes = r.navMinutes
        if drivenKm + left > 0 { fraction = min(1, max(fraction, drivenKm / (drivenKm + left))) }
        if left <= Self.arrivalKm && r.gear == "P" { arrive(r) }
    }

    private mutating func arrive(_ r: Reading) {
        phase = .arrived
        since = r.time
        fraction = 1
        remainingKm = 0
        remainingMinutes = 0
    }

    private func distance(to r: Reading) -> Double {
        if let odometer = r.odometerKm, let lastOdometer {
            let delta = odometer - lastOdometer
            return delta >= 0 && delta < 50 ? delta : 0
        }
        guard let speed = r.speed, let lastTime else { return 0 }
        let dt = r.time.timeIntervalSince(lastTime)
        return dt > 0 && dt <= 5 ? Double(speed) * dt / 3600 : 0
    }
}

/// The road in the ink landscape, in fractions of the picture's width and height.
/// Must match ROAD in Checks/build_scroll.py.
enum JourneyRoad {
    static let points: [(x: Double, y: Double)] =
        [(0.00, 0.90), (0.18, 0.84), (0.34, 0.92), (0.52, 0.77), (0.68, 0.82), (0.86, 0.60), (1.00, 0.58)]
    /// Where the figure stands at 0 % and 100 %.
    static let start = 0.07, end = 0.86

    static func x(at fraction: Double) -> Double { start + (end - start) * min(max(fraction, 0), 1) }

    static func y(at x: Double) -> Double {
        for (a, b) in zip(points, points.dropFirst()) where x <= b.x {
            let t = min(max((x - a.x) / (b.x - a.x), 0), 1)
            return a.y + (b.y - a.y) * t * t * (3 - 2 * t)
        }
        return points[points.count - 1].y
    }
}
