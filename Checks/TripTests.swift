import Foundation

@main
struct TripTests {
    @MainActor static func main() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func reading(_ s: Double, _ gear: String?, speed: Int? = 36, power: Int? = 18,
                     odo: Double? = nil, battery: Int? = 80) -> TripRecorder.Reading {
            .init(time: t0.addingTimeInterval(s), gear: gear, speed: speed, powerKW: power,
                  odometerKm: odo, battery: battery)
        }

        // Nothing is recorded while parked.
        var r = TripRecorder()
        precondition(r.ingest(reading(0, "P")) == nil && r.trip == nil)

        // 10 minutes at 36 km/h (6 km) using 18 kW (3 kWh), odometer 0.01 km per second.
        var finished: Trip?
        for s in 0...600 {
            finished = r.ingest(reading(Double(s), "D", odo: 1000 + Double(s) * 0.01, battery: 80 - s / 200))
            precondition(finished == nil)
        }
        let live = r.trip!
        precondition(abs(live.distanceKm - 6) < 0.001)
        precondition(abs(live.usedKWh - 3) < 0.001 && live.regenKWh == 0)
        precondition(live.whPerKm == 500)
        precondition(live.startBattery == 80 && live.endBattery == 77 && live.batteryUsed == 3)
        precondition(live.points.count == 121 && live.points.last!.t == 600)
        precondition(abs(live.points.last!.power! - 18) < 0.001)

        // Regeneration counts separately and lowers net energy.
        for s in 601...660 { _ = r.ingest(reading(Double(s), "D", power: -36, odo: 1006 + Double(s - 600) * 0.01)) }
        precondition(abs(r.trip!.regenKWh - 0.6) < 0.001 && abs(r.trip!.netKWh - 2.4) < 0.001)

        // Three minutes in P ends the trip; the parked time is not part of it.
        for s in stride(from: 661, through: 900, by: 1) {
            finished = r.ingest(reading(Double(s), "P", speed: 0, power: 0, odo: 1006.6))
            if finished != nil { break }
        }
        let done = finished!
        precondition(r.trip == nil)
        precondition(done.end == t0.addingTimeInterval(661))
        precondition(abs(done.distanceKm - 6.6) < 0.001)

        // A long gap ends the trip; gaps over 5 s are not integrated for energy.
        var g = TripRecorder()
        _ = g.ingest(reading(0, "D", odo: 500))
        _ = g.ingest(reading(1, "D", odo: 500.01))
        _ = g.ingest(reading(120, "D", odo: 501.2))   // app was in the background for 2 minutes
        precondition(abs(g.trip!.distanceKm - 1.2) < 0.001)
        precondition(abs(g.trip!.usedKWh - 18.0 / 3600) < 0.0001)
        let ended = g.expire(at: t0.addingTimeInterval(120 + 601))
        precondition(ended != nil && abs(ended!.distanceKm - 1.2) < 0.001)
        precondition(g.trip == nil)

        // Without an odometer, distance comes from speed; very short trips are dropped.
        var short = TripRecorder()
        for s in 0...10 { _ = short.ingest(reading(Double(s), "D", speed: 36, odo: nil)) }
        precondition(abs(short.trip!.distanceKm - 0.1) < 0.001)
        precondition(short.expire(at: t0.addingTimeInterval(1000)) == nil)

        // Long trips keep at most maxPoints chart points.
        var long = TripRecorder()
        for s in stride(from: 0, through: 5 * 3600, by: 1) { _ = long.ingest(reading(Double(s), "D", odo: Double(s) * 0.01)) }
        precondition(long.trip!.points.count <= TripRecorder.maxPoints)

        // Store: finished trips are saved to a file, survive a restart and are pruned by age.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TripTests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("trips.json")
        let defaults = UserDefaults(suiteName: "TripTests-\(UUID().uuidString)")!
        let store = TripStore(file: file, defaults: defaults, now: t0)
        precondition(store.keepDays == TripStore.defaultKeepDays)
        for s in 0...300 { store.ingest(reading(Double(s), "D", odo: Double(s) * 0.01)) }
        precondition(store.current != nil && store.trips.isEmpty)
        store.flush()
        // Reopened within 10 minutes: the trip continues.
        let reopened = TripStore(file: file, defaults: defaults, now: t0.addingTimeInterval(400))
        precondition(reopened.current != nil)
        // Reopened later: the trip is finished and listed.
        let later = TripStore(file: file, defaults: defaults, now: t0.addingTimeInterval(2000))
        precondition(later.current == nil && later.trips.count == 1)
        precondition(abs(later.trips[0].distanceKm - 3) < 0.001)
        later.prune(at: t0.addingTimeInterval(31 * 86_400))
        precondition(later.trips.isEmpty)

        precondition(TripStore.demo(now: t0).trips.count == 2 && TripStore.demo(now: t0).current != nil)

        // Battery trend: only changes are kept, and the unread time between trips is its own line.
        func trip(_ start: Double, _ levels: [Int?]) -> Trip {
            Trip(start: t0.addingTimeInterval(start), end: t0.addingTimeInterval(start + Double(levels.count) * 10),
                 points: levels.enumerated().map { TripPoint(t: Double($0.offset) * 10, km: 0, battery: $0.element) })
        }
        let a = trip(0, [nil, 80, 80, 80, 79, 79, 79]), b = trip(1000, [90, 89])
        let trend = BatteryTrend(trips: [b, a])
        precondition(trend.lines.map(\.recorded) == [true, false, true])
        precondition(trend.lines[0].points.map(\.value) == [80, 79, 79])
        precondition(trend.lines[0].points.map { $0.time.timeIntervalSince(t0) } == [10, 40, 60])
        precondition(trend.lines[1].points.map(\.value) == [79, 90] && trend.last?.value == 89)
        precondition(trend.nearest(to: t0.addingTimeInterval(100))?.value == 79)
        // Window edge: the line leading into the first trip shown stays, earlier trips go.
        let window = BatteryTrend(trips: [a, b], since: t0.addingTimeInterval(500))
        precondition(window.lines.map(\.recorded) == [false, true])
        precondition(BatteryTrend(trips: [a, b], since: t0.addingTimeInterval(5000)).lines.isEmpty)
        precondition(BatteryTrend(trips: [trip(0, [nil, nil])]).lines.isEmpty && BatteryTrend().last == nil)

        // Range: recorded with each point; older trips saved without it still load and are left out.
        var ranged = TripRecorder()
        for s in 0...10 {
            _ = ranged.ingest(.init(time: t0.addingTimeInterval(5000 + Double(s)), gear: "D", speed: 36, powerKW: 18,
                                    odometerKm: nil, battery: 80, rangeKm: s < 8 ? 380 : 379))
        }
        precondition(ranged.trip!.points.map(\.rangeKm) == [380, 380, 379])
        let km = BatteryTrend(trips: [a, b, ranged.trip!], value: \.rangeKm)
        precondition(km.lines.map(\.recorded) == [true] && km.lines[0].points.map(\.value) == [380, 379])
        precondition(km.rangeTop == 400 && BatteryTrend().rangeTop == 100)
        let old = try! JSONDecoder().decode(TripPoint.self, from: Data(#"{"t":5,"km":0.1,"battery":80,"power":18}"#.utf8))
        precondition(old.battery == 80 && old.rangeKm == nil)

        print("PASS: battery trend, trip start/end, distance, energy, regen, gaps, point limit, storage and pruning")
    }
}
