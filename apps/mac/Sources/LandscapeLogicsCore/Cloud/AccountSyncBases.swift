// The account record's `modified` that each of this Mac's account projects was last synced with (downloaded from or
// uploaded as), per account. AccountSync uses it to tell a design changed on two devices since then (SyncPlan.clash)
// from an ordinary newer copy. The web app keeps the same thing per browser (LocalStore.getSyncBase).

import Foundation

public enum AccountSyncBases {
    private static func key(uid: String) -> String { "accountSyncBases.\(uid)" }

    public static func all(uid: String, defaults: UserDefaults = .standard) -> [String: Double] {
        guard let raw = defaults.dictionary(forKey: key(uid: uid)) else { return [:] }
        var out: [String: Double] = [:]
        for (id, value) in raw {
            if let n = value as? Double, n.isFinite { out[id] = n } else if let n = value as? NSNumber { out[id] = n.doubleValue }
        }
        return out
    }

    public static func base(_ id: String, uid: String, defaults: UserDefaults = .standard) -> Double? {
        all(uid: uid, defaults: defaults)[id]
    }

    /// Records what the project was last synced as; nil forgets it (the project left this Mac).
    public static func set(_ id: String, _ modified: Double?, uid: String, defaults: UserDefaults = .standard) {
        var bases = all(uid: uid, defaults: defaults)
        bases[id] = modified
        defaults.set(bases, forKey: key(uid: uid))
    }

    /// Records several at once (one write).
    public static func merge(_ updates: [String: Double], uid: String, defaults: UserDefaults = .standard) {
        guard !updates.isEmpty else { return }
        var bases = all(uid: uid, defaults: defaults)
        for (id, modified) in updates { bases[id] = modified }
        defaults.set(bases, forKey: key(uid: uid))
    }
}
