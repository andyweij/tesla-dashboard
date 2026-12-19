import Foundation

@main
struct ReadingTests {
    static func main() {
        let now = Date()
        let reading = DashSample(speed: 65, gear: "D", battery: 72, driveTime: now, chargeTime: now)
        precondition(reading.display(at: now).speed == 65)
        precondition(!reading.display(at: now).lagging)
        // 3–8 s old: still shown, marked as lagging; older: cleared.
        precondition(reading.display(at: now.addingTimeInterval(3.01)).speed == 65)
        precondition(reading.display(at: now.addingTimeInterval(3.01)).lagging)
        precondition(reading.display(at: now.addingTimeInterval(8.01)).speed == nil)
        precondition(reading.display(at: now.addingTimeInterval(8.01)).gear == nil)
        precondition(!reading.display(at: now.addingTimeInterval(8.01)).lagging)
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
        precondition(extra.display(at: now.addingTimeInterval(8.01)).powerKW == nil)
        precondition(extra.display(at: now.addingTimeInterval(36)).rangeKm == nil)
        precondition(extra.display(at: now.addingTimeInterval(60)).outsideTemp == 18)
        extra.insideTemp = 25; extra.climateOn = true; extra.tempSetting = 23
        precondition(extra.display(at: now.addingTimeInterval(60)).insideTemp == 25)
        let late = extra.display(at: now.addingTimeInterval(76))
        precondition(late.insideTemp == nil && late.climateOn == nil && late.tempSetting == nil)
        precondition(extra.display(at: now.addingTimeInterval(76)).outsideTemp == nil)
        precondition(extra.display(at: now.addingTimeInterval(130)).tires != nil)
        precondition(extra.display(at: now.addingTimeInterval(136)).tires == nil)
        extra.odometerKm = 12_345
        precondition(extra.display(at: now).odometerKm == 12_345)
        precondition(extra.display(at: now.addingTimeInterval(8.01)).odometerKm == nil)
        precondition(DashSample.efficiency(120) == "省電" && DashSample.efficiency(150) == "一般")
        precondition(DashSample.efficiency(190) == "偏耗電" && DashSample.efficiency(nil) == nil)
        precondition(PowerScale.segment(nil) == nil && PowerScale.segment(0) == nil)
        precondition(PowerScale.segment(200)!.to == PowerScale.sweep && PowerScale.segment(999)!.to == PowerScale.sweep)
        precondition(PowerScale.segment(-60)!.from == 0 && PowerScale.segment(-30)!.to == PowerScale.zero)
        precondition(abs(PowerScale.segment(100)!.to - (PowerScale.zero + PowerScale.sweep) / 2) < 1e-9)
        precondition(abs(DashSample.odometerKm(767_085)! - 12_345.036) < 0.001)
        precondition(DashSample.odometerKm(0) == nil && DashSample.odometerKm(-5) == nil)
        precondition(DashSample.odometerKm(nil) == nil && DashSample.odometerKm(300_000_000) == nil)
        precondition(DashSample.power(-30) == -30 && DashSample.power(5000) == nil)
        precondition(DashSample.bar(2.9) == 2.9 && DashSample.bar(0) == nil)
        // Tyre units: whole PSI like the car (2.9 bar ≈ 42 PSI), bar with one decimal.
        precondition(DashSample.TireUnit.psi.text(2.9) == "42" && DashSample.TireUnit.psi.text(2.76) == "40")
        precondition(DashSample.TireUnit.bar.text(2.86) == "2.9" && DashSample.TireUnit.psi.text(nil) == "—")
        precondition(DashSample.celsius(.nan) == nil && DashSample.km(100)! > 160)
        // Route extras: arrival % may be negative (not enough charge); no delay under half a minute.
        precondition(DashSample.arrivalPercent(63.4) == 63 && DashSample.arrivalPercent(-4.6) == -5)
        precondition(DashSample.arrivalPercent(.nan) == nil && DashSample.arrivalPercent(250) == nil)
        precondition(DashSample.delayMinutes(6.2) == 6 && DashSample.delayMinutes(0) == 0 && DashSample.delayMinutes(0.4) == 0
                     && DashSample.delayMinutes(nil) == nil && DashSample.delayMinutes(-1) == nil && DashSample.delayMinutes(.nan) == nil)
        var routed = DashSample(speed: 50, gear: "D", driveTime: now, navMinutes: 9, navKm: 4,
                                navArrivalPercent: 60, navDelayMinutes: 3, navLatitude: 25, navLongitude: 121)
        precondition(routed.display(at: now.addingTimeInterval(9)).navLatitude == nil)
        precondition(routed.display(at: now.addingTimeInterval(9)).navArrivalPercent == nil)
        routed.clearRoute()
        precondition(routed.navKm == nil && routed.navDelayMinutes == nil && routed.navLongitude == nil && routed.speed == 50)
        // Reconnecting: parked gives up after 8 tries; driving keeps on for ten minutes, waiting up to 15 s.
        precondition(ReconnectPolicy.driving(gear: "D") && ReconnectPolicy.driving(gear: "R")
                     && !ReconnectPolicy.driving(gear: "P") && !ReconnectPolicy.driving(gear: nil))
        precondition(ReconnectPolicy.keepTrying(failures: 8, elapsed: 130, driving: false)
                     && !ReconnectPolicy.keepTrying(failures: 9, elapsed: 140, driving: false))
        precondition(ReconnectPolicy.keepTrying(failures: 40, elapsed: 590, driving: true)
                     && !ReconnectPolicy.keepTrying(failures: 41, elapsed: 600, driving: true))
        precondition(ReconnectPolicy.delay(failures: 9, driving: false) == 5 && ReconnectPolicy.delay(failures: 9, driving: true) == 9
                     && ReconnectPolicy.delay(failures: 30, driving: true) == 15)
        print("PASS: stale-value clearing, speed conversion, missing and invalid readings, route extras, reconnecting")
    }
}
