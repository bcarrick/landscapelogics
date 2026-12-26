import Foundation
import Testing
@testable import LandscapeLogicsCore

/// Answers the requests the site-files code sends, and keeps them to check.
private final class SiteFilesHTTP: CloudHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var queryRows: [[String: Any]] = []
    var file = Data("0\nSECTION".utf8)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body) = lock.withLock { () -> (Int, Data) in
            requests.append(request)
            let url = request.url!.absoluteString
            if url.hasSuffix(":runQuery") { return (200, (try? JSONSerialization.data(withJSONObject: queryRows)) ?? Data()) }
            if url.contains("alt=media") { return (200, file) }
            if request.httpMethod == "DELETE" { return (404, Data(#"{"error":{"message":"Not Found"}}"#.utf8)) }
            return (200, Data("{}".utf8))
        }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct SiteFilesTests {
    private func text(_ request: URLRequest) -> String {
        String(decoding: request.httpBody ?? Data(), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
    }

    private func sample(id: String = "sf_1", kind: SiteFileKind = .dxf, name: String = "site.dxf", createdAt: Date = Date(timeIntervalSince1970: 2)) -> SiteFile {
        SiteFiles.record(id: id, projectId: "prj_1", projectName: "Smith backyard", kind: kind, fileName: name, bytes: 9,
                         summary: "12 objects", now: createdAt)
    }

    private func overlay(_ source: String?, type: String = "png") -> BackgroundImage {
        BackgroundImage(image: "data:image/\(type);base64,iVBORw0KGgo=", x: 0, y: 0, scale: 1, rotation: 0, opacity: 1,
                        visible: true, show3d: false, locked: true, source: source)
    }

    @Test func idsPathsAndTypes() throws {
        let id = SiteFiles.newID()
        #expect(id.hasPrefix("sf_") && ProjectMedia.isSafeID(id))
        #expect(try SiteFiles.objectPath(uid: "u1", projectId: "prj_1", id: "sf_1") == "users/u1/siteFiles/prj_1/sf_1")
        #expect(throws: (any Error).self) { try SiteFiles.objectPath(uid: "u1", projectId: "..", id: "sf_1") }
        #expect(SiteFiles.contentType(fileName: "Plat.PDF") == "application/pdf")
        #expect(SiteFiles.contentType(fileName: "pts.csv") == "text/csv")
        #expect(SiteFiles.contentType(fileName: "site.dxf") == "application/dxf")
        #expect(SiteFiles.contentType(fileName: "site.dwg") == "application/octet-stream")
        #expect(SiteFiles.contentType(fileName: "page.html") == "application/octet-stream")
    }

    @Test func recordIsCleanedLikeTheWeb() {
        let f = sample()
        #expect(f.contentType == "application/dxf" && f.createdAt == 2000 && f.summary == "12 objects")
        let odd = SiteFiles.record(id: "sf_2", projectId: "prj_1", projectName: "", kind: .bearings, fileName: "  ", bytes: -1,
                                   summary: String(repeating: "x", count: 600))
        #expect(odd.fileName == "bearings.txt" && odd.contentType == "text/plain" && odd.bytes == 0 && odd.summary.count == 500)
        #expect(sample(kind: .plotPlan, name: "plat.pdf").canUseAsOverlay)
        #expect(!sample().canUseAsOverlay)
        #expect(SiteFiles.bearingsFileName().range(of: #"^bearings-\d{4}-\d{2}-\d{2}\.txt$"#, options: .regularExpression) != nil)
    }

    @Test func fieldsRoundTrip() throws {
        let f = sample()
        let raw = SiteFiles.fields(f).mapValues(CloudProjects.firestoreValue)
        #expect((raw["bytes"] as? [String: Any])?["integerValue"] as? String == "9")
        let back = try #require(SiteFiles.parse(id: "sf_1", fields: CloudProjects.plainFields(raw)))
        #expect(back == f)
        #expect(SiteFiles.parse(id: "sf_1", fields: ["schemaVersion": 1.0, "projectId": "prj_1", "kind": "photo", "createdAt": 1.0]) == nil)
        var html = SiteFiles.fields(f)
        html["contentType"] = "text/html"
        #expect(SiteFiles.parse(id: "sf_1", fields: CloudProjects.plainFields(html.mapValues(CloudProjects.firestoreValue)))?.contentType == "application/octet-stream")
    }

    @Test func sortedIsNewestFirstWithoutRepeats() {
        let a = sample(id: "sf_a", createdAt: Date(timeIntervalSince1970: 1))
        let b = sample(id: "sf_b", createdAt: Date(timeIntervalSince1970: 3))
        #expect(SiteFiles.sorted([a, b, a]).map(\.id) == ["sf_b", "sf_a"])
    }

    @Test func overlayIsKeptOnlyWhenNeeded() {
        #expect(!SiteFiles.overlayNeedsKeeping(nil, files: []))
        var tile = overlay("Aerial")
        tile.image = "https://tiles.example/a.png"
        #expect(!SiteFiles.overlayNeedsKeeping(tile, files: []))
        #expect(SiteFiles.overlayNeedsKeeping(overlay("scan.png"), files: []))
        #expect(!SiteFiles.overlayNeedsKeeping(overlay("scan.png"), files: [sample(kind: .plotPlan, name: "scan.png")]))
        #expect(SiteFiles.overlayNeedsKeeping(overlay("scan.png"), files: [sample(kind: .dxf, name: "scan.png")]))
        #expect(!SiteFiles.overlayNeedsKeeping(overlay("Aerial"), files: [sample(kind: .plotPlan, name: "Aerial.png")]))
        #expect(SiteFiles.overlayFileName(overlay("Aerial")) == "Aerial.png")
        #expect(SiteFiles.overlayFileName(overlay(nil, type: "jpeg")) == "earlier-overlay.jpg")
        #expect(SiteFiles.overlayFileName(overlay("a/b:c.png")) == "a-b-c.png")
        #expect(SiteFiles.overlayData(overlay("x")) != nil)
    }

    @Test func saveListDownloadAndDelete() async throws {
        let http = SiteFilesHTTP()
        let f = sample()
        try await CloudSiteFiles.save(uid: "u1", record: f, data: Data("0\nSECTION".utf8), idToken: "tok", http: http)
        #expect(http.requests.count == 2)
        let upload = http.requests[0]
        #expect(upload.httpMethod == "POST" && upload.value(forHTTPHeaderField: "Authorization") == "Firebase tok")
        #expect(upload.url!.absoluteString.contains("name=users%2Fu1%2FsiteFiles%2Fprj_1%2Fsf_1"))
        #expect(text(upload).contains(#""contentType":"application/dxf""#))
        #expect(text(http.requests[1]).contains("users/u1/siteFiles/sf_1"))

        http.queryRows = [["document": ["name": "projects/p/databases/(default)/documents/users/u1/siteFiles/sf_1",
                                        "fields": SiteFiles.fields(f).mapValues(CloudProjects.firestoreValue)]], ["readTime": "x"]]
        #expect(try await CloudSiteFiles.list(uid: "u1", projectId: "prj_1", idToken: "tok", http: http) == [f])
        #expect(text(http.requests.last!).contains(#""collectionId":"siteFiles""#))
        #expect(try await CloudSiteFiles.download(uid: "u1", file: f, idToken: "tok", http: http) == Data("0\nSECTION".utf8))
        try await CloudSiteFiles.remove(uid: "u1", file: f, idToken: "tok", http: http)
        #expect(text(try #require(http.requests.last)).contains(#""delete""#))
    }

    @Test func tooBigIsRefused() async {
        let http = SiteFilesHTTP()
        await #expect(throws: CloudError.self) {
            try await CloudSiteFiles.save(uid: "u1", record: sample(), data: Data(count: SiteFiles.maxBytes + 1), idToken: "tok", http: http)
        }
        #expect(http.requests.isEmpty)
    }
}
