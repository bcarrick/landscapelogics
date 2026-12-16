// A project's media (renders, videos, field photos): this Mac's copy on disk and the account's copy in Firebase Storage,
// in exactly the web app's layout (packages/studio src/cloud/mediaSync.ts there), so pictures made here show on the web
// and in Landscape Logics for Windows, and theirs show here:
//
//   users/{uid}/media/{projectId}/{mediaId}   the file, with custom metadata { kind, name, created, width?, height? }
//
// On this Mac each project's media is a folder (ProjectMediaLibrary): the file as {mediaId}.{ext} beside {mediaId}.json
// with its details and whether it's in the account yet. Syncing follows the web app's syncMedia: download what another
// device added, upload what never made it up, and drop local items that were uploaded and since deleted elsewhere.

import Foundation

public enum ProjectMediaKind: String, Codable, CaseIterable, Sendable {
    case photo, video, audio, image
}

public struct ProjectMediaItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var projectId: String
    public var kind: ProjectMediaKind
    public var name: String
    /// Milliseconds since 1970.
    public var created: Double
    public var width: Int?
    public var height: Int?
    public var contentType: String
    /// The file's name in the project's media folder.
    public var file: String
    /// True once the item is in the account's cloud copy.
    public var uploaded: Bool

    public init(id: String, projectId: String, kind: ProjectMediaKind, name: String, created: Double, width: Int? = nil, height: Int? = nil,
                contentType: String, file: String = "", uploaded: Bool = false) {
        self.id = id
        self.projectId = projectId
        self.kind = kind
        self.name = name
        self.created = created
        self.width = width
        self.height = height
        self.contentType = contentType
        self.file = file.isEmpty ? ProjectMediaLibrary.fileName(id: id, name: name, contentType: contentType) : file
        self.uploaded = uploaded
    }
}

public enum ProjectMedia {
    /// Same cap as storage.rules and MAX_MEDIA_BYTES in mediaSync.ts.
    public static let maxBytes = 500 * 1024 * 1024

    public static func isSafeID(_ s: String) -> Bool {
        (1...200).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }

    /// A new media id, like the web app's uid('md').
    public static func newID(now: Date = Date()) -> String {
        let t = String(Int64(now.timeIntervalSince1970 * 1000), radix: 36)
        let r = String(UInt64.random(in: 0..<(36 * 36 * 36 * 36 * 36 * 36)), radix: 36)
        return "md_\(t)\(r)"
    }

