import Foundation
import Security

public enum TVCloudConfig {
    public static let projectID = "landscape-logics"
    public static let storageBucket = "landscape-logics.firebasestorage.app"
    public static let firebaseAPIKey = "AIzaSyBEScI1v5FL1dj4bnzBAa6Z1iMUIt2DUGg"
    public static let ownerEmail = "armstrongpropertycareco@gmail.com"
    public static let oauthClientID: String = Bundle.main.object(forInfoDictionaryKey: "LLTVOAuthClientID") as? String ?? ""
    public static let firebaseAppID: String = Bundle.main.object(forInfoDictionaryKey: "LLTVFirebaseAppID") as? String ?? ""
    public static let appCheckDebugToken: String = Bundle.main.object(forInfoDictionaryKey: "LLTVAppCheckDebugToken") as? String ?? ""
}

public struct FirebaseSession: Codable, Equatable, Sendable {
    public var uid: String
    public var email: String
    public var emailVerified: Bool
    public var idToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(uid: String, email: String, emailVerified: Bool, idToken: String, refreshToken: String, expiresAt: Date) {
        self.uid = uid; self.email = email; self.emailVerified = emailVerified
        self.idToken = idToken; self.refreshToken = refreshToken; self.expiresAt = expiresAt
    }

    public func expiresSoon(now: Date = .now, margin: TimeInterval = 300) -> Bool {
        expiresAt.timeIntervalSince(now) < margin
    }
}

public enum SignInFailure: LocalizedError, Equatable {
    case notConfigured
    case denied
    case expired
    case provider(String)
    case invalidFirebaseSession
    case unverifiedEmail

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "Apple TV sign-in is not configured. Add a Google OAuth client ID for TVs and limited-input devices."
        case .denied: "Google sign-in was declined."
        case .expired: "The TV sign-in code expired. Start again for a new code."
        case .provider(let message): message
        case .invalidFirebaseSession: "Firebase did not return a valid Landscape Logics session."
        case .unverifiedEmail: "This Google account has not verified its email address."
        }
    }
}

public struct DeviceChallenge: Equatable, Sendable {
    public let deviceCode: String
    public let userCode: String
    public let verificationURL: URL
    public let expiresIn: Int
    public let interval: Int
}

public enum GoogleDeviceAuthorization {
    private static let deviceCodeURL = URL(string: "https://oauth2.googleapis.com/device/code")!
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    private static let scope = "openid email profile"

