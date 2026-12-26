// Settings → AI Routing: run each AI feature on Vertex AI Gemini or on the designer's own OpenAI-compatible endpoint
// (LiteLLM on a Mac Studio, say). The choice is users/{uid}/preferences/aiRouting in Firestore, the same document the
// web and Windows apps write (packages/studio src/cloud/aiRoutingModel.ts) and every AI Cloud Function reads
// (apps/web/functions/src/aiRoutingPrefs.ts); firestore.rules checks its shape. The endpoint's address and key live
// only on the server (Secret Manager), set and read through the aiLocalConfigStatus, setAiLocalConfig,
// clearAiLocalConfig and testAiRouting functions; the key is sent once and never read back or kept on this Mac.

import Foundation

public enum AIRoute: String, CaseIterable, Sendable {
    case gemini, local
}

public enum AIReasoningEffort: String, CaseIterable, Identifiable, Sendable {
    case low, medium, high
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .low: "Low (fastest)"
        case .medium: "Medium"
        case .high: "High (slowest)"
        }
    }
}

public enum AIFeature: String, CaseIterable, Identifiable, Sendable {
    case designGenerate, summarizeNotes, leadRead, leadDraft, leadReplyDraft

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .designGenerate: "Design & Proposals"
        case .summarizeNotes: "Field Note Summaries"
        case .leadRead: "Website Lead Reading"
        case .leadDraft: "Lead Concept Drafts"
        case .leadReplyDraft: "Homeowner Reply Drafts"
        }
    }

    public var description: String {
        switch self {
        case .designGenerate: "AI proposal options and Edit design with AI, on the web, Windows and Mac."
        case .summarizeNotes: "Site note and recording summaries in the iPhone and Android Field app."
        case .leadRead: "Reading new estimate requests from your website and the homeowner’s photos."
        case .leadDraft: "Three concept options with cost ranges for each new lead, and Draft again."
        case .leadReplyDraft: "A first reply to the homeowner for you to edit and send yourself."
        }
    }

    var defaultLocalModel: String {
        switch self {
        case .designGenerate, .leadDraft: "big"
        case .summarizeNotes, .leadRead, .leadReplyDraft: "fast"
        }
    }

    /// The longest this feature waits on the local endpoint, so a Gemini fallback still fits in its function.
    var localTimeoutCapMs: Int {
        switch self {
        case .designGenerate: 120_000
        case .leadDraft: 90_000
        case .summarizeNotes, .leadRead, .leadReplyDraft: 60_000
        }
    }

    var isShortJob: Bool { self == .summarizeNotes || self == .leadRead || self == .leadReplyDraft }
}

public struct AIFeatureRoute: Equatable, Sendable {
    public var route: AIRoute
    /// "auto" (the app's own choice) or one of CloudAIRoutingPreferences.geminiModels.
    public var geminiModel: String
    public var localModel: String

    public init(route: AIRoute, geminiModel: String, localModel: String) {
        self.route = route
        self.geminiModel = geminiModel
        self.localModel = localModel
    }
}

public struct AIRoutingPreferences: Equatable, Sendable {
    public static let schemaVersion = 1

    public var fallbackToGemini: Bool
    public var localTimeoutMs: Int
    public var localReasoningEffort: AIReasoningEffort
    public var features: [AIFeature: AIFeatureRoute]
    /// Milliseconds; each save must be newer than the stored one (firestore.rules).
    public var modified: Double

    /// Nothing saved: every feature on Gemini with its production model, fallback on, low effort, 45 seconds.
    public static var defaults: AIRoutingPreferences {
        AIRoutingPreferences(
            fallbackToGemini: true,
            localTimeoutMs: CloudAIRoutingPreferences.defaultTimeoutMs,
            localReasoningEffort: .low,
            features: Dictionary(uniqueKeysWithValues: AIFeature.allCases.map {
                ($0, AIFeatureRoute(route: .gemini, geminiModel: CloudAIRoutingPreferences.geminiAuto, localModel: $0.defaultLocalModel))
            }),
            modified: 0
        )
    }

