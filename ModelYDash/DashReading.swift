import Foundation

struct DashSample {
    var speed: Int?
    var gear: String?
    var battery: Int?
    var driveTime: Date?
    var chargeTime: Date?
    // Same drive reply as speed/gear.
    var powerKW: Int?
    var navMinutes: Int?
    var navKm: Double?
    /// Battery % the car expects on arrival.
    var navArrivalPercent: Int?
    /// Minutes the car adds for traffic; nil or 0 when there is none.
    var navDelayMinutes: Int?
    /// Where the route ends; used only to tell whether it leads home, never stored or sent.
    var navLatitude: Double?
    var navLongitude: Double?
    // Same charge reply as battery.
    var rangeKm: Int?
    // Separate, slower requests.
    var outsideTemp: Double?
    // Same climate reply as the outside temperature.
    var insideTemp: Double?
    var climateOn: Bool?
    /// The driver's temperature setting, °C.
    var tempSetting: Double?
    var climateTime: Date?
    var tires: TirePressure?
    var tireTime: Date?
    // Same drive reply as speed/gear; nil when the car leaves it empty.
    var odometerKm: Double?
    /// Set by `display(at:)`: drive values are 3–8 s old (a reply was missed), shown dimmed.
    var lagging = false

    struct TirePressure: Equatable {
        var frontLeft: Double?, frontRight: Double?, rearLeft: Double?, rearRight: Double?
        var isEmpty: Bool { [frontLeft, frontRight, rearLeft, rearRight].allSatisfy { $0 == nil } }
    }

    /// Drive values newer than this are current; up to `driveStale` they are shown dimmed as lagging.
    static let driveFresh: TimeInterval = 3
    static let driveStale: TimeInterval = 8
    static let chargeFresh: TimeInterval = 35
    static let climateFresh: TimeInterval = 75
    static let tireFresh: TimeInterval = 135

    static func kmh(_ mph: Double?) -> Int? {
        guard let mph, mph.isFinite, (0...300).contains(mph) else { return nil }
        return Int((mph * 1.609344).rounded())
    }

    static func km(_ miles: Double?) -> Double? {
        guard let miles, miles.isFinite, (0...2000).contains(miles) else { return nil }
        return miles * 1.609344
    }

    /// Odometer from hundredths of a mile; 0 or out of range means the car did not fill it.
    static func odometerKm(_ hundredthsOfMile: Int?) -> Double? {
        guard let hundredthsOfMile, (1...200_000_000).contains(hundredthsOfMile) else { return nil }
        return Double(hundredthsOfMile) / 100 * 1.609344
    }

    /// Consumption label for an average in Wh/km (rough guide for a Model Y in mild weather).
    static func efficiency(_ whPerKm: Int?) -> String? {
        guard let whPerKm else { return nil }
        if whPerKm < 130 { return "省電" }
        if whPerKm <= 170 { return "一般" }
        return "偏耗電"
    }

    static func percent(_ value: Int?) -> Int? {
        guard let value, (0...100).contains(value) else { return nil }
        return value
    }

    /// Drive power in kW; negative while regenerating.
    static func power(_ kw: Int?) -> Int? {
        guard let kw, (-500...1500).contains(kw) else { return nil }
        return kw
    }

    static func celsius(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (-60...70).contains(value) else { return nil }
        return value
    }

    /// How tyre pressure is shown. The car sends bar; Teslas in Taiwan usually show PSI.
    enum TireUnit: String, CaseIterable {
        case psi, bar
        static let storageKey = "tireUnit"
        var label: String { self == .psi ? "PSI" : "bar" }
        /// PSI as a whole number like the car's screen, bar with one decimal.
        func text(_ bar: Double?) -> String {
            guard let bar else { return "—" }
            switch self {
            case .psi: return String(Int((bar * 14.5038).rounded()))
            case .bar: return String(format: "%.1f", bar)
            }
        }
    }

    /// Battery % expected on arrival. The car can predict a negative charge (not enough to get there).
    static func arrivalPercent(_ value: Double?) -> Int? {
        guard let value, value.isFinite, (-100...100).contains(value) else { return nil }
        return Int(value.rounded())
    }

