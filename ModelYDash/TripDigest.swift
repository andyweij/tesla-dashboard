import Foundation

/// The text sent to Gemini: totals worked out here, so the model only has to interpret them.
///
/// Left out on purpose: VIN, car name, destination, position, odometer, and exact dates and times
/// (only "平日晚上" and the like). What the owner sees in the preview is exactly what is sent.
enum TripDigest {
    static let maxListed = 40
    /// Below these an average says more about the start of the trip, or the gaps, than the driving.
    static let minRatedKm = 3.0, minRatedCoverage = 0.8
    /// Similar trips needed before they count as a basis for comparison.
    static let minSimilar = 3

    // MARK: One trip

    static func text(for trip: Trip, among all: [Trip], calendar: Calendar = .current) -> String {
        var lines = ["【這趟行程】"]
        lines.append("時段：\(daypart(trip.start, calendar))")
        lines.append("里程 \(km(trip.distanceKm)) km，時間 \(minutes(trip.duration)) 分")
        lines.append("淨耗電 \(f(trip.netKWh, 2)) kWh（已扣除動能回收 \(f(trip.regenKWh, 2)) kWh）")
        lines.append("平均能耗：\(trip.whPerKm.map { "\($0) Wh/km" } ?? "里程太短，無法計算")")
        if let a = trip.startBattery, let b = trip.endBattery { lines.append("電量：\(a)% → \(b)%") }
        lines.append("車外溫度：\(temperature(trip) ?? "沒有紀錄")")
        lines.append("車內溫度：\(range(trip.startInside, trip.endInside) ?? "沒有紀錄")")
        lines.append("空調：\(climate(trip) ?? "沒有紀錄")")

        let steps = Self.steps(of: trip)
        let covered = steps.reduce(0) { $0 + $1.seconds }
        let coverage = trip.duration > 0 ? min(1, covered / trip.duration) : 0
        if trip.duration > 0 {
            lines.append("有功率紀錄的時間：約 \(Int((coverage * 100).rounded()))%")
        }
        lines.append("App 分級：\(rating(trip.whPerKm, km: trip.distanceKm, coverage: coverage))")
        let bands = Self.bands(steps)
        if !bands.isEmpty {
            lines.append("")
            lines.append("【各時速區間】")
            lines += bands.map { band in
                let use = band.km >= 0.3 ? "，\(Int((band.kWh * 1000 / band.km).rounded())) Wh/km" : "，用電 \(f(band.kWh, 2)) kWh"
                return "\(band.name)：\(minutes(band.seconds)) 分、\(km(band.km)) km\(use)"
            }
        }
        let parts = Self.sections(steps, of: trip)
        if !parts.isEmpty {
            lines.append("")
            lines.append("【依里程分段】")
            lines += parts
        }

        let others = all.filter { $0.id != trip.id && $0.whPerKm != nil }
        let similar = others.filter { isSimilar($0, to: trip) }
        if similar.count >= minSimilar, let summary = average(similar) {
            lines.append("")
            lines.append("【里程與平均車速相近的 \(similar.count) 趟】")
            lines.append(summary)
        }
        if let summary = average(others) {
            lines.append("")
            lines.append("【手機裡其他 \(others.count) 趟的比較】")
            lines.append(summary)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Several trips

    static func hasTrips(days: Int, trips: [Trip], now: Date = Date()) -> Bool {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return trips.contains { $0.end >= cutoff && $0.whPerKm != nil }
    }

    /// nil when no trip in the period has a usable average.
    static func text(forDays days: Int, trips: [Trip], now: Date = Date(), calendar: Calendar = .current) -> String? {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let recent = trips.filter { $0.end >= cutoff && $0.whPerKm != nil }.sorted { $0.start < $1.start }
        guard let summary = average(recent) else { return nil }
        let distance = recent.reduce(0) { $0 + $1.distanceKm }
        var lines = ["【最近 \(days) 天，共 \(recent.count) 趟】"]
        lines.append("總里程 \(km(distance)) km，淨耗電 \(f(recent.reduce(0) { $0 + $1.netKWh }, 1)) kWh，"
                     + "已扣除動能回收 \(f(recent.reduce(0) { $0 + $1.regenKWh }, 1)) kWh")
        lines.append(summary)
        let steps = recent.flatMap(Self.steps(of:))
        let time = recent.reduce(0) { $0 + $1.duration }
        let coverage = time > 0 ? min(1, steps.reduce(0) { $0 + $1.seconds } / time) : 0
        lines.append("有功率紀錄的時間：約 \(Int((coverage * 100).rounded()))%")
        lines.append("App 分級：\(rating(mean(recent), km: distance, coverage: coverage))")

        let bands = Self.bands(steps)
        if !bands.isEmpty {
            lines.append("")
            lines.append("【各時速區間合計】")
            lines += bands.map { band in
                let use = band.km >= 0.3 ? "，\(Int((band.kWh * 1000 / band.km).rounded())) Wh/km" : ""
                return "\(band.name)：\(minutes(band.seconds)) 分、\(km(band.km)) km\(use)"
            }
        }
        lines.append("")
        let listed = recent.suffix(maxListed)
        lines.append(listed.count < recent.count ? "【最近 \(listed.count) 趟，由舊到新】" : "【每趟，由舊到新】")
        for (i, trip) in listed.enumerated() {
            var parts = ["\(daypart(trip.start, calendar))", "\(km(trip.distanceKm)) km", "\(minutes(trip.duration)) 分",
                         "\(trip.whPerKm ?? 0) Wh/km"]
            if let used = trip.batteryUsed { parts.append("電量 −\(used)%") }
            if let temp = temperature(trip) { parts.append("車外 " + temp) }
            if let temp = range(trip.startInside, trip.endInside) { parts.append("車內 " + temp) }
            if let share = trip.climateShare { parts.append("空調開 \(percent(share))") }
            lines.append("\(i + 1). " + parts.joined(separator: "、"))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Pieces

    struct Step: Equatable {
        var seconds: Double, km: Double, kWh: Double, startKm: Double
        var speed: Double { seconds > 0 ? km / seconds * 3600 : 0 }
    }

    /// Stretches between chart points. Gaps without readings are left out: their energy is unknown.
    static func steps(of trip: Trip) -> [Step] {
        // Points go on while waiting in P; the trip itself ended when P was selected.
        let points = trip.points.filter { $0.t <= trip.duration + 1 }
        let pairs = Array(zip(points, points.dropFirst()))
        let spans = pairs.map { $1.t - $0.t }.sorted()
        guard let typical = spans.isEmpty ? nil : spans[spans.count / 2] else { return [] }
        return pairs.compactMap { a, b in
            let dt = b.t - a.t
            guard dt > 0, dt <= max(typical * 2, 10), let power = b.power else { return nil }
            return Step(seconds: dt, km: max(0, b.km - a.km), kWh: power * dt / 3600, startKm: a.km)
        }
    }

    struct Band: Equatable { var name: String, seconds: Double, km: Double, kWh: Double }

    static func bands(_ steps: [Step]) -> [Band] {
        let limits: [(String, Double)] = [("停止（<3 km/h）", 3), ("3–40 km/h", 40), ("40–70 km/h", 70),
                                          ("70–100 km/h", 100), ("100 km/h 以上", .infinity)]
        var lower = -1.0
        return limits.compactMap { name, upper in
            let mine = steps.filter { $0.speed >= lower && $0.speed < upper }
            lower = upper
            guard !mine.isEmpty else { return nil }
            return Band(name: name, seconds: mine.reduce(0) { $0 + $1.seconds },
                        km: mine.reduce(0) { $0 + $1.km }, kWh: mine.reduce(0) { $0 + $1.kWh })
        }
    }

    /// Up to eight equal stretches, at least 1 km each.
    private static func sections(_ steps: [Step], of trip: Trip) -> [String] {
        let count = min(8, Int(trip.distanceKm))
        guard count >= 3 else { return [] }
        let length = trip.distanceKm / Double(count)
        return (0..<count).compactMap { i in
            let from = Double(i) * length, to = from + length
            let mine = steps.filter { $0.startKm >= from && ($0.startKm < to || i == count - 1) }
            let distance = mine.reduce(0) { $0 + $1.km }, time = mine.reduce(0) { $0 + $1.seconds }
            guard distance >= length * 0.5, time > 0 else { return nil }
            let use = mine.reduce(0) { $0 + $1.kWh } * 1000 / distance
            return "\(f(from, 1))–\(f(to, 1)) km：平均 \(Int((distance / time * 3600).rounded())) km/h、\(Int(use.rounded())) Wh/km"
        }
    }

    /// The dashboard's own label, worked out here so the model does not invent a scale.
    static func rating(_ whPerKm: Int?, km: Double, coverage: Double) -> String {
        guard let label = DashSample.efficiency(whPerKm) else { return "不評等（里程太短）" }
        if km < minRatedKm { return "不評等（里程太短）" }
        if coverage < minRatedCoverage { return "不評等（功率紀錄不完整）" }
        return label
    }

    static func isSimilar(_ other: Trip, to trip: Trip) -> Bool {
        guard trip.distanceKm > 0, trip.duration > 0, other.duration > 0 else { return false }
        let ratio = other.distanceKm / trip.distanceKm
        let speeds = [trip, other].map { $0.distanceKm / $0.duration * 3600 }
        return (0.5...2).contains(ratio) && abs(speeds[0] - speeds[1]) <= 15
    }

    private static func mean(_ trips: [Trip]) -> Int? {
        let distance = trips.reduce(0) { $0 + $1.distanceKm }
        guard distance > 0 else { return nil }
        return Int((trips.reduce(0) { $0 + $1.netKWh } * 1000 / distance).rounded())
    }

    private static func climate(_ trip: Trip) -> String? {
        guard let share = trip.climateShare else { return nil }
        let setting = share > 0 ? trip.tempSetting.map { "，駕駛側設定 \(f($0, 1))°C" } : nil
        return "行駛時約 \(percent(share)) 的時間開啟" + (setting ?? "")
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    private static func average(_ trips: [Trip]) -> String? {
        let use = trips.compactMap(\.whPerKm)
        let distance = trips.reduce(0) { $0 + $1.distanceKm }
        guard let low = use.min(), let high = use.max(), distance > 0 else { return nil }
        return "平均能耗 \(mean(trips) ?? 0) Wh/km（單趟最低 \(low)、最高 \(high)）"
    }

    private static func temperature(_ trip: Trip) -> String? { range(trip.startTemp, trip.endTemp) }

    private static func range(_ a: Double?, _ b: Double?) -> String? {
        guard let a, let b else { return nil }
        return abs(a - b) < 1 ? "\(f(b, 0))°C" : "\(f(a, 0))→\(f(b, 0))°C"
    }

    static func daypart(_ date: Date, _ calendar: Calendar) -> String {
        let day = calendar.isDateInWeekend(date) ? "週末" : "平日"
        switch calendar.component(.hour, from: date) {
        case 5..<10: return day + "早上"
        case 10..<14: return day + "中午"
        case 14..<17: return day + "下午"
        case 17..<22: return day + "晚上"
        default: return day + "深夜"
        }
    }

    private static func f(_ value: Double, _ digits: Int) -> String {
        let text = String(format: "%.\(digits)f", value)
        return Double(text) == 0 && text.hasPrefix("-") ? String(text.dropFirst()) : text
    }
    private static func km(_ value: Double) -> String { f(value, 1) }
    private static func minutes(_ seconds: Double) -> String { seconds < 600 ? f(seconds / 60, 1) : f(seconds / 60, 0) }
}
