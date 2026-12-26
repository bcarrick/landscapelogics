// Every source file imported into a design's site (a plot plan, a DXF or DWG drawing, a survey CSV / TSV / Excel file,
// the bearings and distances typed in), kept in the account with the design so the original can be opened, saved or
// put back as the overlay later, on any device. Exactly the web app's layout (packages/studio
// src/cloud/siteFilesModel.ts there), so a plot plan imported on the Mac shows on the web and in Landscape Logics for
// Windows, and theirs show here:
//
//   users/{uid}/siteFiles/{projectId}/{fileId}   the original file (Storage, written once)
//   users/{uid}/siteFiles/{fileId}               the record that lists it on the design (Firestore, never changed)

import Foundation

public enum SiteFileKind: String, Codable, CaseIterable, Sendable {
    case plotPlan = "plot-plan"
    case dxf
    case survey
    case bearings

    public var label: String {
        switch self {
        case .plotPlan: "Plot plan"
        case .dxf: "CAD drawing (DXF)"
        case .survey: "Survey elevations"
        case .bearings: "Bearings & distances"
        }
    }
}

public struct SiteFile: Equatable, Identifiable, Sendable {
    public var id: String
    public var projectId: String
    public var projectName: String
    public var kind: SiteFileKind
    public var fileName: String
    public var contentType: String
    public var bytes: Int
    /// What the import made of it, like "42 survey points" ("" when nothing).
    public var summary: String
    /// Milliseconds since 1970.
    public var createdAt: Double

    /// A plot plan the Mac can put back as the overlay (a picture or a PDF).
    public var canUseAsOverlay: Bool {
        kind == .plotPlan && (contentType.hasPrefix("image/") || contentType == "application/pdf")
    }
}

public enum SiteFiles {
    /// Same cap as storage.rules, firestore.rules and MAX_SITE_FILE_BYTES on the web.
    public static let maxBytes = 100 * 1024 * 1024

    /// The content types the rules allow (SITE_FILE_CONTENT_TYPE on the web), by file extension.
    static let typesByExtension: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
        "bmp": "image/bmp", "tif": "image/tiff", "tiff": "image/tiff", "heic": "image/heic", "heif": "image/heif",
        "pdf": "application/pdf", "txt": "text/plain", "csv": "text/csv", "tsv": "text/tab-separated-values",
        "dxf": "application/dxf", "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    ]

    /// The type a file is stored as, from its extension; anything else is application/octet-stream.
    public static func contentType(fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return typesByExtension[ext] ?? "application/octet-stream"
    }

    /// A new site file id, like the web app's newSiteFileId ("sf_" + time + random, all path-safe).
    public static func newID(now: Date = Date()) -> String {
        let t = String(Int64(now.timeIntervalSince1970 * 1000), radix: 36)
        var r = String(UInt64.random(in: 0..<(36 * 36 * 36 * 36 * 36 * 36)), radix: 36)
        while r.count < 6 { r = "0" + r }
        return "sf_\(t)\(r)"
    }

    /// The file's path in Storage. Throws for ids that aren't path-safe.
    public static func objectPath(uid: String, projectId: String, id: String) throws -> String {
        guard ProjectMedia.isSafeID(uid), ProjectMedia.isSafeID(projectId), ProjectMedia.isSafeID(id),
              projectId != ".", projectId != "..", id != ".", id != ".." else {
            throw CloudError.server(400, "The site file id is not safe.")
        }
        return "users/\(uid)/siteFiles/\(projectId)/\(id)"
    }

    /// The record for a file that was just imported, cleaned the way the rules expect (newSiteFile on the web).
    public static func record(id: String, projectId: String, projectName: String, kind: SiteFileKind, fileName: String,
                              bytes: Int, summary: String = "", now: Date = Date()) -> SiteFile {
        var name = String(fileName.prefix(300)).trimmingCharacters(in: .whitespaces)
        if name.isEmpty { name = "\(kind.rawValue).txt" }
        return SiteFile(id: id, projectId: projectId, projectName: String(projectName.prefix(1000)), kind: kind,
                        fileName: name, contentType: contentType(fileName: name), bytes: max(0, bytes),
                        summary: String(summary.prefix(500)), createdAt: (now.timeIntervalSince1970 * 1000).rounded())
    }

