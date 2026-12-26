import Foundation
import Testing
@testable import LandscapeLogicsCore

/// An in-memory Firebase Storage bucket answering the REST calls the media sync makes: list, metadata, download,
/// multipart upload and delete.
final class FakeStorage: CloudHTTP, @unchecked Sendable {
    struct Object { var data: Data; var contentType: String; var metadata: [String: String] }
    private let lock = NSLock()
    private(set) var objects: [String: Object] = [:]
    private(set) var uploads = 0
    private(set) var authHeaders: Set<String> = []

    func put(_ path: String, _ data: Data, contentType: String = "image/jpeg", metadata: [String: String]) {
        lock.withLock { objects[path] = Object(data: data, contentType: contentType, metadata: metadata) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = lock.withLock { handle(request) }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func json(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }

    private func handle(_ request: URLRequest) -> (Int, Data) {
        authHeaders.insert(request.value(forHTTPHeaderField: "Authorization") ?? "")
        let url = request.url!.absoluteString
        guard let range = url.range(of: "/o") else { return (400, Data()) }
        let rest = url[range.upperBound...]
        let query = URLComponents(string: url)?.queryItems ?? []
        func q(_ name: String) -> String? { query.first { $0.name == name }?.value }
        switch request.httpMethod ?? "GET" {
        case "POST":
            guard request.value(forHTTPHeaderField: "X-Goog-Upload-Protocol") == "multipart",
                  let type = request.value(forHTTPHeaderField: "Content-Type"), let b = type.components(separatedBy: "boundary=").last,
                  let body = request.httpBody, let name = q("name") else { return (400, Data()) }
            let parts = split(body, boundary: b)
            guard parts.count == 2,
                  let meta = (try? JSONSerialization.jsonObject(with: parts[0].body)) as? [String: Any],
                  meta["name"] as? String == name else { return (400, Data()) }
            uploads += 1
            objects[name] = Object(data: parts[1].body, contentType: meta["contentType"] as? String ?? "",
                                   metadata: meta["metadata"] as? [String: String] ?? [:])
            return (200, json(["name": name]))
        case "DELETE":
            let path = String(rest.dropFirst()).removingPercentEncoding ?? ""
            guard objects.removeValue(forKey: path) != nil else { return (404, json(["error": ["message": "Not Found"]])) }
            return (204, Data())
        default:
            if rest.hasPrefix("?") || rest.isEmpty {
                let prefix = q("prefix") ?? ""
                let names = objects.keys.filter { $0.hasPrefix(prefix) && !$0.dropFirst(prefix.count).contains("/") }.sorted()
                return (200, json(["items": names.map { ["name": $0, "bucket": "b"] }]))
            }
            let pathPart = rest.dropFirst().split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
            let path = pathPart.removingPercentEncoding ?? ""
            guard let o = objects[path] else { return (404, json(["error": ["message": "Not Found"]])) }
            if q("alt") == "media" { return (200, o.data) }
            let resource: [String: Any] = ["name": path, "size": String(o.data.count), "contentType": o.contentType, "metadata": o.metadata]
            return (200, json(resource))
        }
    }

    private func split(_ body: Data, boundary: String) -> [(headers: String, body: Data)] {
        let marker = Data("--\(boundary)".utf8)
        var out: [(headers: String, body: Data)] = []
        var chunks: [Data] = []
        var start = body.startIndex
        while let r = body.range(of: marker, in: start..<body.endIndex) {
            if r.lowerBound > start { chunks.append(body[start..<r.lowerBound]) }
            start = r.upperBound
        }
        for chunk in chunks {
            var c = Data(chunk)
            if c.starts(with: Data("\r\n".utf8)) { c.removeFirst(2) }
            if c.count >= 2, c.suffix(2) == Data("\r\n".utf8) { c.removeLast(2) }
            guard let sep = c.range(of: Data("\r\n\r\n".utf8)) else { continue }
            out.append((headers: String(decoding: c[c.startIndex..<sep.lowerBound], as: UTF8.self), body: Data(c[sep.upperBound...])))
        }
        return out
    }
}

@Suite struct ProjectMediaTests {
    let uid = "u1"

    func tempLibrary() throws -> ProjectMediaLibrary {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ProjectMediaLibrary(root: root)
    }

    func item(_ id: String, project: String = "prj_1", uploaded: Bool = false, created: Double = 1000) -> ProjectMediaItem {
        ProjectMediaItem(id: id, projectId: project, kind: .photo, name: "\(id) view.jpg", created: created, width: 1920, height: 1080,
                         contentType: "image/jpeg", uploaded: uploaded)
    }

    @Test func pathsAndIdsMatchTheWebApp() throws {
        #expect(try ProjectMedia.objectPath(uid: uid, projectId: "prj_1", id: "md_abc") == "users/u1/media/prj_1/md_abc")
        #expect(throws: CloudError.self) { _ = try ProjectMedia.objectPath(uid: uid, projectId: "../x", id: "md") }
        #expect(throws: CloudError.self) { _ = try ProjectMedia.objectPath(uid: uid, projectId: "p", id: "a/b") }
        #expect(throws: CloudError.self) { _ = try ProjectMedia.objectPath(uid: uid, projectId: "p", id: "..") }
        #expect(ProjectMedia.isSafeID(ProjectMedia.newID()))
        #expect(ProjectMedia.newID().hasPrefix("md_"))
        #expect(ProjectMedia.contentType(forName: "tour.mp4", kind: .video) == "video/mp4")
        #expect(ProjectMedia.contentType(forName: "Render.PNG", kind: .photo) == "image/png")
        #expect(ProjectMediaLibrary.fileName(id: "md_1", name: "Back yard.jpeg", contentType: "image/jpeg") == "md_1.jpeg")
        #expect(ProjectMediaLibrary.fileName(id: "md_1", name: "no extension", contentType: "video/mp4") == "md_1.mp4")
        #expect(ProjectMediaLibrary.fileName(id: "md_1", name: "sneaky.json", contentType: "image/png") == "md_1.png")
    }

    @Test func metadataRoundTripsLikeTheWebApp() throws {
        let m = item("md_1")
        let meta = ProjectMedia.metadata(m)
        #expect(meta == ["kind": "photo", "name": "md_1 view.jpg", "created": "1000", "width": "1920", "height": "1080"])
        let back = try #require(ProjectMedia.item(projectId: "prj_1", id: "md_1", metadata: meta, contentType: "image/jpeg"))
        #expect(back.kind == .photo && back.name == m.name && back.created == 1000 && back.width == 1920 && back.height == 1080 && back.uploaded)
        // Files without a media kind aren't ours (mediaFromMetadata returns null).
        #expect(ProjectMedia.item(projectId: "prj_1", id: "x", metadata: ["name": "a"], contentType: nil) == nil)
        #expect(ProjectMedia.item(projectId: "prj_1", id: "x", metadata: nil, contentType: nil) == nil)
        let video = try #require(ProjectMedia.item(projectId: "p", id: "v", metadata: ["kind": "video"], contentType: "video/mp4",
                                                   now: Date(timeIntervalSince1970: 5)))
        #expect(video.name == "v" && video.created == 5000 && video.width == nil)
    }

