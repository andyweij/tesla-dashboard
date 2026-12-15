import Foundation

@main
struct ReadingTests {
    static func main() {
        let now = Date()
        let reading = DashSample(speed: 65, gear: "D", battery: 72, driveTime: now, chargeTime: now)
        precondition(reading.display(at: now).speed == 65)
        precondition(reading.display(at: now.addingTimeInterval(3.01)).speed == nil)
        precondition(reading.display(at: now.addingTimeInterval(3.01)).gear == nil)
        precondition(reading.display(at: now.addingTimeInterval(3.01)).battery == 72)
        precondition(reading.display(at: now.addingTimeInterval(36)).battery == nil)
        precondition(reading.display(at: now.addingTimeInterval(-2)).speed == nil)
        precondition(DashSample.kmh(60) == 97 && DashSample.kmh(0) == 0)
        precondition(DashSample.kmh(nil) == nil && DashSample.kmh(.nan) == nil)
        precondition(DashSample.percent(0) == 0 && DashSample.percent(101) == nil)
        var extra = reading
        extra.powerKW = 42; extra.rangeKm = 300; extra.outsideTemp = 18
        extra.climateTime = now; extra.tireTime = now
        extra.tires = .init(frontLeft: 2.9, frontRight: 2.9, rearLeft: 2.9, rearRight: 2.9)
        precondition(extra.display(at: now.addingTimeInterval(3.01)).powerKW == nil)
        precondition(extra.display(at: now.addingTimeInterval(36)).rangeKm == nil)
        precondition(extra.display(at: now.addingTimeInterval(60)).outsideTemp == 18)
        precondition(extra.display(at: now.addingTimeInterval(76)).outsideTemp == nil)
        precondition(extra.display(at: now.addingTimeInterval(130)).tires != nil)
        precondition(extra.display(at: now.addingTimeInterval(136)).tires == nil)
        extra.odometerKm = 12_345
        precondition(extra.display(at: now).odometerKm == 12_345)
        precondition(extra.display(at: now.addingTimeInterval(3.01)).odometerKm == nil)
        precondition(abs(DashSample.odometerKm(767_085)! - 12_345.036) < 0.001)
        precondition(DashSample.odometerKm(0) == nil && DashSample.odometerKm(-5) == nil)
        precondition(DashSample.odometerKm(nil) == nil && DashSample.odometerKm(300_000_000) == nil)
        precondition(DashSample.power(-30) == -30 && DashSample.power(5000) == nil)
        precondition(DashSample.bar(2.9) == 2.9 && DashSample.bar(0) == nil)
        precondition(DashSample.celsius(.nan) == nil && DashSample.km(100)! > 160)
        print("PASS: stale-value clearing, speed conversion, missing and invalid readings")
    }
}
