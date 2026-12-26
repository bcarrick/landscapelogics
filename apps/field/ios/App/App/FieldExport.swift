import Foundation
import WebKit

enum FieldArchivePath {
    private static let allowedMediaRoots: Set<String> = ["photos", "memos", "maps", "3d-orbit"]

    static func isSafeMember(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 1024,
              !path.hasPrefix("/"), !path.contains("\\") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.count <= 12 else { return false }
        return parts.allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
                && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        }
    }

    static func isSafeMediaPath(_ path: String) -> Bool {
        guard isSafeMember(path),
              let root = path.split(separator: "/").first else { return false }
        return allowedMediaRoots.contains(String(root))
    }
}

enum FieldExport {
    static let archiveLimit = 200 * 1024 * 1024
    private static let syncEndpoint = "/api/field-visits"

    static func captureFolderName(_ title: String) -> String {
        var cleaned = title.replacingOccurrences(
            of: #"[<>:"/\\|?*\r\n]"#, with: "-", options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(of: #"\p{Cc}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,."))
        if cleaned.count > 120 {
            cleaned = String(cleaned.prefix(120))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,."))
        }
        if cleaned.isEmpty { return "Property" }
        return cleaned
    }

    static func designFileName(_ title: String) -> String {
        "\(captureFolderName(title)).landscapelogics"
    }

    /// Where the package's local east/north meters are measured from: the house's center, or the visit's
    /// target when no house outline is known. The 3D views use the same origin for their camera positions.
    static func exportOrigin(visit: Visit, pack: JobPack?) -> Position {
        if let pts = FieldGeo.buildingsOnSite(visit, pack).first?.points, !pts.isEmpty {
            let sx = pts.reduce(0.0) { $0 + $1[0] }
            let sy = pts.reduce(0.0) { $0 + $1[1] }
            return [sx / Double(pts.count), sy / Double(pts.count)]
        }
        return visit.target
    }

    /// Writes the visit package ZIP. Its text files (metadata.json, context.md, zones.geojson, the design and
    /// elevation.json) come from the shared writer the web app uses (FieldPackageWriter); this adds the photos,
    /// memos and 3D views it lists.
    static func exportVisitZip(visit: Visit, pack: JobPack?, mediaURL: (String) throws -> URL, outURL: URL) async throws -> URL {
        try? FileManager.default.removeItem(at: outURL)
        let package = try await FieldPackageWriter.shared.write(visit: visit, pack: pack)
        let expectedFolder = captureFolderName(visit.title) + ".landscapelogics"
        guard package.folder == expectedFolder,
              !package.folder.contains("/"),
              FieldArchivePath.isSafeMember(package.folder + "/metadata.json") else {
            throw NSError(domain: "FieldExport", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "The visit package contains an invalid path.",
            ])
        }
        let folder = package.folder + "/"
        var entries: [ZipWriter.Entry] = []
        var memberPaths = Set<String>()
        for (relative, text) in package.files.sorted(by: { $0.key < $1.key }) {
            let member = folder + relative
            guard FieldArchivePath.isSafeMember(member), memberPaths.insert(member).inserted else {
                throw NSError(domain: "FieldExport", code: 6, userInfo: [
                    NSLocalizedDescriptionKey: "The visit package contains an invalid or duplicate path.",
                ])
            }
            entries.append(ZipWriter.Entry(name: member, source: .text(text)))
        }
        let listedMedia = packageMediaPaths(listedByWriter: package.media, pack: pack)
        for rel in listedMedia.sorted() {
            guard FieldArchivePath.isSafeMediaPath(rel), memberPaths.insert(folder + rel).inserted else {
                throw NSError(domain: "FieldExport", code: 6, userInfo: [
                    NSLocalizedDescriptionKey: "The visit package contains an invalid or duplicate media path.",
                ])
            }
            let fileURL = try mediaURL(rel)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                throw NSError(domain: "FieldExport", code: 7, userInfo: [
                    NSLocalizedDescriptionKey: "A visit capture is missing from this device: \(rel). Download the job pack again or recapture the media.",
                ])
            }
            entries.append(ZipWriter.Entry(name: folder + rel, source: .file(fileURL)))
        }
        try ZipWriter.archive(entries: entries, to: outURL, limit: Int64(archiveLimit))
        return outURL
    }

    static func packageMediaPaths(listedByWriter: [String], pack: JobPack?) -> Set<String> {
        Set(listedByWriter + (pack?.tiles.map(\.file) ?? []))
    }

    #if DEBUG
    static func assertArchiveCases() {
        assert(captureFolderName(" 123 Main St, Rochester ") == "123 Main St, Rochester")
        assert(captureFolderName("43.21225, -77.42986") == "43.21225, -77.42986")
        assert(FieldArchivePath.isSafeMember("property.landscapelogics/metadata.json"))
        assert(FieldArchivePath.isSafeMember("43.21225, -77.42986.landscapelogics/metadata.json"))
        assert(FieldArchivePath.isSafeMediaPath("maps/nys-0.png"))
        assert(FieldArchivePath.isSafeMediaPath("3d-orbit/google/house.webp"))
        assert(!FieldArchivePath.isSafeMediaPath("../maps/a.png"))
        assert(!FieldArchivePath.isSafeMediaPath("/maps/a.png"))
        assert(!FieldArchivePath.isSafeMediaPath("maps/../a.png"))
        assert(!FieldArchivePath.isSafeMediaPath("maps\\a.png"))
        assert(!FieldArchivePath.isSafeMediaPath("private/key.txt"))
        let pack = JobPack(
            bounds: [-77.65, 43.12, -77.63, 43.14],
            tiles: [RasterTile(
                id: "nys-0",
                file: "maps/nys-0.png",
                bounds: [-77.65, 43.12, -77.63, 43.14]
            )],
            imagery: FieldGis.nysCredit,
            buildings: nil,
            terrain: nil,
            savedAt: nil
        )
        assert(packageMediaPaths(listedByWriter: ["photos/photo.jpg"], pack: pack)
            == Set(["photos/photo.jpg", "maps/nys-0.png"]))
        do { try ZipWriter.assertArchiveCases() }
        catch { assertionFailure("ZIP writer check failed: \(error.localizedDescription)") }
    }
    #endif

    static func validateServer(_ input: String) throws -> String {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              (url.path.isEmpty || url.path == "/"),
              url.query == nil, url.fragment == nil else {
            throw NSError(domain: "FieldSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Enter the HTTPS address of the Landscape Logics server, with no path."])
        }
        return "https://\(host)\(url.port.map { ":\($0)" } ?? "")"
    }

    static func readInbox(server: String, key: String) async throws -> [InboxEntry] {
        var req = URLRequest(url: URL(string: server + syncEndpoint)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw NSError(domain: "FieldSync", code: code, userInfo: [NSLocalizedDescriptionKey: "Landscape Logics responded with HTTP \(code)."])
        }
        return try JSONDecoder().decode([InboxEntry].self, from: data)
    }

    static func uploadVisitZip(server: String, key: String, visitId: String, revision: Int, zipURL: URL) async throws -> Int {
        var req = URLRequest(url: URL(string: "\(server)\(syncEndpoint)/\(visitId)/\(revision)")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: zipURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw NSError(domain: "FieldSync", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The visit ZIP is missing or invalid.",
            ])
        }
        let bytes = try zipURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard bytes > 4 else {
            throw NSError(domain: "FieldSync", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The visit ZIP is missing or invalid.",
            ])
        }
        guard bytes <= archiveLimit else {
            throw NSError(domain: "FieldSync", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "This visit exceeds the 200 MB handoff limit.",
            ])
        }
        let (data, resp) = try await URLSession.shared.upload(for: req, fromFile: zipURL)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw NSError(domain: "FieldSync", code: code, userInfo: [NSLocalizedDescriptionKey: "Landscape Logics responded with HTTP \(code)."])
        }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return obj?["revision"] as? Int ?? 0
    }

    static func downloadInboxZip(server: String, key: String, entry: InboxEntry, dest: URL) async throws -> URL {
        var req = URLRequest(url: URL(string: "\(server)\(syncEndpoint)/\(entry.id)/\(entry.revision)")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw NSError(domain: "FieldSync", code: code, userInfo: [NSLocalizedDescriptionKey: "Landscape Logics responded with HTTP \(code)."])
        }
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: dest, options: .atomic)
        return dest
    }
}

