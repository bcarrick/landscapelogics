// Every PDF made for a design (the client proposal, the crew & nursery tear sheet, construction plans), kept in the
// account with the design's quote number so it can be found again later, on any device. Exactly the web app's layout
// (packages/studio src/cloud/savedDocumentsModel.ts there), so a proposal sent from the Mac shows on the web and in
// Landscape Logics for Windows, and theirs show here:
//
//   users/{uid}/documents/{projectId}/{docId}   the PDF (Storage, application/pdf, written once)
//   users/{uid}/documents/{docId}               the record that lists it on the project and the client (Firestore,
//                                               never changed once written)

import Foundation

public enum SavedDocumentKind: String, Codable, CaseIterable, Sendable {
    case proposal
    case nurseryOrder = "nursery-order"
    case crewSheet = "crew-sheet"
    case lightingIrrigation = "lighting-irrigation"
    case tearSheet = "tear-sheet"
    case plans

    public var label: String {
        switch self {
        case .proposal: "Client proposal"
        case .nurseryOrder: "Nursery order"
        case .crewSheet: "Crew build sheet"
        case .lightingIrrigation: "Lighting & irrigation sheet"
        case .tearSheet: "Crew & nursery tear sheet"
        case .plans: "Construction plans"
        }
    }
}

public struct SavedDocument: Equatable, Identifiable, Sendable {
    public var id: String
    public var projectId: String
    public var projectName: String
    public var clientId: String
    public var client: String
    public var kind: SavedDocumentKind
    public var quoteNumber: String
    public var fileName: String
    public var bytes: Int
    public var total: Double
    /// Milliseconds since 1970.
    public var createdAt: Double

    /// "Client proposal · LL-2026-12345".
    public var title: String { quoteNumber.isEmpty ? kind.label : "\(kind.label) · \(quoteNumber)" }
}

public enum SavedDocuments {
    /// Same cap as storage.rules, firestore.rules and MAX_SAVED_DOCUMENT_BYTES on the web.
    public static let maxBytes = 100 * 1024 * 1024

    /// A new document id, like the web app's newSavedDocumentId ("doc_" + time + random, all path-safe).
    public static func newID(now: Date = Date()) -> String {
        let t = String(Int64(now.timeIntervalSince1970 * 1000), radix: 36)
        var r = String(UInt64.random(in: 0..<(36 * 36 * 36 * 36 * 36 * 36)), radix: 36)
        while r.count < 6 { r = "0" + r }
        return "doc_\(t)\(r)"
    }

    /// The PDF's path in Storage. Throws for ids that aren't path-safe.
    public static func objectPath(uid: String, projectId: String, id: String) throws -> String {
        guard ProjectMedia.isSafeID(uid), ProjectMedia.isSafeID(projectId), ProjectMedia.isSafeID(id),
              projectId != ".", projectId != "..", id != ".", id != ".." else {
            throw CloudError.server(400, "The document id is not safe.")
        }
        return "users/\(uid)/documents/\(projectId)/\(id)"
    }

    /// The record for a PDF that was just made, cleaned the way the rules expect (newSavedDocument on the web).
    public static func record(id: String, projectId: String, projectName: String, clientId: String?, client: String,
                              kind: SavedDocumentKind, quoteNumber: String, fileName: String, bytes: Int, total: Double,
                              now: Date = Date()) -> SavedDocument {
        let total = total.isFinite && total > 0 ? (total * 100).rounded() / 100 : 0
        let name = String(fileName.prefix(300))
        return SavedDocument(id: id, projectId: projectId, projectName: String(projectName.prefix(1000)),
                             clientId: clientId.flatMap { ProjectMedia.isSafeID($0) ? $0 : nil } ?? "",
                             client: String(client.prefix(1000)), kind: kind,
                             quoteNumber: String(quoteNumber.prefix(200)).trimmingCharacters(in: .whitespaces),
                             fileName: name.isEmpty ? "document.pdf" : name, bytes: max(0, bytes), total: total,
                             createdAt: (now.timeIntervalSince1970 * 1000).rounded())
    }

    /// The record's Firestore fields (plain values; whole numbers go up as integers, as the web SDK writes them).
    public static func fields(_ d: SavedDocument) -> [String: Any] {
        [
            "schemaVersion": 1, "id": d.id, "projectId": d.projectId, "projectName": d.projectName,
            "clientId": d.clientId, "client": d.client, "kind": d.kind.rawValue, "quoteNumber": d.quoteNumber,
            "fileName": d.fileName, "bytes": d.bytes, "total": d.total, "createdAt": d.createdAt,
        ]
    }

    /// A record read back (plain fields); nil when it doesn't look like a saved document.
    public static func parse(id: String, fields f: [String: Any]) -> SavedDocument? {
        guard (f["schemaVersion"] as? Double) == 1, ProjectMedia.isSafeID(id),
              let projectId = f["projectId"] as? String, ProjectMedia.isSafeID(projectId),
              let kind = (f["kind"] as? String).flatMap(SavedDocumentKind.init(rawValue:)),
              let createdAt = f["createdAt"] as? Double, createdAt.isFinite, createdAt >= 0 else { return nil }
        func text(_ key: String, _ n: Int) -> String { String((f[key] as? String ?? "").prefix(n)) }
        func number(_ key: String) -> Double { (f[key] as? Double).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0 }
        let clientId = f["clientId"] as? String ?? ""
        let fileName = text("fileName", 300)
        return SavedDocument(id: id, projectId: projectId, projectName: text("projectName", 1000),
                             clientId: ProjectMedia.isSafeID(clientId) ? clientId : "", client: text("client", 1000),
                             kind: kind, quoteNumber: text("quoteNumber", 200), fileName: fileName.isEmpty ? "document.pdf" : fileName,
                             bytes: Int(number("bytes")), total: number("total"), createdAt: createdAt)
    }

