import Foundation
import Security

/// One request to the Gemini Interactions API. Called only after the owner has seen the text and
/// tapped send. `store: false` asks Google not to keep the interaction for later retrieval.
enum Gemini {
    enum Model: String, CaseIterable {
        case lite = "gemini-3.5-flash-lite"
        case flash = "gemini-3.8-flash"
        static let storageKey = "geminiModel"
        var label: String { self == .lite ? "省錢" : "較仔細" }
    }

    enum Failure: LocalizedError, Equatable {
        case badKey, quota, busy, offline, timeout, blocked, unfinished, unreadable, server(Int, String)

        var errorDescription: String? {
            switch self {
            case .badKey: return "Gemini 不接受這把金鑰。請到設定檢查或重新輸入。"
            case .quota: return "已達 Gemini 用量上限。請稍後再試，或到 Google AI Studio 查看額度。"
            case .busy: return "Gemini 目前忙碌，請稍後再試。"
            case .offline: return "沒有網路連線。"
            case .timeout: return "等候 Gemini 回覆逾時，請再試一次。"
            case .blocked: return "Gemini 沒有回答這次的內容。"
            case .unfinished: return "Gemini 的回答沒有寫完，請再試一次。"
            case .unreadable: return "看不懂 Gemini 的回覆，請再試一次。"
            case .server(let code, let message):
                return "Gemini 回報錯誤（\(code)）" + (message.isEmpty ? "。" : "：\(message)")
            }
        }
    }

    static let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!

    // Official figure: Taiwan Energy Administration, May 2025, facelift Model Y RWD, WLTC 7.4 km/kWh.
    // Range ÷ efficiency is more than the battery holds, so it most likely includes charging losses.
    static let instruction = """
    你是電動車能耗分析助理，替一位台灣的 Tesla Model Y RWD（後輪驅動）車主解讀行車摘要。使用台灣繁體中文，語氣平實、具體。

    參考基準：
    - App 分級（自訂，非官方）：平均能耗低於 130 Wh/km 為省電，130 到 170 為一般，高於 170 為偏耗電。
    - 台灣能源署公告同款 RWD 的能效為 7.4 km/度（WLTC 實驗室測試），約 135 Wh/km，很可能含充電損耗。摘要只算行駛時電池的用電，兩者不能直接相比：低於 135 不代表比官方省電，高於它也不代表車輛異常。

    判斷順序：
    1. 先看「App 分級」，status 照抄它的分級（不評等就填不評等），不要自己改判。
    2. 有「相近」行程時優先和它們比較；沒有才和其他行程比，並說明路況可能不同。比較的行程少於 3 趟時，不下趨勢結論。
    3. 最後才提官方數字，而且只當背景參考。沒有幫助就不要提。

    可能影響能耗的因素（摘要有對應數字才可引用）：
    - 車速：高速時風阻使能耗明顯上升。頻繁走走停停也會增加。
    - 空調：看車內外溫差、空調開啟比例與設定溫度。摘要沒有空調耗電量，只能推測，不可寫出空調用了多少電。
    - 短程：剛上車時要調節車內溫度，分攤到很短的里程，能耗本來就偏高，不要歸咎於駕駛習慣。
    - 低溫：電池與暖氣會增加耗電。

    規則：
    - 只根據提供的數字，引用時照抄，不自行推算新的總計，也不編造路況、坡度、天氣或車況。
    - 推測原因時要說明是推測。資料不足或寫「沒有紀錄」就直說。
    - 電量是整數 %，功率是整數 kW，且只有 App 連線時才有紀錄；不要據此判斷電池健康或故障。
    - 「有功率紀錄的時間」偏低時，耗電會被低估，要提醒。
    - 建議要安全可行：不建議跟車過近、超速、低於車流速度，或關閉必要的空調除霧。
    - findings 給 2 到 4 點，tips 給 1 到 3 點，每點不超過 60 字。
    """

