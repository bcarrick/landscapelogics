// The visits Landscape Logics Field synced to the account, and importing one as a project of its own. The same records,
// rules and project ids as the web app (src/cloud/fieldVisitModel.ts and src/app/fieldVisitImport.ts there), so a
// visit imported on any platform is the same project everywhere. The package format is specified in the Landscape Logics
// Field repo (docs/field-visit-package.md).
//
// Firestore: users/{uid}/fieldVisits/{visitId}
//   { schemaVersion: 1, title, revision, projectId ('' if unlinked), updatedAt (timestamp), bytes, packageId }
// Storage:   users/{uid}/fieldVisits/{visitId}/{packageId}   a ZIP with the visit's .gwnative design inside.

import Foundation

public struct FieldVisitRecord: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// Goes up each time the phone saves the visit again; imports are kept per revision.
    public let revision: Int
    /// The CRM project the visit is linked to, or "" if unlinked.
    public let projectId: String
    /// nil until the server stamps it.
    public let updatedAt: Date?
    public let bytes: Int
    public let packageId: String

    public init(id: String, title: String, revision: Int, projectId: String, updatedAt: Date?, bytes: Int, packageId: String) {
        self.id = id
        self.title = title
        self.revision = revision
        self.projectId = projectId
        self.updatedAt = updatedAt
        self.bytes = bytes
        self.packageId = packageId
    }
}

public struct ExtractedFieldVisitPackage: Equatable, Sendable {
    public let design: Data
    public let photoIds: [String]

    public init(design: Data, photoIds: [String]) {
        self.design = design
        self.photoIds = photoIds
    }
}

public struct ExtractedFieldVisitPhoto: Equatable, Sendable {
    public let id: String
    /// The validated path stored in the package manifest.
    public let path: String
    public let data: Data

    public init(id: String, path: String, data: Data) {
        self.id = id
        self.path = path
        self.data = data
    }
}

public struct FieldVisitInboxSnapshot: Equatable, Sendable {
    public let ownerUID: String
    public let visits: [FieldVisitRecord]

    public init(ownerUID: String, visits: [FieldVisitRecord]) {
        self.ownerUID = ownerUID
        self.visits = visits
    }

    public func isCurrent(accountUID: String?, activeOwnerUID: String?) -> Bool {
        accountUID == ownerUID && activeOwnerUID == ownerUID
    }
}

public enum FieldVisitOwnership {
    /// Binding to another account is a hard reset. Only a repeated bind to the same owner can retain its visits.
    public static func visits(afterBinding ownerUID: String?, previousOwnerUID: String?,
                              visits: [FieldVisitRecord]) -> [FieldVisitRecord] {
        ownerUID == previousOwnerUID ? visits : []
    }
}

public enum FieldVisitError: LocalizedError, Equatable {
    case message(String)
    public var errorDescription: String? {
        if case .message(let m) = self { return m }
        return nil
    }
}

public enum FieldVisits {
    public static let schemaVersion = 1
    /// Largest package this app downloads (the web app's limit; Storage rules allow the same).
    public static let maxPackageBytes = 200 * 1024 * 1024
    public static let maxPhotoBytes = 50 * 1024 * 1024

    /// A single Storage/Firestore path segment: no slashes, not "." or "..".
    public static func isSafeSegment(_ s: String) -> Bool {
        guard (1...200).contains(s.count), s != ".", s != ".." else { return false }
        return s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }

    /// One visit document, or nil for documents this version can't show (newer schema, missing or wrongly typed
    /// fields, unsafe ids), so one bad document never hides the rest of the inbox.
    public static func parse(id: String, fields: [String: JSONValue]) -> FieldVisitRecord? {
        guard isSafeSegment(id), fields["schemaVersion"] == .number(Double(schemaVersion)) else { return nil }
        guard let title = fields["title"]?.stringValue else { return nil }
        guard let revision = wholeNumber(fields["revision"]), revision >= 1 else { return nil }
        guard let projectId = fields["projectId"]?.stringValue, projectId.isEmpty || isSafeSegment(projectId) else { return nil }
        guard let bytes = wholeNumber(fields["bytes"]), bytes >= 0 else { return nil }
        guard let packageId = fields["packageId"]?.stringValue, isSafeSegment(packageId) else { return nil }
        var updatedAt: Date?
        if let stamp = fields["updatedAt"], stamp != .null {
            guard let date = FirestoreREST.date(stamp) else { return nil }
            updatedAt = date
        }
        return FieldVisitRecord(id: id, title: title, revision: revision, projectId: projectId, updatedAt: updatedAt, bytes: bytes, packageId: packageId)
    }

