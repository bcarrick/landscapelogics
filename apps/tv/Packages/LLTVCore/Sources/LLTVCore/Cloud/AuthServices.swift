import Foundation
import Security

// MARK: - Firebase Session & Roles

public enum AccountRole: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case admin, member
    public var label: String { self == .admin ? "Admin" : "Member" }
}

public struct FirebaseSession: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { uid }
    public var uid: String
    public var email: String
    public var displayName: String?
    public var photoURL: String?
    public var emailVerified: Bool
    public var idToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(
        uid: String,
        email: String,
        displayName: String? = nil,
        photoURL: String? = nil,
        emailVerified: Bool,
        idToken: String,
        refreshToken: String,
        expiresAt: Date
    ) {
        self.uid = uid
        self.email = email
        self.displayName = displayName
        self.photoURL = photoURL
        self.emailVerified = emailVerified
        self.idToken = idToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public func expiresSoon(margin: TimeInterval = 300, now: Date = Date()) -> Bool {
        expiresAt.timeIntervalSince(now) < margin
    }

    public var isExpired: Bool {
        expiresAt <= Date()
    }
}

// MARK: - Multi-Account Keychain Store

public protocol KeychainBackend: Sendable {
    func read(service: String, account: String) -> Data?
    func write(_ data: Data, service: String, account: String) throws
    func delete(service: String, account: String)
}

public struct SystemKeychainBackend: KeychainBackend {
    public init() {}

    public func read(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    public func write(_ data: Data, service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw CloudError.network("Couldn’t save session to Apple TV Keychain (\(addStatus)).")
            }
        } else if status != errSecSuccess {
            throw CloudError.network("Couldn’t update session in Apple TV Keychain (\(status)).")
        }
    }

    public func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Persists multiple signed-in Landscape Logics accounts in Keychain with an active account pointer
/// so showroom TVs can switch between designers cleanly without re-authenticating.
public struct SessionKeychainStore: Sendable {
    private struct Vault: Codable, Sendable {
        var activeUID: String?
        var sessions: [FirebaseSession]
    }

    public let service: String
    public let account: String
    private let backend: any KeychainBackend

    public init(
        service: String = "\(CloudConfig.bundleIdentifier).accounts",
        account: String = "vault-v1",
        backend: any KeychainBackend = SystemKeychainBackend()
    ) {
        self.service = service
        self.account = account
        self.backend = backend
    }

    private func loadVault() -> Vault {
        guard let data = backend.read(service: service, account: account),
              let vault = try? JSONDecoder().decode(Vault.self, from: data) else {
            return Vault(activeUID: nil, sessions: [])
        }
        return vault
    }

    private func saveVault(_ vault: Vault) throws {
        if vault.sessions.isEmpty {
            backend.delete(service: service, account: account)
            return
        }
        let data = try JSONEncoder().encode(vault)
        try backend.write(data, service: service, account: account)
    }

    public func allSessions() -> [FirebaseSession] {
        loadVault().sessions
    }

    public func activeSession() -> FirebaseSession? {
        let vault = loadVault()
        if let uid = vault.activeUID, let match = vault.sessions.first(where: { $0.uid == uid }) {
            return match
        }
        return vault.sessions.first
    }

    public func save(_ session: FirebaseSession, makeActive: Bool = true) throws {
        var vault = loadVault()
        if let idx = vault.sessions.firstIndex(where: { $0.uid == session.uid }) {
            vault.sessions[idx] = session
        } else {
            vault.sessions.append(session)
        }
        if makeActive || vault.activeUID == nil {
            vault.activeUID = session.uid
        }
        try saveVault(vault)
    }

    @discardableResult
    public func switchActive(uid: String) throws -> FirebaseSession? {
        var vault = loadVault()
        guard let target = vault.sessions.first(where: { $0.uid == uid }) else { return nil }
        vault.activeUID = uid
        try saveVault(vault)
        return target
    }

    public func remove(uid: String) throws {
        var vault = loadVault()
        vault.sessions.removeAll { $0.uid == uid }
        if vault.activeUID == uid {
            vault.activeUID = vault.sessions.first?.uid
        }
        try saveVault(vault)
    }

    public func deleteAll() {
        backend.delete(service: service, account: account)
    }
}

// MARK: - Google OAuth 2.0 Device Authorization Grant (RFC 8628)

public struct DeviceCodeResponse: Equatable, Sendable {
    public let deviceCode: String
    public let userCode: String
    public let verificationURL: String
    public let verificationURLComplete: String?
    public let expiresIn: Int
    public let interval: Int
    public let issuedAt: Date