    public static func contentType(forName name: String, kind: ProjectMediaKind) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": "image/jpeg"
        case "png": "image/png"
        case "heic": "image/heic"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "tif", "tiff": "image/tiff"
        case "mp4", "m4v": "video/mp4"
        case "mov": "video/quicktime"
        case "webm": "video/webm"
        case "m4a": "audio/mp4"
        case "mp3": "audio/mpeg"
        case "wav": "audio/wav"
        default:
            switch kind {
            case .photo, .image: "image/jpeg"
            case .video: "video/mp4"
            case .audio: "audio/mp4"
            }
        }
    }

    /// The object's path in Storage. Throws for ids that aren't path-safe.
    public static func objectPath(uid: String, projectId: String, id: String) throws -> String {
        guard isSafeID(uid), isSafeID(projectId), isSafeID(id), projectId != ".", projectId != "..", id != ".", id != ".." else {
            throw CloudError.server(400, "The media id is not safe.")
        }
        return "users/\(uid)/media/\(projectId)/\(id)"
    }

    /// The custom metadata stored with a file (mediaMetadata in mediaSync.ts).
    public static func metadata(_ item: ProjectMediaItem) -> [String: String] {
        var meta = ["kind": item.kind.rawValue, "name": item.name, "created": String(Int64(item.created))]
        if let w = item.width, w > 0 { meta["width"] = String(w) }
        if let h = item.height, h > 0 { meta["height"] = String(h) }
        return meta
    }

    /// Rebuilds an item from a downloaded file's metadata; nil when the metadata isn't ours (mediaFromMetadata).
    public static func item(projectId: String, id: String, metadata meta: [String: String]?, contentType: String?, now: Date = Date()) -> ProjectMediaItem? {
        guard let meta, let raw = meta["kind"], let kind = ProjectMediaKind(rawValue: raw) else { return nil }
        let created = Double(meta["created"] ?? "").flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? (now.timeIntervalSince1970 * 1000).rounded()
        func positive(_ v: String?) -> Int? { v.flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? Int($0) : nil } }
        let name = String((meta["name"].flatMap { $0.isEmpty ? nil : $0 } ?? id).prefix(300))
        return ProjectMediaItem(id: id, projectId: projectId, kind: kind, name: name, created: created,
                                width: positive(meta["width"]), height: positive(meta["height"]),
                                contentType: contentType?.isEmpty == false ? contentType! : self.contentType(forName: name, kind: kind),
                                uploaded: true)
    }

    // MARK: - Sync plan

    public struct SyncPlan: Equatable, Sendable {
        /// Local items the account already has, not yet marked so.
        public var markUploaded: [String] = []
        /// Local items that were uploaded and since deleted elsewhere.
        public var removeLocal: [String] = []
        /// Local items that never made it up.
        public var upload: [String] = []
        /// Items another device added.
        public var download: [String] = []

        public var changesLocalList: Bool { !removeLocal.isEmpty || !download.isEmpty }
    }

    /// What syncing does, given this Mac's items and the ids in the account (syncMedia in persistence.ts).
    public static func plan(local: [ProjectMediaItem], remote: Set<String>) -> SyncPlan {
        var plan = SyncPlan()
        for m in local {
            if remote.contains(m.id) {
                if !m.uploaded { plan.markUploaded.append(m.id) }
            } else if m.uploaded {
                plan.removeLocal.append(m.id)
            } else {
                plan.upload.append(m.id)
            }
        }
        let have = Set(local.map(\.id))
        plan.download = remote.subtracting(have).sorted()
        return plan
    }
}

// MARK: - The account's copy (Firebase Storage REST, as the web SDK uses it)

public enum CloudMedia {
    static var base: String { "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o" }

    static func encoded(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s
    }

    static func objectURL(_ path: String, media: Bool = false) -> URL {
        URL(string: "\(base)/\(encoded(path))\(media ? "?alt=media" : "")")!
    }