    private static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "headline": ["type": "string", "description": "一句話結論，30 字以內"],
            "status": ["type": "string", "enum": ["省電", "一般", "偏耗電", "不評等"], "description": "照抄 App 分級"],
            "findings": ["type": "array", "items": ["type": "string"], "description": "重點發現，附上數字"],
            "tips": ["type": "array", "items": ["type": "string"], "description": "下次可以試的做法"],
            "caveat": ["type": "string", "description": "資料限制；沒有就留空字串"],
        ],
        "required": ["headline", "status", "findings", "tips", "caveat"],
    ]

    static func request(_ text: String, model: Model, key: String, endpoint: URL = endpoint) throws -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // In a header, never in the URL, so it does not end up in logs.
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model.rawValue,
            "system_instruction": instruction,
            "input": text,
            "response_format": ["type": "text", "mime_type": "application/json", "schema": schema],
            // The limit includes the model's own thinking.
            "generation_config": ["thinking_level": "low", "max_output_tokens": 4096],
            "store": false,
        ] as [String: Any])
        return request
    }

    static func analyse(_ text: String, model: Model, key: String, endpoint: URL = endpoint) async throws -> TripAnalysis {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: try request(text, model: model, key: key, endpoint: endpoint))
            return try parse(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, model: model)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw Failure.timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                 .dataNotAllowed, .internationalRoamingOff: throw Failure.offline
            default: throw Failure.server(error.errorCode, "")
            }
        }
    }

    // MARK: Reading the reply

    private struct Reply: Decodable {
        struct Step: Decodable {
            struct Content: Decodable { var type: String?, text: String? }
            var type: String?, content: [Content]?
        }
        struct Usage: Decodable {
            var total_input_tokens: Int?, total_output_tokens: Int?, total_thought_tokens: Int?
        }
        var status: String?, steps: [Step]?, usage: Usage?
    }

    private struct Answer: Decodable {
        var headline: String, status: String, findings: [String], tips: [String], caveat: String?
    }

    static func parse(_ data: Data, status: Int, model: Model, now: Date = Date()) throws -> TripAnalysis {
        guard (200..<300).contains(status) else { throw failure(data, status: status) }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw Failure.unreadable }
        if reply.status == "incomplete" { throw Failure.unfinished }
        let text = (reply.steps ?? []).filter { $0.type == "model_output" }
            .flatMap { $0.content ?? [] }.filter { $0.type == "text" }.compactMap(\.text).joined()
        guard !text.isEmpty else { throw Failure.blocked }
        // Tolerates a code fence or a stray sentence around the object.
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
              let answer = try? JSONDecoder().decode(Answer.self, from: Data(text[open...close].utf8)),
              !answer.headline.isEmpty
        else { throw Failure.unreadable }
        return TripAnalysis(date: now, model: model.rawValue, headline: answer.headline, status: answer.status,
                            findings: answer.findings, tips: answer.tips, caveat: answer.caveat ?? "",
                            inputTokens: reply.usage?.total_input_tokens,
                            outputTokens: reply.usage.map { ($0.total_output_tokens ?? 0) + ($0.total_thought_tokens ?? 0) })
    }

    private static func failure(_ data: Data, status: Int) -> Failure {
        // The service wraps errors in an array, unlike its documentation; accept both.
        let json = try? JSONSerialization.jsonObject(with: data)
        let body = json as? [String: Any] ?? (json as? [[String: Any]])?.first
        let error = body?["error"] as? [String: Any]
        let message = error?["message"] as? String ?? ""
        switch status {
        case 401, 403: return .badKey
        case 400 where message.localizedCaseInsensitiveContains("api key"): return .badKey
        case 429: return .quota
        case 500, 502, 503, 504: return .busy
        default: return .server(status, String(message.prefix(160)))
        }
    }
}

/// The owner's own Gemini key, in this phone's keychain only (not synced, not in backups to other devices).
enum GeminiKey {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.modelydash.gemini",
        kSecAttrAccount as String: "api-key",
        kSecAttrSynchronizable as String: false,
    ]

    static func load() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Replaces the stored key; returns false when the keychain refused.
    static func save(_ key: String) -> Bool {
        delete()
        var query = item
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(item as CFDictionary) }

    /// Pasted keys often carry spaces or line breaks; nil when it cannot be a key.
    static func cleaned(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (20...400).contains(key.count), key.unicodeScalars.allSatisfy({ (33...126).contains($0.value) })
        else { return nil }
        return key
    }
}
