import Foundation

@main
struct JourneyTests {
    static func main() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ s: Double, _ gear: String? = "D", speed: Int? = 60, odo: Double? = nil,
               left: Double?, to: String? = "A") -> Journey.Reading {
            .init(time: t0.addingTimeInterval(s), gear: gear, speed: speed, odometerKm: odo,
                  navKm: left, navMinutes: left.map { Int($0) }, destination: left == nil ? nil : to)
        }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.02 }

        // No route: nothing to show.
        var j = Journey()
        j.ingest(r(0, left: nil))
        precondition(j.phase == .none)

        // 10 km by odometer: starts at 0, half way at 5 km, arrives in P near the pin.
        j.ingest(r(1, "P", speed: 0, odo: 100, left: 10))
        precondition(j.phase == .travelling && j.fraction == 0)
        j.ingest(r(2, odo: 105, left: 5))
        precondition(near(j.fraction, 0.5))
        // A detour makes the route longer: the figure waits, it does not walk back.
        j.ingest(r(3, odo: 105, left: 8))
        precondition(near(j.fraction, 0.5))
        // One reply without the route keeps the journey.
        j.ingest(r(4, odo: 105, left: nil))
        precondition(j.phase == .travelling)
        // Parking on the way (charging) is not an arrival.
        j.ingest(r(5, "P", speed: 0, odo: 107, left: 6))
        precondition(j.phase == .travelling)
        j.ingest(r(6, odo: 112.8, left: 0.2))
        precondition(j.phase == .travelling)
        j.ingest(r(7, "P", speed: 0, odo: 112.9, left: 0.1))
        precondition(j.phase == .arrived && j.fraction == 1)
        // Navigation still showing 100 m while parked must not start over, also after the scene ends.
        j.ingest(r(8, "P", speed: 0, odo: 112.9, left: 0.1))
        precondition(j.phase == .arrived)
        j.ingest(r(200, "P", speed: 0, odo: 112.9, left: 0.1))
        precondition(j.phase == .none)

        // The route disappears close to the destination: arrived. Far away: cancelled after 15 s.
        var ends = Journey()
        ends.ingest(r(0, left: 2))
        ends.ingest(r(1, left: 0.15))
        ends.ingest(r(2, left: nil))
        precondition(ends.phase == .arrived)
        var cancelled = Journey()
        cancelled.ingest(r(0, left: 9))
        cancelled.ingest(r(10, left: nil))
        precondition(cancelled.phase == .travelling)
        cancelled.ingest(r(16, left: nil))
        precondition(cancelled.phase == .none)

        // A new destination starts again, by name or (without names) by a large jump.
        var changed = Journey()
        changed.ingest(r(0, odo: 0, left: 10))
        changed.ingest(r(1, odo: 5, left: 5))
        changed.ingest(r(2, odo: 5, left: 5.5, to: "B"))
        precondition(changed.phase == .travelling && changed.fraction == 0)
        var unnamed = Journey()
        unnamed.ingest(r(0, odo: 0, left: 10, to: nil))
        unnamed.ingest(r(1, odo: 5, left: 5, to: nil))
        unnamed.ingest(r(2, odo: 5, left: 30, to: nil))
        precondition(unnamed.fraction == 0 && unnamed.remainingKm == 30)

        // Without an odometer, distance comes from speed × time.
        var bySpeed = Journey()
        for s in 0...60 { bySpeed.ingest(r(Double(s), left: 2 - Double(s) / 60)) }
        precondition(near(bySpeed.fraction, 0.5))

        // Short hops inside the arrival radius are not shown; a long gap starts over.
        var hop = Journey()
        hop.ingest(r(0, left: 0.19))
        precondition(hop.phase == .none)
        var gap = Journey()
        gap.ingest(r(0, odo: 0, left: 10))
        gap.ingest(r(1, odo: 5, left: 5))
        gap.ingest(r(700, odo: 5, left: 5))
        precondition(gap.fraction == 0)

        // The road is continuous and stays inside the picture.
        var previous = JourneyRoad.y(at: 0)
        for i in 0...1000 {
            let y = JourneyRoad.y(at: Double(i) / 1000)
            precondition((0...1).contains(y) && abs(y - previous) < 0.01)
            previous = y
        }
        precondition(near(JourneyRoad.x(at: -1), JourneyRoad.start) && near(JourneyRoad.x(at: 2), JourneyRoad.end))
        print("Journey tests passed")
    }
}
