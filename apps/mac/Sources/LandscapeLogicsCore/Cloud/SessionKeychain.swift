// Keeps the signed-in session in the login keychain, so Landscape Logics stays signed in across launches. Uses the
// standard login keychain, which needs no entitlements, so ad hoc and Developer ID builds behave the same.

import Foundation
import Security

public struct SessionKeychain: Sendable {
    public let service: String
    public let account: String

    public init(service: String = "app.groundwork.native.account", account: String = "session") {
        self.service = service
        self.account = account
    }

    public func load() -> FirebaseSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(FirebaseSession.self, from: data)
    }

    public func save(_ session: FirebaseSession) throws {
        let data = try JSONEncoder().encode(session)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(add as CFDictionary, nil)
            guard status == errSecSuccess else { throw CloudError.network("Couldn’t save the sign-in to the keychain (\(status)).") }
        } else if update != errSecSuccess {
            throw CloudError.network("Couldn’t save the sign-in to the keychain (\(update)).")
        }
    }

    public func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
