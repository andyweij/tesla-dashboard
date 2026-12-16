import Foundation

/// One fixed enforcement camera from cameras.json (built by Checks/build_cameras.py from the
/// National Police Agency open dataset 測速執法設置點).
struct SpeedCamera: Decodable, Equatable {
    enum Kind: String, Decodable { case speed, section, redLight }

    let lat: Double
    let lon: Double
    /// km/h; nil when the dataset has none.
    let limit: Int?
    let kind: Kind
    /// Travel headings (degrees from north) the camera enforces; empty means any direction.
    let headings: [Double]
    /// On a national freeway (國道).
    let highway: Bool
    /// Shares coordinates with a camera at another address, so its position may be wrong.
    let suspect: Bool
    /// Coordinates given to 3 decimals or fewer (up to ~100 m off).
    let coarse: Bool
    let address: String
}

struct CameraDatabase {
    let source: String
    let license: String
    let date: String
    let cameras: [SpeedCamera]
    private let grid: [GridKey: [Int]]

    private struct GridKey: Hashable { let lat: Int, lon: Int }
    // ~1.1 km x ~1.0 km cells around Taiwan's latitude.
    private static let cell = 0.01

    private struct File: Decodable {
        let source: String
        let license: String
        let date: String
        let cameras: [SpeedCamera]
    }

    init(source: String = "", license: String = "", date: String = "", cameras: [SpeedCamera]) {
        self.source = source
        self.license = license
        self.date = date
        self.cameras = cameras
        var grid: [GridKey: [Int]] = [:]
        for (index, camera) in cameras.enumerated() {
            grid[Self.key(camera.lat, camera.lon), default: []].append(index)
        }
        self.grid = grid
    }

    init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        self.init(source: file.source, license: file.license, date: file.date, cameras: file.cameras)
    }

    /// The bundled database, or nil if the resource is missing or unreadable.
    static func bundled() -> CameraDatabase? {
        guard let url = Bundle.main.url(forResource: "cameras", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? CameraDatabase(json: data)
    }

    private static func key(_ lat: Double, _ lon: Double) -> GridKey {
        GridKey(lat: Int((lat / cell).rounded(.down)), lon: Int((lon / cell).rounded(.down)))
    }

    /// Indices of cameras in the cells around a point; covers at least 1.5 km in every direction.
    func candidates(lat: Double, lon: Double) -> [Int] {
        let center = Self.key(lat, lon)
        var result: [Int] = []
        for dLat in -2...2 {
            for dLon in -2...2 {
                result += grid[GridKey(lat: center.lat + dLat, lon: center.lon + dLon)] ?? []
            }
        }
        return result
    }
}

enum Geo {
    static let earthRadius = 6_371_000.0

    /// Distance in metres (haversine).
    static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = p2 - p1, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * earthRadius * atan2(sqrt(a), sqrt(1 - a))
    }

    /// Initial bearing in degrees [0, 360) from point 1 to point 2.
    static func bearing(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180, dl = (lon2 - lon1) * .pi / 180
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Smallest absolute difference between two headings, 0...180.
    static func angle(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }
}

struct CameraAlert: Equatable {
    let index: Int
    let camera: SpeedCamera
    /// Metres to the camera.
    let distance: Double
}

/// Decides which camera, if any, to warn about. Feed it one position fix at a time.
struct CameraAlertEngine {
    struct Fix {
        let lat: Double
        let lon: Double
        /// GPS course in degrees; nil when unknown.
        let course: Double?
        /// Vehicle speed in km/h (from the car when available).
        let speed: Double
        let time: Date
    }

    static let minimumSpeed = 10.0
    static let aheadTolerance = 30.0
    static let headingTolerance = 45.0
    /// Very close to the camera the bearing to it swings wildly; keep the alert without the "ahead" test.
    static let closeRange = 60.0

    let database: CameraDatabase
    private(set) var current: CameraAlert?
    private var closest: Double = .infinity
    /// Cameras already passed, ignored until the car is well away from them.
    private var passed: Set<Int> = []

    init(database: CameraDatabase) {
        self.database = database
    }

    static func range(speed: Double, coarse: Bool) -> Double {
        (speed >= 80 ? 1000 : 500) + (coarse ? 200 : 0)
    }

