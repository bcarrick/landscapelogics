// The account's email switches in Firestore: users/{uid}/preferences/notifications, the same document the web app's
// Share dialog writes (getFeedbackEmail / setFeedbackEmail in packages/studio src/share/shareCloud.ts). The
// feedbackEmail Cloud Function reads it before emailing the designer about homeowner feedback; a missing document
// means on.

import Foundation

public enum CloudNotificationPreferences {
    public static let schemaVersion = 1

    public static func path(uid: String) -> String {
        "users/\(uid)/preferences/notifications"
    }

    /// Whether homeowner feedback is emailed. On unless the document says false.
    public static func feedbackEmail(from fields: [String: JSONValue]?) -> Bool {
        if case .bool(false)? = fields?["feedbackEmail"] { return false }
        return true
    }

    /// The `modified` stored with the switch, in milliseconds, or 0.
    static func modified(from fields: [String: JSONValue]?) -> Double {
        fields?["modified"]?.doubleValue ?? 0
    }

    /// The fields a write sends: the rules want exactly these three, and a newer `modified` than the stored one.
    public static func fields(feedbackEmail: Bool, previousModified: Double, now: Date = Date()) -> [String: Any] {
        let ms = max((now.timeIntervalSince1970 * 1000).rounded(), previousModified + 1)
        return ["schemaVersion": schemaVersion, "feedbackEmail": feedbackEmail, "modified": ms]
    }

    public static func readFeedbackEmail(uid: String, idToken: String, http: CloudHTTP) async throws -> Bool {
        guard FieldVisits.isSafeSegment(uid) else { throw CloudError.interrupted }
        return feedbackEmail(from: try await FirestoreREST.getDocument(path(uid: uid), idToken: idToken, http: http))
    }

    public static func writeFeedbackEmail(_ on: Bool, uid: String, idToken: String, http: CloudHTTP, now: Date = Date()) async throws {
        guard FieldVisits.isSafeSegment(uid) else { throw CloudError.interrupted }
        let current = try await FirestoreREST.getDocument(path(uid: uid), idToken: idToken, http: http)
        try await CloudProjects.commit(
            [CloudProjects.update(path(uid: uid), fields(feedbackEmail: on, previousModified: modified(from: current), now: now))],
            idToken: idToken,
            http: http
        )
    }
}