    /// The record's Firestore fields (plain values; whole numbers go up as integers, as the web SDK writes them).
    public static func fields(_ f: SiteFile) -> [String: Any] {
        [
            "schemaVersion": 1, "id": f.id, "projectId": f.projectId, "projectName": f.projectName, "kind": f.kind.rawValue,
            "fileName": f.fileName, "contentType": f.contentType, "bytes": f.bytes, "summary": f.summary, "createdAt": f.createdAt,
        ]
    }

    /// A record read back (plain fields); nil when it doesn't look like a site file.
    public static func parse(id: String, fields f: [String: Any]) -> SiteFile? {
        guard (f["schemaVersion"] as? Double) == 1, ProjectMedia.isSafeID(id),
              let projectId = f["projectId"] as? String, ProjectMedia.isSafeID(projectId),
              let kind = (f["kind"] as? String).flatMap(SiteFileKind.init(rawValue:)),
              let createdAt = f["createdAt"] as? Double, createdAt.isFinite, createdAt >= 0 else { return nil }
        func text(_ key: String, _ n: Int) -> String { String((f[key] as? String ?? "").prefix(n)) }
        let fileName = text("fileName", 300)
        let type = f["contentType"] as? String ?? ""
        let allowed = Set(typesByExtension.values).union(["application/octet-stream"])
        let bytes = (f["bytes"] as? Double).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
        return SiteFile(id: id, projectId: projectId, projectName: text("projectName", 1000), kind: kind,
                        fileName: fileName.isEmpty ? "site-file" : fileName,
                        contentType: allowed.contains(type) ? type : "application/octet-stream",
                        bytes: Int(bytes), summary: text("summary", 500), createdAt: createdAt)
    }

