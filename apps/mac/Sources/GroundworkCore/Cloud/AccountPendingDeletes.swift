import Foundation

public enum AccountDeleteKind: String, Sendable {
    case project
    case client

    fileprivate func defaultsKey(uid: String) -> String {
        switch self {
        case .project: "accountPendingDeletes.\(uid)"
        case .client: "accountPendingClientDeletes.\(uid)"
        }
    }
}

public enum AccountPendingDeletes {
    public static func ids(uid: String, kind: AccountDeleteKind,
                           defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: kind.defaultsKey(uid: uid)) ?? [])
    }

    public static func add(_ id: String, uid: String, kind: AccountDeleteKind,
                           defaults: UserDefaults = .standard) {
        var pending = ids(uid: uid, kind: kind, defaults: defaults)
        pending.insert(id)
        defaults.set(pending.sorted(), forKey: kind.defaultsKey(uid: uid))
    }

    public static func remove(_ id: String, uid: String, kind: AccountDeleteKind,
                              defaults: UserDefaults = .standard) {
        var pending = ids(uid: uid, kind: kind, defaults: defaults)
        pending.remove(id)
        defaults.set(pending.sorted(), forKey: kind.defaultsKey(uid: uid))
    }

    /// Sends the oldest pending ids first, removing each one only after that operation succeeds. A failure leaves
    /// that id and every later id persisted for the next sync attempt.
    public static func flush(uid: String, kind: AccountDeleteKind,
                             defaults: UserDefaults = .standard,
                             send: (String) async throws -> Void) async throws {
        for id in ids(uid: uid, kind: kind, defaults: defaults).sorted() {
            try await send(id)
            remove(id, uid: uid, kind: kind, defaults: defaults)
        }
    }
}