    mutating func update(_ fix: Fix) -> CameraAlert? {
        guard fix.speed >= Self.minimumSpeed, let course = fix.course, course >= 0 else {
            current = nil
            closest = .infinity
            return nil
        }
        let nearby = database.candidates(lat: fix.lat, lon: fix.lon)
        // Forget passed cameras once they are out of range.
        passed = passed.filter { index in
            nearby.contains(index) && distance(to: index, from: fix) < Self.range(speed: fix.speed, coarse: true) + 200
        }

        // Keep the current alert until the car clearly moves away from that camera.
        if let alert = current {
            let d = distance(to: alert.index, from: fix)
            closest = min(closest, d)
            if d > closest + 15 || d > Self.range(speed: fix.speed, coarse: alert.camera.coarse) + 100 {
                passed.insert(alert.index)
                current = nil
                closest = .infinity
            } else {
                current = CameraAlert(index: alert.index, camera: alert.camera, distance: d)
                return current
            }
        }

        var best: CameraAlert?
        for index in nearby where !passed.contains(index) {
            let camera = database.cameras[index]
            let d = distance(to: index, from: fix)
            guard d <= Self.range(speed: fix.speed, coarse: camera.coarse), applies(camera, course: course, fix: fix, distance: d)
            else { continue }
            if best.map({ d < $0.distance }) ?? true {
                best = CameraAlert(index: index, camera: camera, distance: d)
            }
        }
        current = best
        closest = best?.distance ?? .infinity
        return best
    }

    private func distance(to index: Int, from fix: Fix) -> Double {
        let camera = database.cameras[index]
        return Geo.distance(fix.lat, fix.lon, camera.lat, camera.lon)
    }

    private func applies(_ camera: SpeedCamera, course: Double, fix: Fix, distance: Double) -> Bool {
        // Ahead of the car.
        if distance > Self.closeRange {
            let tolerance = camera.coarse ? Self.aheadTolerance + 15 : Self.aheadTolerance
            guard Geo.angle(Geo.bearing(fix.lat, fix.lon, camera.lat, camera.lon), course) <= tolerance else { return false }
        }
        // Enforces the car's direction of travel.
        if !camera.headings.isEmpty {
            guard camera.headings.contains(where: { Geo.angle($0, course) <= Self.headingTolerance }) else { return false }
        }
        // Freeways run above or beside surface roads: skip freeway cameras at town speeds and
        // surface-road cameras at speeds far above their limit.
        if camera.highway && fix.speed < 60 { return false }
        if !camera.highway, let limit = camera.limit, fix.speed > Double(limit) + 40 { return false }
        return true
    }
}

extension CameraAlert {
    /// Over this camera's limit. Cameras with a doubtful position are never judged.
    /// Over the camera's limit plus `tolerance` km/h (e.g. limit 60, tolerance 9: from 70 km/h).
    func isOverLimit(speed: Double?, tolerance: Int = 0) -> Bool {
        guard !camera.suspect, let limit = camera.limit, let speed else { return false }
        // Compare the speed as shown (whole km/h), so 69.4 on a 60 + 9 road does not count.
        return speed.rounded() > Double(limit + max(0, tolerance))
    }

    static let defaultTolerance = 9

    /// Spoken when over the limit. A custom line may use {時速} (current speed), {速限} and
    /// {超過} (km/h above the limit); an empty line uses the default.
    func overLimitText(template: String, speed: Double?) -> String {
        let line = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return Self.overLimitText }
        let current = speed.map { Int($0.rounded()) }
        let over = current.flatMap { now in camera.limit.map { max(0, now - $0) } }
        return line
            .replacingOccurrences(of: "{時速}", with: current.map(String.init) ?? "")
            .replacingOccurrences(of: "{速限}", with: camera.limit.map(String.init) ?? "")
            .replacingOccurrences(of: "{超過}", with: over.map(String.init) ?? "")
    }

    /// Kind of camera, as shown and spoken.
    var kindText: String {
        switch camera.kind {
        case .speed: return "測速照相"
        case .section: return "區間測速"
        case .redLight: return "路口照相"
        }
    }

    /// First announcement, e.g. "前方約 500 公尺，測速照相，速限 70".
    var spokenText: String {
        let metres = max(100, Int((distance / 100).rounded()) * 100)
        var text = "前方約 \(metres) 公尺，\(kindText)"
        if !camera.suspect, let limit = camera.limit { text += "，速限 \(limit)" }
        return text
    }

    static let overLimitText = "已超速，請減速"
}