    private static func wholeNumber(_ v: JSONValue?) -> Int? {
        guard let d = v?.doubleValue, d.rounded() == d, abs(d) < 1e15 else { return nil }
        return Int(d)
    }

    /// Newest first by updatedAt; visits the server hasn't stamped yet are the newest of all (they were just saved).
    public static func sorted(_ visits: [FieldVisitRecord]) -> [FieldVisitRecord] {
        visits.sorted { a, b in
            let ka = a.updatedAt?.timeIntervalSince1970 ?? .infinity
            let kb = b.updatedAt?.timeIntervalSince1970 ?? .infinity
            return ka != kb ? ka > kb : a.id < b.id
        }
    }

    /// The account's visits, newest first.
    public static func list(uid: String, idToken: String, http: CloudHTTP) async throws -> [FieldVisitRecord] {
        guard isSafeSegment(uid) else { throw FieldVisitError.message("Invalid account.") }
        var visits: [FieldVisitRecord] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(url: FirestoreREST.url("users/\(uid)/fieldVisits"), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "pageSize", value: "300")] + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: c.url!)
            request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
            let json = try await http.json(request)
            for doc in json["documents"] as? [[String: Any]] ?? [] {
                guard let name = doc["name"] as? String, let id = name.split(separator: "/").last.map(String.init) else { continue }
                if let visit = parse(id: id, fields: FirestoreREST.fields(doc["fields"])) { visits.append(visit) }
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return sorted(visits)
    }

    /// The visit's ZIP in Cloud Storage, always under the signed-in account's own folder.
    public static func packageURL(uid: String, visit: FieldVisitRecord) throws -> URL {
        guard isSafeSegment(uid), isSafeSegment(visit.id), isSafeSegment(visit.packageId) else {
            throw FieldVisitError.message("Invalid field visit package path.")
        }
        let object = "users/\(uid)/fieldVisits/\(visit.id)/\(visit.packageId)"
        let encoded = object.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? object
        return URL(string: "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o/\(encoded)?alt=media")!
    }

    /// Downloads the visit's package.
    public static func download(uid: String, visit: FieldVisitRecord, idToken: String, http: CloudHTTP) async throws -> Data {
        if visit.bytes > maxPackageBytes {
            throw FieldVisitError.message("This visit’s package is too large to import (\(visit.bytes / 1_048_576) MB).")
        }
        var request = URLRequest(url: try packageURL(uid: uid, visit: visit))
        request.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await http.send(request)
        } catch {
            throw FieldVisitError.message("You’re offline or the server couldn’t be reached. Connect to the internet and try again.")
        }
        switch response.statusCode {
        case 200: break
        case 404: throw FieldVisitError.message("The visit’s package isn’t in the cloud yet. Wait for the phone to finish uploading, then try again.")
        case 401, 403: throw FieldVisitError.message("Your account can’t download this visit’s package.")
        default: throw FieldVisitError.message("Couldn’t download the visit’s package (HTTP \(response.statusCode)).")
        }
        guard data.count <= maxPackageBytes else { throw FieldVisitError.message("This visit’s package is too large to import.") }
        return data
    }

    /// The .gwnative design and the path-safe Field photo ids in a visit package.
    public static func extractPackage(fromPackage zip: Data,
                                      maxDesignBytes: Int = 256 * 1024 * 1024) throws -> ExtractedFieldVisitPackage {
        let reader: ZipReader
        do {
            reader = try ZipReader(zip)
        } catch {
            throw FieldVisitError.message("The visit package isn’t a readable ZIP file.")
        }
        let designs = reader.entries.filter { entry in
            guard let name = safeArchivePath(entry.name) else { return false }
            let base = name.split(separator: "/").last.map(String.init) ?? ""
            return !name.hasSuffix("/") && !name.hasPrefix("__MACOSX/") && !base.hasPrefix("._") && base.lowercased().hasSuffix(".gwnative")
        }
        guard !designs.isEmpty else { throw FieldVisitError.message("The visit package doesn’t contain a .gwnative design.") }
        let depth = { (e: ZipReader.Entry) in safeArchivePath(e.name)!.split(separator: "/", omittingEmptySubsequences: false).count }
        let shallowest = designs.map(depth).min()!
        let top = designs.filter { depth($0) == shallowest }
        guard top.count == 1 else { throw FieldVisitError.message("The visit package contains \(top.count) designs; expected one.") }
        guard top[0].size <= maxDesignBytes else {
            throw FieldVisitError.message("The design in this package is too large to open (\(top[0].size / 1_048_576) MB).")
        }
        let designName = safeArchivePath(top[0].name)!
        let root = designName.lastIndex(of: "/").map { String(designName[...$0]) } ?? ""
        let design: Data
        do {
            design = try reader.contents(of: top[0], maxBytes: maxDesignBytes)
        } catch {
            throw FieldVisitError.message("The visit package isn’t a readable ZIP file.")
        }
        let metadata = reader.entries.first {
            safeArchivePath($0.name) == "\(root)metadata.json"
        }
        var photoIds: [String] = []
        if let metadata {
            do {
                let data = try reader.contents(of: metadata, maxBytes: 4 * 1024 * 1024)
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let visit = json["fieldVisit"] as? [String: Any],
                   let photos = visit["photos"] as? [Any] {
                    photoIds = pathSafePhotoIDs(photos.compactMap {
                        guard let photo = $0 as? [String: Any] else { return nil }
                        return photo["id"] as? String
                    })
                }
            } catch {
                // The optional photo manifest must not prevent importing the design itself.
            }
        }
        return ExtractedFieldVisitPackage(design: design, photoIds: photoIds)
    }

    /// The .gwnative design inside a visit package: the one nearest the top of the ZIP.
    public static func designData(fromPackage zip: Data, maxBytes: Int = 256 * 1024 * 1024) throws -> Data {
        try extractPackage(fromPackage: zip, maxDesignBytes: maxBytes).design
    }

    private static func pathSafePhotoIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { isSafeSegment($0) && seen.insert($0).inserted }
    }

    /// Reads one photo named by the package's manifest. Archive paths are never written directly to disk.
    public static func extractPhoto(id: String, fromPackage zip: Data,
                                    maxBytes: Int = maxPhotoBytes) throws -> ExtractedFieldVisitPhoto {
        guard isSafeSegment(id) else {
            throw FieldVisitError.message("Invalid Field photo id.")
        }
        let reader: ZipReader
        do {
            reader = try ZipReader(zip)
        } catch {
            throw FieldVisitError.message("The Field visit package isn’t a readable ZIP file.")
        }
        let designPath = try designPath(in: reader)
        let root = designPath.lastIndex(of: "/").map { String(designPath[...$0]) } ?? ""
        let metadataEntries = reader.entries.filter { safeArchivePath($0.name) == "\(root)metadata.json" }
        guard metadataEntries.count == 1 else {
            throw FieldVisitError.message("The Field visit package’s photo manifest is missing or ambiguous.")
        }
        let photos: [Any]
        do {
            let manifest = try reader.contents(of: metadataEntries[0], maxBytes: 4 * 1024 * 1024)
            guard let json = try JSONSerialization.jsonObject(with: manifest) as? [String: Any],
                  let visit = json["fieldVisit"] as? [String: Any],
                  let listed = visit["photos"] as? [Any] else {
                throw FieldVisitError.message("The Field visit package’s photo manifest is invalid.")
            }
            photos = listed
        } catch let error as FieldVisitError {
            throw error
        } catch {
            throw FieldVisitError.message("The Field visit package’s photo manifest is invalid.")
        }
        let matches = photos.compactMap { item -> [String: Any]? in
            guard let photo = item as? [String: Any], photo["id"] as? String == id else { return nil }
            return photo
        }
        guard matches.count == 1, let path = matches[0]["file"] as? String,
              let relativePath = safeArchivePath(path), !relativePath.hasSuffix("/") else {
            throw FieldVisitError.message("The Field photo “\(id)” is missing or has an unsafe path.")
        }
        let packagePath = root + relativePath
        let entries = reader.entries.filter { safeArchivePath($0.name) == packagePath }
        guard entries.count == 1 else {
            throw FieldVisitError.message("The Field photo “\(id)” is missing or ambiguous in the package.")
        }
        guard entries[0].size <= maxBytes else {
            throw FieldVisitError.message("The Field photo “\(id)” is too large to open.")
        }
        do {
            return ExtractedFieldVisitPhoto(id: id, path: relativePath,
                                            data: try reader.contents(of: entries[0], maxBytes: maxBytes))
        } catch {
            throw FieldVisitError.message("The Field photo “\(id)” couldn’t be read from the package.")
        }
    }

    /// Resolves the stable photo portion of a Field camera id. Older projects do not need a persisted photo-id list.
    public static func photoID(fromCameraID cameraID: String, visitID: String) -> String? {
        guard isSafeSegment(visitID) else { return nil }
        let prefix = "field-\(visitID)-"
        guard cameraID.hasPrefix(prefix) else { return nil }
        let photoID = String(cameraID.dropFirst(prefix.count))
        return isSafeSegment(photoID) ? photoID : nil
    }

    public static func photoID(fromCameraID cameraID: String, origin: FieldVisitOrigin) -> String? {
        photoID(fromCameraID: cameraID, visitID: origin.visitId)
    }

    /// A package cache URL reconstructed from the imported project's persisted origin, not an inbox record.
    public static func packageCacheURL(uid: String, projectID: String, origin: FieldVisitOrigin,
                                       in cacheRoot: URL? = nil) throws -> URL {
        guard isSafeSegment(uid), isSafeSegment(origin.visitId), isSafeSegment(origin.packageId),
              isSafeSegment(projectID), origin.revision >= 1,
              projectID == importedProjectID(visitID: origin.visitId, revision: origin.revision) else {
            throw FieldVisitError.message("Invalid Field visit package path.")
        }
        guard let root = cacheRoot ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw FieldVisitError.message("The Field visit package cache isn’t available.")
        }
        return root.appendingPathComponent("Landscape Logics for Mac/Field Visits/\(uid)", isDirectory: true)
            .appendingPathComponent(projectID, isDirectory: true)
            .appendingPathComponent(origin.packageId)
    }

    public static func packageCacheURL(uid: String, project: Project, in cacheRoot: URL? = nil) throws -> URL {
        guard let origin = project.fieldVisit else {
            throw FieldVisitError.message("This design wasn’t imported from a Field visit.")
        }
        return try packageCacheURL(uid: uid, projectID: project.id, origin: origin, in: cacheRoot)
    }

    /// A package cache URL used while importing or hydrating a visit from the current inbox.
    public static func packageCacheURL(uid: String, visit: FieldVisitRecord, in cacheRoot: URL? = nil) throws -> URL {
        guard isSafeSegment(uid), isSafeSegment(visit.id), isSafeSegment(visit.packageId), visit.revision >= 1 else {
            throw FieldVisitError.message("Invalid field visit package path.")
        }
        let origin = FieldVisitOrigin(visitId: visit.id, revision: visit.revision, packageId: visit.packageId,
                                      linkedProjectId: visit.projectId, importedAt: 0)
        return try packageCacheURL(uid: uid, projectID: importedProjectID(visitID: visit.id, revision: visit.revision),
                                   origin: origin, in: cacheRoot)
    }

    /// Keeps the original package on this Mac for future access to the Field photos. No media is uploaded here.
    @discardableResult
    public static func cachePackage(_ data: Data, uid: String, visit: FieldVisitRecord,
                                    in cacheRoot: URL? = nil) throws -> URL {
        guard data.count <= maxPackageBytes else {
            throw FieldVisitError.message("The Field visit package is too large to cache.")
        }
        let url = try packageCacheURL(uid: uid, visit: visit, in: cacheRoot)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    public static func cachedPackage(uid: String, visit: FieldVisitRecord, in cacheRoot: URL? = nil) -> Data? {
        guard let url = try? packageCacheURL(uid: uid, visit: visit, in: cacheRoot) else { return nil }
        return cachedPackage(at: url)
    }

    public static func cachedPackage(uid: String, project: Project, in cacheRoot: URL? = nil) -> Data? {
        guard let url = try? packageCacheURL(uid: uid, project: project, in: cacheRoot) else { return nil }
        return cachedPackage(at: url)
    }

    /// Materializes a manifest photo beside its cached package, under a path controlled by this app.
    @discardableResult
    public static func materializePhoto(id: String, fromCachedPackage packageURL: URL,
                                        maxBytes: Int = maxPhotoBytes) throws -> URL {
        guard packageURL.isFileURL else {
            throw FieldVisitError.message("The Field visit package cache path is invalid.")
        }
        guard let zip = cachedPackage(at: packageURL) else {
            throw FieldVisitError.message("The Field visit package hasn’t been cached on this Mac.")
        }
        let photo = try extractPhoto(id: id, fromPackage: zip, maxBytes: maxBytes)
        let ext = URL(fileURLWithPath: photo.path).pathExtension
        guard !ext.isEmpty, ext.count <= 16,
              ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw FieldVisitError.message("The Field photo “\(id)” has an unsafe filename.")
        }
        let folder = packageURL.deletingLastPathComponent().appendingPathComponent("Materialized Photos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(id).\(ext)")
        if let existing = try? Data(contentsOf: url, options: .mappedIfSafe), existing == photo.data {
            return url
        }
        try photo.data.write(to: url, options: .atomic)
        return url
    }

    @discardableResult
    public static func materializeCachedPhoto(id: String, uid: String, project: Project,
                                              in cacheRoot: URL? = nil,
                                              maxBytes: Int = maxPhotoBytes) throws -> URL {
        let packageURL = try packageCacheURL(uid: uid, project: project, in: cacheRoot)
        return try materializePhoto(id: id, fromCachedPackage: packageURL, maxBytes: maxBytes)
    }

    // MARK: - Importing (the same ids and names as the web app)

    /// FNV-1a over UTF-16 code units, in base 36: the web app's hash36.
    static func hash36(_ s: String) -> String {
        var h: UInt32 = 2_166_136_261
        for unit in s.utf16 { h = (h ^ UInt32(unit)) &* 16_777_619 }
        return String(h, radix: 36)
    }

    /// The project id an import of this visit revision gets. Deterministic, so importing the same revision twice
    /// (double click, two computers, the web app and this one) finds the same project instead of making another.
    public static func importedProjectID(visitID: String, revision: Int) -> String {
        let safe = String(visitID.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }.prefix(40))
        return "prj_fv_\(safe)_\(hash36(visitID))_r\(revision)"
    }

    /// Revisions that have no active local or cloud account project. Tombstones remain missing, but are deliberately
    /// not importable: a later copy of the visit must not resurrect a project the person deleted.
    public static func pendingImports(_ visits: [FieldVisitRecord], accountProjectIDs: Set<String>,
                                      deletedProjectIDs: Set<String>) -> [FieldVisitRecord] {
        visits.filter {
            let id = importedProjectID(visitID: $0.id, revision: $0.revision)
            return !accountProjectIDs.contains(id) && !deletedProjectIDs.contains(id)
        }
    }

    /// The imported design's name: the visit's title, with the revision once there's more than one.
    public static func importedProjectName(title: String, revision: Int) -> String {
        let base = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Field visit" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        return revision > 1 ? "\(base) (rev \(revision))" : base
    }

    public static func linkedActivityID(visitID: String, revision: Int) -> String {
        "act_" + importedProjectID(visitID: visitID, revision: revision).dropFirst(4)
    }

    /// The web app's quote number for a project id (generateQuoteNumber): LL-<year>-<10000…99999>.
    public static func quoteNumber(projectID: String, year: Int) -> String {
        var hash = 0
        for unit in projectID.utf16 { hash = (hash * 31 + Int(unit)) & 0xfffffff }
        return "LL-\(year)-\(10000 + hash % 90000)"
    }

    /// The project for a visit, from its design (pure: no storage).
    public static func project(from visit: FieldVisitRecord, design: Data, linked: Project?, now: Date,
                               photoIds: [String] = []) throws -> Project {
        var p: Project
        do {
            p = try Project.decode(design)
        } catch {
            throw FieldVisitError.message("The design in this visit couldn’t be opened: \(error.localizedDescription)")
        }
        let id = importedProjectID(visitID: visit.id, revision: visit.revision)
        let ms = (now.timeIntervalSince1970 * 1000).rounded()
        p.id = id
        p.name = importedProjectName(title: visit.title, revision: visit.revision)
        p.created = ms
        p.modified = ms
        p.fieldVisit = FieldVisitOrigin(visitId: visit.id, revision: visit.revision, packageId: visit.packageId,
                                        photoIds: pathSafePhotoIDs(photoIds), linkedProjectId: visit.projectId,
                                        importedAt: ms)

        var crm = p.crm ?? ProjectCRM()
        // A new design gets its own quote number and history, even if the phone embedded the linked project's.
        let quote = quoteNumber(projectID: id, year: Calendar.current.component(.year, from: now))
        crm.otherFields["quoteNumber"] = .string(quote)
        if crm.proposal != nil { crm.proposal?.quoteNumber = quote }
        let title = visit.title.isEmpty ? "Untitled" : visit.title
        crm.activities = [ActivityEntry(id: linkedActivityID(visitID: visit.id, revision: visit.revision), timestamp: ms, kind: .visit,
                                        text: "Imported from field visit “\(title)” (revision \(visit.revision))\(linked.map { ", linked to “\($0.name)”" } ?? "")")]
        if let lc = linked?.crm {
            crm.clientID = lc.clientID ?? crm.clientID
            crm.stage = lc.stage
            for key in ["leadSource", "budgetRange", "budgetTarget"] {
                if let v = lc.otherFields[key] { crm.otherFields[key] = v }
            }
        }
        p.crm = crm
        if let linked {
            // Fill in client details the design doesn't have from the linked project.
            if p.info.client.isEmpty { p.info.client = linked.info.client }
            if p.info.clientPhone.isEmpty { p.info.clientPhone = linked.info.clientPhone }
            if p.info.clientEmail.isEmpty { p.info.clientEmail = linked.info.clientEmail }
            if p.info.address.isEmpty { p.info.address = linked.info.address }
        }
        return p
    }

    /// The activity added once to the linked project when a visit is imported.
    public static func linkedProjectActivity(visit: FieldVisitRecord, importedName: String, now: Date) -> ActivityEntry {
        let title = visit.title.isEmpty ? "Untitled" : visit.title
        return ActivityEntry(id: linkedActivityID(visitID: visit.id, revision: visit.revision), timestamp: (now.timeIntervalSince1970 * 1000).rounded(),
                             kind: .visit, text: "Field visit “\(title)” (revision \(visit.revision)) imported as “\(importedName)”")
    }

    private static func cachedPackage(at url: URL) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size <= maxPackageBytes,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= maxPackageBytes else { return nil }
        return data
    }

    private static func safeArchivePath(_ path: String) -> String? {
        guard !path.isEmpty, path.utf8.count <= 4096, !path.hasPrefix("/"), !path.contains("\\"),
              path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(":") }) else { return nil }
        return path
    }

    private static func designPath(in reader: ZipReader) throws -> String {
        let designs = reader.entries.compactMap { entry -> (ZipReader.Entry, String)? in
            guard let path = safeArchivePath(entry.name),
                  let base = path.split(separator: "/").last.map(String.init),
                  !path.hasPrefix("__MACOSX/"), !base.hasPrefix("._"), base.lowercased().hasSuffix(".gwnative") else {
                return nil
            }
            return (entry, path)
        }
        guard !designs.isEmpty else {
            throw FieldVisitError.message("The visit package doesn’t contain a .gwnative design.")
        }
        let depth = { (item: (ZipReader.Entry, String)) in item.1.split(separator: "/").count }
        let shallowest = designs.map(depth).min()!
        let top = designs.filter { depth($0) == shallowest }
        guard top.count == 1 else {
            throw FieldVisitError.message("The visit package contains \(top.count) designs; expected one.")
        }
        return top[0].1
    }
}
