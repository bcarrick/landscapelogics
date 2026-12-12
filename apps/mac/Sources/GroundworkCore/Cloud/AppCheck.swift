// Firebase App Check for Landscape Logics for Mac. The Cloud Functions (mapsKey, designGenerate) ask every call for a
// one-time App Check token. This app is signed ad hoc, outside the paid Apple Developer Program, so App Attest and
// DeviceCheck aren't available to it. Instead each Mac makes its own App Check debug token, keeps it in the login
// keychain, and an admin registers it in the Firebase console (App Check → Apps → the web app → Manage debug tokens).
// The app trades it for a limited-use App Check token before each call, over App Check's REST API.
//
//   POST https://firebaseappcheck.googleapis.com/v1/projects/{number}/apps/{appId}:exchangeDebugToken?key=…
//        {"debugToken": "…", "limitedUse": true}  →  {"token": "…", "ttl": "3600s"}
//
// A debug token is a secret: it is shown only when the person asks for it (Account menu) and is sent nowhere but
// App Check. If the exchange fails (token not registered yet, offline), calls go out without App Check, as the web
// SDK does, and the functions log them as unverified, or turn them away once enforcement is on.

import Foundation
import Security

public enum AppCheck {
    /// The web app's registration in the landscape-logics Firebase project (appId in packages/studio/src/cloud/firebase.ts).
    static let projectNumber = "604835957340"
    static let appID = "1:604835957340:web:258718b2a7128d5b153499"

    static var exchangeURL: URL {
        URL(string: "https://firebaseappcheck.googleapis.com/v1/projects/\(projectNumber)/apps/\(appID):exchangeDebugToken?key=\(CloudConfig.apiKey)")!
    }

    /// The header the callable protocol reads.
    public static let header = "X-Firebase-AppCheck"

    /// A one-time App Check token for this Mac, or nil when App Check can't vouch for it yet.
    public static func limitedUseToken(debugToken: String? = AppCheckDebugToken().value(), http: CloudHTTP) async -> String? {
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

    /// The functions' App Check refusal, with what to do about it on a Mac.
    static func explain(_ message: String) -> String {
        guard message.contains("(App Check)") else { return message }
        return message + " Choose Copy App Check Token for This Mac in the Landscape Logics menu and have an admin register it in the Firebase console (App Check → Apps → the web app → Manage debug tokens)."
    }

    /// Sets the App Check header when there is a token.
    static func apply(_ token: String?, to request: inout URLRequest) {
        if let token, !token.isEmpty { request.setValue(token, forHTTPHeaderField: header) }
    }
}

/// This Mac's App Check debug token, made on first use and kept in the login keychain (no entitlements needed).
public struct AppCheckDebugToken: Sendable {
    public let service: String
    public let account: String

    public init(service: String = "app.groundwork.native.appcheck", account: String = "debug-token") {
        self.service = service
        self.account = account
    }

    /// The token, created and saved the first time. Nil only if the keychain refuses to save it.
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

    func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else { return nil }
        return token
    }

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