    public init(fallbackToGemini: Bool, localTimeoutMs: Int, localReasoningEffort: AIReasoningEffort, features: [AIFeature: AIFeatureRoute], modified: Double) {
        self.fallbackToGemini = fallbackToGemini
        self.localTimeoutMs = localTimeoutMs
        self.localReasoningEffort = localReasoningEffort
        self.features = features
        self.modified = modified
    }

    public func route(_ feature: AIFeature) -> AIFeatureRoute {
        features[feature] ?? AIRoutingPreferences.defaults.features[feature]!
    }

    /// A copy with one feature's row changed.
    public func with(_ feature: AIFeature, route: AIRoute? = nil, geminiModel: String? = nil, localModel: String? = nil) -> AIRoutingPreferences {
        var copy = self
        var row = self.route(feature)
        if let route { row.route = route }
        if let geminiModel { row.geminiModel = geminiModel }
        if let localModel { row.localModel = localModel }
        copy.features[feature] = row
        return copy
    }

    /// Whatever is stored, as a complete preference; a missing or bad field falls back to its default on its own.
    public static func parse(_ fields: [String: JSONValue]?) -> AIRoutingPreferences {
        var out = AIRoutingPreferences.defaults
        guard let fields else { return out }
        if let b = fields["fallbackToGemini"]?.boolValue { out.fallbackToGemini = b }
        if let t = fields["localTimeoutMs"]?.doubleValue { out.localTimeoutMs = CloudAIRoutingPreferences.clampTimeout(t) }
        if let e = fields["localReasoningEffort"]?.stringValue.flatMap(AIReasoningEffort.init(rawValue:)) { out.localReasoningEffort = e }
        if let m = fields["modified"]?.doubleValue, m.isFinite, m >= 0 { out.modified = m }
        if case .object(let rows)? = fields["features"] {
            for feature in AIFeature.allCases {
                guard case .object(let row)? = rows[feature.rawValue] else { continue }
                var r = out.route(feature)
                if let route = row["route"]?.stringValue.flatMap(AIRoute.init(rawValue:)) { r.route = route }
                if let g = row["geminiModel"]?.stringValue, CloudAIRoutingPreferences.isAllowedGeminiModel(g) { r.geminiModel = g }
                if let l = row["localModel"]?.stringValue, CloudAIRoutingPreferences.isValidLocalModel(l) { r.localModel = l }
                out.features[feature] = r
            }
        }
        return out
    }

    /// The fields a write sends: exactly what the rules allow, with a newer `modified` than the stored one.
    public func firestoreFields(previousModified: Double, now: Date = Date()) -> [String: Any] {
        let clean = AIRoutingPreferences.parse(AIRoutingPreferences.fieldsAsJSON(self))
        var rows: [String: Any] = [:]
        for feature in AIFeature.allCases {
            let r = clean.route(feature)
            rows[feature.rawValue] = ["route": r.route.rawValue, "geminiModel": r.geminiModel, "localModel": r.localModel]
        }
        let ms = max((now.timeIntervalSince1970 * 1000).rounded(), previousModified.rounded() + 1)
        return [
            "schemaVersion": AIRoutingPreferences.schemaVersion,
            "fallbackToGemini": clean.fallbackToGemini,
            "localTimeoutMs": clean.localTimeoutMs,
            "localReasoningEffort": clean.localReasoningEffort.rawValue,
            "features": rows,
            "modified": ms,
        ]
    }

    /// This preference as stored JSON values (so firestoreFields runs it through the same checks as a read).
    static func fieldsAsJSON(_ p: AIRoutingPreferences) -> [String: JSONValue] {
        var rows: [String: JSONValue] = [:]
        for feature in AIFeature.allCases {
            let r = p.route(feature)
            rows[feature.rawValue] = .object(["route": .string(r.route.rawValue), "geminiModel": .string(r.geminiModel), "localModel": .string(r.localModel)])
        }
        return [
            "fallbackToGemini": .bool(p.fallbackToGemini),
            "localTimeoutMs": .number(Double(p.localTimeoutMs)),
            "localReasoningEffort": .string(p.localReasoningEffort.rawValue),
            "features": .object(rows),
            "modified": .number(p.modified),
        ]
    }
}

