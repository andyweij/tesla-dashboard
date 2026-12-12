import Foundation

struct DashSample {
    var speed: Int?
    var gear: String?
    var battery: Int?
    var driveTime: Date?
    var chargeTime: Date?

    static func kmh(_ mph: Double?) -> Int? {
        guard let mph, mph.isFinite, (0...300).contains(mph) else { return nil }
        return Int((mph * 1.609344).rounded())
    }

    static func percent(_ value: Int?) -> Int? {
        guard let value, (0...100).contains(value) else { return nil }
        return value
    }

    private func isFresh(_ time: Date?, at now: Date, seconds: TimeInterval) -> Bool {
        guard let time else { return false }
        return (-1...seconds).contains(now.timeIntervalSince(time))
    }

    func display(at now: Date) -> DashSample {
        let driveOK = isFresh(driveTime, at: now, seconds: 3)
        let chargeOK = isFresh(chargeTime, at: now, seconds: 35)
        return DashSample(speed: driveOK ? speed : nil, gear: driveOK ? gear : nil,
                          battery: chargeOK ? battery : nil,
                          driveTime: driveOK ? driveTime : nil,
                          chargeTime: chargeOK ? chargeTime : nil)
    }
}