    public init(
        deviceCode: String,
        userCode: String,
        verificationURL: String,
        verificationURLComplete: String? = nil,
        expiresIn: Int,
        interval: Int,
        issuedAt: Date = Date()
    ) {
        self.deviceCode = deviceCode
        self.userCode = userCode
        self.verificationURL = verificationURL
        self.verificationURLComplete = verificationURLComplete
        self.expiresIn = expiresIn
        self.interval = interval
        self.issuedAt = issuedAt
    }

    public var expiresAt: Date {
        issuedAt.addingTimeInterval(TimeInterval(expiresIn))
    }

    /// URL encoded into the on-screen QR code so scanning on iPhone skips typing the code.
    public var qrURLString: String {
        if let complete = verificationURLComplete, !complete.isEmpty { return complete }
        var comps = URLComponents(string: verificationURL)
        var items = comps?.queryItems ?? []
        items.append(URLQueryItem(name: "user_code", value: userCode))
        comps?.queryItems = items
        return comps?.url?.absoluteString ?? verificationURL
    }
}

public struct GoogleOAuthTokens: Equatable, Sendable {
    public let idToken: String
    public let accessToken: String?
    public let refreshToken: String?

    public init(idToken: String, accessToken: String? = nil, refreshToken: String? = nil) {
        self.idToken = idToken
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }
}

public enum DevicePollOutcome: Equatable, Sendable {
    case pending
    case slowDown
    case expired
    case denied
    case authorized(GoogleOAuthTokens)
}

public enum GoogleDeviceAuthService: Sendable {
    public static let deviceCodeEndpoint = URL(string: "https://oauth2.googleapis.com/device/code")!
    public static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!

    /// Step 1: Requests a user_code + verification_url from Google's OAuth 2.0 Device Authorization endpoint.
    public static func requestDeviceCode(
        clientID: String,
        scope: String = "openid email profile",
        http: any CloudHTTP,
        now: Date = Date()
    ) async throws -> DeviceCodeResponse {
        guard !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CloudError.notConfigured("Google OAuth Client ID is not configured for Apple TV Device Sign-In.")
        }
        var request = URLRequest(url: deviceCodeEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncoded([
            ("client_id", clientID),
            ("scope", scope),
        ])
        let obj = try await http.jsonObject(request)
        guard let deviceCode = obj["device_code"]?.stringValue,
              let userCode = obj["user_code"]?.stringValue,
              let verificationURL = obj["verification_url"]?.stringValue ?? obj["verification_uri"]?.stringValue else {
            throw CloudError.server(200, "Google Device Auth didn’t return a verification code.")
        }
        return DeviceCodeResponse(
            deviceCode: deviceCode,
            userCode: userCode,
            verificationURL: verificationURL,
            verificationURLComplete: obj["verification_url_complete"]?.stringValue ?? obj["verification_uri_complete"]?.stringValue,
            expiresIn: obj["expires_in"]?.intValue ?? 1800,
            interval: max(5, obj["interval"]?.intValue ?? 5),
            issuedAt: now
        )
    }

