import Foundation
import Testing
@testable import GroundworkCore

/// Answers the requests the versions code sends, and keeps them to check.
private final class VersionsHTTP: CloudHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var queryRows: [[String: Any]] = []
    var body = Data(#"{"objects":[]}"#.utf8)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, data) = lock.withLock { () -> (Int, Data) in
            requests.append(request)
            let url = request.url!.absoluteString
            if url.hasSuffix(":runQuery") { return (200, (try? JSONSerialization.data(withJSONObject: queryRows)) ?? Data()) }
            if url.contains("alt=media") { return (200, body) }
            if request.httpMethod == "DELETE" { return (404, Data(#"{"error":{"message":"Not Found"}}"#.utf8)) }
            return (200, Data("{}".utf8))
        }
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct DesignVersionsTests {
    private func text(_ request: URLRequest) -> String {
        String(decoding: request.httpBody ?? Data(), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
    }

    private func project() -> Project {
        var p = Project.new(name: "Smith backyard")
        p.id = "prj_1"
        p.modified = 1_234.4
        var crm = ProjectCRM()
        crm.clientID = "cl_1"
        p.crm = crm
        return p
    }

    private func sample(id: String = "ver_1", reason: DesignVersionReason = .proposal, label: String = "",
                        createdAt: Date = Date(timeIntervalSince1970: 2)) -> DesignVersion {
        DesignVersions.record(id: id, project: project(), client: "Pat Smith", reason: reason, label: label,
                              quoteNumber: "  LL-2026-0042 ", bytes: 14, now: createdAt)
    }

    @Test func idsAndPathsAreSafe() throws {
        let id = DesignVersions.newID()
        #expect(id.hasPrefix("ver_") && ProjectMedia.isSafeID(id))
        #expect(try DesignVersions.objectPath(uid: "u1", projectId: "prj_1", id: "ver_1") == "users/u1/versions/prj_1/ver_1")
        #expect(throws: (any Error).self) { try DesignVersions.objectPath(uid: "u1", projectId: "..", id: "ver_1") }
        #expect(throws: (any Error).self) { try DesignVersions.objectPath(uid: "u1", projectId: "prj_1", id: "a/b") }
    }

    @Test func recordAndTitlesMatchTheWeb() {
        let v = sample()
        #expect(v.quoteNumber == "LL-2026-0042" && v.clientId == "cl_1" && v.modified == 1_234 && v.createdAt == 2000)
        #expect(v.title == "Client proposal made · LL-2026-0042")
        #expect(sample(reason: .manual).title == "Saved version")
        #expect(sample(reason: .manual, label: "  Shown to Pat Tuesday ").title == "Shown to Pat Tuesday")
        #expect(sample(reason: .restore).title == "Before a restore")
    }

    @Test func fieldsRoundTrip() throws {
        let v = sample()
        let raw = DesignVersions.fields(v).mapValues(CloudProjects.firestoreValue)
        #expect((raw["bytes"] as? [String: Any])?["integerValue"] as? String == "14")
        #expect((raw["reason"] as? [String: Any])?["stringValue"] as? String == "proposal")
        let back = try #require(DesignVersions.parse(id: "ver_1", fields: CloudProjects.plainFields(raw)))
        #expect(back == v)
        #expect(DesignVersions.parse(id: "ver_1", fields: ["schemaVersion": 1.0, "projectId": "prj_1", "reason": "other", "createdAt": 1.0]) == nil)
    }

    @Test func sortedIsNewestFirst() {
        let a = sample(id: "ver_a", createdAt: Date(timeIntervalSince1970: 1))
        let b = sample(id: "ver_b", createdAt: Date(timeIntervalSince1970: 3))
        #expect(DesignVersions.sorted([a, b]).map(\.id) == ["ver_b", "ver_a"])
    }

    @Test func restoredKeepsNameIdAndPipeline() {
        var current = project()
        current.name = "Smith backyard (final)"
        current.crm?.stage = .approved
        var old = Project.new(name: "Old name")
        old.id = "prj_other"
        old.crm = nil
        let now = Date(timeIntervalSince1970: 100)
        let p = DesignVersions.restored(current: current, version: old, takenAt: Date(timeIntervalSince1970: 50), now: now)
        #expect(p.id == "prj_1" && p.name == "Smith backyard (final)" && p.created == current.created)
        #expect(p.modified == 100_000)
        #expect(p.crm?.stage == .approved && p.crm?.clientID == "cl_1")
        #expect(p.crm?.activities.first?.text.hasPrefix("Restored the design from the version saved") == true)
        var bare = current
        bare.crm = nil
        #expect(DesignVersions.restored(current: bare, version: current, takenAt: now, now: now).crm == nil)
    }

    @Test func saveListDownloadAndDelete() async throws {
        let http = VersionsHTTP()
        let v = sample()
        try await CloudDesignVersions.save(uid: "u1", record: v, webJSON: Data(#"{"objects":[]}"#.utf8), idToken: "tok", http: http)
        #expect(http.requests.count == 2)
        let upload = http.requests[0]
        #expect(upload.url!.absoluteString.contains("name=users%2Fu1%2Fversions%2Fprj_1%2Fver_1"))
        #expect(text(upload).contains(#""contentType":"application/json""#))
        #expect(text(http.requests[1]).contains("users/u1/versions/ver_1"))

        http.queryRows = [["document": ["name": "projects/p/databases/(default)/documents/users/u1/versions/ver_1",
                                        "fields": DesignVersions.fields(v).mapValues(CloudProjects.firestoreValue)]], ["readTime": "x"]]
        #expect(try await CloudDesignVersions.list(uid: "u1", projectId: "prj_1", idToken: "tok", http: http) == [v])
        #expect(text(http.requests.last!).contains(#""collectionId":"versions""#))
        #expect(try await CloudDesignVersions.download(uid: "u1", version: v, idToken: "tok", http: http) == http.body)
        try await CloudDesignVersions.remove(uid: "u1", version: v, idToken: "tok", http: http)
        #expect(text(http.requests.last!).contains(#""delete""#))
    }

    @Test func tooBigIsRefused() async {
        let http = VersionsHTTP()
        await #expect(throws: CloudError.self) {
            try await CloudDesignVersions.save(uid: "u1", record: sample(), webJSON: Data(count: DesignVersions.maxBytes + 1), idToken: "tok", http: http)
        }
        #expect(http.requests.isEmpty)
    }
}