public enum CloudAIRoutingPreferences {
    /// Settings → AI Routing (local endpoint, Local vs Gemini) is limited to this account.
    public static let settingsEmail = "brett.carrick@gmail.com"

    /// Case-insensitive match for the account that may see and change Local vs Gemini routing.
    public static func canConfigure(email: String?) -> Bool {
        (email ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == settingsEmail
    }

    /// The Gemini models the functions allow (DESIGN_MODELS in apps/web/functions/src/model.ts).
    public static let geminiModels = ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-3.8-flash"]
    public static let geminiAuto = "auto"
    /// Offered before Test & Refresh Models has read the endpoint's own list.
    public static let localModelPresets = ["big", "muse-glimmer-1.5", "qwen3.8-27b", "fast"]
    public static let localTimeoutChoices = [15_000, 25_000, 45_000, 60_000, 90_000, 120_000]
    public static let defaultTimeoutMs = 45_000
    public static let minTimeoutMs = 5_000
    public static let maxTimeoutMs = 120_000

    public static func geminiModelLabel(_ model: String) -> String {
        switch model {
        case geminiAuto: "Automatic (recommended)"
        case "gemini-3.1-flash-lite": "Gemini 3.1 Flash-Lite"
        case "gemini-3.5-flash-lite": "Gemini 3.5 Flash-Lite"
        case "gemini-3.8-flash": "Gemini 3.8 Flash"
        default: model
        }
    }

    public static func path(uid: String) -> String {
        "users/\(uid)/preferences/aiRouting"
    }

    static func isAllowedGeminiModel(_ model: String) -> Bool {
        model == geminiAuto || geminiModels.contains(model)
    }

    /// Model names the rules accept: a letter or digit, then letters, digits and . _ : / @ + -, 200 at most.
    public static func isValidLocalModel(_ model: String) -> Bool {
        guard (1...200).contains(model.count), let first = model.first, first.isASCII, first.isLetter || first.isNumber else { return false }
        return model.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._:/@+-".contains($0)) }
    }

    static func clampTimeout(_ value: Double) -> Int {
        guard value.isFinite else { return defaultTimeoutMs }
        return min(maxTimeoutMs, max(minTimeoutMs, Int(value.rounded())))
    }

    /// How long a feature waits on the local endpoint (the functions' localTimeoutFor): proposals the full setting,
    /// lead concepts up to 90 s, and summaries, lead reading and replies 25/45 of it.
    public static func localTimeout(for feature: AIFeature, timeoutMs: Int) -> Int {
        let base = feature.isShortJob ? Int((Double(timeoutMs) * 25 / 45).rounded()) : timeoutMs
        return max(minTimeoutMs, min(base, feature.localTimeoutCapMs))
    }

    /// The model choices for a local row: the endpoint's own list when known, else the presets, always with the pick.
    public static func localModelChoices(discovered: [String], current: String) -> [String] {
        let base = discovered.isEmpty ? localModelPresets : discovered
        return base.contains(current) ? base : [current] + base
    }

    public static func read(uid: String, idToken: String, http: CloudHTTP) async throws -> AIRoutingPreferences {
        guard FieldVisits.isSafeSegment(uid) else { throw CloudError.interrupted }
        return AIRoutingPreferences.parse(try await FirestoreREST.getDocument(path(uid: uid), idToken: idToken, http: http))
    }

    /// Saves the whole preference after reading the stored `modified`; returns what was written.
    @discardableResult
    public static func write(_ preferences: AIRoutingPreferences, uid: String, idToken: String, http: CloudHTTP, now: Date = Date()) async throws -> AIRoutingPreferences {
        guard FieldVisits.isSafeSegment(uid) else { throw CloudError.interrupted }
        let current = try await FirestoreREST.getDocument(path(uid: uid), idToken: idToken, http: http)
        let previous = max(preferences.modified, current?["modified"]?.doubleValue ?? 0)
        let fields = preferences.firestoreFields(previousModified: previous, now: now)
        try await CloudProjects.commit([CloudProjects.update(path(uid: uid), fields)], idToken: idToken, http: http)
        var saved = AIRoutingPreferences.parse(AIRoutingPreferences.fieldsAsJSON(preferences))
        saved.modified = fields["modified"] as? Double ?? previous + 1
        return saved
    }
}

// MARK: - The local endpoint (server side)

public struct AILocalEndpointStatus: Equatable, Sendable {
    public var configured: Bool
    public var baseUrl: String?
    public var keySet: Bool
    /// The key's last 4 characters; the key itself never leaves the server.
    public var last4: String?

