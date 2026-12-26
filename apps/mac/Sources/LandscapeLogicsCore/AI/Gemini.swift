// Gemini through Landscape Logics' designGenerate Cloud Function (apps/web/functions), called over the callable
// protocol with the signed-in Firebase ID token, as the web Studio's src/ai/gemini.ts calls it. The function
// checks the sign-in and the access list, applies per-person limits and runs Gemini on Vertex AI, so no Gemini key
// or separate AI project is in the app.
//
//   POST https://us-central1-{project}.cloudfunctions.net/designGenerate   {"data": {model, systemInstruction, ...}}
//
// The model fallback follows the web app's withFallback() in src/ai/gemini.ts: a model whose daily pool is
// used up is remembered until it resets and the next one is tried; a brief rate limit is waited out once; a
// timeout moves on; billing errors stop everything. The function passes Gemini's own error text on.

import Foundation

public enum GeminiPart: Sendable {
    case text(String)
    case image(Data, mime: String)

    var json: [String: Any] {
        switch self {
        case .text(let t): ["text": t]
        case .image(let d, let mime): ["inlineData": ["mimeType": mime, "data": d.base64EncodedString()]]
        }
    }
}

public struct GeminiContent: Sendable {
    public var role: String
    public var parts: [GeminiPart]

    public init(role: String, parts: [GeminiPart]) {
        self.role = role
        self.parts = parts
    }

    var json: [String: Any] { ["role": role, "parts": parts.map(\.json)] }
}

/// A refused or failed request. `message` carries the HTTP status and Google's whole answer, which the shared rules
/// read (rate limits, retry delays, billing).
public struct GeminiError: LocalizedError, Sendable {
    public let message: String
    public let model: String
    public var errorDescription: String? { AIRules.explain(message, model: model) }
}

public struct GeminiStopped: Error, Sendable {}

public struct GeminiRequest: @unchecked Sendable {
    public var model: String
    public var system: String
    public var schema: Any
    public var contents: [GeminiContent]

    public init(model: String, system: String, schema: Any, contents: [GeminiContent]) {
        self.model = model
        self.system = system
        self.schema = schema
        self.contents = contents
    }
}

public enum Gemini {
    static var endpoint: URL { URL(string: "https://us-central1-\(CloudConfig.projectID).cloudfunctions.net/designGenerate")! }

    /// One design request through the designGenerate function; returns the reply's text (the JSON the schema asks for).
    /// idToken is the signed-in Firebase session's ID token (AccountStore.validSession()); appCheckToken is a one-time
    /// App Check token (AppCheck.limitedUseToken), sent when there is one.
    public static func generate(_ r: GeminiRequest, idToken: String, appCheckToken: String? = nil, http: CloudHTTP) async throws -> String {
        let data: [String: Any] = [
            "model": r.model,
            "systemInstruction": r.system,
            "responseSchema": r.schema,
            // Full Flash thinks long by default and can hit Google's ~3 min deadline; the function sets LOW for it.
            "thinking": r.model == AIRules.buildModel,
            "contents": r.contents.map(\.json),
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        AppCheck.apply(appCheckToken, to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["data": data])
        let body: Data, response: HTTPURLResponse
        do {
            (body, response) = try await http.send(request)
        } catch let e as URLError where e.code == .timedOut {
            throw GeminiError(message: "Timeout has expired (\(e.localizedDescription))", model: r.model)
        } catch {
            throw GeminiError(message: error.localizedDescription, model: r.model)
        }
        let raw = String(decoding: body, as: UTF8.self)
        guard (200..<300).contains(response.statusCode) else {
            let status = HTTPURLResponse.localizedString(forStatusCode: response.statusCode)
            throw GeminiError(message: "[\(response.statusCode) \(status)] \(raw.prefix(4000))", model: r.model)
        }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let text = ((json["result"] as? [String: Any])?["text"] as? String) ?? ""
        guard !text.isEmpty else { throw GeminiError(message: "Gemini returned no answer.", model: r.model) }
        return text
    }
}

/// Which models to try and which are used up for the day (kept across launches, like the web app's localStorage).
public final class GeminiModels: @unchecked Sendable {
    public static let shared = GeminiModels()

