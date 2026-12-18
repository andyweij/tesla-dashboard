import Foundation

/// Progress towards the car's navigation destination.
///
/// The car reports only what is left, so progress is driven ÷ (driven + left), counted from when the
/// app first saw the route. It never moves backwards, so a detour slows the figure down but does not
/// push it back. Kept in memory only; the destination is used just to notice a new route.
struct Journey: Equatable {
    enum Phase: Equatable { case none, travelling, arrived }

    /// What stands at the far end of the scroll; drawn at random for each new route.
    enum Landmark: String, CaseIterable { case swordWall, jadeCapital }

    struct Reading {
        var time: Date
        var gear: String?
        var speed: Int?
        var odometerKm: Double?
        var navKm: Double?
        var navMinutes: Int?
        var destination: String?
        /// The destination is the owner's home: the figure walks back to the bamboo house.
        var home = false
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
    private(set) var landmark = Landmark.swordWall
    /// Heading home: the figure walks from the landmark back to the bamboo house.
    private(set) var homeward = false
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
        landmark = Landmark.allCases.randomElement() ?? .swordWall
        homeward = r.home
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
        // The name or position can arrive a moment after the route itself.
        if r.home { homeward = true }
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

/// The owner's home, for telling whether a route leads there. Kept on this phone only.
struct HomePlace: Codable, Equatable {
    var latitude: Double
    var longitude: Double

    static let storageKey = "homePlace"
    /// A destination this close to the saved place counts as home (the pin is rarely on the door).
    static let radius = 200.0
    /// Names the car gives a saved home, compared without case.
    static let names: Set<String> = ["home", "my home", "住家", "家", "我家", "自宅"]

    /// A route leads home when its name is one the car uses for home, or it ends near the saved place.
    static func isHome(name: String?, latitude: Double?, longitude: Double?, saved: HomePlace?) -> Bool {
        if let name {
            // "Home" may come with the address after a comma.
            let first = name.split(whereSeparator: { ",，\n".contains($0) }).first.map(String.init) ?? name
            if names.contains(first.trimmingCharacters(in: .whitespaces).lowercased()) { return true }
        }
        guard let saved, let latitude, let longitude else { return false }
        return saved.distance(toLatitude: latitude, longitude: longitude) <= radius
    }