    public static let none = AILocalEndpointStatus(configured: false, baseUrl: nil, keySet: false, last4: nil)

    public init(configured: Bool, baseUrl: String?, keySet: Bool, last4: String?) {
        self.configured = configured
        self.baseUrl = baseUrl
        self.keySet = keySet
        self.last4 = last4
    }

    static func parse(_ json: [String: Any]) -> AILocalEndpointStatus {
        AILocalEndpointStatus(
            configured: json["configured"] as? Bool ?? false,
            baseUrl: json["baseUrl"] as? String,
            keySet: json["keySet"] as? Bool ?? false,
            last4: json["last4"] as? String
        )
    }
}

public struct AIRoutingTestResult: Equatable, Sendable {
    public struct Answer: Equatable, Sendable {
        public var ok: Bool
        public var model: String
        public var latencyMs: Double
        public var jsonOk: Bool?
        public var error: String?
    }

    public var localConfigured: Bool
    public var models: [String]
    public var modelsLatencyMs: Double?
    public var modelsError: String?
    public var localError: String?
    public var local: Answer?
    public var gemini: Answer?

    static func answer(_ raw: Any?) -> Answer? {
        guard let d = raw as? [String: Any] else { return nil }
        return Answer(
            ok: d["ok"] as? Bool ?? false,
            model: d["model"] as? String ?? "",
            latencyMs: (d["latencyMs"] as? NSNumber)?.doubleValue ?? 0,
            jsonOk: d["jsonOk"] as? Bool,
            error: d["error"] as? String
        )
    }

    static func parse(_ json: [String: Any]) -> AIRoutingTestResult {
        let local = json["local"] as? [String: Any] ?? [:]
        return AIRoutingTestResult(
            localConfigured: local["configured"] as? Bool ?? false,
            models: (local["models"] as? [Any] ?? []).compactMap { $0 as? String },
            modelsLatencyMs: (local["modelsLatencyMs"] as? NSNumber)?.doubleValue,
            modelsError: local["modelsError"] as? String,
            localError: local["error"] as? String,
            local: answer(local["chat"]),
            gemini: answer(json["gemini"])
        )
    }

    /// "640 ms" or "1.8 s".
    public static func formatMs(_ ms: Double?) -> String {
        guard let ms, ms.isFinite else { return "–" }
        if ms < 1000 { return "\(Int(ms.rounded())) ms" }
        return ms < 10_000 ? String(format: "%.1f s", ms / 1000) : "\(Int((ms / 1000).rounded())) s"
    }
}

public enum AILocalEndpoint {
    /// Shown when the person has no Secret Manager slot yet (details.code ai-local-slot-missing).
    public static let slotMissingMessage =
        "Your account has no slot for a local AI endpoint yet. Ask the Landscape Logics owner to set one up for you."

    static func endpoint(_ name: String) -> URL {
        URL(string: "https://us-central1-\(CloudConfig.projectID).cloudfunctions.net/\(name)")!
    }

