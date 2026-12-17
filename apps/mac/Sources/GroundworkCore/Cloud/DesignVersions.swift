// Saved versions of a design, kept in the account so an earlier state can be viewed and brought back on any device.
// A version is taken automatically when a client proposal PDF is made or a homeowner link is published, and whenever
// the designer saves one. Exactly the web app's layout (packages/studio src/cloud/versionsModel.ts there), so a
// version saved on the Mac shows on the web and in Landscape Logics for Windows, and theirs show here:
//
//   users/{uid}/versions/{projectId}/{versionId}   the design (Storage, the web project JSON, written once)
//   users/{uid}/versions/{versionId}               the record that lists it on the design (Firestore, never changed)

import Foundation

public enum DesignVersionReason: String, Codable, CaseIterable, Sendable {
    case manual, proposal, share, restore, conflict

    public var label: String {
        switch self {
        case .manual: "Saved version"
        case .proposal: "Client proposal made"
        case .share: "Homeowner link published"
        case .restore: "Before a restore"
        case .conflict: "Kept from a two-device clash"
        }
    }
}

public struct DesignVersion: Equatable, Identifiable, Sendable {
    public var id: String
    public var projectId: String
    public var projectName: String
    public var clientId: String
    public var client: String
    public var reason: DesignVersionReason
    public var label: String
    public var quoteNumber: String
    public var objects: Int
    public var bytes: Int
    /// The design's own modified time, milliseconds since 1970.
    public var modified: Double
    /// When the version was saved, milliseconds since 1970.
    public var createdAt: Double

    /// "Client proposal made · LL-2026-12345", or the name the designer gave it.
    public var title: String {
        if !label.isEmpty { return label }
        if (reason == .proposal || reason == .share), !quoteNumber.isEmpty { return "\(reason.label) · \(quoteNumber)" }
        return reason.label
    }
}

public enum DesignVersions {
    /// Same cap as storage.rules, firestore.rules and MAX_VERSION_BYTES on the web.
    public static let maxBytes = 50 * 1024 * 1024

    /// A new version id, like the web app's newVersionId ("ver_" + time + random, all path-safe).
    public static func newID(now: Date = Date()) -> String {
        let t = String(Int64(now.timeIntervalSince1970 * 1000), radix: 36)
        var r = String(UInt64.random(in: 0..<(36 * 36 * 36 * 36 * 36 * 36)), radix: 36)
        while r.count < 6 { r = "0" + r }
        return "ver_\(t)\(r)"
    }

    /// The design's path in Storage. Throws for ids that aren't path-safe.
    public static func objectPath(uid: String, projectId: String, id: String) throws -> String {
        guard ProjectMedia.isSafeID(uid), ProjectMedia.isSafeID(projectId), ProjectMedia.isSafeID(id),
              projectId != ".", projectId != "..", id != ".", id != ".." else {
            throw CloudError.server(400, "The version id is not safe.")
        }
        return "users/\(uid)/versions/\(projectId)/\(id)"
    }

    /// The record for a version of `project` that was just taken (newDesignVersion on the web).
    public static func record(id: String, project: Project, client: String, reason: DesignVersionReason, label: String = "",
                              quoteNumber: String? = nil, bytes: Int, now: Date = Date()) -> DesignVersion {
        let clientId = project.crm?.clientID.flatMap { ProjectMedia.isSafeID($0) ? $0 : nil } ?? ""
        return DesignVersion(id: id, projectId: project.id, projectName: String(project.name.prefix(1000)), clientId: clientId,
                             client: String(client.prefix(1000)), reason: reason,
                             label: String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)),
                             quoteNumber: String((quoteNumber ?? project.crm?.proposal?.quoteNumber ?? "").trimmingCharacters(in: .whitespaces).prefix(200)),
                             objects: min(project.objects.count, 1_000_000), bytes: max(0, bytes),
                             modified: project.modified.isFinite && project.modified >= 0 ? project.modified.rounded() : 0,
                             createdAt: (now.timeIntervalSince1970 * 1000).rounded())
    }

    /// The record's Firestore fields (plain values; whole numbers go up as integers, as the web SDK writes them).
    public static func fields(_ v: DesignVersion) -> [String: Any] {
        [
            "schemaVersion": 1, "id": v.id, "projectId": v.projectId, "projectName": v.projectName, "clientId": v.clientId,
            "client": v.client, "reason": v.reason.rawValue, "label": v.label, "quoteNumber": v.quoteNumber,
            "objects": v.objects, "bytes": v.bytes, "modified": v.modified, "createdAt": v.createdAt,
        ]
    }

    /// A record read back (plain fields); nil when it doesn't look like a version.
    public static func parse(id: String, fields f: [String: Any]) -> DesignVersion? {
        guard (f["schemaVersion"] as? Double) == 1, ProjectMedia.isSafeID(id),
              let projectId = f["projectId"] as? String, ProjectMedia.isSafeID(projectId),
              let reason = (f["reason"] as? String).flatMap(DesignVersionReason.init(rawValue:)),
              let createdAt = f["createdAt"] as? Double, createdAt.isFinite, createdAt >= 0 else { return nil }
        func text(_ key: String, _ n: Int) -> String { String((f[key] as? String ?? "").prefix(n)) }
        func number(_ key: String) -> Double { (f[key] as? Double).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0 }
        let clientId = f["clientId"] as? String ?? ""
        return DesignVersion(id: id, projectId: projectId, projectName: text("projectName", 1000),
                             clientId: ProjectMedia.isSafeID(clientId) ? clientId : "", client: text("client", 1000),
                             reason: reason, label: text("label", 200), quoteNumber: text("quoteNumber", 200),
                             objects: Int(number("objects")), bytes: Int(number("bytes")), modified: number("modified"),
                             createdAt: createdAt)
    }

    /// Newest first.
    public static func sorted(_ list: [DesignVersion]) -> [DesignVersion] {
        list.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id }
    }

    /// The design to put back when restoring `version` over `current` (restoredProject on the web): the version's
    /// drawing, under the open design's id, name, created date and client pipeline, with a note on its activity.
    public static func restored(current: Project, version: Project, takenAt: Date, now: Date = Date()) -> Project {
        var p = version
        p.id = current.id
        p.name = current.name
        p.created = current.created
        p.modified = (now.timeIntervalSince1970 * 1000).rounded()
        if var crm = current.crm {
            let when = takenAt.formatted(date: .abbreviated, time: .shortened)
            crm.addActivity("Restored the design from the version saved \(when)", kind: .note, at: now)
            p.crm = crm
        } else {
            p.crm = nil
        }
        return p
    }

    /// The runQuery body for the account's versions of one design.
    static func query(projectId: String) -> [String: Any] {
        let filter: [String: Any] = ["field": ["fieldPath": "projectId"], "op": "EQUAL", "value": ["stringValue": projectId]]
        let structured: [String: Any] = ["from": [["collectionId": "versions"]], "where": ["fieldFilter": filter]]
        return ["structuredQuery": structured]
    }
}

