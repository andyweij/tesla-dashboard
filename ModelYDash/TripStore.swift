import Foundation
import Combine

/// Finished trips plus the one being recorded, saved in a file on this phone only. Nothing
/// here is uploaded; the owner can send a text summary to Gemini (see TripDigest).
/// Trips older than the chosen number of days are deleted automatically.
@MainActor
final class TripStore: ObservableObject {
    static let keepChoices = [7, 30, 90]
    static let defaultKeepDays = 30
    static let limit = 200
    static let saveEvery: TimeInterval = 30

    /// Oldest first.
    @Published private(set) var trips: [Trip] = []
    @Published private(set) var current: Trip?
    @Published var keepDays: Int {
        didSet {
            defaults.set(keepDays, forKey: "tripKeepDays")
            prune()
            save()
        }
    }

    /// Latest analysis of several trips together, and the days it covered.
    @Published private(set) var overview: Overview?

    struct Overview: Codable, Equatable {
        var days: Int
        var analysis: TripAnalysis
    }

    private var recorder = TripRecorder()
    private let file: URL?
    private let defaults: UserDefaults
    private var lastSave = Date.distantPast

    private struct Saved: Codable {
        var trips: [Trip]
        var recorder: TripRecorder
        var overview: Overview?
    }

    /// `file` nil keeps everything in memory (demo data and tests).
    init(file: URL? = TripStore.defaultFile, defaults: UserDefaults = .standard, now: Date = Date()) {
        self.file = file
        self.defaults = defaults
        let stored = defaults.integer(forKey: "tripKeepDays")
        keepDays = Self.keepChoices.contains(stored) ? stored : Self.defaultKeepDays
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            trips = saved.trips
            recorder = saved.recorder
            overview = saved.overview
        }
        if let done = recorder.expire(at: now) { trips.append(done) }
        current = recorder.trip
        prune(at: now)
    }

    nonisolated static var defaultFile: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("trips.json")
    }

    func ingest(_ reading: TripRecorder.Reading) {
        let done = recorder.ingest(reading)
        if let done { trips.append(done); prune(at: reading.time) }
        current = recorder.trip
        if done != nil || reading.time.timeIntervalSince(lastSave) >= Self.saveEvery { save(at: reading.time) }
    }

    /// Saves the trip in progress (called when reading stops or the app leaves the foreground).
    func flush() { save() }

    func delete(_ trip: Trip) {
        trips.removeAll { $0.id == trip.id }
        save()
    }

    func attach(_ analysis: TripAnalysis, to id: Trip.ID) {
        guard let i = trips.firstIndex(where: { $0.id == id }) else { return }
        trips[i].analysis = analysis
        save()
    }

    func setOverview(_ analysis: TripAnalysis?, days: Int) {
        overview = analysis.map { Overview(days: days, analysis: $0) }
        save()
    }

    func clear() {
        trips = []
        overview = nil
        save()
    }

    func prune(at now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 86_400)
        trips.removeAll { $0.end < cutoff }
        if let made = overview?.analysis.date, made < cutoff { overview = nil }
        if trips.count > Self.limit { trips.removeFirst(trips.count - Self.limit) }
    }

    private func save(at now: Date = Date()) {
        lastSave = now
        guard let file, let data = try? JSONEncoder().encode(Saved(trips: trips, recorder: recorder, overview: overview)) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Sample trips for demo mode and screenshots; not saved.
    static func demo(now: Date = Date()) -> TripStore {
        let store = TripStore(file: nil, defaults: UserDefaults(suiteName: "demoTrips") ?? .standard, now: now)
        func drive(start: Date, minutes: Int, cruise: Double, battery: Int, keepGoing: Bool) {
            var odometer = 12_300.0
            for second in stride(from: 0, through: minutes * 60, by: 1) {
                let phase = Double(second) / 60
                let wave = sin(phase * 1.3) * 0.5 + 0.5
                let speed = second < 20 ? second * 2 : Int(cruise * (0.55 + 0.45 * wave))
                let stopped = Int(phase) % 7 == 6
                let v = stopped ? 0 : speed
                let power = stopped ? 1 : (wave > 0.9 ? -12 : Int(Double(v) * 0.15 + 3 + 12 * (wave - 0.5)))
                odometer += Double(v) / 3600
                let used = Int(Double(second) / Double(minutes * 60) * Double(minutes) * cruise / 600)
                store.ingest(.init(time: start.addingTimeInterval(Double(second)), gear: "D", speed: v,
                                   powerKW: power, odometerKm: odometer, battery: battery - used, outsideTemp: 21.5,
                                   insideTemp: max(24, 27 - Double(second) / 120), climateOn: true, tempSetting: 23.5,
                                   rangeKm: Int(Double(battery - used) * 4.74)))
            }
            if !keepGoing {
                let end = start.addingTimeInterval(Double(minutes * 60))
                for second in stride(from: 1, through: 200, by: 10) {
                    store.ingest(.init(time: end.addingTimeInterval(Double(second)), gear: "P", speed: 0,
                                       powerKW: 0, odometerKm: odometer, battery: nil))
                }
            }
        }
        drive(start: now.addingTimeInterval(-2 * 86_400), minutes: 34, cruise: 85, battery: 81, keepGoing: false)
        drive(start: now.addingTimeInterval(-86_400 + 3_600), minutes: 18, cruise: 55, battery: 76, keepGoing: false)
        drive(start: now.addingTimeInterval(-22 * 60), minutes: 22, cruise: 60, battery: 74, keepGoing: true)
        return store
    }
}
