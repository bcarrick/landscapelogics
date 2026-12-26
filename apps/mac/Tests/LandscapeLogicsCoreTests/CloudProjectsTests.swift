import Foundation
import Testing
@testable import LandscapeLogicsCore

/// An in-memory Firestore that answers the REST calls CloudProjects makes: list, get and commit.
final class FakeFirestore: CloudHTTP, @unchecked Sendable {
    private let lock = NSLock()
    /// Full document name → typed fields.
    private(set) var docs: [String: [String: Any]] = [:]
    var commits = 0
    let prefix = "projects/\(CloudConfig.projectID)/databases/(default)/documents/"
    private var addAfterNextCommit: [String: [String: Any]] = [:]

    /// Stores a document directly (typed fields), as another app would have written it.
    func put(_ path: String, _ fields: [String: Any]) async throws {
        lock.withLock { docs[prefix + path] = fields }
    }

    func addAfterNextCommit(_ path: String, fields: [String: Any]) {
        lock.withLock { addAfterNextCommit[prefix + path] = fields }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = lock.withLock { handle(request) }
        return (try JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func handle(_ request: URLRequest) -> (Int, Any) {
        let url = request.url!.absoluteString
        if url.hasSuffix(":commit") {
            commits += 1
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody!)) as? [String: Any] ?? [:]
            for write in body["writes"] as? [[String: Any]] ?? [] {
                if let u = write["update"] as? [String: Any], let name = u["name"] as? String { docs[name] = u["fields"] as? [String: Any] ?? [:] }
                if let name = write["delete"] as? String { docs[name] = nil }
            }
            for (name, fields) in addAfterNextCommit { docs[name] = fields }
            addAfterNextCommit.removeAll()
            return (200, [:])
        }
        let path = String(request.url!.path.split(separator: "/documents/", maxSplits: 1).last ?? "")
        let full = prefix + (path.removingPercentEncoding ?? path)
        if let fields = docs[full] { return (200, ["name": full, "fields": fields]) }
        // A collection: its direct children.
        let children = docs.filter { name, _ in
            guard name.hasPrefix(full + "/") else { return false }
            return !name.dropFirst(full.count + 1).contains("/")
        }
        if children.isEmpty && path.split(separator: "/").count % 2 == 0 { return (404, ["error": ["message": "not found"]]) }
        return (200, ["documents": children.map { ["name": $0.key, "fields": $0.value] }])
    }
}

@Suite struct CloudProjectsTests {
    let uid = "u1"

