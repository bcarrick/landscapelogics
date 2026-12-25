import Foundation
import Security

struct SessionKeychain: Sendable {
    var service: String
    var account: String

    init(service: String = "com.brettcarrick.landscapelogics.tv.grok.account", account: String = "session") {
        self.service = service
        self.account = account
    }

    func load() -> FirebaseSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(FirebaseSession.self, from: data)
    }

    func save(_ session: FirebaseSession) throws {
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

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}

/// Remembers every signed-in account on this Apple TV so the living-room switcher can restore one without typing.
struct AccountRoster: Sendable {
    var keychain = SessionKeychain(account: "roster")

    func load() -> [FirebaseSession] {
        guard let data = raw() else { return [] }
        return (try? JSONDecoder().decode([FirebaseSession].self, from: data)) ?? []
    }

    func save(_ sessions: [FirebaseSession]) throws {
        let data = try JSONEncoder().encode(sessions)
        let box = SessionKeychain(account: "roster")
        // Reuse SessionKeychain encoding by wrapping a dummy session is wrong; write raw.
        try write(data, keychain: box)
    }

    private func raw() -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.brettcarrick.landscapelogics.tv.grok.account",
            kSecAttrAccount as String: "roster",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private func write(_ data: Data, keychain: SessionKeychain) throws {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.brettcarrick.landscapelogics.tv.grok.account",
            kSecAttrAccount as String: "roster",
        ]
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecItemNotFound {
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(query as CFDictionary, nil)
            guard status == errSecSuccess else { throw CloudError.network("Couldn’t save the account list (\(status)).") }
        } else if update != errSecSuccess {
            throw CloudError.network("Couldn’t save the account list (\(update)).")
        }
        _ = keychain
    }
}