// MARK: - The account's copy (Storage + Firestore REST, as the web SDK uses them)

public enum CloudDesignVersions {
    private static func authorized(_ url: URL, _ token: String, scheme: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("\(scheme) \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Uploads the design (in the web project shape), then writes its record. Throws when either step fails.
    @discardableResult
    public static func save(uid: String, record: DesignVersion, webJSON: Data, idToken: String, http: CloudHTTP,
                            boundary: String = UUID().uuidString) async throws -> DesignVersion {
        guard webJSON.count <= DesignVersions.maxBytes else {
            throw CloudError.server(413, "The design is over 50 MB, so this version couldn’t be kept.")
        }
        let path = try DesignVersions.objectPath(uid: uid, projectId: record.projectId, id: record.id)
        var c = URLComponents(string: CloudMedia.base)!
        c.percentEncodedQueryItems = [URLQueryItem(name: "name", value: CloudMedia.encoded(path))]
        var request = authorized(c.url!, idToken, scheme: "Firebase", method: "POST")
        request.setValue("multipart", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let metadata = ["reason": record.reason.rawValue, "quoteNumber": record.quoteNumber]
        let resource: [String: Any] = ["name": path, "fullPath": path, "contentType": "application/json", "metadata": metadata]
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=utf-8\r\n\r\n".utf8))
        body.append(try JSONSerialization.data(withJSONObject: resource, options: [.sortedKeys]))
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: application/json\r\n\r\n".utf8))
        body.append(webJSON)
        body.append(Data("\r\n--\(boundary)--".utf8))
        request.httpBody = body
        _ = try await http.json(request)
        let write = CloudProjects.update("users/\(uid)/versions/\(record.id)", DesignVersions.fields(record))
        try await CloudProjects.commit([write], idToken: idToken, http: http)
        return record
    }

    /// The account's versions of this design, newest first.
    public static func list(uid: String, projectId: String, idToken: String, http: CloudHTTP) async throws -> [DesignVersion] {
        guard ProjectMedia.isSafeID(uid), ProjectMedia.isSafeID(projectId) else { return [] }
        var request = authorized(URL(string: FirestoreREST.base + "/users/\(uid):runQuery")!, idToken, scheme: "Bearer", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: DesignVersions.query(projectId: projectId))
        let rows = try await HomeownerShares.jsonArray(request, http: http)
        return DesignVersions.sorted(rows.compactMap { row -> DesignVersion? in
            guard let doc = row["document"] as? [String: Any], let name = doc["name"] as? String,
                  let id = name.split(separator: "/").last.map(String.init) else { return nil }
            return DesignVersions.parse(id: id, fields: CloudProjects.plainFields(doc["fields"]))
        })
    }

    /// The saved design, in the web project shape.
    public static func download(uid: String, version v: DesignVersion, idToken: String, http: CloudHTTP) async throws -> Data {
        let path = try DesignVersions.objectPath(uid: uid, projectId: v.projectId, id: v.id)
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
            throw CloudError.server(response.statusCode, "Couldn’t download the version (HTTP \(response.statusCode)).")
        }
        return data
    }

    /// Deletes the version and its record; a file that's already gone is fine.
    public static func remove(uid: String, version v: DesignVersion, idToken: String, http: CloudHTTP) async throws {
        let path = try DesignVersions.objectPath(uid: uid, projectId: v.projectId, id: v.id)
        do {
            _ = try await http.json(authorized(CloudMedia.objectURL(path), idToken, scheme: "Firebase", method: "DELETE"))
        } catch CloudError.server(404, _) {}
        try await CloudProjects.commit([["delete": CloudProjects.documentName("users/\(uid)/versions/\(v.id)")]], idToken: idToken, http: http)
    }
}