    @Test func uploadListDownloadAndReplace() async throws {
        let fs = FakeFirestore()
        let json = Data(#"{"id":"p1","name":"Back yard","objects":[]}"#.utf8)
        let meta: [String: Any] = ["id": "p1", "name": "Back yard", "modified": 1000.0, "objects": 0, "estimateTotal": 1234.5]
        try await CloudProjects.upload(uid: uid, projectID: "p1", json: json, meta: meta, modified: 1000, idToken: "t", http: fs, now: Date(timeIntervalSince1970: 5))
        var records = try await CloudProjects.listProjects(uid: uid, idToken: "t", http: fs)
        #expect(records.count == 1)
        let r = try #require(records.first)
        #expect(r.id == "p1" && r.modified == 1000 && r.version == 5000 && r.chunks == 1 && !r.deleted && r.name == "Back yard")
        #expect(r.meta["estimateTotal"] as? Double == 1234.5)
        // Whole numbers are written as integers, like the web SDK.
        let stored = try #require(fs.docs[fs.prefix + "users/u1/projects/p1"])
        #expect((stored["modified"] as? [String: Any])?["integerValue"] as? String == "1000")
        #expect(try await CloudProjects.download(uid: uid, record: r, idToken: "t", http: fs) == json)

        // A new version replaces the old chunks.
        let json2 = Data(#"{"id":"p1","name":"Back yard 2","objects":[]}"#.utf8)
        try await CloudProjects.upload(uid: uid, projectID: "p1", json: json2, meta: meta, modified: 2000, idToken: "t", http: fs, now: Date(timeIntervalSince1970: 6))
        records = try await CloudProjects.listProjects(uid: uid, idToken: "t", http: fs)
        #expect(try await CloudProjects.download(uid: uid, record: records[0], idToken: "t", http: fs) == json2)
        #expect(fs.docs.keys.filter { $0.contains("/chunks/") } == [fs.prefix + "users/u1/projects/p1/chunks/6000_0"])
    }

    @Test func theThumbnailTravelsInTheSummary() async throws {
        let fs = FakeFirestore()
        let thumb = "data:image/jpeg;base64,/9j/4AAQSkZJRg=="
        try await CloudProjects.upload(uid: uid, projectID: "p1", json: Data("{}".utf8), meta: ["id": "p1", "thumb": thumb], modified: 1, idToken: "t", http: fs)
        let r = try #require(try await CloudProjects.listProjects(uid: uid, idToken: "t", http: fs).first)
        #expect(r.meta["thumb"] as? String == thumb)
    }

    @Test func fractionalModifiedValuesRoundTripAsDoubles() async throws {
        let fs = FakeFirestore()
        try await CloudProjects.upload(uid: uid, projectID: "p1", json: Data("{}".utf8),
                                       meta: ["id": "p1", "modified": 1000.25],
                                       modified: 1000.25, idToken: "t", http: fs,
                                       now: Date(timeIntervalSince1970: 1))
        let stored = try #require(fs.docs[fs.prefix + "users/u1/projects/p1"])
        #expect((stored["modified"] as? [String: Any])?["doubleValue"] as? Double == 1000.25)
        let record = try #require(try await CloudProjects.listProjects(uid: uid, idToken: "t", http: fs).first)
        #expect(record.modified == 1000.25 && record.meta["modified"] as? Double == 1000.25)
    }

    @Test func uploadCleanupKeepsItsVersionAndAnyNewerChunks() async throws {
        let fs = FakeFirestore()
        try await fs.put("users/u1/projects/p1/chunks/4000_0", ["d": ["stringValue": "old"]])
        try await fs.put("users/u1/projects/p1/chunks/6000_0", ["d": ["stringValue": "future"]])
        try await CloudProjects.upload(uid: uid, projectID: "p1", json: Data("{}".utf8),
                                       meta: ["id": "p1"], modified: 1, idToken: "t", http: fs,
                                       now: Date(timeIntervalSince1970: 5))
        let chunkNames = fs.docs.keys.filter { $0.contains("/chunks/") }
        #expect(chunkNames.contains(fs.prefix + "users/u1/projects/p1/chunks/5000_0"))
        #expect(chunkNames.contains(fs.prefix + "users/u1/projects/p1/chunks/6000_0"))
        #expect(!chunkNames.contains(fs.prefix + "users/u1/projects/p1/chunks/4000_0"))
    }

    @Test func bigProjectsAreSplitWithoutBreakingCharacters() async throws {
        let text = String(repeating: "é🌳a", count: 200_000)    // 2 + 4 + 1 bytes each: 1.4 MB
        let parts = CloudProjects.chunks(text)
        #expect(parts.count == 2 && parts.joined() == text)
        #expect(parts.allSatisfy { $0.utf8.count <= CloudProjects.chunkBytes })

        let fs = FakeFirestore()
        let json = Data(("{\"t\":\"" + text + "\"}").utf8)
        try await CloudProjects.upload(uid: uid, projectID: "big", json: json, meta: ["id": "big"], modified: 1, idToken: "t", http: fs, now: Date(timeIntervalSince1970: 1))
        let r = try #require(try await CloudProjects.listProjects(uid: uid, idToken: "t", http: fs).first)
        // {"t":"…"} is 8 bytes more than the text, so it takes a third chunk.
        #expect(r.chunks == 3 && r.chunks == CloudProjects.chunks(String(decoding: json, as: UTF8.self)).count)
        #expect(try await CloudProjects.download(uid: uid, record: r, idToken: "t", http: fs) == json)
    }

    @Test func deleteLeavesATombstoneAndNoChunks() async throws {
        let fs = FakeFirestore()
        try await CloudProjects.upload(uid: uid, projectID: "p1", json: Data("{}".utf8), meta: ["id": "p1"],
                                       modified: 1, idToken: "t", http: fs, now: Date(timeIntervalSince1970: 8))
        try await CloudProjects.delete(uid: uid, projectID: "p1", idToken: "t", http: fs, now: Date(timeIntervalSince1970: 9))
        let r = try #require(try await CloudProjects.listProjects(uid: uid, idToken: "t", http: fs).first)
        #expect(r.deleted && r.modified == 9000 && r.chunks == 0)
        #expect(!fs.docs.keys.contains { $0.contains("/chunks/") })
    }

    @Test func deleteCleanupKeepsChunksAtOrNewerThanTheTombstone() async throws {
        let fs = FakeFirestore()
        try await fs.put("users/u1/projects/p1/chunks/8000_0", ["d": ["stringValue": "old"]])
        try await fs.put("users/u1/projects/p1/chunks/9000_0", ["d": ["stringValue": "same"]])
        try await fs.put("users/u1/projects/p1/chunks/10000_0", ["d": ["stringValue": "newer"]])
        try await CloudProjects.delete(uid: uid, projectID: "p1", idToken: "t", http: fs,
                                       now: Date(timeIntervalSince1970: 9))
        #expect(!fs.docs.keys.contains(fs.prefix + "users/u1/projects/p1/chunks/8000_0"))
        #expect(fs.docs.keys.contains(fs.prefix + "users/u1/projects/p1/chunks/9000_0"))
        #expect(fs.docs.keys.contains(fs.prefix + "users/u1/projects/p1/chunks/10000_0"))
    }

    @Test func deleteDoesNotCleanChunksAfterANewerActiveUploadWins() async throws {
        let fs = FakeFirestore()
        try await CloudProjects.upload(uid: uid, projectID: "p1", json: Data("{}".utf8), meta: ["id": "p1"],
                                       modified: 1, idToken: "t", http: fs, now: Date(timeIntervalSince1970: 8))
        fs.addAfterNextCommit("users/u1/projects/p1", fields: [
            "meta": ["mapValue": ["fields": [:]]],
            "modified": ["doubleValue": 10_000.25],
            "version": ["doubleValue": 10_000.0],
            "chunks": ["integerValue": "1"],
            "deleted": ["booleanValue": false],
        ])
        fs.addAfterNextCommit("users/u1/projects/p1/chunks/10000_0",
                              fields: ["d": ["stringValue": "new"]])
        try await CloudProjects.delete(uid: uid, projectID: "p1", idToken: "t", http: fs,
                                       now: Date(timeIntervalSince1970: 9))
        let record = try #require(try await CloudProjects.listProjects(uid: uid, idToken: "t", http: fs).first)
        #expect(!record.deleted && record.modified == 10_000.25 && record.version == 10_000)
        #expect(fs.docs.keys.contains(fs.prefix + "users/u1/projects/p1/chunks/8000_0"))
        #expect(fs.docs.keys.contains(fs.prefix + "users/u1/projects/p1/chunks/10000_0"))
    }

    @Test func clientsRoundTrip() async throws {
        let fs = FakeFirestore()
        let rec: [String: Any] = ["id": "c1", "name": "Pat Smith", "phone": "", "email": "pat@example.com", "address": "", "leadSource": "Referral",
                                  "budgetRange": "", "notes": "", "captureFolder": "/x", "created": 1.0, "modified": 2.0]
        try await CloudProjects.putClient(uid: uid, rec: rec, idToken: "t", http: fs)
        var clients = try await CloudProjects.listClients(uid: uid, idToken: "t", http: fs)
        #expect(clients.first?.rec?["name"] as? String == "Pat Smith" && clients.first?.rec?["captureFolder"] as? String == "/x" && clients.first?.modified == 2)
        try await CloudProjects.deleteClient(uid: uid, clientID: "c1", idToken: "t", http: fs, now: Date(timeIntervalSince1970: 3))
        clients = try await CloudProjects.listClients(uid: uid, idToken: "t", http: fs)
        #expect(clients.first?.deleted == true && clients.first?.rec == nil && clients.first?.modified == 3000)
    }

    @Test func projectsDeletedHereAreNotDownloadedAgainBeforeTheTombstoneIsSent() {
        let actions = SyncPlan.plan(local: ["kept": 1], cloud: ["kept": (2, false), "deletedHere": (5, false)], pendingDeletes: ["deletedHere"])
        #expect(actions == [.download("kept")])
    }

    @Test func clientsDeletedHereAreExcludedUntilTheirTombstoneIsSent() {
        let actions = SyncPlan.plan(local: [:], cloud: ["activeElsewhere": (2, false), "deletedHere": (5, false)],
                                    pendingDeletes: ["deletedHere"])
        #expect(actions == [.download("activeElsewhere")])
    }

    @Test func projectActionsRecheckChangedFilesAtApplyTime() {
        let cloud = (modified: 10.0, deleted: false)
        #expect(SyncPlan.plan(local: ["download": 5], cloud: ["download": cloud]) == [.download("download")])
        #expect(SyncPlan.action(id: "download", localModified: 15, cloud: cloud) == .upload("download"))
        #expect(SyncPlan.action(id: "download", localModified: nil, cloud: cloud) == .download("download"))

        #expect(SyncPlan.plan(local: ["upload": 5], cloud: ["upload": (3, false)]) == [.upload("upload")])
        #expect(SyncPlan.action(id: "upload", localModified: nil, cloud: (3, false)) == .download("upload"))

        let deleted = (modified: 10.0, deleted: true)
        #expect(SyncPlan.plan(local: ["remove": 5], cloud: ["remove": deleted]) == [.removeLocal("remove")])
        #expect(SyncPlan.action(id: "remove", localModified: 12, cloud: deleted) == .upload("remove"))
        #expect(SyncPlan.action(id: "remove", localModified: 10, cloud: deleted) == .removeLocal("remove"))
    }

    @Test func openProjectsDoNotApplyAPlannedDownloadOrDelete() {
        #expect(SyncPlan.action(id: "download", localModified: 5, cloud: (10, false),
                                isOpen: true) == nil)
        #expect(SyncPlan.action(id: "missing", localModified: nil, cloud: (10, false),
                                isOpen: true) == nil)
        #expect(SyncPlan.action(id: "tombstone", localModified: 5, cloud: (10, true),
                                isOpen: true) == nil)
        #expect(SyncPlan.action(id: "newer", localModified: 15, cloud: (10, true),
                                isOpen: true) == .upload("newer"))
    }

    @Test func clientActionsRecheckCurrentModifiedTimeAtApplyTime() {
        #expect(SyncPlan.plan(local: ["losing": 5], cloud: ["losing": (10, false)]) == [.download("losing")])
        #expect(SyncPlan.action(id: "losing", localModified: 15, cloud: (10, false)) == .upload("losing"))

        #expect(SyncPlan.plan(local: ["winning": 15], cloud: ["winning": (10, false)]) == [.upload("winning")])
        #expect(SyncPlan.action(id: "winning", localModified: 5, cloud: (10, false)) == .download("winning"))

        #expect(SyncPlan.plan(local: ["removed": 5], cloud: ["removed": (10, true)]) == [.removeLocal("removed")])
        #expect(SyncPlan.action(id: "removed", localModified: 15, cloud: (10, true)) == .upload("removed"))
        #expect(SyncPlan.action(id: "removed", localModified: 5, cloud: (10, true),
                                pendingDelete: true) == nil)
    }

    @Test func pendingClientDeletesPersistRetryAndStayAccountScoped() async throws {
        enum SendFailure: Error { case offline }
        let suite = "AccountPendingDeletesTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        AccountPendingDeletes.add("client-shared", uid: "account-a", kind: .client, defaults: defaults)
        AccountPendingDeletes.add("client-shared", uid: "account-b", kind: .client, defaults: defaults)
        var shouldFail = true
        await #expect(throws: SendFailure.self) {
            try await AccountPendingDeletes.flush(uid: "account-a", kind: .client, defaults: defaults) { _ in
                if shouldFail { throw SendFailure.offline }
            }
        }
        #expect(AccountPendingDeletes.ids(uid: "account-a", kind: .client, defaults: defaults) == ["client-shared"])

        shouldFail = false
        var sent: [String] = []
        try await AccountPendingDeletes.flush(uid: "account-a", kind: .client, defaults: defaults) {
            sent.append($0)
        }
        #expect(sent == ["client-shared"])
        #expect(AccountPendingDeletes.ids(uid: "account-a", kind: .client, defaults: defaults).isEmpty)
        #expect(AccountPendingDeletes.ids(uid: "account-b", kind: .client, defaults: defaults) == ["client-shared"])
    }

    @Test func mergeFollowsTheWebAppsRules() {
        let actions = SyncPlan.plan(
            local: ["same": 5, "localNewer": 9, "cloudNewer": 1, "onlyLocal": 3, "deletedOld": 2, "deletedButEditedHere": 8],
            cloud: ["same": (5, false), "localNewer": (4, false), "cloudNewer": (7, false), "onlyCloud": (1, false),
                    "deletedOld": (6, true), "deletedButEditedHere": (6, true), "deletedNotHere": (6, true)])
        #expect(Set(actions.map { "\($0)" }) == Set([
            SyncAction.upload("localNewer"), .download("cloudNewer"), .download("onlyCloud"), .removeLocal("deletedOld"),
            .upload("deletedButEditedHere"), .upload("onlyLocal"),
        ].map { "\($0)" }))
    }
}