    /// Metres, along the earth's surface.
    func distance(toLatitude lat: Double, longitude lon: Double) -> Double {
        let rad = Double.pi / 180
        let dLat = (lat - latitude) * rad, dLon = (lon - longitude) * rad
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(latitude * rad) * cos(lat * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 6_371_000 * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    /// nil unless both values are a real position (the car sends 0, 0 when there is none).
    init?(latitude: Double?, longitude: Double?) {
        guard let latitude, let longitude, latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              abs(latitude) > 0.0001 || abs(longitude) > 0.0001 else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    static func load(_ defaults: UserDefaults = .standard) -> HomePlace? {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(HomePlace.self, from: $0) }
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

    static func clear(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: storageKey) }
}

/// The road in the ink landscape, in fractions of the picture's width and height.
/// Must match ROAD in Checks/build_scroll.py.
enum JourneyRoad {
    static let points: [(x: Double, y: Double)] =
        [(0.00, 0.93), (0.10, 0.885), (0.24, 0.90), (0.38, 0.86), (0.50, 0.90), (0.64, 0.87), (0.80, 0.885), (1.00, 0.90)]
    /// Where the figure stands at 0 % and 100 %.
    static let start = 0.21, end = 0.835
    /// Where it meditates, beside the steps of the bamboo house, while there is no journey.
    static let rest = 0.265

    static func x(at fraction: Double) -> Double { start + (end - start) * min(max(fraction, 0), 1) }

    /// Where the figure stands on the way home: from the landmark back towards the house.
    static func x(at fraction: Double, homeward: Bool) -> Double { x(at: homeward ? 1 - fraction : fraction) }

    static func y(at x: Double) -> Double {
        for (a, b) in zip(points, points.dropFirst()) where x <= b.x {
            let t = min(max((x - a.x) / (b.x - a.x), 0), 1)
            return a.y + (b.y - a.y) * t * t * (3 - 2 * t)
        }
        return points[points.count - 1].y
    }
}

/// How long the figure has been busy with something, and when it stopped. Reading starts when a camera
/// alert appears and ends once the camera is passed, but lasts a few seconds at least; sword practice
/// lasts as long as the car stands still.
struct Spell: Equatable {
    var minimum: TimeInterval = 0
    private(set) var since: Date?
    private(set) var until: Date?

    static let reading = Spell(minimum: 4)

    mutating func update(active: Bool, at now: Date) {
        if active {
            // Another camera while still reading: carry on with the same book.
            if since == nil || until.map({ $0 <= now }) == true { since = now }
            until = nil
        } else if let since, until == nil {
            until = max(now, since.addingTimeInterval(minimum))
        }
    }
}

/// Which sprite to show when. Frame numbers follow the order in Checks/build_traveler.py.
enum TravelerPose {
    enum Motion { case walking, standing, seated }

    static let tick = 0.14
    private static let salute = [0, 1, 2, 2, 3, 4, 4, 4, 3, 2, 1]
    private static let finish = [9, 18, 1, 2, 3, 4, 4, 4, 3, 2, 1, 0]
    /// Punch from the wide stance, back foot closes in, front foot strides out.
    private static let walk = [6, 7, 8, 8, 9, 10, 11, 12, 13]
    private static let gestureStep = 0.22
    /// The figure walks the last stretch before the closing salute.
    private static let lastSteps = 1.2

    /// Standing up, then taking out and opening the book; the reverse when the camera is passed.
    private static let openBook = [0, 2, 19, 20, 21]
    private static let closeBook = [21, 20, 19, 2, 0]
    /// Every second frame lifts a foot; a page turns at the end.
    private static let readWalking = [21, 25, 21, 29, 21, 25, 21, 29, 22, 27, 24, 29]
    private static let readStanding = [21, 21, 21, 21, 21, 21, 21, 21, 21, 22, 23, 24]
    private static let bookStep = 0.17, readStep = 0.24

    /// The frame of the reading movement, or nil when the figure is not reading.
    static func reading(_ spell: Spell, walking: Bool, at now: Date, still: Bool) -> Int? {
        guard let since = spell.since else { return nil }
        if let until = spell.until, now >= until {
            let i = Int(now.timeIntervalSince(until) / bookStep)
            return !still && i < closeBook.count ? closeBook[i] : nil
        }
        if still { return 21 }
        let t = max(0, now.timeIntervalSince(since))
        let i = Int(t / bookStep)
        if i < openBook.count { return openBook[i] }
        let frames = walking ? readWalking : readStanding
        return frames[Int(t / readStep) % frames.count]
    }

    static func frame(_ journey: Journey, motion: Motion, spell: Spell = .reading, training: Bool = false,
                      at now: Date, still: Bool) -> Int {
        // The salute on arrival is not interrupted by a camera near the destination.
        if journey.phase != .arrived,
           let frame = reading(spell, walking: motion == .walking, at: now, still: still) { return frame }
        // Hand seal: the swords are out.
        if training && journey.phase == .travelling && motion == .standing { return still ? 0 : 33 }
        if still {
            if journey.phase == .arrived { return 2 }
            switch motion {
            case .walking: return 8
            case .standing: return 0
            case .seated: return 14
            }
        }
        let t = max(0, now.timeIntervalSince(journey.since))
        if journey.phase == .arrived {
            if t < lastSteps { return cycle(walk, tick, now) }
            let i = Int((t - lastSteps) / gestureStep)
            return i < finish.count ? finish[i] : idle(now)
        }
        let i = Int(t / gestureStep)
        if i < salute.count { return salute[i] }
        switch motion {
        case .walking: return cycle(walk, tick, now)
        case .standing: return idle(now)
        case .seated: return cycle([14, 15, 16, 17], 0.6, now)
        }
    }

    private static func cycle(_ frames: [Int], _ step: Double, _ now: Date) -> Int {
        frames[Int(now.timeIntervalSinceReferenceDate / step) % frames.count]
    }

    /// Standing, with a blink every few seconds.
    private static func idle(_ now: Date) -> Int {
        now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.4) < 0.18 ? 5 : 0
    }
}

/// The two swords the figure sends out while the car waits (a red light). They leave from its hands,
/// sweep the whole scroll in a figure of eight, passing far behind and close in front, and come back
/// when the car moves on.
enum FlyingSword {
    struct Pose {
        /// In the scroll's width and height.
        var x, y: Double
        /// Nearer is larger; above `front` it passes before the figure.
        var scale: Double
        var opacity: Double
        var inFront: Bool { scale > 1 }
    }

    static let round = 5.5, leaving = 1.4, returning = 0.8
    /// Wait before the swords leave, so a short stop does not start a practice.
    static let pause = 0.8

    /// Nil when the sword is not out. `home` is the figure's hands, in the scroll's width and height.
    static func pose(_ index: Int, of count: Int = 2, spell: Spell, home: (x: Double, y: Double), at now: Date) -> Pose? {
        guard let since = spell.since else { return nil }
        let t = now.timeIntervalSince(since) - pause
        // How long it had been out when the car moved on.
        let out = spell.until.map { min(t, $0.timeIntervalSince(since) - pause) } ?? t
        guard out > 0 else { return nil }
        var reach = smooth(out / leaving)
        if let until = spell.until, now > until { reach *= 1 - smooth(now.timeIntervalSince(until) / returning) }
        guard reach > 0 else { return nil }
        // Spread evenly round the circuit.
        let a = 2 * Double.pi * (t / round + Double(index) / Double(max(count, 1))) + 0.6
        let far = (x: 0.5 + 0.45 * cos(a), y: 0.46 + 0.24 * sin(2 * a))
        return Pose(x: home.x + (far.x - home.x) * reach, y: home.y + (far.y - home.y) * reach,
                    scale: (1 + 0.4 * sin(a)) * (0.5 + 0.5 * reach), opacity: min(1, reach * 5))
    }

    private static func smooth(_ v: Double) -> Double {
        let t = min(max(v, 0), 1)
        return t * t * (3 - 2 * t)
    }
}
