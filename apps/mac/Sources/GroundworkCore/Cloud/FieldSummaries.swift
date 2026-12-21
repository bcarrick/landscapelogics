// Reviewed AI field summaries saved by Landscape Logics Field (iOS/Android), read-only here as in the web app
// (src/cloud/fieldSummaries.ts there):
//
//   users/{uid}/projects/{projectId}/fieldSummaries/{mobile UUID}   { schemaVersion: 1, text, visitId, reviewedAt }
//
// firestore.rules makes them create-only and readable only by the owning account while the project is active.

import Foundation

public struct FieldSummary: Equatable, Sendable, Identifiable {
    public let id: String
    public let text: String
    public let visitId: String
    /// When it was reviewed on the phone, or nil if the server hasn't stamped it yet.
    public let reviewedAt: Date?

    public init(id: String, text: String, visitId: String, reviewedAt: Date?) {
        self.id = id
        self.text = text
        self.visitId = visitId
        self.reviewedAt = reviewedAt
    }
}

public enum FieldSummaries {
    public enum LoadError: Error, Equatable {
        /// The account can't read them: the project was deleted, or belongs to another account.
        case denied
    }

    /// A project's reviewed summaries, newest first (ones without a timestamp last), as the web app lists them.
    public static func list(uid: String, projectID: String, idToken: String, http: CloudHTTP) async throws -> [FieldSummary] {
        do {
            let docs = try await CloudProjects.listDocuments("users/\(uid)/projects/\(projectID)/fieldSummaries", idToken: idToken, http: http)
            return sorted(docs.map { id, fields in
                FieldSummary(id: id, text: fields["text"] as? String ?? "", visitId: fields["visitId"] as? String ?? "",
                             reviewedAt: FirestoreREST.date((fields["reviewedAt"] as? String).map(JSONValue.string)))
            })
        } catch CloudError.server(403, _) {
            throw LoadError.denied
        }
    }

    /// A design's reviewed briefs, newest first: its own, and for a design imported from a Field visit, the ones the
    /// phone saved for that visit on its linked project (VisitNotes.sources). The linked project being unreadable
    /// (deleted, say) leaves the design's own briefs; the design's own being unreadable throws as `list` does.
    public static func list(uid: String, projectID: String, fieldVisit: FieldVisitOrigin?, idToken: String,
                            http: CloudHTTP) async throws -> [FieldSummary] {
        var lists: [(source: VisitNotes.Source, items: [FieldSummary])] = []
        for (i, source) in VisitNotes.sources(projectID: projectID, fieldVisit: fieldVisit).enumerated() {
            do {
                let items = try await list(uid: uid, projectID: source.projectID, idToken: idToken, http: http)
                lists.append((source, items))
            } catch where i > 0 {
                lists.append((source, []))
            }
        }
        return VisitNotes.merge(lists)
    }

    static func sorted(_ items: [FieldSummary]) -> [FieldSummary] {
        items.sorted { a, b in
            switch (a.reviewedAt, b.reviewedAt) {
            case let (x?, y?): x > y
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): a.id < b.id
            }
        }
    }
}