    /// Records from several lookups, one per document, newest first.
    public static func merged(_ lists: [[SavedDocument]]) -> [SavedDocument] {
        var byID: [String: SavedDocument] = [:]
        for list in lists { for d in list { byID[d.id] = d } }
        return byID.values.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id < $1.id }
    }

    /// The runQuery body for the account's documents whose `field` equals `value`.
    static func query(field: String, value: String) -> [String: Any] {
        let filter: [String: Any] = ["field": ["fieldPath": field], "op": "EQUAL", "value": ["stringValue": value]]
        let structured: [String: Any] = ["from": [["collectionId": "documents"]], "where": ["fieldFilter": filter]]
        return ["structuredQuery": structured]
    }
}

// MARK: - The account's copy (Storage + Firestore REST, as the web SDK uses them)

public enum CloudSavedDocuments {
    private static func authorized(_ url: URL, _ token: String, scheme: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("\(scheme) \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Uploads the PDF, then writes its record. Returns the record; throws when either step fails.
    @discardableResult
    public static func save(uid: String, record: SavedDocument, data: Data, idToken: String, http: CloudHTTP,
                            boundary: String = UUID().uuidString) async throws -> SavedDocument {
        guard data.count <= SavedDocuments.maxBytes else {
            throw CloudError.server(413, "The PDF is over 100 MB, so it was only saved on this Mac.")
        }
        let path = try SavedDocuments.objectPath(uid: uid, projectId: record.projectId, id: record.id)
        var c = URLComponents(string: CloudMedia.base)!
        c.percentEncodedQueryItems = [URLQueryItem(name: "name", value: CloudMedia.encoded(path))]
        var request = authorized(c.url!, idToken, scheme: "Firebase", method: "POST")
        request.setValue("multipart", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let metadata = ["kind": record.kind.rawValue, "quoteNumber": record.quoteNumber, "fileName": record.fileName]
        let resource: [String: Any] = ["name": path, "fullPath": path, "contentType": "application/pdf", "metadata": metadata]
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=utf-8\r\n\r\n".utf8))
        body.append(try JSONSerialization.data(withJSONObject: resource, options: [.sortedKeys]))
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: application/pdf\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--".utf8))
        request.httpBody = body
        _ = try await http.json(request)
        let write = CloudProjects.update("users/\(uid)/documents/\(record.id)", SavedDocuments.fields(record))
        try await CloudProjects.commit([write], idToken: idToken, http: http)
        return record
    }

    /// The account's documents made from any of these designs or for this client, newest first.
    public static func list(uid: String, projectIds: [String], clientId: String?, idToken: String, http: CloudHTTP) async throws -> [SavedDocument] {
        guard ProjectMedia.isSafeID(uid) else { return [] }
        var queries: [[String: Any]] = Set(projectIds.filter(ProjectMedia.isSafeID)).sorted().map { SavedDocuments.query(field: "projectId", value: $0) }
        if let clientId, ProjectMedia.isSafeID(clientId) { queries.append(SavedDocuments.query(field: "clientId", value: clientId)) }
        var lists: [[SavedDocument]] = []
        for q in queries {
            var request = authorized(URL(string: FirestoreREST.base + "/users/\(uid):runQuery")!, idToken, scheme: "Bearer", method: "POST")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: q)
            let rows = try await HomeownerShares.jsonArray(request, http: http)
            lists.append(rows.compactMap { row -> SavedDocument? in
                guard let doc = row["document"] as? [String: Any], let name = doc["name"] as? String,
                      let id = name.split(separator: "/").last.map(String.init) else { return nil }
                return SavedDocuments.parse(id: id, fields: CloudProjects.plainFields(doc["fields"]))
            })
        }
        return SavedDocuments.merged(lists)
    }

    /// The saved PDF's bytes.
    public static func download(uid: String, document d: SavedDocument, idToken: String, http: CloudHTTP) async throws -> Data {
        let path = try SavedDocuments.objectPath(uid: uid, projectId: d.projectId, id: d.id)
        let response: HTTPURLResponse
        let data: Data
        do {
            (data, response) = try await http.send(authorized(CloudMedia.objectURL(path, media: true), idToken, scheme: "Firebase"))
        } catch let error as CloudError {
            throw error
        } catch {
            throw CloudError.network("Couldn’t reach the server. Check your connection and try again.")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw CloudError.server(response.statusCode, "Couldn’t download the PDF (HTTP \(response.statusCode)).")
        }
        return data
    }

    /// Deletes the PDF and its record; a file that's already gone is fine.
    public static func remove(uid: String, document d: SavedDocument, idToken: String, http: CloudHTTP) async throws {
        let path = try SavedDocuments.objectPath(uid: uid, projectId: d.projectId, id: d.id)
        do {
            _ = try await http.json(authorized(CloudMedia.objectURL(path), idToken, scheme: "Firebase", method: "DELETE"))
        } catch CloudError.server(404, _) {}
        try await CloudProjects.commit([["delete": CloudProjects.documentName("users/\(uid)/documents/\(d.id)")]], idToken: idToken, http: http)
    }
}
