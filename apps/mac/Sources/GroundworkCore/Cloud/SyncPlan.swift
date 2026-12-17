// What to do to bring this Mac's projects and clients level with the account: the web app's merge rules
// (startSync in src/cloud/sync.ts there), newest `modified` wins each way, and tombstones remove local copies that
// aren't newer. With a sync base (the account record's `modified` this Mac's copy was last synced with, see
// AccountSyncBases) a design changed both here and in the account since then is a `.conflict`: both copies are kept
// (projectSyncDecision / resolveProjectClash on the web), never last-write-wins.

import Foundation

public enum SyncAction: Equatable, Sendable {
    case download(String)
    case upload(String)
    case removeLocal(String)
    /// Changed here and in the account since the last sync: keep this Mac's copy as a version, then take the account's.
    case conflict(String)
}

public enum SyncPlan {
    /// `local`: id → modified (ms) of the copies on this Mac. `cloud`: id → (modified, deleted) of the account's records.
    /// `pendingDeletes`: projects deleted here whose tombstone hasn't reached the account yet; they're left alone
    /// (not downloaded again) until it does.
    public static func plan(local: [String: Double], cloud: [String: (modified: Double, deleted: Bool)],
                            pendingDeletes: Set<String> = [], bases: [String: Double] = [:]) -> [SyncAction] {
        makePlan(local: local, cloud: cloud, pendingDeletes: pendingDeletes, bases: bases)
    }

    /// Whether a design changed both here and in the account since this Mac last synced it (`base`). Compares each side
    /// with the base, not clock with clock, so computers whose clocks disagree still spot it. No base: never a clash.
    public static func clash(localModified: Double?, cloudModified: Double, base: Double?) -> Bool {
        guard let base, let localModified else { return false }
        return localModified != base && cloudModified != base && localModified != cloudModified
    }

    /// Re-evaluates one planned action against state read at apply time. An open project cannot be downloaded over or
    /// removed, while a local edit newer than a cloud tombstone still wins.
    public static func action(id: String, localModified: Double?,
                              cloud: (modified: Double, deleted: Bool)?, isOpen: Bool = false,
                              pendingDelete: Bool = false, base: Double? = nil) -> SyncAction? {
        guard !pendingDelete else { return nil }
        guard let cloud else {
            return localModified == nil ? nil : .upload(id)
        }
        if clash(localModified: localModified, cloudModified: cloud.modified, base: base) {
            // Edited here but deleted elsewhere: upload again so the edits aren't lost.
            if cloud.deleted { return .upload(id) }
            return .conflict(id)
        }
        if cloud.deleted {
            guard let localModified else { return nil }
            if localModified > cloud.modified { return .upload(id) }
            return isOpen ? nil : .removeLocal(id)
        }
        guard let localModified else { return isOpen ? nil : .download(id) }
        if localModified > cloud.modified { return .upload(id) }
        if localModified < cloud.modified { return isOpen ? nil : .download(id) }
        return nil
    }

    /// The name of a design kept as its own copy when a clash couldn't keep it as a version: "Patio (conflicted copy, Dec 17)".
    public static func conflictedCopyName(_ name: String, now: Date = Date(), locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return String("\(name.isEmpty ? "Project" : name) (conflicted copy, \(f.string(from: now)))".prefix(1000))
    }

    private static func makePlan(local: [String: Double], cloud: [String: (modified: Double, deleted: Bool)],
                                 pendingDeletes: Set<String>, bases: [String: Double]) -> [SyncAction] {
        var actions: [SyncAction] = []
        for (id, rec) in cloud.sorted(by: { $0.key < $1.key }) {
            if let next = action(id: id, localModified: local[id], cloud: rec,
                                 pendingDelete: pendingDeletes.contains(id), base: bases[id]) { actions.append(next) }
        }
        for (id, mine) in local.sorted(by: { $0.key < $1.key }) {
            guard cloud[id] == nil,
                  let next = action(id: id, localModified: mine, cloud: nil,
                                    pendingDelete: pendingDeletes.contains(id)) else { continue }
            actions.append(next)
        }
        return actions
    }
}