@Suite struct AccessListTests {
    @Test func adminsAddChangeAndRemovePeople() async throws {
        let fs = FakeFirestore()
        try await AccountAccess.grant("  Pat@Example.com ", role: .member, by: "Owner@x.com", idToken: "t", http: fs, now: Date(timeIntervalSince1970: 2))
        try await AccountAccess.grant("ann@example.com", role: .admin, by: "owner@x.com", idToken: "t", http: fs)
        var people = try await AccountAccess.list(idToken: "t", http: fs)
        #expect(people.map(\.email) == ["ann@example.com", "pat@example.com"])
        #expect(people[1] == AccessEntry(email: "pat@example.com", role: .member, addedBy: "owner@x.com", addedAt: 2000))
        // Stored as the web app writes it.
        let doc = try #require(fs.docs[fs.prefix + "access/pat@example.com"])
        #expect((doc["role"] as? [String: Any])?["stringValue"] as? String == "member")

        try await AccountAccess.grant("pat@example.com", role: .admin, by: "owner@x.com", idToken: "t", http: fs)
        people = try await AccountAccess.list(idToken: "t", http: fs)
        #expect(people.first { $0.email == "pat@example.com" }?.role == .admin)

        try await AccountAccess.revoke("PAT@example.com", idToken: "t", http: fs)
        #expect(try await AccountAccess.list(idToken: "t", http: fs).map(\.email) == ["ann@example.com"])
    }