    public static func begin(clientID: String = TVCloudConfig.oauthClientID, session: URLSession = .shared) async throws -> DeviceChallenge {
        guard !clientID.isEmpty else { throw SignInFailure.notConfigured }
        var request = URLRequest(url: deviceCodeURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form([("client_id", clientID), ("scope", scope)])
        let json = try await sendJSON(request, session: session)
        guard let deviceCode = json["device_code"] as? String,
              let userCode = json["user_code"] as? String,
              let rawURL = (json["verification_url"] as? String) ?? (json["verification_uri"] as? String),
              let url = URL(string: rawURL) else {
            throw SignInFailure.provider("Google did not return a device sign-in code. Check the TVs and limited-input OAuth client.")
        }
        return DeviceChallenge(deviceCode: deviceCode, userCode: userCode, verificationURL: url,
                               expiresIn: json["expires_in"] as? Int ?? 600,
                               interval: max(2, json["interval"] as? Int ?? 5))
    }

    public static func waitForApproval(_ challenge: DeviceChallenge, clientID: String = TVCloudConfig.oauthClientID,
                                       session: URLSession = .shared, onWaiting: @Sendable () async -> Void = {}) async throws -> String {
        let deadline = Date.now.addingTimeInterval(TimeInterval(challenge.expiresIn))
        var interval = challenge.interval
        while Date.now < deadline {
            try await Task.sleep(for: .seconds(interval))
            try Task.checkCancellation()
            var request = URLRequest(url: tokenURL)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = form([
                ("client_id", clientID), ("device_code", challenge.deviceCode),
                ("grant_type", "urn:ietf:params:oauth:grant-type:device_code")
            ])
            do {
                let json = try await sendJSON(request, session: session)
                if let accessToken = json["access_token"] as? String { return accessToken }
                throw SignInFailure.provider("Google sign-in did not return an access token.")
            } catch let failure as SignInFailure {
                throw failure
            } catch let failure as CloudAPIError {
                let message = failure.errorDescription ?? ""
                if message.contains("authorization_pending") { await onWaiting(); continue }
                if message.contains("slow_down") { interval += 5; await onWaiting(); continue }
                if message.contains("access_denied") { throw SignInFailure.denied }
                if message.contains("expired_token") { throw SignInFailure.expired }
                throw failure
            }
        }
        throw SignInFailure.expired
    }
}

public enum FirebaseAuthREST {
    public static func signIn(googleAccessToken: String, session: URLSession = .shared) async throws -> FirebaseSession {
        let url = URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(TVCloudConfig.firebaseAPIKey)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "postBody": String(decoding: form([("access_token", googleAccessToken), ("providerId", "google.com")]), as: UTF8.self),
            "requestUri": "https://landscape-logics.web.app",
            "returnSecureToken": true
        ])
        let json = try await sendJSON(request, session: session)
        guard let uid = json["localId"] as? String,
              let idToken = json["idToken"] as? String,
              let refreshToken = json["refreshToken"] as? String else { throw SignInFailure.invalidFirebaseSession }
        guard json["emailVerified"] as? Bool == true else { throw SignInFailure.unverifiedEmail }
        let expiry = Double(json["expiresIn"] as? String ?? "3600") ?? 3600
        return FirebaseSession(uid: uid, email: json["email"] as? String ?? "", emailVerified: true,
                               idToken: idToken, refreshToken: refreshToken, expiresAt: .now.addingTimeInterval(expiry))
    }

    public static func refresh(_ current: FirebaseSession, session: URLSession = .shared) async throws -> FirebaseSession {
        let url = URL(string: "https://securetoken.googleapis.com/v1/token?key=\(TVCloudConfig.firebaseAPIKey)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form([("grant_type", "refresh_token"), ("refresh_token", current.refreshToken)])
        let json = try await sendJSON(request, session: session)
        guard let idToken = json["id_token"] as? String else { throw SignInFailure.invalidFirebaseSession }
        var next = current
        next.idToken = idToken
        next.refreshToken = json["refresh_token"] as? String ?? current.refreshToken
        next.uid = json["user_id"] as? String ?? current.uid
        next.expiresAt = .now.addingTimeInterval(Double(json["expires_in"] as? String ?? "3600") ?? 3600)
        return next
    }
}

public final class SessionVault: @unchecked Sendable {
    private let service: String
    private let account: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(service: String = "com.brettcarrick.landscapelogics.tv.manus.session", account: String = "firebase-session") {
        self.service = service
        self.account = account
    }

    public func load() -> FirebaseSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? decoder.decode(FirebaseSession.self, from: data)
    }

    public func save(_ session: FirebaseSession) throws {
        let data = try encoder.encode(session)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard update == errSecSuccess || update == errSecItemNotFound else { throw VaultError.write(update) }
        if update == errSecItemNotFound {
            var query = baseQuery
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let status = SecItemAdd(query as CFDictionary, nil)
            guard status == errSecSuccess else { throw VaultError.write(status) }
        }
    }

    public func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}

public enum VaultError: LocalizedError {
    case write(OSStatus)
    public var errorDescription: String? {
        if case .write(let status) = self { "Could not save the secure account session (Keychain error \(status))." } else { nil }
    }
}

public enum CloudAPIError: LocalizedError, Equatable {
    case network(String)
    case http(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .network(let message): message
        case .http(let code, let message): "Firebase request failed (HTTP \(code)): \(message)"
        case .invalidResponse: "Firebase returned an invalid response."
        }
    }
}

func form(_ values: [(String, String)]) -> Data {
    var components = URLComponents()
    components.queryItems = values.map { URLQueryItem(name: $0.0, value: $0.1) }
    return Data((components.percentEncodedQuery ?? "").utf8)
}

func sendJSON(_ request: URLRequest, session: URLSession) async throws -> [String: Any] {
    let data: Data
    let response: URLResponse
    do { (data, response) = try await session.data(for: request) }
    catch { throw CloudAPIError.network("Could not reach Google or Firebase: \(error.localizedDescription)") }
    guard let http = response as? HTTPURLResponse else { throw CloudAPIError.invalidResponse }
    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    guard (200..<300).contains(http.statusCode) else {
        let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? (json["error"] as? String) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
        throw CloudAPIError.http(http.statusCode, String(message.prefix(700)))
    }
    return json
}