    /// Newest first, one per id.
    public static func sorted(_ files: [SiteFile]) -> [SiteFile] {
        var byID: [String: SiteFile] = [:]
        for f in files { byID[f.id] = f }
        return byID.values.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id < $1.id }
    }

    /// "bearings-2026-12-17.txt": the name typed-in bearings are kept under.
    public static func bearingsFileName(now: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: now)
        return String(format: "bearings-%04d-%02d-%02d.txt", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// A file name for an overlay kept from the design: its source name, with an extension that matches the picture.
    public static func overlayFileName(_ bg: BackgroundImage) -> String {
        let type = bg.image.range(of: #"^data:(image/[a-z]+);"#, options: .regularExpression)
            .map { String(bg.image[$0].dropFirst(5).dropLast()) } ?? "image/png"
        let ext = type == "image/jpeg" ? "jpg" : String(type.split(separator: "/").last ?? "png")
        var base = String((bg.source ?? "").prefix(280)).trimmingCharacters(in: .whitespaces)
        for bad in ["\\", "/", ":"] { base = base.replacingOccurrences(of: bad, with: "-") }
        if base.isEmpty { base = "earlier-overlay" }
        return base.range(of: #"\.[A-Za-z0-9]{2,5}$"#, options: .regularExpression) != nil ? base : "\(base).\(ext)"
    }

    /// Whether an overlay that's about to be replaced still needs keeping: a picture held in the design (a data: URL)
    /// that no plot plan in the design's site files has the name of (overlayNeedsKeeping on the web).
    public static func overlayNeedsKeeping(_ bg: BackgroundImage?, files: [SiteFile]) -> Bool {
        guard let bg, bg.image.range(of: #"^data:image/(png|jpeg|gif|webp|bmp);base64,"#, options: .regularExpression) != nil else { return false }
        let names = Set([(bg.source ?? "").trimmingCharacters(in: .whitespaces), overlayFileName(bg)].filter { !$0.isEmpty })
        return !files.contains { $0.kind == .plotPlan && names.contains($0.fileName) }
    }

    /// The picture bytes inside an overlay's data: URL.
    public static func overlayData(_ bg: BackgroundImage) -> Data? {
        guard let comma = bg.image.firstIndex(of: ","), bg.image.hasPrefix("data:") else { return nil }
        return Data(base64Encoded: String(bg.image[bg.image.index(after: comma)...]))
    }

    /// The runQuery body for the design's site files.
    static func query(projectId: String) -> [String: Any] {
        let filter: [String: Any] = ["field": ["fieldPath": "projectId"], "op": "EQUAL", "value": ["stringValue": projectId]]
        let structured: [String: Any] = ["from": [["collectionId": "siteFiles"]], "where": ["fieldFilter": filter]]
        return ["structuredQuery": structured]
    }
}

// MARK: - The account's copy (Storage + Firestore REST, as the web SDK uses them)

public enum CloudSiteFiles {
    private static func authorized(_ url: URL, _ token: String, scheme: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("\(scheme) \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Uploads the file, then writes its record. Returns the record; throws when either step fails.
    @discardableResult
    public static func save(uid: String, record: SiteFile, data: Data, idToken: String, http: CloudHTTP,
                            boundary: String = UUID().uuidString) async throws -> SiteFile {
        guard data.count <= SiteFiles.maxBytes else {
            throw CloudError.server(413, "The file is over 100 MB, so it was imported but not kept in your account.")
        }
        let path = try SiteFiles.objectPath(uid: uid, projectId: record.projectId, id: record.id)
        var c = URLComponents(string: CloudMedia.base)!
        c.percentEncodedQueryItems = [URLQueryItem(name: "name", value: CloudMedia.encoded(path))]
        var request = authorized(c.url!, idToken, scheme: "Firebase", method: "POST")
        request.setValue("multipart", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let metadata = ["kind": record.kind.rawValue, "fileName": record.fileName]
        let resource: [String: Any] = ["name": path, "fullPath": path, "contentType": record.contentType, "metadata": metadata]
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=utf-8\r\n\r\n".utf8))
        body.append(try JSONSerialization.data(withJSONObject: resource, options: [.sortedKeys]))
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: \(record.contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--".utf8))
        request.httpBody = body
        _ = try await http.json(request)
        let write = CloudProjects.update("users/\(uid)/siteFiles/\(record.id)", SiteFiles.fields(record))
        try await CloudProjects.commit([write], idToken: idToken, http: http)
        return record
    }

    /// The account's site files for this design, newest first.
    public static func list(uid: String, projectId: String, idToken: String, http: CloudHTTP) async throws -> [SiteFile] {
        guard ProjectMedia.isSafeID(uid), ProjectMedia.isSafeID(projectId) else { return [] }
        var request = authorized(URL(string: FirestoreREST.base + "/users/\(uid):runQuery")!, idToken, scheme: "Bearer", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: SiteFiles.query(projectId: projectId))
        let rows = try await HomeownerShares.jsonArray(request, http: http)
        return SiteFiles.sorted(rows.compactMap { row -> SiteFile? in
            guard let doc = row["document"] as? [String: Any], let name = doc["name"] as? String,
                  let id = name.split(separator: "/").last.map(String.init) else { return nil }
            return SiteFiles.parse(id: id, fields: CloudProjects.plainFields(doc["fields"]))
        })
    }

    /// The saved file's bytes.
    public static func download(uid: String, file f: SiteFile, idToken: String, http: CloudHTTP) async throws -> Data {
        let path = try SiteFiles.objectPath(uid: uid, projectId: f.projectId, id: f.id)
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
            throw CloudError.server(response.statusCode, "Couldn’t download \(f.fileName) (HTTP \(response.statusCode)).")
        }
        return data
    }

    /// Deletes the file and its record; a file that's already gone is fine.
    public static func remove(uid: String, file f: SiteFile, idToken: String, http: CloudHTTP) async throws {
        let path = try SiteFiles.objectPath(uid: uid, projectId: f.projectId, id: f.id)
        do {
            _ = try await http.json(authorized(CloudMedia.objectURL(path), idToken, scheme: "Firebase", method: "DELETE"))
        } catch CloudError.server(404, _) {}
        try await CloudProjects.commit([["delete": CloudProjects.documentName("users/\(uid)/siteFiles/\(f.id)")]], idToken: idToken, http: http)
    }
}
