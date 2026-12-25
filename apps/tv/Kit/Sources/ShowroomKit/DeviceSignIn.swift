// Sign in on the TV without typing: Google's OAuth 2.0 device authorization grant. The TV shows a short code and a QR
// code; the person approves on their phone; Google then hands the TV an ID token, which becomes a Firebase session for
// the landscape-logics project (the same session the web and Mac apps hold).
//
// The grant only works with an OAuth client of type "TVs and Limited Input devices". Its id and secret are added to
// Info.plist when the app is built (Config/Secrets.xcconfig, not committed).

import Foundation
import GroundworkCore

public struct DeviceClient: Equatable, Sendable {
    public var id: String
    public var secret: String
    public init(id: String, secret: String) { self.id = id; self.secret = secret }

    /// The client this build was made with, or nil when it was built without one.
    public static func bundled(_ info: [String: Any]? = Bundle.main.infoDictionary) -> DeviceClient? {
        func value(_ key: String) -> String {
            let s = (info?[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return s.hasPrefix("$(") ? "" : s
        }
        let id = value("LLTVOAuthClientID"), secret = value("LLTVOAuthClientSecret")
        return id.isEmpty || secret.isEmpty ? nil : DeviceClient(id: id, secret: secret)
    }
}

public struct DeviceCode: Equatable, Sendable {
    public var deviceCode: String
    public var userCode: String
    public var verificationURL: URL
    public var expiresAt: Date
    /// Seconds to wait between checks.
    public var interval: TimeInterval

    /// What the QR code opens: the same page with the code already filled in.
    public var scanURL: URL {
        var c = URLComponents(url: verificationURL, resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "user_code", value: userCode)]
        return c?.url ?? verificationURL
    }
}

public enum DeviceSignInError: LocalizedError, Equatable {
    case notConfigured, declined, expired, failed(String)
    public var errorDescription: String? {
        switch self {
        case .notConfigured: "This build has no Google TV sign-in client yet. Add one to Config/Secrets.xcconfig (see apps/tv/README.md) and build again."
        case .declined: "Sign-in was declined on the phone."
        case .expired: "That code ran out. Here is a new one."
        case .failed(let m): m
        }
    }
}

public enum DeviceSignIn {
    public enum Answer: Equatable, Sendable {
        case waiting
        /// Google asked for a longer wait between checks.
        case slowDown
        case approved(googleIDToken: String)
    }

    static func request(_ url: String, _ fields: [(String, String)]) -> URLRequest {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
        return r
    }

    private static func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }

    public static func start(client: DeviceClient, http: CloudHTTP, now: Date = Date()) async throws -> DeviceCode {
        let (data, response) = try await http.send(request("https://oauth2.googleapis.com/device/code",
                                                          [("client_id", client.id), ("scope", "openid email profile")]))
        let j = object(data)
        guard response.statusCode == 200, let device = j["device_code"] as? String, let user = j["user_code"] as? String,
              let url = (j["verification_url"] ?? j["verification_uri"]) as? String, let link = URL(string: url), link.scheme == "https" else {
            throw DeviceSignInError.failed(j["error_description"] as? String ?? "Google didn’t send a sign-in code (HTTP \(response.statusCode)).")
        }
        return DeviceCode(deviceCode: device, userCode: user, verificationURL: link,
                          expiresAt: now.addingTimeInterval(j["expires_in"] as? Double ?? 1800), interval: max(5, j["interval"] as? Double ?? 5))
    }

    /// One check. Throws when the person declined or the code ran out.
    public static func check(_ code: DeviceCode, client: DeviceClient, http: CloudHTTP) async throws -> Answer {
        let (data, response) = try await http.send(request("https://oauth2.googleapis.com/token", [
            ("client_id", client.id), ("client_secret", client.secret), ("device_code", code.deviceCode),
            ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
        ]))
        let j = object(data)
        if response.statusCode == 200, let token = j["id_token"] as? String { return .approved(googleIDToken: token) }
        switch j["error"] as? String {
        case "authorization_pending": return .waiting
        case "slow_down": return .slowDown
        case "access_denied": throw DeviceSignInError.declined
        case "expired_token": throw DeviceSignInError.expired
        default: throw DeviceSignInError.failed(j["error_description"] as? String ?? "Google sign-in failed (HTTP \(response.statusCode)).")
        }
    }

    /// Waits for the phone, then signs in to Firebase. A dropped connection is retried until the code runs out.
    public static func finish(_ code: DeviceCode, client: DeviceClient, http: CloudHTTP,
                              sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
                              now: @Sendable () -> Date = { Date() }) async throws -> FirebaseSession {
        var wait = code.interval
        while now() < code.expiresAt {
            try await sleep(wait)
            try Task.checkCancellation()
            do {
                switch try await check(code, client: client, http: http) {
                case .waiting: continue
                case .slowDown: wait += 5
                case .approved(let token): return try await FirebaseAuthREST.signIn(googleIDToken: token, http: http)
                }
            } catch is URLError {
                continue
            } catch CloudError.network {
                continue
            }
        }
        throw DeviceSignInError.expired
    }
}
