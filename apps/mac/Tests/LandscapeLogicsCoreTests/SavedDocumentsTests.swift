import Foundation
import Testing
@testable import LandscapeLogicsCore

/// Answers the requests the saved-documents code sends, and keeps them to check.
private final class DocumentsHTTP: CloudHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var queryRows: [[String: Any]] = []
    var pdf = Data("%PDF-1.4".utf8)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = lock.withLock { () -> (Int, Data) in
            requests.append(request)
            let url = request.url!.absoluteString
            if url.hasSuffix(":runQuery") { return (200, (try? JSONSerialization.data(withJSONObject: queryRows)) ?? Data()) }
            if url.contains("alt=media") { return (200, pdf) }
            if request.httpMethod == "DELETE" { return (404, Data(#"{"error":{"message":"Not Found"}}"#.utf8)) }
            return (200, Data("{}".utf8))
        }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct SavedDocumentsTests {
    /// A request body as text, with JSON's escaped slashes put back.
    private func text(_ request: URLRequest) -> String {
        String(decoding: request.httpBody ?? Data(), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
    }

    private func sample(id: String = "doc_1", createdAt: Date = Date(timeIntervalSince1970: 2)) -> SavedDocument {
        SavedDocuments.record(id: id, projectId: "prj_1", projectName: "Smith backyard", clientId: "cl_1", client: "Pat Smith",
                              kind: .proposal, quoteNumber: "  LL-2026-0042 ", fileName: "Smith - Proposal.pdf", bytes: 8,
                              total: 12_345.678, now: createdAt)
    }

    @Test func idsAndPathsAreSafe() throws {
        let id = SavedDocuments.newID()
        #expect(id.hasPrefix("doc_") && ProjectMedia.isSafeID(id))
        #expect(try SavedDocuments.objectPath(uid: "u1", projectId: "prj_1", id: "doc_1") == "users/u1/documents/prj_1/doc_1")
        #expect(throws: (any Error).self) { try SavedDocuments.objectPath(uid: "u1", projectId: "..", id: "doc_1") }
        #expect(throws: (any Error).self) { try SavedDocuments.objectPath(uid: "u1", projectId: "prj_1", id: "a/b") }
    }

    @Test func recordIsCleanedLikeTheWeb() {
        let d = sample()
        #expect(d.quoteNumber == "LL-2026-0042")
        #expect(d.total == 12_345.68)
        #expect(d.createdAt == 2000)
        #expect(d.title == "Client proposal · LL-2026-0042")
        let odd = SavedDocuments.record(id: "doc_2", projectId: "prj_1", projectName: "", clientId: "bad/id", client: "",
                                        kind: .plans, quoteNumber: "", fileName: "", bytes: -5, total: -3)
        #expect(odd.clientId == "" && odd.fileName == "document.pdf" && odd.bytes == 0 && odd.total == 0)
        #expect(odd.title == "Construction plans")
    }

    @Test func fieldsRoundTrip() throws {
        let d = sample()
        let raw = SavedDocuments.fields(d).mapValues(CloudProjects.firestoreValue)
        // Whole numbers go up as integers, as the rules want for bytes.
        #expect((raw["bytes"] as? [String: Any])?["integerValue"] as? String == "8")
        #expect((raw["kind"] as? [String: Any])?["stringValue"] as? String == "proposal")
        let back = try #require(SavedDocuments.parse(id: "doc_1", fields: CloudProjects.plainFields(raw)))
        #expect(back == d)
        #expect(SavedDocuments.parse(id: "doc_1", fields: ["schemaVersion": 1.0, "projectId": "prj_1", "kind": "other", "createdAt": 1.0]) == nil)
    }

    @Test func mergedIsNewestFirstWithoutRepeats() {
        let a = sample(id: "doc_a", createdAt: Date(timeIntervalSince1970: 1))
        let b = sample(id: "doc_b", createdAt: Date(timeIntervalSince1970: 3))
        #expect(SavedDocuments.merged([[a, b], [b]]).map(\.id) == ["doc_b", "doc_a"])
    }

    @Test func saveListDownloadAndDelete() async throws {
        let http = DocumentsHTTP()
        let d = sample()
        try await CloudSavedDocuments.save(uid: "u1", record: d, data: Data("%PDF-1.4".utf8), idToken: "tok", http: http)
        #expect(http.requests.count == 2)
        let upload = http.requests[0]
        #expect(upload.httpMethod == "POST" && upload.value(forHTTPHeaderField: "Authorization") == "Firebase tok")
        #expect(upload.url!.absoluteString.contains("name=users%2Fu1%2Fdocuments%2Fprj_1%2Fdoc_1"))
        #expect(text(upload).contains(#""contentType":"application/pdf""#))
        let commit = http.requests[1]
        #expect(commit.url!.absoluteString.hasSuffix(":commit"))
        #expect(text(commit).contains("users/u1/documents/doc_1"))

        http.queryRows = [["document": ["name": "projects/p/databases/(default)/documents/users/u1/documents/doc_1",
                                        "fields": SavedDocuments.fields(d).mapValues(CloudProjects.firestoreValue)]], ["readTime": "x"]]
        let listed = try await CloudSavedDocuments.list(uid: "u1", projectIds: ["prj_1", "prj_1"], clientId: "cl_1", idToken: "tok", http: http)
        #expect(listed == [d])
        // One lookup per design and one for the client.
        #expect(http.requests.filter { $0.url!.absoluteString.hasSuffix(":runQuery") }.count == 2)

        #expect(try await CloudSavedDocuments.download(uid: "u1", document: d, idToken: "tok", http: http) == Data("%PDF-1.4".utf8))
        // A file that's already gone is fine; the record is still deleted.
        try await CloudSavedDocuments.remove(uid: "u1", document: d, idToken: "tok", http: http)
        let last = try #require(http.requests.last)
        #expect(text(last).contains(#""delete""#))
    }

    @Test func tooBigIsRefused() async {
        let http = DocumentsHTTP()
        await #expect(throws: CloudError.self) {
            try await CloudSavedDocuments.save(uid: "u1", record: sample(), data: Data(count: SavedDocuments.maxBytes + 1), idToken: "tok", http: http)
        }
        #expect(http.requests.isEmpty)
    }
}
