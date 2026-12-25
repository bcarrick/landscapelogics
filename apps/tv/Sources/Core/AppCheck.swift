import Foundation
import Security

enum AppCheck {
    static let header = "X-Firebase-AppCheck"

    static var exchangeURL: URL {
        URL(string: "https://firebaseappcheck.googleapis.com/v1/projects/\(CloudConfig.projectNumber)/apps/\(CloudConfig.appID):exchangeDebugToken?key=\(CloudConfig.apiKey)")!
    }

    static func limitedUseToken(debugToken: String? = AppCheckDebugToken().value(), http: CloudHTTP) async -> String? {
        guard let debugToken, !debugToken.isEmpty else { return nil }
        var request = URLRequest(url: exchangeURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["debugToken": debugToken, "limitedUse": true])
        guard let answer = try? await http.send(request), (200..<300).contains(answer.1.statusCode) else { return nil }
        let token = ((try? JSONSerialization.jsonObject(with: answer.0)) as? [String: Any])?["token"] as? String
        return (token?.isEmpty ?? true) ? nil : token
    }

    static func apply(_ token: String?, to request: inout URLRequest) {
        if let token, !token.isEmpty { request.setValue(token, forHTTPHeaderField: header) }
    }
}

struct AppCheckDebugToken: Sendable {
    var service = "com.brettcarrick.landscapelogics.tv.grok.appcheck"
    var account = "debug-token"

    func value() -> String? {
        if let existing = load() { return existing }
        let token = UUID().uuidString
        var add = baseQuery
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecSuccess { return token }
        return status == errSecDuplicateItem ? load() : nil
    }

    func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else { return nil }
        return token
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
