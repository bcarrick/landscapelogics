// The account's projects and clients in Firestore, read and written over REST in exactly the web app's layout
// (src/cloud/sync.ts there), so the web app, Landscape Logics for Windows and this app share one project list:
//
//   users/{uid}/projects/{projectId}                 { meta, modified, version, chunks, deleted }
//   users/{uid}/projects/{projectId}/chunks/{v}_{i}  { d }   the project JSON (web app shape) in pieces
//   users/{uid}/clients/{clientId}                   { rec, modified, deleted }
//
// A project record is written only after all chunks of its new version exist, so readers never mix versions.
// Deletes leave a small tombstone so another device doesn't upload the project again.

import Foundation

public struct CloudProjectRecord: @unchecked Sendable {
    public let id: String
    /// The project's summary (ProjectMeta) as the web app reads it.
    public let meta: [String: Any]
    public let modified: Double
    public let version: Double
    public let chunks: Int
    public let deleted: Bool

    public var name: String { meta["name"] as? String ?? "" }
}

public struct CloudClientRecord: @unchecked Sendable {
    public let id: String
    /// The client (the web app's ClientRecord), or nil for a deleted one.
    public let rec: [String: Any]?
    public let modified: Double
    public let deleted: Bool
}

public enum CloudProjects {
    /// Bytes of project JSON per chunk: Firestore allows 1 MiB per document. Chunks never split a character.
    static let chunkBytes = 700_000
    static let chunksPerCommit = 8

    // MARK: - Reading

    public static func listProjects(uid: String, idToken: String, http: CloudHTTP) async throws -> [CloudProjectRecord] {
        try await listDocuments("users/\(uid)/projects", idToken: idToken, http: http).compactMap { id, fields in
            guard let modified = fields["modified"] as? Double else { return nil }
            return CloudProjectRecord(id: id, meta: fields["meta"] as? [String: Any] ?? [:], modified: modified,
                                      version: fields["version"] as? Double ?? 0, chunks: Int(fields["chunks"] as? Double ?? 0),
                                      deleted: fields["deleted"] as? Bool ?? false)
        }
    }

    /// One project's record, read fresh (nil when the account has none): checked right before an upload replaces it.
    public static func project(uid: String, projectID: String, idToken: String, http: CloudHTTP) async throws -> CloudProjectRecord? {
        guard let fields = try await getDocument("users/\(uid)/projects/\(projectID)", idToken: idToken, http: http) else { return nil }
        return projectRecord(id: projectID, fields: fields)
    }

    /// The project's JSON (web app shape) for a record, or nil if a chunk is missing (a newer upload replaced it).
    public static func download(uid: String, record: CloudProjectRecord, idToken: String, http: CloudHTTP) async throws -> Data? {
        var text = ""
        for i in 0..<record.chunks {
            let path = "users/\(uid)/projects/\(record.id)/chunks/\(versionString(record.version))_\(i)"
            guard let fields = try await getDocument(path, idToken: idToken, http: http), let part = fields["d"] as? String else { return nil }
            text += part
        }
        return Data(text.utf8)
    }

    public static func listClients(uid: String, idToken: String, http: CloudHTTP) async throws -> [CloudClientRecord] {
        try await listDocuments("users/\(uid)/clients", idToken: idToken, http: http).compactMap { id, fields in
            guard let modified = fields["modified"] as? Double else { return nil }
            return CloudClientRecord(id: id, rec: fields["rec"] as? [String: Any], modified: modified, deleted: fields["deleted"] as? Bool ?? false)
        }
    }

    // MARK: - Writing

