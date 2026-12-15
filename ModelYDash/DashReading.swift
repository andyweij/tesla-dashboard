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
    // Same charge reply as battery.
    var rangeKm: Int?
    // Separate, slower requests.
    var outsideTemp: Double?
    var climateTime: Date?
    var tires: TirePressure?
    var tireTime: Date?
    // Same drive reply as speed/gear; nil when the car leaves it empty.
    var odometerKm: Int?

    struct TirePressure: Equatable {
        var frontLeft: Double?, frontRight: Double?, rearLeft: Double?, rearRight: Double?
        var isEmpty: Bool { [frontLeft, frontRight, rearLeft, rearRight].allSatisfy { $0 == nil } }
    }

    static let driveFresh: TimeInterval = 3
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
    static func odometerKm(_ hundredthsOfMile: Int?) -> Int? {
        guard let hundredthsOfMile, (1...200_000_000).contains(hundredthsOfMile) else { return nil }
        return Int((Double(hundredthsOfMile) / 100 * 1.609344).rounded())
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

    /// Tyre pressure in bar.
    static func bar(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0.5...6).contains(value) else { return nil }
        return value
    }

    private func isFresh(_ time: Date?, at now: Date, seconds: TimeInterval) -> Bool {
        guard let time else { return false }
        return (-1...seconds).contains(now.timeIntervalSince(time))
    }

    func display(at now: Date) -> DashSample {
        var shown = self
        if !isFresh(driveTime, at: now, seconds: Self.driveFresh) {
            shown.speed = nil; shown.gear = nil; shown.powerKW = nil
            shown.navMinutes = nil; shown.navKm = nil; shown.driveTime = nil
            shown.odometerKm = nil
        }
        if !isFresh(chargeTime, at: now, seconds: Self.chargeFresh) {
            shown.battery = nil; shown.rangeKm = nil; shown.chargeTime = nil
        }
        if !isFresh(climateTime, at: now, seconds: Self.climateFresh) {
            shown.outsideTemp = nil; shown.climateTime = nil
        }
        if !isFresh(tireTime, at: now, seconds: Self.tireFresh) {
            shown.tires = nil; shown.tireTime = nil
        }
        return shown
    }
}
