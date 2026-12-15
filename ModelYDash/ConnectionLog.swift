import Foundation
import Combine

/// One line of the connection log: when a reading was missed, the link dropped, or reading stopped.
struct ConnectionEvent: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case connected, missed, reconnecting, failed, stopped
    }

    var id = UUID()
    var time: Date
    var kind: Kind
    var detail: String
    /// Last known speed (km/h) and gear when it happened.
    var speed: Int?
    var gear: String?
    /// Seconds since "連線" was pressed (or the app reconnected on return).
    var sinceConnect: TimeInterval?

    var title: String {
        switch kind {
        case .connected: return "連線成功"
        case .missed: return "漏一次回覆（已重讀）"
        case .reconnecting: return "中斷，自動重連"
        case .failed: return "停止：無法連線"
        case .stopped: return "結束讀取"
        }
    }

    /// e.g. "時速 0 · D · 連線後 12 分 3 秒".
    var context: String {
        var parts: [String] = []
        if let speed { parts.append("時速 \(speed)") }
        if let gear { parts.append(gear) }
        if let sinceConnect { parts.append("連線後 " + Self.duration(sinceConnect)) }
        return parts.joined(separator: " · ")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        if h > 0 { return "\(h) 小時 \(m) 分" }
        if m > 0 { return "\(m) 分 \(s) 秒" }
        return "\(s) 秒"
    }

    static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_TW")
        f.dateFormat = "M/d HH:mm:ss"
        return f
    }()

    /// One line for copying, e.g. "12/15 08:01:23 漏一次回覆（已重讀）· 時速 0 · D · 讀取車速檔位逾時".
    var line: String {
        [Self.timeFormat.string(from: time) + " " + title, context, detail]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

/// Keeps the newest events on this phone only (never uploaded).
@MainActor
final class ConnectionLog: ObservableObject {
    static let limit = 200
    @Published private(set) var events: [ConnectionEvent] = []
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "connectionLog") {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([ConnectionEvent].self, from: data) {
            events = Array(saved.suffix(Self.limit))
        }
    }

    func add(_ event: ConnectionEvent) {
        events.append(event)
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
        save()
    }

    func clear() {
        events = []
        save()
    }

    /// Newest first, one event per line.
    var text: String {
        events.reversed().map(\.line).joined(separator: "\n")
    }

    private func save() {
        if let data = try? JSONEncoder().encode(events) { defaults.set(data, forKey: key) }
    }
}
