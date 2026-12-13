// What to do to bring this Mac's projects and clients level with the account: the web app's merge rules
// (startSync in src/cloud/sync.ts there), newest `modified` wins each way, and tombstones remove local copies that
// aren't newer.

import Foundation

public enum SyncAction: Equatable, Sendable {
    case download(String)
    case upload(String)
    case removeLocal(String)
}

public enum SyncPlan {
    /// `local`: id → modified (ms) of the copies on this Mac. `cloud`: id → (modified, deleted) of the account's records.
    /// `pendingDeletes`: projects deleted here whose tombstone hasn't reached the account yet; they're left alone
    /// (not downloaded again) until it does.
    public static func plan(local: [String: Double], cloud: [String: (modified: Double, deleted: Bool)],
                            pendingDeletes: Set<String> = []) -> [SyncAction] {
        makePlan(local: local, cloud: cloud, pendingDeletes: pendingDeletes)
    }

    /// Re-evaluates one planned action against state read at apply time. An open project cannot be downloaded over or
    /// removed, while a local edit newer than a cloud tombstone still wins.
    public static func action(id: String, localModified: Double?,
                              cloud: (modified: Double, deleted: Bool)?, isOpen: Bool = false,
                              pendingDelete: Bool = false) -> SyncAction? {
        guard !pendingDelete else { return nil }
        guard let cloud else {
            return localModified == nil ? nil : .upload(id)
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

    private static func makePlan(local: [String: Double], cloud: [String: (modified: Double, deleted: Bool)],
                                 pendingDeletes: Set<String>) -> [SyncAction] {
        var actions: [SyncAction] = []
        for (id, rec) in cloud.sorted(by: { $0.key < $1.key }) {
            if let next = action(id: id, localModified: local[id], cloud: rec,
                                 pendingDelete: pendingDeletes.contains(id)) { actions.append(next) }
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