    /// Traffic delay in whole minutes; nil when there is none worth showing.
    static func delayMinutes(_ value: Double?) -> Int? {
        // 0 is a real reading: the route is clear. Kept apart from "not reported" (nil).
        guard let value, value.isFinite, (0...600).contains(value) else { return nil }
        return Int(value.rounded())
    }

    /// Tyre pressure in bar.
    static func bar(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0.5...6).contains(value) else { return nil }
        return value
    }

    private func isFresh(_ time: Date?, at now: Date, seconds: TimeInterval) -> Bool {
        guard let time else { return false }
        return (-1...seconds).contains(now.timeIntervalSince(time))
    }

    mutating func clearRoute() {
        navMinutes = nil; navKm = nil; navArrivalPercent = nil; navDelayMinutes = nil
        navLatitude = nil; navLongitude = nil
    }

    func display(at now: Date) -> DashSample {
        var shown = self
        shown.lagging = isFresh(driveTime, at: now, seconds: Self.driveStale)
            && !isFresh(driveTime, at: now, seconds: Self.driveFresh)
        if !isFresh(driveTime, at: now, seconds: Self.driveStale) {
            shown.speed = nil; shown.gear = nil; shown.powerKW = nil
            shown.navMinutes = nil; shown.navKm = nil; shown.driveTime = nil
            shown.navArrivalPercent = nil; shown.navDelayMinutes = nil
            shown.navLatitude = nil; shown.navLongitude = nil
            shown.odometerKm = nil
        }
        if !isFresh(chargeTime, at: now, seconds: Self.chargeFresh) {
            shown.battery = nil; shown.rangeKm = nil; shown.chargeTime = nil
        }
        if !isFresh(climateTime, at: now, seconds: Self.climateFresh) {
            shown.outsideTemp = nil; shown.climateTime = nil
            shown.insideTemp = nil; shown.climateOn = nil; shown.tempSetting = nil
        }
        if !isFresh(tireTime, at: now, seconds: Self.tireFresh) {
            shown.tires = nil; shown.tireTime = nil
        }
        return shown
    }
}

/// Where the power arc sits on the 270° ring around the speed: regeneration to the left of zero,
/// output to the right. Fractions are of a full circle, measured clockwise from the arc start.
enum PowerScale {
    static let regenMax = 60.0
    static let outputMax = 200.0
    static let sweep = 0.75
    static var zero: Double { sweep * regenMax / (regenMax + outputMax) }

    /// (from, to) for the coloured segment; nil when there is no power reading or it is 0.
    static func segment(_ kw: Int?) -> (from: Double, to: Double)? {
        guard let kw, kw != 0 else { return nil }
        if kw > 0 {
            return (zero, zero + (sweep - zero) * min(Double(kw) / outputMax, 1))
        }
        return (zero - zero * min(Double(-kw) / regenMax, 1), zero)
    }

    /// Position of a scale value, for tick marks.
    static func fraction(_ kw: Double) -> Double {
        kw >= 0 ? zero + (sweep - zero) * min(kw / outputMax, 1) : zero - zero * min(-kw / regenMax, 1)
    }
}

/// How long to keep reconnecting after the link drops.
///
/// Parked, the car may have been locked and left, or gone to sleep: give up after a few tries (about
/// a minute) so the phone is not kept awake for nothing. Moving, the phone is in the car, so a lost link
/// is the car's Bluetooth or iOS being slow: keep trying for up to ten minutes.
enum ReconnectPolicy {
    static let parkedTries = 8
    static let drivingFor: TimeInterval = 600

    /// The last gear read before the link dropped was a driving one.
    static func driving(gear: String?) -> Bool {
        guard let gear else { return false }
        return gear != "P"
    }

    static func keepTrying(failures: Int, elapsed: TimeInterval, driving: Bool) -> Bool {
        driving ? elapsed < drivingFor : failures <= parkedTries
    }

    /// Seconds before the next try.
    static func delay(failures: Int) -> Double {
        Double(min(failures, 5))
    }

    /// Seconds one try may take. In the background iOS looks for the car less often, so while driving
    /// each request stays open longer instead of being cancelled and started over.
    static func timeout(driving: Bool) -> TimeInterval { driving ? 30 : 12 }
}