// MARK: - Pure Swift Standard PKZIP Writer (zero external dependencies)

enum ZipWriter {
    struct Entry {
        enum Source {
            case text(String)
            case file(URL)
        }

        let name: String
        let source: Source
    }

    enum Failure: LocalizedError {
        case invalidArchive
        case limitExceeded(Int64)
        case unsupportedValue

        var errorDescription: String? {
            switch self {
            case .invalidArchive: "The visit ZIP could not be created."
            case let .limitExceeded(limit):
                "This visit exceeds the \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)) handoff limit."
            case .unsupportedValue: "The visit ZIP contains an unsupported path or entry."
            }
        }
    }

    private struct CentralRecord {
        let name: Data
        let crc: UInt32
        let size: UInt32
        let offset: UInt32
    }

    private final class Output {
        private let handle: FileHandle
        private let limit: Int64
        private(set) var offset: Int64 = 0

        init(handle: FileHandle, limit: Int64) {
            self.handle = handle
            self.limit = limit
        }

        func write(_ data: Data) throws {
            let next = try ArchiveBoundary.advance(offset, by: Int64(data.count), limit: limit)
            try handle.write(contentsOf: data)
            offset = next
        }
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func archive(entries: [Entry], to url: URL, limit: Int64) throws {
        guard entries.count <= Int(UInt16.max) else { throw Failure.unsupportedValue }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw Failure.invalidArchive
        }
        let handle: FileHandle
        do { handle = try FileHandle(forWritingTo: url) }
        catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        do {
            let output = Output(handle: handle, limit: limit)
            var central: [CentralRecord] = []
            central.reserveCapacity(entries.count)
            for entry in entries {
                let name = Data(entry.name.utf8)
                guard !name.isEmpty, name.count <= Int(UInt16.max) else { throw Failure.unsupportedValue }
                let localOffset = try zip32(output.offset)

                var header = Data()
                appendU32(&header, 0x04034B50)
                appendU16(&header, 20)
                appendU16(&header, 0x0808) // UTF-8 name and a following data descriptor.
                appendU16(&header, 0) // STORE
                appendU16(&header, 0)
                appendU16(&header, 0)
                appendU32(&header, 0)
                appendU32(&header, 0)
                appendU32(&header, 0)
                appendU16(&header, UInt16(name.count))
                appendU16(&header, 0)
                try output.write(header)
                try output.write(name)

                let (size, crc) = try stream(entry.source, to: output)
                let zipSize = try zip32(size)

                var descriptor = Data()
                appendU32(&descriptor, 0x08074B50)
                appendU32(&descriptor, crc)
                appendU32(&descriptor, zipSize)
                appendU32(&descriptor, zipSize)
                try output.write(descriptor)

                central.append(CentralRecord(name: name, crc: crc, size: zipSize, offset: localOffset))
            }

            let centralOffset = try zip32(output.offset)
            for record in central {
                var header = Data()
                appendU32(&header, 0x02014B50)
                appendU16(&header, 20) // version made by
                appendU16(&header, 20) // version needed
                appendU16(&header, 0x0808)
                appendU16(&header, 0)
                appendU16(&header, 0)
                appendU16(&header, 0)
                appendU32(&header, record.crc)
                appendU32(&header, record.size)
                appendU32(&header, record.size)
                appendU16(&header, UInt16(record.name.count))
                appendU16(&header, 0)
                appendU16(&header, 0)
                appendU16(&header, 0)
                appendU16(&header, 0)
                appendU32(&header, 0)
                appendU32(&header, record.offset)
                try output.write(header)
                try output.write(record.name)
            }
            let centralSize = try zip32(output.offset - Int64(centralOffset))

            var trailer = Data()
            appendU32(&trailer, 0x06054B50)
            appendU16(&trailer, 0)
            appendU16(&trailer, 0)
            appendU16(&trailer, UInt16(entries.count))
            appendU16(&trailer, UInt16(entries.count))
            appendU32(&trailer, centralSize)
            appendU32(&trailer, centralOffset)
            appendU16(&trailer, 0)
            try output.write(trailer)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func stream(_ source: Entry.Source, to output: Output) throws -> (size: Int64, crc: UInt32) {
        switch source {
        case let .text(text):
            let data = Data(text.utf8)
            try output.write(data)
            return (Int64(data.count), updateCRC(data, after: 0xFFFFFFFF) ^ 0xFFFFFFFF)
        case let .file(url):
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            var size: Int64 = 0
            var crc: UInt32 = 0xFFFFFFFF
            while let data = try input.read(upToCount: 64 * 1024), !data.isEmpty {
                let next = try ArchiveBoundary.advance(
                    size,
                    by: Int64(data.count),
                    limit: Int64(UInt32.max)
                )
                try output.write(data)
                size = next
                crc = updateCRC(data, after: crc)
            }
            return (size, crc ^ 0xFFFFFFFF)
        }
    }

    private static func updateCRC(_ data: Data, after seed: UInt32) -> UInt32 {
        var crc = seed
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc
    }

    private static func zip32(_ value: Int64) throws -> UInt32 {
        guard value >= 0, value <= Int64(UInt32.max) else { throw Failure.unsupportedValue }
        return UInt32(value)
    }

    private static func appendU16(_ d: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private static func appendU32(_ d: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    #if DEBUG
    struct Inspection {
        let names: [String]
        let byteCount: Int
        let payloadBytes: Int64
    }

    static func inspectArchive(at url: URL) throws -> Inspection {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count >= 22, data.count <= Int(UInt32.max) else { throw Failure.invalidArchive }
        let start = max(0, data.count - 65_557)
        var trailer: Int?
        for index in stride(from: data.count - 22, through: start, by: -1)
            where u32(data, index) == 0x06054B50
                && index + 22 + Int(u16(data, index + 20)) == data.count {
            trailer = index
            break
        }
        guard let trailer,
              u16(data, trailer + 4) == 0,
              u16(data, trailer + 6) == 0,
              u16(data, trailer + 8) == u16(data, trailer + 10) else {
            throw Failure.invalidArchive
        }
        let count = Int(u16(data, trailer + 10))
        let centralSize = Int(u32(data, trailer + 12))
        let centralOffset = Int(u32(data, trailer + 16))
        guard centralOffset + centralSize == trailer else { throw Failure.invalidArchive }

        var cursor = centralOffset
        var names: [String] = []
        var members = Set<String>()
        var payloadBytes: Int64 = 0
        for _ in 0..<count {
            guard cursor + 46 <= trailer, u32(data, cursor) == 0x02014B50 else {
                throw Failure.invalidArchive
            }
            let flags = u16(data, cursor + 8)
            let method = u16(data, cursor + 10)
            let crc = u32(data, cursor + 16)
            let compressed = Int(u32(data, cursor + 20))
            let uncompressed = Int(u32(data, cursor + 24))
            let nameLength = Int(u16(data, cursor + 28))
            let extraLength = Int(u16(data, cursor + 30))
            let commentLength = Int(u16(data, cursor + 32))
            let localOffset = Int(u32(data, cursor + 42))
            let next = cursor + 46 + nameLength + extraLength + commentLength
            guard flags == 0x0808, method == 0, compressed == uncompressed,
                  next <= trailer else {
                throw Failure.invalidArchive
            }
            let nameData = data.subdata(in: cursor + 46..<(cursor + 46 + nameLength))
            guard let name = String(data: nameData, encoding: .utf8),
                  members.insert(name).inserted,
                  localOffset + 30 + nameLength + compressed + 16 <= centralOffset,
                  u32(data, localOffset) == 0x04034B50,
                  u16(data, localOffset + 6) == flags,
                  u16(data, localOffset + 8) == method,
                  u32(data, localOffset + 14) == 0,
                  u32(data, localOffset + 18) == 0,
                  u32(data, localOffset + 22) == 0,
                  Int(u16(data, localOffset + 26)) == nameLength,
                  data.subdata(in: localOffset + 30..<(localOffset + 30 + nameLength)) == nameData else {
                throw Failure.invalidArchive
            }

            let payloadStart = localOffset + 30 + nameLength
            let payloadEnd = payloadStart + compressed
            let payload = data.subdata(in: payloadStart..<payloadEnd)
            guard updateCRC(payload, after: 0xFFFFFFFF) ^ 0xFFFFFFFF == crc,
                  u32(data, payloadEnd) == 0x08074B50,
                  u32(data, payloadEnd + 4) == crc,
                  Int(u32(data, payloadEnd + 8)) == compressed,
                  Int(u32(data, payloadEnd + 12)) == uncompressed else {
                throw Failure.invalidArchive
            }
            payloadBytes += Int64(compressed)
            names.append(name)
            cursor = next
        }
        guard cursor == trailer else { throw Failure.invalidArchive }
        return Inspection(names: names, byteCount: data.count, payloadBytes: payloadBytes)
    }

    static func assertArchiveCases() throws {
        assert((try? ArchiveBoundary.advance(0, by: 200, limit: 200)) == 200)
        do {
            _ = try ArchiveBoundary.advance(200, by: 1, limit: 200)
            assertionFailure("Archive boundary accepted a byte beyond its limit")
        } catch Failure.limitExceeded(200) {
        }

        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("FieldArchiveChecks", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let text = "{\"kind\":\"sample\"}"
        let media = Data((0..<70_000).map { UInt8(truncatingIfNeeded: $0 * 31) })
        let mediaURL = root.appendingPathComponent("photo.jpg")
        let zipURL = root.appendingPathComponent("sample.zip")
        let rejectedURL = root.appendingPathComponent("rejected.zip")
        try media.write(to: mediaURL)
        let entries = [
            Entry(name: "property.landscapelogics/metadata.json", source: .text(text)),
            Entry(name: "property.landscapelogics/photos/photo.jpg", source: .file(mediaURL)),
        ]
        try archive(entries: entries, to: zipURL, limit: 1_000_000)
        let inspection = try inspectArchive(at: zipURL)
        assert(inspection.names == entries.map(\.name))
        assert(inspection.payloadBytes == Int64(text.utf8.count + media.count))

        try archive(entries: entries, to: zipURL, limit: Int64(inspection.byteCount))
        do {
            try archive(entries: entries, to: rejectedURL, limit: Int64(inspection.byteCount - 1))
            assertionFailure("ZIP writer accepted a byte beyond the archive boundary")
        } catch Failure.limitExceeded {
            assert(!FileManager.default.fileExists(atPath: rejectedURL.path))
        }
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | UInt32(data[offset + 1]) << 8
            | UInt32(data[offset + 2]) << 16
            | UInt32(data[offset + 3]) << 24
    }
    #endif
}

enum ArchiveBoundary {
    static func advance(_ offset: Int64, by count: Int64, limit: Int64) throws -> Int64 {
        guard offset >= 0, count >= 0, limit >= 0 else { throw ZipWriter.Failure.unsupportedValue }
        let (next, overflow) = offset.addingReportingOverflow(count)
        guard !overflow, next <= limit else { throw ZipWriter.Failure.limitExceeded(limit) }
        return next
    }
}

/// The shared visit-package writer (apps/field src/field/files.ts visitPackageText), run in the bundled engine
/// page (Google3D/google3d.html, which also renders the Google 3D views) in a web view that is never shown.
/// Web, iPhone and Android packages come from the same code, so they match.
@MainActor
final class FieldPackageWriter: NSObject, WKScriptMessageHandler {
    static let shared = FieldPackageWriter()
    struct Package { var folder: String; var files: [String: String]; var media: [String] }

    private var webView: WKWebView?
    private var ready = false

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        if (message.body as? [String: Any])?["type"] as? String == "ready" { ready = true }
    }

    private func pageReady() async throws -> WKWebView {
        if let webView, ready { return webView }
        guard let page = Field3D.googlePageURL else {
            throw NSError(domain: "FieldExport", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "This build of Field doesn’t include its engine page (Google3D/google3d.html). Build it with npm run build:native."])
        }
        let view: WKWebView
        if let webView { view = webView } else {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.userContentController.add(self, name: "gw")
            view = WKWebView(frame: CGRect(x: 0, y: 0, width: 16, height: 16), configuration: config)
            webView = view
        }
        ready = false
        view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        for _ in 0..<300 where !ready { try await Task.sleep(nanoseconds: 100_000_000) }
        guard ready else {
            webView = nil
            throw NSError(domain: "FieldExport", code: 3, userInfo: [NSLocalizedDescriptionKey: "Field’s engine page didn’t start."])
        }
        return view
    }

    func write(visit: Visit, pack: JobPack?) async throws -> Package {
        let view = try await pageReady()
        let visitJSON = String(decoding: try JSONEncoder().encode(visit), as: UTF8.self)
        let packJSON = try pack.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        let result = try await view.callAsyncJavaScript(
            "return window.gwFieldPackage(visit, pack)",
            arguments: ["visit": visitJSON, "pack": packJSON ?? NSNull()], contentWorld: .page)
        guard let text = result as? String,
              let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw NSError(domain: "FieldExport", code: 4, userInfo: [NSLocalizedDescriptionKey: "Field’s engine page gave no package."])
        }
        if let error = obj["error"] as? String {
            throw NSError(domain: "FieldExport", code: 5, userInfo: [NSLocalizedDescriptionKey: error])
        }
        guard let folder = obj["folder"] as? String, let files = obj["files"] as? [String: String] else {
            throw NSError(domain: "FieldExport", code: 4, userInfo: [NSLocalizedDescriptionKey: "Field’s engine page gave no package."])
        }
        return Package(folder: folder, files: files, media: obj["media"] as? [String] ?? [])
    }
}
