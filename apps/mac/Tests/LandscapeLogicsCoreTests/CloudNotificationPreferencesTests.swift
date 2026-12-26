import Foundation
import Testing
@testable import LandscapeLogicsCore

struct CloudNotificationPreferencesTests {
    @Test func feedbackEmailIsOnUnlessTurnedOff() {
        #expect(CloudNotificationPreferences.feedbackEmail(from: nil))
        #expect(CloudNotificationPreferences.feedbackEmail(from: [:]))
        #expect(CloudNotificationPreferences.feedbackEmail(from: ["feedbackEmail": .bool(true)]))
        #expect(!CloudNotificationPreferences.feedbackEmail(from: ["feedbackEmail": .bool(false)]))
    }

    @Test func writeSendsExactlyTheRuleFieldsWithANewerModified() {
        let f = CloudNotificationPreferences.fields(feedbackEmail: false, previousModified: 5_000_000_000_000, now: Date(timeIntervalSince1970: 1))
        #expect(Set(f.keys) == ["schemaVersion", "feedbackEmail", "modified"])
        #expect(f["feedbackEmail"] as? Bool == false)
        #expect(f["modified"] as? Double == 5_000_000_000_001)
    }

    @Test func roundTripsThroughFirestore() async throws {
        let fs = ShareFirestore()
        #expect(try await CloudNotificationPreferences.readFeedbackEmail(uid: "alice", idToken: "t", http: fs))
        try await CloudNotificationPreferences.writeFeedbackEmail(false, uid: "alice", idToken: "t", http: fs)
        #expect(fs.plain("users/alice/preferences/notifications")?["feedbackEmail"] as? Bool == false)
        #expect(try await !CloudNotificationPreferences.readFeedbackEmail(uid: "alice", idToken: "t", http: fs))
        try await CloudNotificationPreferences.writeFeedbackEmail(true, uid: "alice", idToken: "t", http: fs)
        #expect(try await CloudNotificationPreferences.readFeedbackEmail(uid: "alice", idToken: "t", http: fs))
    }
}