    private static func authorized(_ url: URL, _ idToken: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Ids of the project's media in the account.
    public static func list(uid: String, projectId: String, idToken: String, http: CloudHTTP) async throws -> [String] {
        guard ProjectMedia.isSafeID(uid), ProjectMedia.isSafeID(projectId) else { return [] }
        let prefix = "users/\(uid)/media/\(projectId)/"
        var ids: [String] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(string: base)!
            c.percentEncodedQueryItems = [
                URLQueryItem(name: "prefix", value: encoded(prefix)),
                URLQueryItem(name: "delimiter", value: encoded("/")),
                URLQueryItem(name: "maxResults", value: "1000"),
            ] + (pageToken.map { [URLQueryItem(name: "pageToken", value: encoded($0))] } ?? [])
            let json = try await http.json(authorized(c.url!, idToken))
            for item in json["items"] as? [[String: Any]] ?? [] {
                guard let name = item["name"] as? String, name.hasPrefix(prefix) else { continue }
                let id = String(name.dropFirst(prefix.count))
                if ProjectMedia.isSafeID(id) { ids.append(id) }
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return ids
    }

    /// Downloads one file with its details; nil when it's too big or its metadata isn't a media item's.
    public static func download(uid: String, projectId: String, id: String, idToken: String, http: CloudHTTP) async throws -> (ProjectMediaItem, Data)? {
        let path = try ProjectMedia.objectPath(uid: uid, projectId: projectId, id: id)
        let meta = try await http.json(authorized(objectURL(path), idToken))
        let size = Int((meta["size"] as? String) ?? "") ?? (meta["size"] as? Int) ?? 0
        guard size <= ProjectMedia.maxBytes else { return nil }
        let custom = (meta["metadata"] as? [String: Any])?.compactMapValues { $0 as? String }
        guard let item = ProjectMedia.item(projectId: projectId, id: id, metadata: custom, contentType: meta["contentType"] as? String) else { return nil }
        let (data, response) = try await send(authorized(objectURL(path, media: true), idToken), http: http)
        guard (200..<300).contains(response.statusCode) else {
            throw CloudError.server(response.statusCode, "Couldn’t download a media file (HTTP \(response.statusCode)).")
        }
        return (item, data)
    }

    /// Uploads one file with its details as custom metadata (a multipart upload, as the web SDK's uploadBytes sends).
    /// Files over the cap are skipped, as on the web.
    public static func upload(uid: String, item: ProjectMediaItem, data: Data, idToken: String, http: CloudHTTP,
                              boundary: String = UUID().uuidString) async throws {
        guard data.count <= ProjectMedia.maxBytes else { return }
        let path = try ProjectMedia.objectPath(uid: uid, projectId: item.projectId, id: item.id)
        var c = URLComponents(string: base)!
        c.percentEncodedQueryItems = [URLQueryItem(name: "name", value: encoded(path))]
        var request = authorized(c.url!, idToken, method: "POST")
        request.setValue("multipart", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let resource: [String: Any] = ["name": path, "fullPath": path, "contentType": item.contentType, "metadata": ProjectMedia.metadata(item)]
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=utf-8\r\n\r\n".utf8))
        body.append(try JSONSerialization.data(withJSONObject: resource, options: [.sortedKeys]))
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: \(item.contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--".utf8))
        request.httpBody = body
        _ = try await http.json(request)
    }

    /// Deletes one file from the account; one that's already gone is fine.
    public static func remove(uid: String, projectId: String, id: String, idToken: String, http: CloudHTTP) async throws {
        let path = try ProjectMedia.objectPath(uid: uid, projectId: projectId, id: id)
        do {
            _ = try await http.json(authorized(objectURL(path), idToken, method: "DELETE"))
        } catch CloudError.server(404, _) {
            return
        }
    }

    /// Deletes all of a project's media from the account (when the project is deleted, as on the web).
    public static func removeProject(uid: String, projectId: String, idToken: String, http: CloudHTTP) async throws {
        for id in try await list(uid: uid, projectId: projectId, idToken: idToken, http: http) {
            try? await remove(uid: uid, projectId: projectId, id: id, idToken: idToken, http: http)
        }
    }

    private static func send(_ request: URLRequest, http: CloudHTTP) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await http.send(request)
        } catch let error as CloudError {
            throw error
        } catch {
            throw CloudError.network("Couldn’t reach the server. Check your connection and try again.")
        }
    }
}

// MARK: - This Mac's copy

/// One folder of project media folders: {root}/{projectId}/{mediaId}.{ext} and {mediaId}.json.
public struct ProjectMediaLibrary: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The file name for an item: its id with the extension of its name (or its type), never .json.
    public static func fileName(id: String, name: String, contentType: String) -> String {
        var ext = (name as NSString).pathExtension.lowercased()
        if ext.isEmpty || ext.count > 5 || !ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) || ext == "json" {
            switch contentType {
            case "image/jpeg": ext = "jpg"
            case "image/png": ext = "png"
            case "video/mp4": ext = "mp4"
            case "video/quicktime": ext = "mov"
            case "video/webm": ext = "webm"
            case "audio/mp4": ext = "m4a"
            case "audio/mpeg": ext = "mp3"
            default: ext = "bin"
            }
        }
        return "\(id).\(ext)"
    }

    public func folder(_ projectId: String) -> URL? {
        guard ProjectMedia.isSafeID(projectId), projectId != ".", projectId != ".." else { return nil }
        return root.appendingPathComponent(projectId, isDirectory: true)
    }

    public func fileURL(_ item: ProjectMediaItem) -> URL? {
        guard let folder = folder(item.projectId), ProjectMedia.isSafeID(item.id), ProjectMedia.isSafeID(item.file),
              item.file.hasPrefix(item.id + "."), !item.file.hasSuffix(".json") else { return nil }
        return folder.appendingPathComponent(item.file)
    }

    private func recordURL(projectId: String, id: String) -> URL? {
        guard let folder = folder(projectId), ProjectMedia.isSafeID(id) else { return nil }
        return folder.appendingPathComponent("\(id).json")
    }

