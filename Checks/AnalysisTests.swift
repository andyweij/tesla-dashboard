import Foundation

@main
struct AnalysisTests {
    @MainActor static func main() async throws {
        // "digest" prints the demo texts; "send <url>" posts one to a local stand-in server.
        let args = CommandLine.arguments
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        let store = TripStore.demo(now: now)
        let trip = store.trips[0]
        let single = TripDigest.text(for: trip, among: store.trips, calendar: calendar)
        let week = TripDigest.text(forDays: 7, trips: store.trips, now: now, calendar: calendar)!
        if args.count > 1, args[1] == "digest" { print(single + "\n\n" + week); return }
        if args.count > 2, args[1] == "send" {
            do { print(try await Gemini.analyse(single, model: Gemini.defaultModel, key: "test-key-0123456789abc", endpoint: URL(string: args[2])!)) }
            catch { print("error:", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
            return
        }

        // Digest: has the totals, and none of the private or exact details.
        precondition(single.contains("Wh/km") && single.contains("【各時速區間】") && single.contains("22°C"))
        precondition(single.contains("其他 1 趟"))
        for text in [single, week] {
            precondition(!text.contains("12300") && !text.contains("2027") && !text.contains(trip.id.uuidString))
            precondition(!text.contains("nan") && !text.contains("inf"))
        }
        // Bands add up to the trip.
        let steps = TripDigest.steps(of: trip)
        let sum = TripDigest.bands(steps)
        precondition(abs(sum.reduce(0) { $0 + $1.kWh } - trip.netKWh) < 0.05)
        precondition(steps.reduce(0) { $0 + $1.seconds } <= trip.duration + 1)
        precondition(abs(sum.reduce(0) { $0 + $1.km } - trip.distanceKm) < 0.1)
        // Minutes without readings are left out instead of counted as slow driving.
        var gap = Trip(start: now, end: now.addingTimeInterval(700), distanceKm: 9)
        gap.points = [0, 5, 10, 15, 20, 620, 625].enumerated().map { TripPoint(t: $1, km: Double($0), battery: nil, power: 10) }
        precondition(TripDigest.steps(of: gap).count == 5)
        // Empty and very short trips do not crash and cannot start a period analysis.
        let empty = Trip(start: now, end: now)
        _ = TripDigest.text(for: empty, among: [], calendar: calendar)
        precondition(TripDigest.text(forDays: 7, trips: [empty], now: now) == nil)
        precondition(TripDigest.text(forDays: 7, trips: [], now: now) == nil)

        // Trips saved by earlier versions still load; temperatures are kept for new ones.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(trip)) as! [String: Any]
        for key in ["startTemp", "endTemp", "startInside", "endInside", "tempSetting", "climateOnSeconds",
                    "climateKnownSeconds", "analysis"] { old[key] = nil }
        let loaded = try JSONDecoder().decode(Trip.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(loaded.startTemp == nil && loaded.points.count == trip.points.count && trip.endTemp == 21.5)

        precondition(loaded.climateShare == nil)
        precondition(TripDigest.text(for: loaded, among: [], calendar: calendar).contains("空調：沒有紀錄"))

        // Climate: share of driving time, waiting in P and unknown readings left out.
        precondition(single.contains("車內溫度：27→24°C") && single.contains("約 100% 的時間開啟，駕駛側設定 23.5°C"))
        var recorder = TripRecorder()
        for second in 0...300 {
            _ = recorder.ingest(.init(time: now.addingTimeInterval(Double(second)), gear: second <= 200 ? "D" : "P",
                                      speed: 60, powerKW: 5, climateOn: second > 100 ? (second <= 150 || second > 200) : nil))
        }
        precondition(recorder.trip?.climateKnownSeconds == 100 && recorder.trip?.climateShare == 0.5)

        // Rating: same limits as the dashboard, none when there is too little to go on.
        precondition(single.contains("App 分級：省電") && week.contains("App 分級：省電"))
        precondition(TripDigest.rating(150, km: 10, coverage: 1) == "一般" && TripDigest.rating(171, km: 10, coverage: 1) == "偏耗電")
        precondition(TripDigest.rating(150, km: 2.9, coverage: 1).hasPrefix("不評等"))
        precondition(TripDigest.rating(150, km: 10, coverage: 0.7).hasPrefix("不評等"))
        precondition(TripDigest.rating(nil, km: 10, coverage: 1).hasPrefix("不評等"))

        // Similar trips are compared separately, and only when there are enough of them.
        precondition(!single.contains("相近的"))
        let copies = (0..<3).map { _ in var copy = trip; copy.id = UUID(); return copy }
        precondition(TripDigest.text(for: trip, among: copies, calendar: calendar).contains("相近的 3 趟"))
        precondition(!TripDigest.isSimilar(store.trips[1], to: trip) && !TripDigest.isSimilar(empty, to: trip))

        // Request: key only in the header, nothing stored at Google.
        let request = try Gemini.request("摘要", model: Gemini.defaultModel, key: "SECRET")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        precondition(request.value(forHTTPHeaderField: "x-goog-api-key") == "SECRET")
        precondition(!request.url!.absoluteString.contains("SECRET"))
        precondition(!String(data: request.httpBody!, encoding: .utf8)!.contains("SECRET"))
        precondition(body["store"] as? Bool == false && body["input"] as? String == "摘要")

        // Replies.
        func reply(_ text: String, status: String = "completed") -> Data {
            try! JSONSerialization.data(withJSONObject: [
                "status": status,
                "steps": [["type": "thought"], ["type": "model_output", "content": [["type": "text", "text": text]]]],
                "usage": ["total_input_tokens": 700, "total_output_tokens": 200, "total_thought_tokens": 50],
            ] as [String: Any])
        }
        func failure(_ data: Data, _ status: Int = 200) -> Gemini.Failure? {
            do { _ = try Gemini.parse(data, status: status, model: Gemini.defaultModel); return nil } catch { return error as? Gemini.Failure }
        }
        let json = #"{"headline":"省電","status":"良好","findings":["a","b"],"tips":["c"],"caveat":""}"#
        let parsed = try Gemini.parse(reply(json), status: 200, model: Gemini.defaultModel, now: now)
        precondition(parsed.headline == "省電" && parsed.findings.count == 2 && parsed.outputTokens == 250)
        precondition(failure(reply("```json\n\(json)\n```")) == nil)
        precondition(failure(reply("不知道")) == .unreadable)
        precondition(failure(reply("")) == .blocked)
        precondition(failure(reply(json, status: "incomplete")) == .unfinished)
        precondition(failure(Data("<html>".utf8)) == .unreadable)
        // As really returned for a wrong key: an array, with HTTP 400.
        let wrongKey = Data(#"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key."}}]"#.utf8)
        precondition(failure(wrongKey, 400) == .badKey)
        precondition(failure(Data(#"{"error":{"message":"x"}}"#.utf8), 400) == .server(400, "x"))
        precondition(failure(Data(), 429) == .quota && failure(Data(), 503) == .busy)

        // Model list: key in the header only; text models kept, others and duplicates dropped.
        let listRequest = GeminiModels.request(key: "SECRET", pageToken: "p2")
        precondition(listRequest.value(forHTTPHeaderField: "x-goog-api-key") == "SECRET")
        precondition(!listRequest.url!.absoluteString.contains("SECRET") && listRequest.url!.absoluteString.contains("pageToken=p2"))
        let page = Data(#"""
        {"models":[
          {"name":"models/gemini-3.5-flash-lite","displayName":"Gemini 3.5 Flash-Lite","inputTokenLimit":1048576,"supportedGenerationMethods":["generateContent","countTokens"]},
          {"name":"models/gemini-4-neon","displayName":"Gemini 4 Neon","supportedGenerationMethods":["generateContent"]},
          {"name":"models/gemini-3.10-flash","supportedGenerationMethods":["generateContent"]},
          {"name":"models/gemini-embedding-001","supportedGenerationMethods":["embedContent"]},
          {"name":"models/gemini-3-pro-image-preview","supportedGenerationMethods":["generateContent"]},
          {"name":"models/gemini-2.5-flash-preview-tts","supportedGenerationMethods":["generateContent"]},
          {"name":"models/gemini-x-count","supportedGenerationMethods":["countTokens"]},
          {"name":"models/gemma-4-27b-it","supportedGenerationMethods":["generateContent"]},
          {"name":"models/gemini-3.8-flash","displayName":"Gemini 3.8 Flash"},
          {"name":"models/gemini-3.8-flash","displayName":"Gemini 3.8 Flash"}
        ],"nextPageToken":"next"}
        """#.utf8)
        let listed = try GeminiModels.parse(page, status: 200)
        precondition(listed.next == "next")
        let ids = GeminiModels.tidy(listed.models).map(\.id)
        precondition(ids == ["gemini-4-neon", "gemini-3.10-flash", "gemini-3.8-flash", "gemini-3.5-flash-lite"], "\(ids)")
        precondition(listed.models.first { $0.id == "gemini-3.10-flash" }?.name == "gemini-3.10-flash")
        let emptyPage = try GeminiModels.parse(Data(#"{"models":[]}"#.utf8), status: 200)
        precondition(emptyPage.models.isEmpty && emptyPage.next == nil)
        do { _ = try GeminiModels.parse(wrongKey, status: 400); preconditionFailure() } catch { precondition(error as? Gemini.Failure == .badKey) }
        // Saved list: built-in until fetched; a choice that left the list stays visible.
        precondition(GeminiModels.decode(Data()) == GeminiModel.builtIn)
        precondition(GeminiModel.builtIn.contains { $0.id == Gemini.defaultModel })
        let saved = GeminiModels.tidy(listed.models)
        precondition(GeminiModels.decode(GeminiModels.encode(saved)) == saved)
        precondition(GeminiModels.choices(saved, selected: "gemini-4-neon") == saved)
        precondition(GeminiModels.choices(saved, selected: "gemini-old").last?.id == "gemini-old")

        precondition(GeminiKey.cleaned("  AIzaSyExample-0123456789\n") == "AIzaSyExample-0123456789")
        precondition(GeminiKey.cleaned("short") == nil && GeminiKey.cleaned("有中文的金鑰有中文的金鑰有中文的金鑰有中文") == nil)

        // Answers stay with the trip and go when it is deleted.
        store.attach(parsed, to: trip.id)
        precondition(store.trips[0].analysis == parsed)
        store.setOverview(parsed, days: 7)
        store.clear()
        precondition(store.trips.isEmpty && store.overview == nil)
        print("PASS: digest, privacy, request, replies, errors, model list, key clean-up, storage")
    }
}