    /// Step 2: Single poll attempt against Google's token endpoint.
    public static func pollOnce(
        deviceCode: String,
        clientID: String,
        clientSecret: String,
        http: any CloudHTTP
    ) async throws -> DevicePollOutcome {
        var request = URLRequest(url: tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var fields: [(String, String)] = [
            ("client_id", clientID),
            ("device_code", deviceCode),
            ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
        ]
        if !clientSecret.isEmpty {
            fields.append(("client_secret", clientSecret))
        }
        request.httpBody = formEncoded(fields)
        let (data, response) = try await http.sendWrapped(request)
        let obj = (try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue ?? [:]

        if (200..<300).contains(response.statusCode) {
            guard let idToken = obj["id_token"]?.stringValue, !idToken.isEmpty else {
                throw CloudError.server(response.statusCode, "Google didn’t return an ID token for Firebase Auth.")
            }
            return .authorized(GoogleOAuthTokens(
                idToken: idToken,
                accessToken: obj["access_token"]?.stringValue,
                refreshToken: obj["refresh_token"]?.stringValue
            ))
        }

        let errCode = obj["error"]?.stringValue ?? ""
        switch errCode {
        case "authorization_pending":
            return .pending
        case "slow_down":
            return .slowDown
        case "expired_token":
            return .expired
        case "access_denied":
            return .denied
        default:
            let message = URLSessionHTTP.extractErrorMessage(obj)
            throw CloudError.server(response.statusCode, message.isEmpty ? "Google sign-in failed (\(errCode))." : message)
        }
    }
}

// MARK: - Firebase Auth REST & Access Check

public enum FirebaseAuthREST: Sendable {
    public static func signIn(
        googleIDToken: String,
        http: any CloudHTTP,
        now: Date = Date()
    ) async throws -> FirebaseSession {
        var request = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(CloudConfig.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let postBody = String(decoding: formEncoded([("id_token", googleIDToken), ("providerId", "google.com")]), as: UTF8.self)
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "postBody": postBody,
            "requestUri": CloudConfig.customAppOrigin,
            "returnSecureToken": true,
        ])
        let obj = try await http.jsonObject(request)
        guard let uid = obj["localId"]?.stringValue,
              let idToken = obj["idToken"]?.stringValue,
              let refreshToken = obj["refreshToken"]?.stringValue else {
            throw CloudError.server(200, "Firebase didn’t return a valid session.")
        }
        return FirebaseSession(
            uid: uid,
            email: obj["email"]?.stringValue ?? "",
            displayName: obj["displayName"]?.stringValue ?? obj["fullName"]?.stringValue,
            photoURL: obj["photoUrl"]?.stringValue,
            emailVerified: obj["emailVerified"]?.boolValue ?? false,
            idToken: idToken,
            refreshToken: refreshToken,
            expiresAt: now.addingTimeInterval(parseSeconds(obj["expiresIn"]))
        )
    }

    public static func refresh(
        _ session: FirebaseSession,
        http: any CloudHTTP,
        now: Date = Date()
    ) async throws -> FirebaseSession {
        var request = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(CloudConfig.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncoded([
            ("grant_type", "refresh_token"),
            ("refresh_token", session.refreshToken),
        ])
        let obj = try await http.jsonObject(request)
        guard let idToken = obj["id_token"]?.stringValue, !idToken.isEmpty else {
            throw CloudError.server(200, "Firebase didn’t return a refreshed token.")
        }
        var next = session
        next.idToken = idToken
        next.refreshToken = obj["refresh_token"]?.stringValue ?? session.refreshToken
        next.uid = obj["user_id"]?.stringValue ?? session.uid
        next.expiresAt = now.addingTimeInterval(parseSeconds(obj["expires_in"]))
        return next
    }

    /// Exchanges a Firebase refresh token (e.g. from Companion QR handoff) into a full FirebaseSession
    /// by refreshing the token and looking up the user's verified email via `accounts:lookup`.
    public static func signIn(
        firebaseRefreshToken: String,
        http: any CloudHTTP,
        now: Date = Date()
    ) async throws -> FirebaseSession {
        let seed = FirebaseSession(
            uid: "",
            email: "",
            emailVerified: false,
            idToken: "",
            refreshToken: firebaseRefreshToken.trimmingCharacters(in: .whitespacesAndNewlines),
            expiresAt: .distantPast
        )
        let refreshed = try await refresh(seed, http: http, now: now)
        var lookupReq = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=\(CloudConfig.apiKey)")!)
        lookupReq.httpMethod = "POST"
        lookupReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        lookupReq.httpBody = try JSONSerialization.data(withJSONObject: ["idToken": refreshed.idToken])
        let obj = try await http.jsonObject(lookupReq)
        guard let user = obj["users"]?.arrayValue?.first?.objectValue,
              let uid = user["localId"]?.stringValue else {
            throw CloudError.server(200, "Couldn’t verify account profile for session.")
        }
        return FirebaseSession(
            uid: uid,
            email: user["email"]?.stringValue ?? "",
            displayName: user["displayName"]?.stringValue,
            photoURL: user["photoUrl"]?.stringValue,
            emailVerified: user["emailVerified"]?.boolValue ?? false,
            idToken: refreshed.idToken,
            refreshToken: refreshed.refreshToken,
            expiresAt: refreshed.expiresAt
        )
    }

    private static func parseSeconds(_ value: JSONValue?) -> TimeInterval {
        if let s = value?.stringValue, let n = TimeInterval(s) { return n }
        if let n = value?.doubleValue { return n }
        return 3600
    }
}

public enum AccountAccessService: Sendable {
    public static func role(for session: FirebaseSession, http: any CloudHTTP) async throws -> AccountRole? {
        let email = session.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty, session.emailVerified else { return nil }
        if email == CloudConfig.ownerEmail { return .admin }
        guard let fields = try await FirestoreREST.getDocument("access/\(email)", idToken: session.idToken, http: http) else {
            return nil
        }
        return fields["role"]?.stringValue == "admin" ? .admin : .member
    }
}