    /// The project's media, newest first. Records whose file is missing are left out.
    public func list(_ projectId: String) -> [ProjectMediaItem] {
        guard let folder = folder(projectId),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        let decoder = JSONDecoder()
        return names.filter { $0.hasSuffix(".json") }.compactMap { name -> ProjectMediaItem? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                  let item = try? decoder.decode(ProjectMediaItem.self, from: data),
                  item.projectId == projectId, name == "\(item.id).json",
                  let url = fileURL(item), FileManager.default.fileExists(atPath: url.path) else { return nil }
            return item
        }.sorted { $0.created != $1.created ? $0.created > $1.created : $0.id < $1.id }
    }

    public func item(projectId: String, id: String) -> ProjectMediaItem? {
        list(projectId).first { $0.id == id }
    }

    /// Saves (or replaces) an item and its bytes.
    @discardableResult
    public func save(_ item: ProjectMediaItem, data: Data) throws -> ProjectMediaItem {
        guard let folder = folder(item.projectId), let url = fileURL(item), let record = recordURL(projectId: item.projectId, id: item.id) else {
            throw CloudError.server(400, "The media id is not safe.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try writeRecord(item, to: record)
        return item
    }

    /// Saves an item by copying a file that's already on disk (a rendered video).
    @discardableResult
    public func save(_ item: ProjectMediaItem, copying source: URL) throws -> ProjectMediaItem {
        guard let folder = folder(item.projectId), let url = fileURL(item), let record = recordURL(projectId: item.projectId, id: item.id) else {
            throw CloudError.server(400, "The media id is not safe.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.copyItem(at: source, to: url)
        try writeRecord(item, to: record)
        return item
    }

    public func setUploaded(projectId: String, id: String, _ uploaded: Bool = true) {
        guard var item = item(projectId: projectId, id: id), item.uploaded != uploaded,
              let record = recordURL(projectId: projectId, id: id) else { return }
        item.uploaded = uploaded
        try? writeRecord(item, to: record)
    }

    public func remove(projectId: String, id: String) {
        if let item = item(projectId: projectId, id: id), let url = fileURL(item) { try? FileManager.default.removeItem(at: url) }
        if let record = recordURL(projectId: projectId, id: id) { try? FileManager.default.removeItem(at: record) }
    }

    public func removeProject(_ projectId: String) {
        if let folder = folder(projectId) { try? FileManager.default.removeItem(at: folder) }
    }

    public func data(_ item: ProjectMediaItem) -> Data? {
        fileURL(item).flatMap { try? Data(contentsOf: $0) }
    }

    private func writeRecord(_ item: ProjectMediaItem, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(item).write(to: url, options: .atomic)
    }

    // MARK: - Sync

    /// Brings one project's media in line with the account: uploads what never made it up, downloads what another device
    /// added, and drops local items that were uploaded and since deleted elsewhere. Returns whether the local list
    /// changed. `stillCurrent` is checked between steps so a sign-out or account switch stops it.
    public func sync(projectId: String, uid: String, idToken: String, http: CloudHTTP,
                     stillCurrent: @Sendable () async -> Bool = { true }) async throws -> Bool {
        let remote = Set(try await CloudMedia.list(uid: uid, projectId: projectId, idToken: idToken, http: http))
        guard await stillCurrent() else { return false }
        let local = list(projectId)
        let plan = ProjectMedia.plan(local: local, remote: remote)
        for id in plan.markUploaded { setUploaded(projectId: projectId, id: id) }
        for id in plan.removeLocal { remove(projectId: projectId, id: id) }
        for id in plan.upload {
            guard await stillCurrent() else { return plan.removeLocal.count > 0 }
            guard let item = local.first(where: { $0.id == id }), let data = data(item) else { continue }
            do {
                try await CloudMedia.upload(uid: uid, item: item, data: data, idToken: idToken, http: http)
                setUploaded(projectId: projectId, id: id)
            } catch {
                continue
            }
        }
        var downloaded = 0
        for id in plan.download {
            guard await stillCurrent() else { break }
            guard let got = try await CloudMedia.download(uid: uid, projectId: projectId, id: id, idToken: idToken, http: http) else { continue }
            guard await stillCurrent() else { break }
            try save(got.0, data: got.1)
            downloaded += 1
        }
        return !plan.removeLocal.isEmpty || downloaded > 0
    }
}
