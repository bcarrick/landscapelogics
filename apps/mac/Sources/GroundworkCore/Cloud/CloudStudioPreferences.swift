// The account's Studio appearance in Firestore, kept separate from project and client sync.

import Foundation

public enum CloudStudioPreferences {
    public static func read(uid: String, idToken: String, http: CloudHTTP) async throws -> StudioPreference? {
        guard FieldVisits.isSafeSegment(uid) else { throw CloudError.interrupted }
        guard let fields = try await FirestoreREST.getDocument(
            path(uid: uid), idToken: idToken, http: http
        ) else { return nil }
        return StudioPreference.parse(fields)
    }

    public static func write(_ preference: StudioPreference, uid: String, idToken: String, http: CloudHTTP) async throws {
        guard FieldVisits.isSafeSegment(uid),
              preference.schemaVersion == StudioPreference.currentSchemaVersion else {
            throw CloudError.interrupted
        }
        try await CloudProjects.commit(
            [CloudProjects.update(path(uid: uid), preference.firestoreFields)],
            idToken: idToken,
            http: http
        )
    }

    public static func path(uid: String) -> String {
        "users/\(uid)/preferences/studio"
    }
}
