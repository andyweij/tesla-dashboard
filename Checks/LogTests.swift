import Foundation

@main
struct LogTests {
    @MainActor static func main() {
        let suite = "LogTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        precondition(ConnectionEvent.duration(5) == "5 秒")
        precondition(ConnectionEvent.duration(725) == "12 分 5 秒")
        precondition(ConnectionEvent.duration(3_700) == "1 小時 1 分")

        let event = ConnectionEvent(time: Date(), kind: .missed, detail: "讀取車速檔位逾時",
                                    speed: 0, gear: "D", sinceConnect: 725)
        precondition(event.context == "時速 0 · D · 連線後 12 分 5 秒")
        precondition(event.line.hasSuffix("漏一次回覆（已重讀） · 時速 0 · D · 連線後 12 分 5 秒 · 讀取車速檔位逾時"))
        let bare = ConnectionEvent(time: Date(), kind: .connected, detail: "")
        precondition(bare.context.isEmpty && bare.line.hasSuffix("連線成功"))

        let log = ConnectionLog(defaults: defaults, key: "log")
        for i in 0..<(ConnectionLog.limit + 5) {
            log.add(ConnectionEvent(time: Date(), kind: .reconnecting, detail: "#\(i)"))
        }
        precondition(log.events.count == ConnectionLog.limit)
        precondition(log.events.first?.detail == "#5")
        precondition(log.text.hasPrefix(log.events.last!.line))
        // Saved on the phone and read back on the next launch.
        let reloaded = ConnectionLog(defaults: defaults, key: "log")
        precondition(reloaded.events == log.events)
        reloaded.clear()
        precondition(ConnectionLog(defaults: defaults, key: "log").events.isEmpty)
        print("PASS: connection log text, limit and storage")
    }
}
