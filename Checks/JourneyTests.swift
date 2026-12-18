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
        // Reading: from the alert until the camera is passed, at least a few seconds, then the book is put away.
        func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
        func page(_ spell: Spell, _ s: Double, walking: Bool = true) -> Int? {
            TravelerPose.reading(spell, walking: walking, at: at(s), still: false)
        }
        var spell = Spell.reading
        precondition(page(spell, 0) == nil)
        spell.update(active: false, at: at(0))
        precondition(spell == .reading)
        spell.update(active: true, at: at(0))
        precondition(page(spell, 0) == 0 && page(spell, 0.4) == 19)
        for i in 10...600 { precondition((21...32).contains(page(spell, Double(i) / 10)!)) }
        // Standing at a light, the feet stay down.
        for i in 10...600 { precondition((21...24).contains(page(spell, Double(i) / 10, walking: false)!)) }
        spell.update(active: false, at: at(60))
        precondition(page(spell, 60) == 21 && page(spell, 60.5) == 19 && page(spell, 61) == nil)
        // A short alert still shows a few seconds of reading; the next camera keeps the same book open.
        spell.update(active: true, at: at(100))
        spell.update(active: false, at: at(101))
        precondition((21...32).contains(page(spell, 103.9)!) && page(spell, 105) == nil)
        spell.update(active: true, at: at(102))
        precondition(spell.since == at(100) && (21...32).contains(page(spell, 110)!))
        // Stopped in D stands, parked sits; without a route it meditates; arriving keeps its salute.
        let on = Journey.Reading(time: t0, gear: "D", speed: 0, odometerKm: 0, navKm: 10, navMinutes: 10, destination: "A")
        var drive = Journey()
        precondition((14...17).contains(TravelerPose.frame(drive, motion: .seated, at: at(5), still: false)))
        drive.ingest(on)
        precondition([0, 5].contains(TravelerPose.frame(drive, motion: .standing, at: at(60), still: false)))
        precondition(TravelerPose.frame(drive, motion: .standing, spell: spell, at: at(110), still: true) == 21)
        precondition(TravelerPose.frame(ends, motion: .standing, spell: spell, at: at(110), still: true) == 2)

        // Sword practice: starts after a short wait, crosses most of the scroll, returns when driving on.
        precondition(TravelerPose.frame(drive, motion: .standing, training: true, at: at(60), still: false) == 33)
        precondition(TravelerPose.frame(drive, motion: .walking, training: true, at: at(60), still: false) != 33)
        var practice = Spell()
        func sword(_ i: Int, _ s: Double) -> FlyingSword.Pose? {
            FlyingSword.pose(i, spell: practice, home: (0.42, 0.6), at: at(s))
        }
        precondition(sword(0, 1) == nil)
        practice.update(active: true, at: at(0))
        precondition(sword(0, 0.5) == nil)
        for i in 0...1 {
            let flight = (30...200).compactMap { sword(i, Double($0) / 10) }
            let xs = flight.map(\.x), ys = flight.map(\.y)
            precondition(flight.count == 171 && xs.max()! - xs.min()! > 0.85 && ys.max()! - ys.min()! > 0.4)
            precondition(flight.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
            precondition(flight.contains { $0.inFront } && flight.contains { !$0.inFront })
        }
        practice.update(active: false, at: at(20))
        precondition(sword(0, 20.4) != nil && sword(0, 20.9) == nil)
        // A stop shorter than the wait sends nothing out.
        var short = Spell()
        short.update(active: true, at: at(0))
        short.update(active: false, at: at(0.5))
        for i in 0...30 { precondition(FlyingSword.pose(0, spell: short, home: (0.42, 0.6), at: at(Double(i) / 10)) == nil) }
        // The landmark is drawn once per route and kept until the next one.
        var seen = Set<Journey.Landmark>()
        for _ in 0..<60 {
            var trip = Journey()
            trip.ingest(r(0, odo: 0, left: 10))
            let first = trip.landmark
            for i in 1...5 { trip.ingest(r(Double(i), odo: Double(i), left: 10 - Double(i))) }
            precondition(trip.landmark == first)
            seen.insert(first)
        }
        precondition(seen.count == 2)

        // Going home: set at the start, or once the name or position arrives; a new route starts over.
        func home(_ s: Double, odo: Double, left: Double, to: String = "A", isHome: Bool) -> Journey.Reading {
            var reading = r(s, odo: odo, left: left, to: to)
            reading.home = isHome
            return reading
        }
        var back = Journey()
        back.ingest(home(0, odo: 0, left: 10, isHome: false))
        precondition(!back.homeward)
        back.ingest(home(1, odo: 1, left: 9, isHome: true))
        precondition(back.homeward && back.fraction > 0)
        back.ingest(home(2, odo: 2, left: 5, to: "B", isHome: false))
        precondition(!back.homeward && back.fraction == 0)
        // Walking home goes the other way along the road; arriving ends at the house end.
        precondition(JourneyRoad.x(at: 0, homeward: true) == JourneyRoad.end)
        precondition(JourneyRoad.x(at: 1, homeward: true) == JourneyRoad.start)
        precondition(JourneyRoad.x(at: 0.3, homeward: false) == JourneyRoad.x(at: 0.3))

        // Home by name (as the car shows it, any case, address after a comma) or within 200 m.
        let saved = HomePlace(latitude: 25.0330, longitude: 121.5654)!
        for name in ["Home", "home", " 住家 ", "Home, 台北市信義區", "家"] {
            precondition(HomePlace.isHome(name: name, latitude: nil, longitude: nil, saved: nil), name)
        }
        for name in ["Home Depot", "住家附近的公園", "台北 101"] {
            precondition(!HomePlace.isHome(name: name, latitude: nil, longitude: nil, saved: nil), name)
        }
        precondition(HomePlace.isHome(name: "某地址", latitude: 25.0340, longitude: 121.5660, saved: saved))   // ~125 m
        precondition(!HomePlace.isHome(name: "某地址", latitude: 25.0360, longitude: 121.5654, saved: saved))  // ~330 m
        precondition(!HomePlace.isHome(name: nil, latitude: 25.0330, longitude: 121.5654, saved: nil))
        precondition(abs(saved.distance(toLatitude: 25.0420, longitude: 121.5654) - 1000) < 5)
        // No position: the car sends 0, 0; out-of-range values are refused.
        precondition(HomePlace(latitude: 0, longitude: 0) == nil && HomePlace(latitude: 91, longitude: 0) == nil)
        precondition(HomePlace(latitude: nil, longitude: 121) == nil && HomePlace(latitude: .nan, longitude: 121) == nil)
        // Kept on the phone and removable.
        let defaults = UserDefaults(suiteName: "journey-tests")!
        defaults.removePersistentDomain(forName: "journey-tests")
        precondition(HomePlace.load(defaults) == nil)
        saved.save(defaults)
        precondition(HomePlace.load(defaults) == saved)
        HomePlace.clear(defaults)
        precondition(HomePlace.load(defaults) == nil)
        print("Journey tests passed")
    }
}