    @Test func syncPlanFollowsTheWebRules() {
        let local = [item("a", uploaded: true), item("b", uploaded: false), item("c", uploaded: true), item("d", uploaded: false)]
        let plan = ProjectMedia.plan(local: local, remote: ["a", "b", "e"])
        #expect(plan.markUploaded == ["b"])
        #expect(plan.removeLocal == ["c"])
        #expect(plan.upload == ["d"])
        #expect(plan.download == ["e"])
    }

    @Test func libraryKeepsItemsAndFiles() throws {
        let lib = try tempLibrary()
        try lib.save(item("md_old", created: 1000), data: Data([1, 2, 3]))
        try lib.save(item("md_new", created: 2000), data: Data([4, 5]))
        #expect(lib.list("prj_1").map(\.id) == ["md_new", "md_old"])
        let newest = try #require(lib.list("prj_1").first)
        #expect(lib.data(newest) == Data([4, 5]))
        #expect(lib.fileURL(newest)?.lastPathComponent == "md_new.jpg")
        lib.setUploaded(projectId: "prj_1", id: "md_new")
        #expect(lib.item(projectId: "prj_1", id: "md_new")?.uploaded == true)
        lib.remove(projectId: "prj_1", id: "md_old")
        #expect(lib.list("prj_1").map(\.id) == ["md_new"])
        lib.removeProject("prj_1")
        #expect(lib.list("prj_1").isEmpty)
        // Unsafe project ids never reach the disk.
        #expect(lib.folder("../escape") == nil)
        #expect(throws: CloudError.self) { try lib.save(item("md_1", project: "../escape"), data: Data()) }
    }

