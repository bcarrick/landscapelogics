import Foundation
import Security

/// Firebase App Check over REST for Apple TV, matching `apps/mac/Sources/GroundworkCore/Cloud/AppCheck.swift`.
/// Exchanges a per-device Keychain-persisted debug token for a limited-use `X-Firebase-AppCheck` token
/// before invoking Cloud Functions (`designGenerate`, `mapsKey`, `aiLocalConfigStatus`, `testAiRouting`, etc.).
public enum AppCheckService: Sendable {
    public static let header = "X-Firebase-AppCheck"

    public static var exchangeURL: URL {
        URL(string: "https://firebaseappcheck.googleapis.com/v1/projects/\(CloudConfig.appCheckProjectNumber)/apps/\(CloudConfig.appCheckAppID):exchangeDebugToken?key=\(CloudConfig.apiKey)")!
    }

    public static func limitedUseToken(
        debugToken: String? = AppCheckDebugTokenStore().value(),
        http: any CloudHTTP
    ) async -> String? {
        guard let debugToken, !debugToken.isEmpty else { return nil }
        var request = URLRequest(url: exchangeURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "debugToken": debugToken,
            "limitedUse": true,
        ])
        guard let (data, response) = try? await http.send(request),
              (200..<300).contains(response.statusCode),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = json["token"] as? String,
              !token.isEmpty else {
            return nil
        }
        return token
    }

    public static func apply(_ token: String?, to request: inout URLRequest) {
        if let token, !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: header)
        }
    }

    public static func explain(_ message: String) -> String {
        guard message.contains("(App Check)") else { return message }
        return message + " Open Settings → App Check on Apple TV to view this TV's debug token and register it in Firebase Console (App Check → Apps → web app → Manage debug tokens)."
    }
}

public struct AppCheckDebugTokenStore: Sendable {
    public let service: String
    public let account: String

    public init(service: String = "\(CloudConfig.bundleIdentifier).appcheck", account: String = "debug-token") {
        self.service = service
        self.account = account
    }

    public func value() -> String? {
        if let existing = load() { return existing }
        let token = UUID().uuidString
        var add = baseQuery
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecSuccess { return token }
        return status == errSecDuplicateItem ? load() : nil
    }

    public func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    public func saveCustom(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let data = Data(trimmed.utf8)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return update == errSecSuccess
    }

    public func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
