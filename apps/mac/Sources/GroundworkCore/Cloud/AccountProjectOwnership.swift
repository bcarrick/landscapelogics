import Foundation

/// Classifies project documents by the account-specific folder that owns them.
public enum AccountProjectOwnership {
    public static func accountUID(in fileURL: URL?) -> String? {
        guard let fileURL, fileURL.isFileURL else { return nil }
        let components = fileURL.standardizedFileURL.pathComponents
        for account in components.indices where components[account] == "Account" {
            guard account > components.startIndex,
                  account + 3 < components.count,
                  components[account - 1] == "Landscape Logics for Mac",
                  components[account + 2] == "Projects" else { continue }
            let uid = components[account + 1]
            if FieldVisits.isSafeSegment(uid) { return uid }
        }
        return nil
    }

    /// Local documents remain available to every account; account documents are visible only to their owner.
    public static func canDisplay(_ fileURL: URL?, forAccountUID activeUID: String?) -> Bool {
        guard let ownerUID = accountUID(in: fileURL) else { return true }
        return ownerUID == activeUID
    }
}

/// The pure result of closing account-owned editors before an identity can be cleared.
public enum AccountIdentityTransition: Equatable, Sendable {
    case ready
    case cancelled
    case blockedByOpenWindows(Int)

    public var canClearIdentity: Bool { self == .ready }

    public static func state(
        forAccountUID requestedUID: String?,
        openDocumentURLs: [URL],
        closeCancelled: Bool
    ) -> Self {
        if closeCancelled { return .cancelled }
        let remaining = openDocumentURLs.reduce(into: 0) { count, url in
            guard let owner = AccountProjectOwnership.accountUID(in: url) else { return }
            if requestedUID == nil || owner == requestedUID { count += 1 }
        }
        return remaining == 0 ? .ready : .blockedByOpenWindows(remaining)
    }
}
