import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct StudioAppearanceTests {
    @Test func themeMetadataExactlyMatchesStudio() {
        #expect(StudioTheme.allCases.map(\.id) == ["dark", "light", "blueprint", "terracotta", "dusk", "signal"])
        #expect(StudioTheme.allCases.map(\.name) == ["Landscape Logics", "Daylight", "Blueprint", "Terracotta", "Dusk", "Signal"])
        #expect(StudioTheme.allCases.map(\.description) == [
            "Forest & charcoal", "White & cobalt", "Navy & cyan", "Parchment & clay", "Plum & orchid", "High contrast",
        ])
        #expect(StudioTheme.migrated("unknown") == .dark)
        #expect(StudioTheme.migrated(nil) == .dark)
    }

    @Test func preferenceParsesAndSerializesTheVersionedShape() throws {
        let preference = StudioPreference(studioTheme: .terracotta, modified: 1_796_572_123)
        #expect(preference.jsonValues == [
            "schemaVersion": .number(1),
            "studioTheme": .string("terracotta"),
            "modified": .number(1_796_572_123),
        ])
        #expect(StudioPreference.parse(preference.jsonValues) == preference)
        let encoded = try JSONEncoder().encode(preference)
        #expect(try JSONDecoder().decode(StudioPreference.self, from: encoded) == preference)
        #expect(preference.firestoreFields.keys.sorted() == ["modified", "schemaVersion", "studioTheme"])
    }

    @Test func malformedOrFuturePreferencesAreIgnored() {
        #expect(StudioPreference.parse(["schemaVersion": .number(2), "studioTheme": .string("dark"), "modified": .number(1)]) == nil)
        #expect(StudioPreference.parse(["schemaVersion": .number(1), "studioTheme": .string("unknown"), "modified": .number(1)]) == nil)
        #expect(StudioPreference.parse(["schemaVersion": .number(1), "studioTheme": .string("dark"), "modified": .number(1.5)]) == nil)
        #expect(StudioPreference.parse(["schemaVersion": .number(1), "studioTheme": .string("dark"), "modified": .number(-1)]) == nil)
        #expect(StudioPreference.parse([
            "schemaVersion": .number(1), "studioTheme": .string("dark"), "modified": .number(1), "extra": .bool(true),
        ]) == nil)
    }

    @Test func legacyRawThemeMigratesToTheVersionedAccountRecord() throws {
        let suite = "StudioAppearanceMigration-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("blueprint", forKey: "groundwork.studioTheme")

        let stored = StudioPreferenceStorage.load(uid: "account-a", defaults: defaults)
        #expect(stored.preference.studioTheme == .blueprint)
        #expect(stored.preference.modified == 0)
        #expect(!stored.pendingUpload)
        let persisted = try JSONDecoder().decode(
            StoredStudioPreference.self,
            from: try #require(defaults.data(forKey: StudioPreferenceStorage.key(uid: "account-a")))
        )
        #expect(persisted == stored)
    }

    @Test func newerRemoteWinsAndNewerLocalUploads() {
        let local = StudioPreference(studioTheme: .light, modified: 20)
        let remote = StudioPreference(studioTheme: .dusk, modified: 30)
        #expect(StudioPreferenceSyncPlan.action(local: local, remote: remote) == .applyRemote(remote))
        #expect(StudioPreferenceSyncPlan.action(
            local: StudioPreference(studioTheme: .signal, modified: 40), remote: remote
        ) == .uploadLocal(StudioPreference(studioTheme: .signal, modified: 40)))
        #expect(StudioPreferenceSyncPlan.action(local: local, remote: local) == .none)
        #expect(StudioPreferenceSyncPlan.action(local: nil, remote: remote) == .applyRemote(remote))
        #expect(StudioPreferenceSyncPlan.action(local: local, remote: nil) == .uploadLocal(local))
    }

    @Test func localPreferenceAndPendingWritesArePartitionedByAccount() throws {
        let suite = "StudioAppearanceAccounts-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = StoredStudioPreference(
            preference: StudioPreference(studioTheme: .terracotta, modified: 100),
            pendingUpload: true
        )
        StudioPreferenceStorage.save(a, uid: "account-a", defaults: defaults)
        StudioPreferenceStorage.save(
            StoredStudioPreference(preference: StudioPreference(studioTheme: .signal, modified: 200)),
            uid: "account-b",
            defaults: defaults
        )

        #expect(StudioPreferenceStorage.key(uid: "account-a") != StudioPreferenceStorage.key(uid: "account-b"))
        #expect(StudioPreferenceStorage.load(uid: "account-a", defaults: defaults) == a)
        #expect(StudioPreferenceStorage.load(uid: "account-b", defaults: defaults).preference.studioTheme == .signal)
        #expect(StudioPreferenceStorage.load(uid: "account-c", defaults: defaults).preference.studioTheme == .dark)
    }

    @Test func cloudPreferenceUsesTheAccountDocumentAndExactShape() async throws {
        let fs = FakeFirestore()
        let preference = StudioPreference(studioTheme: .blueprint, modified: 1234)
        try await CloudStudioPreferences.write(preference, uid: "u1", idToken: "token", http: fs)
        #expect(try await CloudStudioPreferences.read(uid: "u1", idToken: "token", http: fs) == preference)
        let stored = try #require(fs.docs[fs.prefix + "users/u1/preferences/studio"])
        #expect((stored["schemaVersion"] as? [String: Any])?["integerValue"] as? String == "1")
        #expect((stored["studioTheme"] as? [String: Any])?["stringValue"] as? String == "blueprint")
        #expect((stored["modified"] as? [String: Any])?["integerValue"] as? String == "1234")
    }
}
