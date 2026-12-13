// Studio's six appearance choices, shared by the native shell and account preference sync.

import Foundation

public enum StudioTheme: String, CaseIterable, Codable, Identifiable, Sendable {
    case dark
    case light
    case blueprint
    case terracotta
    case dusk
    case signal

    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .dark: "Landscape Logics"
        case .light: "Daylight"
        case .blueprint: "Blueprint"
        case .terracotta: "Terracotta"
        case .dusk: "Dusk"
        case .signal: "Signal"
        }
    }

    public var description: String {
        switch self {
        case .dark: "Forest & charcoal"
        case .light: "White & cobalt"
        case .blueprint: "Navy & cyan"
        case .terracotta: "Parchment & clay"
        case .dusk: "Plum & orchid"
        case .signal: "High contrast"
        }
    }

    /// Old and malformed saved values keep the original Mac behavior.
    public static func migrated(_ value: Any?) -> StudioTheme {
        (value as? String).flatMap(Self.init(rawValue:)) ?? .dark
    }
}

/// The versioned Firestore document at `users/{uid}/preferences/studio`.
public struct StudioPreference: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let studioTheme: StudioTheme
    /// Milliseconds since 1970, matching Studio's `modified` convention.
    public let modified: Int64

    public init(studioTheme: StudioTheme, modified: Int64) {
        self.schemaVersion = Self.currentSchemaVersion
        self.studioTheme = studioTheme
        self.modified = max(0, modified)
    }

    public static func parse(_ fields: [String: JSONValue]) -> StudioPreference? {
        guard Set(fields.keys) == ["schemaVersion", "studioTheme", "modified"],
              fields["schemaVersion"] == .number(Double(currentSchemaVersion)),
              let themeID = fields["studioTheme"]?.stringValue,
              let studioTheme = StudioTheme(rawValue: themeID),
              let number = fields["modified"]?.doubleValue,
              number.isFinite, number.rounded() == number, number >= 0,
              number <= Double(Int64.max) else { return nil }
        return StudioPreference(studioTheme: studioTheme, modified: Int64(number))
    }

    public var jsonValues: [String: JSONValue] {
        [
            "schemaVersion": .number(Double(schemaVersion)),
            "studioTheme": .string(studioTheme.rawValue),
            "modified": .number(Double(modified)),
        ]
    }

    public var firestoreFields: [String: Any] {
        [
            "schemaVersion": schemaVersion,
            "studioTheme": studioTheme.rawValue,
            "modified": modified,
        ]
    }
}

public enum StudioPreferenceAction: Equatable, Sendable {
    case applyRemote(StudioPreference)
    case uploadLocal(StudioPreference)
    case none
}

public enum StudioPreferenceSyncPlan: Sendable {
    public static func action(local: StudioPreference?, remote: StudioPreference?) -> StudioPreferenceAction {
        switch (local, remote) {
        case let (local?, remote?) where remote.modified > local.modified:
            .applyRemote(remote)
        case let (local?, remote?) where local.modified > remote.modified:
            .uploadLocal(local)
        case let (local, remote?):
            // A timestamp tie belongs to the cloud copy. This also prevents two devices
            // from repeatedly replacing one another after a clock collision.
            remote == local ? .none : .applyRemote(remote)
        case let (local?, nil):
            .uploadLocal(local)
        case (nil, nil):
            .none
        }
    }
}

/// A local record includes the upload bit; only `preference` is sent to Firestore.
public struct StoredStudioPreference: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public var preference: StudioPreference
    public var pendingUpload: Bool

    public init(preference: StudioPreference, pendingUpload: Bool = false) {
        schemaVersion = StudioPreference.currentSchemaVersion
        self.preference = preference
        self.pendingUpload = pendingUpload
    }
}

public enum StudioPreferenceStorage {
    public static func key(uid: String) -> String {
        "groundwork.studioPreference.v1.\(uid)"
    }

    /// Earlier experiments stored the raw theme ID. Keep accepting both account-scoped and global forms.
    static func legacyKeys(uid: String) -> [String] {
        ["groundwork.studioTheme.\(uid)", "groundwork.studioTheme", "groundwork.appearance.\(uid)"]
    }

    public static func load(uid: String, defaults: UserDefaults = .standard) -> StoredStudioPreference {
        if let data = defaults.data(forKey: key(uid: uid)),
           let stored = try? JSONDecoder().decode(StoredStudioPreference.self, from: data),
           stored.schemaVersion == StudioPreference.currentSchemaVersion,
           stored.preference.schemaVersion == StudioPreference.currentSchemaVersion {
            return stored
        }
        for oldKey in legacyKeys(uid: uid) {
            guard let old = defaults.string(forKey: oldKey) else { continue }
            let migrated = StoredStudioPreference(
                preference: StudioPreference(studioTheme: StudioTheme.migrated(old), modified: 0)
            )
            save(migrated, uid: uid, defaults: defaults)
            defaults.removeObject(forKey: oldKey)
            return migrated
        }
        return StoredStudioPreference(preference: StudioPreference(studioTheme: .dark, modified: 0))
    }

    public static func save(_ stored: StoredStudioPreference, uid: String, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: key(uid: uid))
    }

    public static func remove(uid: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(uid: uid))
    }
}
