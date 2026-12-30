import Foundation
import Security

/// One request to the Gemini Interactions API. Called only after the owner has seen the text and
/// tapped send. `store: false` asks Google not to keep the interaction for later retrieval.
enum Gemini {
    /// UserDefaults key of the chosen model ID. Earlier versions stored the same IDs here.
    static let modelKey = "geminiModel"
    /// Used until the owner picks another one.
    static let defaultModel = "gemini-3.5-flash-lite"

    /// The answer arrives in one piece, so nothing is received until it is finished. A busy model can
    /// take minutes.
    static let answerTimeout: TimeInterval = 180

    enum Failure: LocalizedError, Equatable {
        case badKey, quota, busy, offline, timeout, blocked, unfinished, unreadable, server(Int, String)

        var errorDescription: String? {
            switch self {
            case .badKey: return "Gemini 不接受這把金鑰。請到設定檢查或重新輸入。"
            case .quota: return "已達 Gemini 用量上限。請稍後再試，或到 Google AI Studio 查看額度。"
            case .busy: return "Gemini 目前忙碌。請稍後再試，或換一個模型。"
            case .offline: return "沒有網路連線。"
            case .timeout: return "等候 Gemini 回覆逾時，可能是這個模型目前很忙。請稍後再試，或換一個模型。"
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

    static func request(_ text: String, model: String, key: String, endpoint: URL = endpoint) throws -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: answerTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // In a header, never in the URL, so it does not end up in logs.
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "system_instruction": instruction,
            "input": text,
            "response_format": ["type": "text", "mime_type": "application/json", "schema": schema],
            // The limit includes the model's own thinking.
            "generation_config": ["thinking_level": "low", "max_output_tokens": 4096],
            "store": false,
        ] as [String: Any])
        return request
    }

    static func analyse(_ text: String, model: String, key: String, endpoint: URL = endpoint) async throws -> TripAnalysis {
        let (data, status) = try await send(try request(text, model: model, key: key, endpoint: endpoint))
        return try parse(data, status: status, model: model)
    }

    /// One call without caches or cookies; network errors become `Failure`s.
    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = request.timeoutInterval
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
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

    static func parse(_ data: Data, status: Int, model: String, now: Date = Date()) throws -> TripAnalysis {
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
        return TripAnalysis(date: now, model: model, headline: answer.headline, status: answer.status,
                            findings: answer.findings, tips: answer.tips, caveat: answer.caveat ?? "",
                            inputTokens: reply.usage?.total_input_tokens,
                            outputTokens: reply.usage.map { ($0.total_output_tokens ?? 0) + ($0.total_thought_tokens ?? 0) })
    }

    static func failure(_ data: Data, status: Int) -> Failure {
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

/// The models the owner can choose from. Fetched from Google only when the owner taps refresh,
/// then kept on this phone; until then, two built-in ones.
struct GeminiModel: Codable, Equatable, Identifiable {
    /// What requests send, e.g. "gemini-3.5-flash-lite".
    var id: String
    var name: String
    var inputLimit: Int?
    var outputLimit: Int?

    static let builtIn = [
        GeminiModel(id: Gemini.defaultModel, name: "Gemini 3.5 Flash-Lite（省錢）"),
        GeminiModel(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash（較仔細）"),
    ]
}

enum GeminiModels {
    static let listKey = "geminiModelList"
    static let dateKey = "geminiModelListDate"
    static let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!

    /// The saved list, or the built-in one when nothing was fetched yet (or it cannot be read).
    static func decode(_ data: Data) -> [GeminiModel] {
        guard let list = try? JSONDecoder().decode([GeminiModel].self, from: data), !list.isEmpty else { return GeminiModel.builtIn }
        return list
    }

    static func encode(_ list: [GeminiModel]) -> Data { (try? JSONEncoder().encode(list)) ?? Data() }

    /// What the picker offers: the list, plus the current choice when it is no longer on it,
    /// so the picker never shows a blank and the owner can see what to replace.
    static func choices(_ list: [GeminiModel], selected: String) -> [GeminiModel] {
        list.contains { $0.id == selected } ? list : list + [GeminiModel(id: selected, name: selected)]
    }

    static func request(key: String, pageToken: String? = nil, endpoint: URL = endpoint) -> URLRequest {
        var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "pageSize", value: "1000")]
        if let pageToken { parts.queryItems!.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        var request = URLRequest(url: parts.url!, timeoutInterval: 30)
        // In a header, never in the URL, so it does not end up in logs.
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    private struct Page: Decodable {
        struct Entry: Decodable {
            var name: String
            var displayName: String?
            var inputTokenLimit: Int?
            var outputTokenLimit: Int?
            var supportedGenerationMethods: [String]?
            var supportedActions: [String]?
        }
        var models: [Entry]?
        var nextPageToken: String?
    }

    /// Words in IDs of models that do not write text answers (images, speech, embeddings, live audio…).
    static let skipped = ["embedding", "image", "tts", "audio", "live", "transcribe", "computer-use",
                          "robotics", "omni", "genie", "lyria", "veo", "imagen", "aqa"]

    /// One page: Gemini text models only, newest names first.
    static func parse(_ data: Data, status: Int) throws -> (models: [GeminiModel], next: String?) {
        guard (200..<300).contains(status) else { throw Gemini.failure(data, status: status) }
        guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw Gemini.Failure.unreadable }
        let models: [GeminiModel] = (page.models ?? []).compactMap { entry in
            let id = entry.name.hasPrefix("models/") ? String(entry.name.dropFirst(7)) : entry.name
            guard id.hasPrefix("gemini-"), !skipped.contains(where: { id.contains($0) }) else { return nil }
            let actions = (entry.supportedGenerationMethods ?? []) + (entry.supportedActions ?? [])
            // Leave it in when Google does not say; drop it only when it says it cannot write.
            if entry.supportedGenerationMethods != nil || entry.supportedActions != nil,
               !actions.contains("generateContent") { return nil }
            let name = entry.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? id
            return GeminiModel(id: id, name: name, inputLimit: entry.inputTokenLimit, outputLimit: entry.outputTokenLimit)
        }
        return (models, page.nextPageToken.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Sorted so newer versions come first; the same ID appears once.
    static func tidy(_ models: [GeminiModel]) -> [GeminiModel] {
        var seen = Set<String>()
        return models.filter { seen.insert($0.id).inserted }
            .sorted { $0.id.compare($1.id, options: .numeric) == .orderedDescending }
    }

    /// Every page (a few at most); the key goes only in the header.
    static func fetch(key: String, endpoint: URL = endpoint) async throws -> [GeminiModel] {
        var models: [GeminiModel] = []
        var token: String?
        for _ in 0..<10 {
            let (data, status) = try await Gemini.send(request(key: key, pageToken: token, endpoint: endpoint))
            let page = try parse(data, status: status)
            models += page.models
            token = page.next
            if token == nil { break }
        }
        let list = tidy(models)
        guard !list.isEmpty else { throw Gemini.Failure.unreadable }
        return list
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