    @Test func uploadSendsTheFileAndItsDetails() async throws {
        let storage = FakeStorage()
        try await CloudMedia.upload(uid: uid, item: item("md_1"), data: Data("jpeg bytes".utf8), idToken: "tok", http: storage)
        let o = try #require(storage.objects["users/u1/media/prj_1/md_1"])
        #expect(o.data == Data("jpeg bytes".utf8) && o.contentType == "image/jpeg")
        #expect(o.metadata["kind"] == "photo" && o.metadata["created"] == "1000" && o.metadata["width"] == "1920")
        #expect(storage.authHeaders == ["Firebase tok"])
        #expect(try await CloudMedia.list(uid: uid, projectId: "prj_1", idToken: "tok", http: storage) == ["md_1"])
        let (back, data) = try #require(try await CloudMedia.download(uid: uid, projectId: "prj_1", id: "md_1", idToken: "tok", http: storage))
        #expect(back.name == "md_1 view.jpg" && back.uploaded && data == Data("jpeg bytes".utf8))
        try await CloudMedia.remove(uid: uid, projectId: "prj_1", id: "md_1", idToken: "tok", http: storage)
        // Deleting what's already gone is fine.
        try await CloudMedia.remove(uid: uid, projectId: "prj_1", id: "md_1", idToken: "tok", http: storage)
        #expect(storage.objects.isEmpty)
    }

    @Test func syncBringsBothCopiesLevel() async throws {
        let storage = FakeStorage()
        let lib = try tempLibrary()
        // Made on the web: only in the account.
        storage.put("users/u1/media/prj_1/md_web", Data("from web".utf8),
                    metadata: ["kind": "photo", "name": "Web render.jpg", "created": "3000", "width": "800", "height": "600"])
        // Another project's media stays out.
        storage.put("users/u1/media/prj_2/md_other", Data([0]), metadata: ["kind": "photo"])
        // Made here and never uploaded; and one uploaded earlier and since deleted on Windows.
        try lib.save(item("md_mac"), data: Data("from mac".utf8))
        try lib.save(item("md_gone", uploaded: true), data: Data("old".utf8))

        let changed = try await lib.sync(projectId: "prj_1", uid: uid, idToken: "tok", http: storage)
        #expect(changed)
        #expect(Set(lib.list("prj_1").map(\.id)) == ["md_web", "md_mac"])
        let allUploaded = lib.list("prj_1").allSatisfy { $0.uploaded }
        #expect(allUploaded)
        let web = try #require(lib.item(projectId: "prj_1", id: "md_web"))
        #expect(lib.data(web) == Data("from web".utf8) && web.name == "Web render.jpg" && web.width == 800)
        #expect(storage.objects["users/u1/media/prj_1/md_mac"]?.data == Data("from mac".utf8))

        // A second sync has nothing to do.
        let uploads = storage.uploads
        #expect(try await lib.sync(projectId: "prj_1", uid: uid, idToken: "tok", http: storage) == false)
        #expect(storage.uploads == uploads)

        // Removing a project's media from the account leaves other projects alone.
        try await CloudMedia.removeProject(uid: uid, projectId: "prj_1", idToken: "tok", http: storage)
        #expect(Array(storage.objects.keys) == ["users/u1/media/prj_2/md_other"])
    }
}
