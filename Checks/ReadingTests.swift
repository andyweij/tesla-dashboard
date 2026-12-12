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
        print("PASS: stale-value clearing, speed conversion, missing and invalid readings")
    }
}