    /// One callable: {"data": …} → {"result": …}, or {"error": {"message", "details": {"code"}}}.
    static func call(_ name: String, data: [String: Any], timeout: TimeInterval = 30, idToken: String, appCheckToken: String?, http: CloudHTTP) async throws -> [String: Any] {
        var request = URLRequest(url: endpoint(name))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        AppCheck.apply(appCheckToken, to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["data": data])
        let body: Data
        let response: HTTPURLResponse
        do {
            (body, response) = try await http.send(request)
        } catch let error as CloudError {
            throw error
        } catch {
            throw CloudError.network("Couldn’t reach Landscape Logics. Check your connection and try again.")
        }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            let error = json["error"] as? [String: Any]
            let code = (error?["details"] as? [String: Any])?["code"] as? String
            if code == "ai-local-slot-missing" { throw CloudError.server(response.statusCode, slotMissingMessage) }
            if code == "APP_CHECK_TRACKING_UNAVAILABLE" { throw CloudError.server(response.statusCode, MapsKey.tryAgainMessage) }
            let message = error?["message"] as? String
            throw CloudError.server(response.statusCode, message.map(AppCheck.explain) ?? "Landscape Logics couldn’t do that just now (HTTP \(response.statusCode)).")
        }
        return json["result"] as? [String: Any] ?? [:]
    }

    public static func status(idToken: String, appCheckToken: String?, http: CloudHTTP) async throws -> AILocalEndpointStatus {
        AILocalEndpointStatus.parse(try await call("aiLocalConfigStatus", data: [:], idToken: idToken, appCheckToken: appCheckToken, http: http))
    }

    /// Saves the address and, when apiKey is given, the key ("" removes it). Leave apiKey nil to keep the saved key.
    public static func save(baseUrl: String, apiKey: String?, idToken: String, appCheckToken: String?, http: CloudHTTP) async throws -> AILocalEndpointStatus {
        var data: [String: Any] = ["baseUrl": baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let apiKey { data["apiKey"] = apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }
        return AILocalEndpointStatus.parse(try await call("setAiLocalConfig", data: data, idToken: idToken, appCheckToken: appCheckToken, http: http))
    }

    public static func clear(idToken: String, appCheckToken: String?, http: CloudHTTP) async throws -> AILocalEndpointStatus {
        AILocalEndpointStatus.parse(try await call("clearAiLocalConfig", data: [:], idToken: idToken, appCheckToken: appCheckToken, http: http))
    }

    /// Reaches the endpoint, lists its models and times a tiny answer from it and from Gemini. Nothing is saved.
    public static func test(model: String? = nil, idToken: String, appCheckToken: String?, http: CloudHTTP) async throws -> AIRoutingTestResult {
        var data: [String: Any] = ["compare": true]
        if let model { data["model"] = model }
        return AIRoutingTestResult.parse(try await call("testAiRouting", data: data, timeout: 130, idToken: idToken, appCheckToken: appCheckToken, http: http))
    }

    /// A quick check of an address before it goes to the server (which checks it properly, DNS included), or nil.
    public static func addressProblem(_ input: String) -> String? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "Enter your endpoint’s address, like https://llm.example.com/v1." }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else {
            return "That doesn’t look like a web address."
        }
        guard scheme == "https" else { return "Use an https:// address. A home server needs a public HTTPS address, such as a tunnel." }
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || host.hasSuffix(".internal") || (!host.contains(".") && !host.contains(":")) {
            return "That address only works inside your own network. Use a public HTTPS address, such as a tunnel."
        }
        let privatePrefixes = ["10.", "127.", "192.168.", "169.254.", "0."] + (16...31).map { "172.\($0)." }
        if privatePrefixes.contains(where: { host.hasPrefix($0) }) || host == "::1" {
            return "That’s a private network address. Use a public HTTPS address, such as a tunnel."
        }
        if url.user != nil || url.password != nil || url.query != nil || url.fragment != nil {
            return "Leave the key, and anything after ? or #, out of the address."
        }
        return nil
    }
}