    private let defaults: UserDefaults
    private let now: () -> Date
    static let overrideKey = "groundwork.aiModel"
    static let exhaustedKey = "groundwork.aiExhausted"

    public init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    /// A per-Mac model override (defaults write … groundwork.aiModel), else the shared default.
    public var preferred: String {
        let o = defaults.string(forKey: Self.overrideKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return o.isEmpty ? AIRules.defaultModel : o
    }

    var hasOverride: Bool { !(defaults.string(forKey: Self.overrideKey)?.trimmingCharacters(in: .whitespaces).isEmpty ?? true) }

    /// model → when its pool resets, for models still used up.
    func exhaustedUntil() -> [String: Date] {
        let all = defaults.dictionary(forKey: Self.exhaustedKey) as? [String: Double] ?? [:]
        let t = now().timeIntervalSince1970
        return all.filter { $0.value > t }.mapValues { Date(timeIntervalSince1970: $0) }
    }

    func markExhausted(_ model: String, seconds: Double) {
        var all = exhaustedUntil().mapValues(\.timeIntervalSince1970)
        all[model] = now().timeIntervalSince1970 + seconds
        defaults.set(all, forKey: Self.exhaustedKey)
    }

    /// Models to try, preferred first (`prefer` unless overridden), skipping used-up ones.
    public func order(prefer: String? = nil) -> [String] {
        let first = prefer.flatMap { hasOverride ? nil : $0 } ?? preferred
        let all = [first] + AIRules.fallbackModels.filter { $0 != first }
        let out = exhaustedUntil()
        let ready = all.filter { out[$0] == nil }
        // Everything used up: try the one that resets first, so the error shows a real retry time.
        return ready.isEmpty ? Array(all.sorted { (out[$0] ?? .distantPast) < (out[$1] ?? .distantPast) }.prefix(1)) : ready
    }

    public enum SwitchReason: String, Sendable { case daily, busy, timeout }

    /// Runs `call` on the first model with quota left, moving on as the web app does. Returns the result and model.
    public func withFallback<T>(
        prefer: String? = nil,
        sleep: (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        onSwitch: (String, String, SwitchReason) -> Void = { _, _, _ in },
        onWait: (String, Int) -> Void = { _, _ in },
        _ call: (String) async throws -> T
    ) async throws -> (T, String) {
        var lastError: Error?
        var previous: String?
        var why = SwitchReason.busy
        for model in order(prefer: prefer) {
            if let previous { onSwitch(previous, model, why) }
            var attempt = 0
            while true {
                do {
                    return (try await call(model), model)
                } catch let e as GeminiError {
                    let msg = e.message
                    if AIRules.isBillingError(msg) { throw e }
                    if AIRules.isTimeout(msg) { lastError = e; why = .timeout; break }
                    guard AIRules.isRateLimit(msg) || AIRules.isUnavailable(msg) else { throw e }
                    lastError = e
                    if AIRules.isDailyQuota(msg) {
                        markExhausted(model, seconds: AIRules.retrySeconds(msg) ?? 6 * 3600)
                        why = .daily
                        break
                    }
                    let secs = AIRules.retrySeconds(msg)
                    if attempt == 0 && (secs == nil || secs! <= 30) {
                        let wait = Int(min(30, max(5, (secs ?? 10).rounded(.up))))
                        onWait(model, wait)
                        try await sleep(Double(wait))
                        attempt += 1
                        continue
                    }
                    markExhausted(model, seconds: max(120, min(secs ?? 0, 15 * 60)))
                    why = .busy
                    break
                }
            }
            previous = model
        }
        throw lastError ?? GeminiError(message: "No Gemini model is available.", model: preferred)
    }
}
