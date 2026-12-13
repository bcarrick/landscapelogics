import Foundation

/// The persisted CRM data that is global to this Mac plus the client directories isolated by account.
public struct CRMDatabase: Codable, Equatable, Sendable {
    /// Before account partitioning this was the only client list. It is now the signed-out/local list.
    public var clients: [ClientRecord] = []
    public var accountClients: [String: [ClientRecord]] = [:]
    /// Old files do not have this key. Their one-time client list belongs to the first verified account.
    public var legacyClientsMigrated: Bool = true
    public var brand: CompanyBrandProfile = CompanyBrandProfile()
    public var watchedFolders: [String] = []

    public init(
        clients: [ClientRecord] = [],
        accountClients: [String: [ClientRecord]] = [:],
        legacyClientsMigrated: Bool = true,
        brand: CompanyBrandProfile = CompanyBrandProfile(),
        watchedFolders: [String] = []
    ) {
        self.clients = clients
        self.accountClients = accountClients
        self.legacyClientsMigrated = legacyClientsMigrated
        self.brand = brand
        self.watchedFolders = watchedFolders
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        clients = try container.decodeIfPresent([ClientRecord].self, forKey: .clients) ?? []
        accountClients = try container.decodeIfPresent([String: [ClientRecord]].self, forKey: .accountClients) ?? [:]
        legacyClientsMigrated = try container.decodeIfPresent(Bool.self, forKey: .legacyClientsMigrated) ?? false
        brand = try container.decodeIfPresent(CompanyBrandProfile.self, forKey: .brand) ?? CompanyBrandProfile()
        watchedFolders = try container.decodeIfPresent([String].self, forKey: .watchedFolders) ?? []
    }

    /// Returns the clients for a verified account, migrating the pre-partition list exactly once.
    public mutating func activateAccount(_ uid: String) -> [ClientRecord] {
        if !legacyClientsMigrated {
            accountClients[uid] = clients
            clients = []
            legacyClientsMigrated = true
        }
        return accountClients[uid] ?? []
    }

    public func clients(forAccount uid: String?) -> [ClientRecord] {
        guard let uid else { return clients }
        return accountClients[uid] ?? []
    }

    public mutating func setClients(_ records: [ClientRecord], forAccount uid: String?) {
        if let uid {
            accountClients[uid] = records
        } else {
            clients = records
        }
    }

    /// Removes old persisted account project roots. These are active-account scan inputs, never global preferences.
    @discardableResult
    public mutating func purgeAccountProjectFolders() -> Bool {
        let before = watchedFolders
        watchedFolders.removeAll { Self.isAccountProjectsFolder($0) }
        return watchedFolders != before
    }

    /// The active account's project root is supplied only for this scan; it is deliberately absent from persistence.
    public func projectScanFolders(accountProjectsFolder: String?) -> [String] {
        let cleaned = watchedFolders.filter { !Self.isAccountProjectsFolder($0) }
        var result: [String] = []
        for path in cleaned + [accountProjectsFolder].compactMap({ $0 }) {
            let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
            if !result.contains(standardized) { result.append(standardized) }
        }
        return result
    }

    public static func isAccountProjectsFolder(_ path: String) -> Bool {
        let components = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard components.count >= 4 else { return false }
        let tail = components.suffix(4)
        return tail[tail.startIndex] == "Landscape Logics for Mac"
            && tail[tail.index(after: tail.startIndex)] == "Account"
            && !tail[tail.index(tail.startIndex, offsetBy: 2)].isEmpty
            && tail[tail.index(before: tail.endIndex)] == "Projects"
    }
}