    @Test func badAddressesAndTheOwnerAreRefused() async throws {
        let fs = FakeFirestore()
        for bad in ["", "pat", "pat@", "pat@example", "pat smith@example.com", "a/b@example.com"] {
            #expect(!AccountAccess.isValidEmail(bad))
            await #expect(throws: AccessError.invalidEmail) {
                try await AccountAccess.grant(bad, role: .member, by: "o@x.com", idToken: "t", http: fs)
            }
        }
        #expect(AccountAccess.isValidEmail("pat.smith+work@example.co.uk"))
        await #expect(throws: AccessError.ownerAlwaysHasAccess) {
            try await AccountAccess.revoke(CloudConfig.ownerEmail.uppercased(), idToken: "t", http: fs)
        }
        #expect(fs.commits == 0)
    }
}

@Suite struct FieldSummariesTests {
    @Test func listedNewestFirstWithUnstampedLast() async throws {
        let fs = FakeFirestore()
        let base = "users/u1/projects/p1/fieldSummaries/"
        func put(_ id: String, _ text: String, _ stamp: String?) async throws {
            var fields: [String: Any] = ["schemaVersion": ["integerValue": "1"], "text": ["stringValue": text], "visitId": ["stringValue": "v1"]]
            if let stamp { fields["reviewedAt"] = ["timestampValue": stamp] }
            try await fs.put(base + id, fields)
        }
        try await put("a", "Older", "2026-12-01T10:00:00Z")
        try await put("b", "Newer", "2026-12-05T10:00:00.123456Z")
        try await put("c", "Pending", nil)
        let items = try await FieldSummaries.list(uid: "u1", projectID: "p1", idToken: "t", http: fs)
        #expect(items.map(\.text) == ["Newer", "Older", "Pending"])
        #expect(items[0].visitId == "v1")
        let expected = ISO8601DateFormatter().date(from: "2026-12-05T10:00:00Z")!.addingTimeInterval(0.123)
        #expect(abs(try #require(items[0].reviewedAt).timeIntervalSince(expected)) < 0.001)
        #expect(items[2].reviewedAt == nil)
        #expect(try await FieldSummaries.list(uid: "u1", projectID: "other", idToken: "t", http: fs).isEmpty)
    }