    /// Uploads a project (web app shape) as a new version: its chunks first, then the record, then the old chunks go.
    public static func upload(uid: String, projectID: String, json: Data, meta: [String: Any], modified: Double,
                              idToken: String, http: CloudHTTP, now: Date = Date()) async throws {
        let version = (now.timeIntervalSince1970 * 1000).rounded()
        let parts = chunks(String(decoding: json, as: UTF8.self))
        for start in stride(from: 0, to: parts.count, by: chunksPerCommit) {
            let writes = (start..<min(parts.count, start + chunksPerCommit)).map { i in
                update("users/\(uid)/projects/\(projectID)/chunks/\(versionString(version))_\(i)", ["d": parts[i]])
            }
            try await commit(writes, idToken: idToken, http: http)
        }
        let record: [String: Any] = ["meta": meta, "modified": modified, "version": version, "chunks": parts.count, "deleted": false]
        try await commit([update("users/\(uid)/projects/\(projectID)", record)], idToken: idToken, http: http)
        try await removeChunks(uid: uid, projectID: projectID, olderThan: version, idToken: idToken, http: http)
    }

    /// Deletes a project, leaving a tombstone so other devices remove it too instead of uploading it again.
    public static func delete(uid: String, projectID: String, idToken: String, http: CloudHTTP, now: Date = Date()) async throws {
        let ms = (now.timeIntervalSince1970 * 1000).rounded()
        let tomb: [String: Any] = ["meta": ["id": projectID, "name": "", "modified": ms, "objects": 0], "modified": ms, "version": 0, "chunks": 0, "deleted": true]
        let path = "users/\(uid)/projects/\(projectID)"
        try await commit([update(path, tomb)], idToken: idToken, http: http)
        guard let fields = try await getDocument(path, idToken: idToken, http: http),
              let current = projectRecord(id: projectID, fields: fields),
              current.deleted, current.modified == ms else { return }
        try await removeChunks(uid: uid, projectID: projectID, olderThan: ms, idToken: idToken, http: http)
    }

    public static func putClient(uid: String, rec: [String: Any], idToken: String, http: CloudHTTP) async throws {
        guard let id = rec["id"] as? String, let modified = rec["modified"] as? Double else { return }
        try await commit([update("users/\(uid)/clients/\(id)", ["rec": rec, "modified": modified, "deleted": false])], idToken: idToken, http: http)
    }

    public static func deleteClient(uid: String, clientID: String, idToken: String, http: CloudHTTP, now: Date = Date()) async throws {
        let ms = (now.timeIntervalSince1970 * 1000).rounded()
        try await commit([update("users/\(uid)/clients/\(clientID)", ["rec": NSNull(), "modified": ms, "deleted": true])], idToken: idToken, http: http)
    }

    // MARK: - Pieces

    /// The JSON split into pieces of at most `chunkBytes` UTF-8 bytes, never inside a character.
    static func chunks(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var bytes = 0
        for ch in text {
            let n = ch.utf8.count
            if bytes + n > chunkBytes && !current.isEmpty {
                parts.append(current)
                current = ""
                bytes = 0
            }
            current.append(ch)
            bytes += n
        }
        parts.append(current)
        return parts
    }

    /// The version in chunk ids, as the web app writes it (Date.now(): an integer).
    static func versionString(_ v: Double) -> String { String(Int64(v)) }

    private static func removeChunks(uid: String, projectID: String, olderThan version: Double, idToken: String, http: CloudHTTP) async throws {
        let cutoff = Int64(version)
        let docs = try await listDocuments("users/\(uid)/projects/\(projectID)/chunks", idToken: idToken, http: http)
        let stale = docs.map(\.0).filter {
            guard let separator = $0.lastIndex(of: "_"),
                  let chunkVersion = Int64($0[..<separator]) else { return false }
            return chunkVersion < cutoff
        }
        for start in stride(from: 0, to: stale.count, by: 400) {
            let writes: [[String: Any]] = stale[start..<min(stale.count, start + 400)].map { ["delete": documentName("users/\(uid)/projects/\(projectID)/chunks/\($0)")] }
            try await commit(writes, idToken: idToken, http: http)
        }
    }

