import Foundation

// Speed-camera data and alert logic. Run with the path to ModelYDash/cameras.json.
@main
struct CameraTests {
    static let origin = (lat: 25.0, lon: 121.5)

    /// A point `north` and `east` metres away from the origin.
    static func point(north: Double, east: Double = 0) -> (lat: Double, lon: Double) {
        (origin.lat + north / 111_320, origin.lon + east / (111_320 * cos(origin.lat * .pi / 180)))
    }

    static func camera(north: Double, east: Double = 0, headings: [Double] = [], limit: Int? = 50,
                       highway: Bool = false, coarse: Bool = false, kind: SpeedCamera.Kind = .speed) -> SpeedCamera {
        let p = point(north: north, east: east)
        return SpeedCamera(lat: p.lat, lon: p.lon, limit: limit, kind: kind, headings: headings,
                           highway: highway, suspect: false, coarse: coarse, address: "test")
    }

    static let start = Date(timeIntervalSince1970: 0)

    static func fix(north: Double, east: Double = 0, course: Double? = 0, speed: Double = 50,
                    at seconds: Double = 0) -> CameraAlertEngine.Fix {
        let p = point(north: north, east: east)
        return .init(lat: p.lat, lon: p.lon, course: course, speed: speed, time: start.addingTimeInterval(seconds))
    }

    static func alert(_ cameras: [SpeedCamera], _ fix: CameraAlertEngine.Fix) -> CameraAlert? {
        var engine = CameraAlertEngine(database: CameraDatabase(cameras: cameras))
        return engine.update(fix)
    }

    static func check(_ condition: Bool, _ name: String) {
        precondition(condition, "FAILED: \(name)")
    }