    @Test func importedDesignAlsoReadsTheLinkedProjectForItsVisit() async throws {
        let fs = FakeFirestore()
        func put(_ path: String, _ text: String, visit: String, _ stamp: String) async throws {
            try await fs.put(path, ["schemaVersion": ["integerValue": "1"], "text": ["stringValue": text],
                                    "visitId": ["stringValue": visit], "reviewedAt": ["timestampValue": stamp]])
        }
        try await put("users/u1/projects/fv-1/fieldSummaries/own", "Own", visit: "v1", "2026-12-01T10:00:00Z")
        try await put("users/u1/projects/crm-9/fieldSummaries/linked", "Linked", visit: "v1", "2026-12-03T10:00:00Z")
        try await put("users/u1/projects/crm-9/fieldSummaries/other", "Other visit", visit: "v2", "2026-12-04T10:00:00Z")
        let origin = FieldVisitOrigin(visitId: "v1", revision: 1, packageId: "pkg", linkedProjectId: "crm-9", importedAt: 0)
        let items = try await FieldSummaries.list(uid: "u1", projectID: "fv-1", fieldVisit: origin, idToken: "t", http: fs)
        #expect(items.map(\.text) == ["Linked", "Own"])
        #expect(try await FieldSummaries.list(uid: "u1", projectID: "fv-1", fieldVisit: nil, idToken: "t", http: fs).map(\.text) == ["Own"])
    }
}