    static func documentName(_ path: String) -> String {
        "projects/\(CloudConfig.projectID)/databases/(default)/documents/\(path)"
    }

    static func update(_ path: String, _ fields: [String: Any]) -> [String: Any] {
        ["update": ["name": documentName(path), "fields": fields.mapValues(firestoreValue)]]
    }

    static func commit(_ writes: [[String: Any]], idToken: String, http: CloudHTTP) async throws {
        guard !writes.isEmpty else { return }
        var request = URLRequest(url: URL(string: FirestoreREST.base + ":commit")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["writes": writes])
        _ = try await http.json(request)
    }

    /// All documents in a collection (id, plain fields), across pages.
    static func listDocuments(_ path: String, idToken: String, http: CloudHTTP) async throws -> [(String, [String: Any])] {
        var out: [(String, [String: Any])] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(url: FirestoreREST.url(path), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "pageSize", value: "300")] + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: c.url!)
            request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
            let json = try await http.json(request)
            for doc in json["documents"] as? [[String: Any]] ?? [] {
                guard let name = doc["name"] as? String, let id = name.split(separator: "/").last.map(String.init) else { continue }
                out.append((id, plainFields(doc["fields"])))
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return out
    }

    private static func getDocument(_ path: String, idToken: String, http: CloudHTTP) async throws -> [String: Any]? {
        var request = URLRequest(url: FirestoreREST.url(path))
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        do {
            return plainFields(try await http.json(request)["fields"])
        } catch CloudError.server(404, _) {
            return nil
        }
    }

    private static func projectRecord(id: String, fields: [String: Any]) -> CloudProjectRecord? {
        guard let modified = fields["modified"] as? Double else { return nil }
        return CloudProjectRecord(id: id, meta: fields["meta"] as? [String: Any] ?? [:], modified: modified,
                                 version: fields["version"] as? Double ?? 0,
                                 chunks: Int(fields["chunks"] as? Double ?? 0),
                                 deleted: fields["deleted"] as? Bool ?? false)
    }

    // MARK: - Firestore values <-> plain JSON (as the web SDK writes them: whole numbers as integers)

    static func firestoreValue(_ value: Any) -> [String: Any] {
        switch value {
        case is NSNull: return ["nullValue": NSNull()]
        case let s as String: return ["stringValue": s]
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return ["booleanValue": n.boolValue]
        case let n as NSNumber:
            let d = n.doubleValue
            return d.rounded() == d && abs(d) < 9e15 ? ["integerValue": String(Int64(d))] : ["doubleValue": d]
        case let b as Bool: return ["booleanValue": b]
        case let d as Double: return d.rounded() == d && abs(d) < 9e15 ? ["integerValue": String(Int64(d))] : ["doubleValue": d]
        case let i as Int: return ["integerValue": String(i)]
        case let a as [Any]: return ["arrayValue": ["values": a.map(firestoreValue)]]
        case let o as [String: Any]: return ["mapValue": ["fields": o.mapValues(firestoreValue)]]
        default: return ["nullValue": NSNull()]
        }
    }

    static func plainFields(_ raw: Any?) -> [String: Any] {
        (raw as? [String: Any] ?? [:]).compactMapValues(plainValue)
    }

    static func plainValue(_ raw: Any) -> Any? {
        guard let typed = raw as? [String: Any], let (kind, v) = typed.first else { return nil }
        switch kind {
        case "nullValue": return NSNull()
        case "booleanValue": return v as? Bool
        case "integerValue": return (v as? String).flatMap(Double.init) ?? (v as? Double)
        case "doubleValue": return (v as? Double) ?? (v as? String).flatMap(Double.init)
        case "stringValue", "timestampValue", "referenceValue", "bytesValue": return v as? String
        case "mapValue": return plainFields((v as? [String: Any])?["fields"])
        case "arrayValue": return ((v as? [String: Any])?["values"] as? [Any] ?? []).compactMap(plainValue)
        default: return nil
        }
    }
}