    static func main() {
        // Geometry.
        let north400 = point(north: 400)
        check(abs(Geo.distance(origin.lat, origin.lon, north400.lat, north400.lon) - 400) < 1, "distance")
        check(Geo.angle(Geo.bearing(origin.lat, origin.lon, north400.lat, north400.lon), 0) < 0.5, "bearing north")
        let east = point(north: 0, east: 300)
        check(Geo.angle(Geo.bearing(origin.lat, origin.lon, east.lat, east.lon), 90) < 0.5, "bearing east")
        check(Geo.angle(350, 10) == 20 && Geo.angle(0, 180) == 180 && Geo.angle(90, 450) == 0, "angle wrap")

        // Ahead, same direction: alert with the right distance.
        let ahead = alert([camera(north: 400, headings: [0])], fix(north: 0))
        check(ahead != nil && abs(ahead!.distance - 400) < 1, "camera ahead, northbound")
        // Driving away from it.
        check(alert([camera(north: 400, headings: [0])], fix(north: 0, course: 180)) == nil, "camera behind")
        // Camera enforces the other direction only.
        check(alert([camera(north: 400, headings: [180])], fix(north: 0)) == nil, "opposite-direction camera")
        // Two-way and any-direction cameras.
        check(alert([camera(north: 400, headings: [0, 180])], fix(north: 0)) != nil, "two-way camera")
        check(alert([camera(north: 400)], fix(north: 0)) != nil, "any-direction camera")
        // Off to the side (a parallel street 400 m east).
        check(alert([camera(north: 300, east: 400)], fix(north: 0)) == nil, "camera off to the side")
        // Stopped, or no GPS course.
        check(alert([camera(north: 200)], fix(north: 0, speed: 5)) == nil, "too slow")
        check(alert([camera(north: 200)], fix(north: 0, course: nil)) == nil, "no course")
        // Range grows with speed; coarse positions get extra range.
        check(alert([camera(north: 700, limit: 100)], fix(north: 0, speed: 50)) == nil, "700 m at 50 km/h")
        check(alert([camera(north: 700, limit: 100)], fix(north: 0, speed: 90)) != nil, "700 m at 90 km/h")
        check(alert([camera(north: 650, coarse: true)], fix(north: 0, speed: 50)) != nil, "coarse camera, extra range")
        // Freeway vs surface road heuristics.
        check(alert([camera(north: 300, limit: 100, highway: true)], fix(north: 0, speed: 40)) == nil,
              "freeway camera at town speed")
        check(alert([camera(north: 300, limit: 100, highway: true)], fix(north: 0, speed: 95)) != nil,
              "freeway camera at freeway speed")
        check(alert([camera(north: 300, limit: 50)], fix(north: 0, speed: 100)) == nil,
              "surface camera at freeway speed")
        // Nearest of several.
        let nearest = alert([camera(north: 450), camera(north: 200)], fix(north: 0))
        check(nearest.map { abs($0.distance - 200) < 1 } == true, "nearest camera wins")

        // Drive past a camera: alert counts down, ends after passing, and does not come back.
        var engine = CameraAlertEngine(database: CameraDatabase(cameras: [camera(north: 400, headings: [0])]))
        var seen: [Double] = []
        var cleared = false
        for (step, north) in stride(from: 0.0, through: 900, by: 50).enumerated() {
            let result = engine.update(fix(north: north, at: Double(step)))
            if let result { seen.append(result.distance) } else if !seen.isEmpty { cleared = true }
            if cleared { check(result == nil, "no repeat alert after passing (at \(north) m)") }
        }
        check(seen.count >= 8 && seen.first! > 390 && seen.min()! < 1, "alert counts down to the camera")
        check(cleared, "alert clears after passing")

        // Spoken text and over-limit judgement.
        let spoken = CameraAlert(index: 0, camera: camera(north: 0, limit: 70), distance: 480)
        check(spoken.spokenText == "前方約 500 公尺，測速照相，速限 70", "spoken text")
        let close = CameraAlert(index: 0, camera: camera(north: 0, limit: nil, kind: .redLight), distance: 30)
        check(close.spokenText == "前方約 100 公尺，路口照相", "spoken text, no limit, minimum distance")
        check(spoken.isOverLimit(speed: 80, tolerance: 9) && !spoken.isOverLimit(speed: 79, tolerance: 9)
              && !spoken.isOverLimit(speed: 79.4, tolerance: 9) && spoken.isOverLimit(speed: 71, tolerance: -3),
              "over limit with tolerance")
        check(CameraAlert.defaultTolerance == 9, "default tolerance")
        check(spoken.overLimitText(template: "  ", speed: 85) == CameraAlert.overLimitText, "empty line uses default")
        check(spoken.overLimitText(template: "超速了，目前 {時速}，速限 {速限}，超過 {超過}", speed: 84.6)
              == "超速了，目前 85，速限 70，超過 15", "custom over-limit line")
        check(close.overLimitText(template: "速限{速限}", speed: nil) == "速限", "custom line without limit")
        check(spoken.isOverLimit(speed: 71) && !spoken.isOverLimit(speed: 70) && !spoken.isOverLimit(speed: nil),
              "over-limit judgement")
        let doubtful = SpeedCamera(lat: 25, lon: 121.5, limit: 50, kind: .section, headings: [], highway: false,
                                   suspect: true, coarse: false, address: "test")
        let suspectAlert = CameraAlert(index: 0, camera: doubtful, distance: 900)
        check(!suspectAlert.isOverLimit(speed: 99) && suspectAlert.spokenText == "前方約 900 公尺，區間測速",
              "doubtful camera: no limit spoken, never over limit")

        // The bundled database.
        guard CommandLine.arguments.count > 1,
              let data = FileManager.default.contents(atPath: CommandLine.arguments[1]) else {
            fatalError("usage: camera-tests path/to/cameras.json")
        }
        let database: CameraDatabase
        do { database = try CameraDatabase(json: data) } catch { fatalError("cameras.json: \(error)") }
        check(database.cameras.count > 1500, "bundled camera count")
        check(!database.date.isEmpty && database.license.contains("政府資料開放授權條款"), "source and license recorded")
        check(database.cameras.allSatisfy { (21.8...26.5).contains($0.lat) && (118...122.1).contains($0.lon) },
              "all cameras inside Taiwan")
        check(database.cameras.allSatisfy { $0.headings.allSatisfy { (0..<360).contains($0) } }, "headings in range")
        check(database.cameras.contains { $0.kind == .section } && database.cameras.contains { $0.kind == .redLight },
              "section and red-light cameras classified")
        // Every camera finds itself through the grid lookup.
        check(database.cameras.indices.allSatisfy { database.candidates(lat: database.cameras[$0].lat,
                                                                         lon: database.cameras[$0].lon).contains($0) },
              "grid lookup covers every camera")

        print("PASS: camera geometry, direction/heading filters, range, freeway heuristics, pass-by, "
              + "\(database.cameras.count) bundled cameras (data \(database.date))")
    }
}
