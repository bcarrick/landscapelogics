import Foundation
import Testing
@testable import LandscapeLogicsCore

/// An in-memory Firestore for homeowner links: commit (with update masks and preconditions), get, list and the
/// one runQuery shape the share code sends (an AND of string equality filters on one collection).
final class ShareFirestore: CloudHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var docs: [String: [String: Any]] = [:]
    /// Document paths in the order they were written (updates and deletes, "-" in front of a delete).
    private(set) var writeLog: [String] = []
    private(set) var queries: [[String: Any]] = []
    let prefix = "projects/\(CloudConfig.projectID)/databases/(default)/documents/"

    func put(_ path: String, _ fields: [String: Any]) {
        lock.withLock { docs[prefix + path] = fields.mapValues(CloudProjects.firestoreValue) }
    }

    func putTyped(_ path: String, _ typed: [String: Any]) {
        lock.withLock { docs[prefix + path] = typed }
    }

    func plain(_ path: String) -> [String: Any]? {
        lock.withLock { docs[prefix + path] }.map { CloudProjects.plainFields($0) }
    }

    func paths(under path: String) -> [String] {
        lock.withLock { docs.keys.filter { $0.hasPrefix(prefix + path + "/") }.map { String($0.dropFirst(prefix.count)) }.sorted() }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = lock.withLock { handle(request) }
        return (try JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func handle(_ request: URLRequest) -> (Int, Any) {
        let url = request.url!.absoluteString
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        if url.hasSuffix(":commit") {
            for write in body["writes"] as? [[String: Any]] ?? [] {
                if let u = write["update"] as? [String: Any], let name = u["name"] as? String {
                    if (write["currentDocument"] as? [String: Any])?["exists"] as? Bool == true, docs[name] == nil {
                        return (404, ["error": ["message": "no document to update"]])
                    }
                    var fields = u["fields"] as? [String: Any] ?? [:]
                    if let mask = (write["updateMask"] as? [String: Any])?["fieldPaths"] as? [String] {
                        var merged = docs[name] ?? [:]
                        for key in mask { merged[key] = fields[key] }
                        fields = merged
                    }
                    docs[name] = fields
                    writeLog.append(String(name.dropFirst(prefix.count)))
                }
                if let name = write["delete"] as? String {
                    docs[name] = nil
                    writeLog.append("-" + name.dropFirst(prefix.count))
                }
            }
            return (200, [:])
        }
        if url.hasSuffix(":runQuery") {
            queries.append(body)
            let q = body["structuredQuery"] as? [String: Any] ?? [:]
            let collection = ((q["from"] as? [[String: Any]])?.first?["collectionId"] as? String) ?? ""
            let filters = ((q["where"] as? [String: Any])?["compositeFilter"] as? [String: Any])?["filters"] as? [[String: Any]] ?? []
            let wanted: [(String, String)] = filters.compactMap { f in
                guard let ff = f["fieldFilter"] as? [String: Any], ff["op"] as? String == "EQUAL",
                      let field = (ff["field"] as? [String: Any])?["fieldPath"] as? String,
                      let value = (ff["value"] as? [String: Any])?["stringValue"] as? String else { return nil }
                return (field, value)
            }
            let limit = q["limit"] as? Int ?? Int.max
            let hits = docs.filter { name, fields in
                let rest = name.dropFirst(prefix.count)
                guard rest.hasPrefix(collection + "/"), !rest.dropFirst(collection.count + 1).contains("/") else { return false }
                let plain = CloudProjects.plainFields(fields)
                return wanted.allSatisfy { plain[$0.0] as? String == $0.1 }
            }.sorted { $0.key < $1.key }.prefix(limit)
            let rows: [[String: Any]] = hits.isEmpty ? [["readTime": "2026-12-16T00:00:00Z"]]
                : hits.map { hit -> [String: Any] in
                    let document: [String: Any] = ["name": hit.key, "fields": hit.value]
                    return ["document": document, "readTime": "2026-12-16T00:00:00Z"]
                }
            return (200, rows)
        }
        let path = String(request.url!.path.split(separator: "/documents/", maxSplits: 1).last ?? "")
        let full = prefix + (path.removingPercentEncoding ?? path)
        if let fields = docs[full] { return (200, ["name": full, "fields": fields] as [String: Any]) }
        let children = docs.filter { name, _ in
            guard name.hasPrefix(full + "/") else { return false }
            return !name.dropFirst(full.count + 1).contains("/")
        }
        if children.isEmpty && path.split(separator: "/").count % 2 == 0 { return (404, ["error": ["message": "not found"]]) }
        let listed: [[String: Any]] = children.map { ["name": $0.key, "fields": $0.value] as [String: Any] }
        return (200, ["documents": listed])
    }
}

@Suite struct HomeownerSharesTests {
    let uid = "owner1"

    func details(showPrices: Bool = true) -> ShareDetails {
        ShareDetails(clientId: "client-7", title: "Landscape design for Pat Lee", clientName: "Pat Lee", company: "Acme Landscapes",
                     designer: "Sam", logo: "", message: "Hi Pat", showPrices: showPrices)
    }

    func option(_ id: String, total: Double = 12345.6, json: String = #"{"id":"x","objects":[]}"#) -> PreparedShareOption {
        PreparedShareOption(projectID: id, designJSON: json, label: "Option \(id)", tier: "good", total: total,
                            highlights: [ShareHighlight(label: "Paver patio / walk", qty: 578.2, unit: "sqft")])
    }

    @Test func linkIDsAreLongRandomAndSafe() {
        let id = HomeownerShares.newShareID()
        #expect(id.count == 24 && HomeownerShares.isValidShareID(id))
        #expect(HomeownerShares.newShareID() != id)
        // Bytes 248 and up are skipped so every letter is equally likely, as in newShareId on the web.
        var calls = 0
        let fixed = HomeownerShares.newShareID { n in
            calls += 1
            return calls == 1 ? [UInt8](repeating: 250, count: n) : [UInt8](repeating: 1, count: n)
        }
        #expect(fixed == String(repeating: "B", count: 24))
        #expect(!HomeownerShares.isValidShareID("short"))
        #expect(!HomeownerShares.isValidShareID("abc/def../ghijklmnopqrstuvw"))
        #expect(HomeownerShares.url(for: id).absoluteString == "https://landscape-logics.web.app/p/\(id)")
    }

    @Test func publishWritesTheWebLayoutInOrder() async throws {
        let fs = ShareFirestore()
        let big = String(repeating: "x", count: 1_500_000)
        let id = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_a", json: big), option("prj_b")],
                                                   existingID: nil, idToken: "t", http: fs, now: { Date(timeIntervalSince1970: 1000) })
        // The share record first (so the rules can check the designs' owner), then the designs, then the final record.
        #expect(fs.writeLog.first == "shares/\(id)")
        #expect(fs.writeLog.last == "shares/\(id)")
        #expect(fs.paths(under: "shares/\(id)/designs") == [
            "shares/\(id)/designs/prj_a_1000000_0", "shares/\(id)/designs/prj_a_1000000_1", "shares/\(id)/designs/prj_a_1000000_2",
            "shares/\(id)/designs/prj_b_1000000_0",
        ])
        let joined = (0..<3).compactMap { fs.plain("shares/\(id)/designs/prj_a_1000000_\($0)")?["d"] as? String }.joined()
        #expect(joined == big)

        let share = try #require(fs.plain("shares/\(id)"))
        #expect(share["ownerUid"] as? String == uid && share["clientId"] as? String == "client-7")
        #expect(share["schemaVersion"] as? Double == 1 && share["revoked"] as? Bool == false && share["showPrices"] as? Bool == true)
        #expect(share["optionIds"] as? [String] == ["prj_a", "prj_b"])
        let options = try #require(share["options"] as? [[String: Any]])
        #expect(options[0]["id"] as? String == "prj_a" && options[0]["label"] as? String == "Option prj_a" && options[0]["tier"] as? String == "good")
        #expect(options[0]["total"] as? Double == 12346 && options[0]["chunks"] as? Double == 3 && options[0]["version"] as? Double == 1_000_000)
        #expect((options[0]["highlights"] as? [[String: Any]])?.first?["unit"] as? String == "sqft")

        // Read back the same way the share dialog does.
        let found = try #require(try await HomeownerShares.find(ownerUID: uid, clientID: "client-7", idToken: "t", http: fs))
        #expect(found.id == id && found.options.map(\.id) == ["prj_a", "prj_b"] && found.options[0].total == 12346 && found.message == "Hi Pat")
        #expect(try await HomeownerShares.find(ownerUID: uid, clientID: "someone-else", idToken: "t", http: fs) == nil)
        #expect(try await HomeownerShares.find(ownerUID: "other-owner", clientID: "client-7", idToken: "t", http: fs) == nil)
    }

    @Test func updatingKeepsTheLinkAndDropsOldDesigns() async throws {
        let fs = ShareFirestore()
        let id = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_a"), option("prj_b")],
                                                   existingID: nil, idToken: "t", http: fs, now: { Date(timeIntervalSince1970: 1000) })
        let again = try await HomeownerShares.publish(ownerUID: uid, details: details(showPrices: false), options: [option("prj_b")],
                                                      existingID: id, idToken: "t", http: fs, now: { Date(timeIntervalSince1970: 2000) })
        #expect(again == id)
        #expect(fs.paths(under: "shares/\(id)/designs") == ["shares/\(id)/designs/prj_b_2000000_0"])
        let share = try #require(fs.plain("shares/\(id)"))
        #expect(share["createdAt"] as? Double == 1_000_000 && share["updatedAt"] as? Double == 2_000_000)
        // Prices hidden: totals are null, not zero.
        #expect((share["options"] as? [[String: Any]])?.first?["total"] is NSNull)
        let found = try #require(try await HomeownerShares.get(id, idToken: "t", http: fs))
        #expect(found.options.first?.total == nil && !found.showPrices)
    }

    @Test func turningALinkOffChangesOnlyThat() async throws {
        let fs = ShareFirestore()
        let id = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_a")],
                                                   existingID: nil, idToken: "t", http: fs)
        try await HomeownerShares.revokeLink(ownerUID: uid, clientID: "client-7", idToken: "t", http: fs)
        let off = try #require(try await HomeownerShares.get(id, idToken: "t", http: fs))
        #expect(off.revoked && off.message == "Hi Pat" && off.optionIds == ["prj_a"])
        try await HomeownerShares.setRevoked(id, revoked: false, idToken: "t", http: fs)
        #expect(try await HomeownerShares.get(id, idToken: "t", http: fs)?.revoked == false)
        // No link for the client: nothing to do.
        try await HomeownerShares.revokeLink(ownerUID: uid, clientID: "nobody", idToken: "t", http: fs)
    }

    @Test func feedbackIsReadNewestFirst() async throws {
        let fs = ShareFirestore()
        let id = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_a"), option("prj_b")],
                                                   existingID: nil, idToken: "t", http: fs)
        func entry(_ fid: String, _ fields: [String: Any], at time: String) {
            var typed = fields.mapValues(CloudProjects.firestoreValue)
            typed["createdAt"] = ["timestampValue": time]
            fs.putTyped("shares/\(id)/feedback/\(fid)", typed)
        }
        entry("f1", ["schemaVersion": 1, "kind": "favorite", "optionId": "prj_a", "name": "Pat", "text": ""], at: "2026-12-16T10:00:00Z")
        entry("f2", ["schemaVersion": 1, "kind": "comment", "optionId": "", "name": "", "text": "Love the patio"], at: "2026-12-16T11:00:00.500Z")
        entry("f3", ["schemaVersion": 1, "kind": "favorite", "optionId": "prj_b", "name": "Pat", "text": ""], at: "2026-12-16T12:00:00Z")
        entry("bad", ["kind": "spam"], at: "2026-12-16T13:00:00Z")
        let feedback = try await HomeownerShares.feedback(shareID: id, idToken: "t", http: fs)
        #expect(feedback.map(\.id) == ["f3", "f2", "f1"])
        #expect(feedback[1].createdAt == 1_797_418_800_500)
        #expect(HomeownerShares.currentFavorite(feedback)?.optionId == "prj_b")
        let labels = ["prj_a": "Good", "prj_b": "Better"]
        #expect(HomeownerShares.activityText(for: feedback[0], labels: labels) == "Pat picked Better as their favorite on the proposal link")
        #expect(HomeownerShares.activityText(for: feedback[1], labels: labels).contains("Love the patio"))
    }

    @Test func approvalsAreReadAndTheNewestCounts() async throws {
        let fs = ShareFirestore()
        let id = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_a"), option("prj_b")],
                                                   existingID: nil, idToken: "t", http: fs)
        func entry(_ fid: String, _ fields: [String: Any], at time: String) {
            var typed = fields.mapValues(CloudProjects.firestoreValue)
            typed["createdAt"] = ["timestampValue": time]
            fs.putTyped("shares/\(id)/feedback/\(fid)", typed)
        }
        entry("a1", ["schemaVersion": 1, "kind": "approve", "optionId": "prj_a", "name": "Pat Doe", "text": ""], at: "2026-12-16T10:00:00Z")
        entry("a2", ["schemaVersion": 1, "kind": "approve", "optionId": "prj_b", "name": "Pat Doe", "text": "Start in April"], at: "2026-12-17T10:00:00Z")
        let feedback = try await HomeownerShares.feedback(shareID: id, idToken: "t", http: fs)
        let ok = try #require(HomeownerShares.currentApproval(feedback))
        #expect(ok.id == "a2" && ok.kind == .approve && ok.text == "Start in April")
        #expect(HomeownerShares.currentDecision(feedback)?.id == "a2")
        #expect(HomeownerShares.activityText(for: ok, labels: ["prj_b": "Better"]).hasPrefix("Pat Doe approved Better on the proposal link"))
    }

    @Test func updatingFromTheMacKeepsAnAttachedPDF() async throws {
        let fs = ShareFirestore()
        let id = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_a")],
                                                   existingID: nil, idToken: "t", http: fs)
        // The web app attaches a proposal PDF.
        var share = try #require(fs.plain("shares/\(id)"))
        share["pdf"] = ["fileName": "Proposal Q-12.pdf", "bytes": 2048.0, "sourceId": "doc_1", "madeAt": 5.0]
        fs.put("shares/\(id)", share)
        _ = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_b")],
                                              existingID: id, idToken: "t", http: fs)
        let found = try #require(try await HomeownerShares.get(id, idToken: "t", http: fs))
        #expect(found.pdf == SharePDF(fileName: "Proposal Q-12.pdf", bytes: 2048, sourceId: "doc_1", madeAt: 5))
        #expect(found.optionIds == ["prj_b"])
    }

    @Test func updatingFromTheMacKeepsAValidDecisionButDropsRemovedOptions() async throws {
        let fs = ShareFirestore()
        let id = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_a"), option("prj_b")],
                                                   existingID: nil, idToken: "t", http: fs)
        var share = try #require(fs.plain("shares/\(id)"))
        share["decision"] = ["kind": "approve", "optionId": "prj_a", "updatedAt": 42.0]
        fs.put("shares/\(id)", share)
        _ = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_a")],
                                              existingID: id, idToken: "t", http: fs)
        var found = try #require(try await HomeownerShares.get(id, idToken: "t", http: fs))
        #expect(found.decision == ShareDecision(kind: .approve, optionId: "prj_a", updatedAt: 42))
        _ = try await HomeownerShares.publish(ownerUID: uid, details: details(), options: [option("prj_b")],
                                              existingID: id, idToken: "t", http: fs)
        found = try #require(try await HomeownerShares.get(id, idToken: "t", http: fs))
        #expect(found.decision == nil)
    }

    @Test func designsAreTrimmedAndPricedWithTheWebAppsCode() throws {
        let web = try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/web-project.json", withExtension: nil)!)
        let prepared = try HomeownerShares.prepare([(projectID: "prj_a", webJSON: web, label: "Good", tier: "good")])
        let o = try #require(prepared.first)
        #expect(abs(o.total - 97585.5) < 0.01)
        #expect(o.highlights.map(\.label) == ["Wood deck (framed, installed)", "Paver patio / walk", "Pergola", "Natural stone", "Fence"])
        let trimmed = try #require(JSONSerialization.jsonObject(with: Data(o.designJSON.utf8)) as? [String: Any])
        // No CRM, notes or contact details leave the account; the design itself does.
        #expect(trimmed["crm"] == nil)
        #expect((trimmed["info"] as? [String: Any])?["notes"] as? String == "")
        #expect(!((trimmed["objects"] as? [Any]) ?? []).isEmpty)
    }

    @Test func emailLinkCarriesTheMessageAndURL() throws {
        let url = HomeownerShares.url(for: "ABCDEFGHIJKLMNOPQRSTUVWX")
        let mail = try #require(HomeownerShares.mailto(email: "pat@example.com", message: "Hi Pat ", url: url))
        let c = try #require(URLComponents(url: mail, resolvingAgainstBaseURL: false))
        #expect(c.scheme == "mailto" && c.path == "pat@example.com")
        #expect(c.queryItems?.first { $0.name == "body" }?.value == "Hi Pat\n\n\(url.absoluteString)")
    }
}
