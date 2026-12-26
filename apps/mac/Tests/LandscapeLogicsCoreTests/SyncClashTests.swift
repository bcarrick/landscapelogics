import Foundation
import Testing
@testable import LandscapeLogicsCore

/// Two-device clashes: a design changed on this Mac and in the account since the last sync is kept twice, never
/// last-write-wins (the web app's projectSyncDecision does the same).
@Suite struct SyncClashTests {
    @Test func clashNeedsBothSidesChangedSinceTheBase() {
        #expect(SyncPlan.clash(localModified: 300, cloudModified: 200, base: 100))
        #expect(SyncPlan.clash(localModified: 150, cloudModified: 200, base: 100))   // clocks don't decide
        #expect(!SyncPlan.clash(localModified: 300, cloudModified: 100, base: 100))  // only this Mac changed
        #expect(!SyncPlan.clash(localModified: 100, cloudModified: 300, base: 100))  // only the account changed
        #expect(!SyncPlan.clash(localModified: 200, cloudModified: 200, base: 100))  // same copy
        #expect(!SyncPlan.clash(localModified: 300, cloudModified: 200, base: nil))  // never synced: old rules
        #expect(!SyncPlan.clash(localModified: nil, cloudModified: 200, base: 100))
    }

    @Test func clashIsAConflictNotAnOverwrite() {
        #expect(SyncPlan.action(id: "p", localModified: 300, cloud: (200, false), base: 100) == .conflict("p"))
        #expect(SyncPlan.action(id: "p", localModified: 150, cloud: (200, false), base: 100) == .conflict("p"))
        // Without a base, the newest still wins as before.
        #expect(SyncPlan.action(id: "p", localModified: 300, cloud: (200, false)) == .upload("p"))
        #expect(SyncPlan.action(id: "p", localModified: 150, cloud: (200, false)) == .download("p"))
        // Only one side changed: ordinary sync.
        #expect(SyncPlan.action(id: "p", localModified: 300, cloud: (100, false), base: 100) == .upload("p"))
        #expect(SyncPlan.action(id: "p", localModified: 100, cloud: (300, false), base: 100) == .download("p"))
        // A pending delete still wins.
        #expect(SyncPlan.action(id: "p", localModified: 300, cloud: (200, false), pendingDelete: true, base: 100) == nil)
    }

    @Test func editedHereButDeletedElsewhereKeepsTheEdits() {
        #expect(SyncPlan.action(id: "p", localModified: 150, cloud: (200, true), base: 100) == .upload("p"))
        // Not edited here since the sync: the delete removes it.
        #expect(SyncPlan.action(id: "p", localModified: 100, cloud: (200, true), base: 100) == .removeLocal("p"))
    }

    @Test func planUsesBases() {
        let plan = SyncPlan.plan(local: ["a": 300, "b": 300], cloud: ["a": (200, false), "b": (200, false)],
                                 bases: ["a": 100])
        #expect(plan == [.conflict("a"), .upload("b")])
    }

    @Test func basesArePerAccount() throws {
        let defaults = try #require(UserDefaults(suiteName: "SyncClashTests.\(UUID().uuidString)"))
        AccountSyncBases.set("p1", 100, uid: "u1", defaults: defaults)
        AccountSyncBases.merge(["p2": 200, "p3": 300], uid: "u1", defaults: defaults)
        #expect(AccountSyncBases.all(uid: "u1", defaults: defaults) == ["p1": 100, "p2": 200, "p3": 300])
        #expect(AccountSyncBases.base("p1", uid: "u2", defaults: defaults) == nil)
        AccountSyncBases.set("p1", nil, uid: "u1", defaults: defaults)
        #expect(AccountSyncBases.base("p1", uid: "u1", defaults: defaults) == nil)
        #expect(AccountSyncBases.base("p2", uid: "u1", defaults: defaults) == 200)
    }

    @Test func conflictedCopyName() {
        let day = Date(timeIntervalSince1970: 1_797_500_000)   // Dec 17, 2026
        let name = SyncPlan.conflictedCopyName("Patio", now: day, locale: Locale(identifier: "en_US"))
        #expect(name.hasPrefix("Patio (conflicted copy, Dec"))
        #expect(SyncPlan.conflictedCopyName("", now: day, locale: Locale(identifier: "en_US")).hasPrefix("Project (conflicted copy"))
        #expect(SyncPlan.conflictedCopyName(String(repeating: "x", count: 2000), now: day).count == 1000)
    }

    @Test func conflictIsAVersionReason() {
        #expect(DesignVersionReason(rawValue: "conflict") == .conflict)
        #expect(DesignVersionReason.conflict.label == "Kept from a two-device clash")
    }
}
