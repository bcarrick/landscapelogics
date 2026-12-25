import Foundation
import Compression

enum ZipReader {
    struct Entry {
        var path: String
        var data: Data
    }

    static func entries(in data: Data) throws -> [Entry] {
        var out: [Entry] = []
        var offset = 0
        let bytes = [UInt8](data)
        while offset + 30 <= bytes.count {
            let sig = u32(bytes, offset)
            if sig == 0x02014b50 || sig == 0x06054b50 { break }
            guard sig == 0x04034b50 else { break }
            let method = Int(u16(bytes, offset + 8))
            let comp = Int(u32(bytes, offset + 18))
            let uncomp = Int(u32(bytes, offset + 22))
            let nameLen = Int(u16(bytes, offset + 26))
            let extraLen = Int(u16(bytes, offset + 28))
            let nameStart = offset + 30
            let dataStart = nameStart + nameLen + extraLen
            guard dataStart + comp <= bytes.count else { break }
            let name = String(bytes: bytes[nameStart..<nameStart + nameLen], encoding: .utf8) ?? ""
            let payload = Data(bytes[dataStart..<dataStart + comp])
            let raw: Data
            if method == 0 {
                raw = payload
            } else if method == 8 {
                raw = try inflate(payload, expected: uncomp)
            } else {
                offset = dataStart + comp
                continue
            }
            if !name.hasSuffix("/") { out.append(Entry(path: name, data: raw)) }
            offset = dataStart + comp
        }
        return out
    }

    static func photos(in package: Data) -> [(id: String, data: Data)] {
        guard let entries = try? entries(in: package) else { return [] }
        var metaPhotos: [String] = []
        if let meta = entries.first(where: { $0.path.hasSuffix("metadata.json") }),
           let json = try? JSONSerialization.jsonObject(with: meta.data) as? [String: Any],
           let visit = json["fieldVisit"] as? [String: Any],
           let photos = visit["photos"] as? [[String: Any]] {
            metaPhotos = photos.compactMap { $0["id"] as? String }
        }
        var byName: [String: Data] = [:]
        for e in entries where e.path.contains("/photos/") || e.path.hasPrefix("photos/") {
            byName[(e.path as NSString).lastPathComponent] = e.data
        }
        if metaPhotos.isEmpty {
            return byName.keys.sorted().map { (id: ($0 as NSString).deletingPathExtension, data: byName[$0]!) }
        }
        return metaPhotos.compactMap { id in
            let match = byName.first { $0.key.hasPrefix(id) }
            return match.map { (id: id, data: $0.value) }
        }
    }

    private static func inflate(_ data: Data, expected: Int) throws -> Data {
        let destSize = max(expected, data.count * 4, 64)
        var dest = Data(count: destSize)
        let written = dest.withUnsafeMutableBytes { destBuf in
            data.withUnsafeBytes { srcBuf in
                compression_decode_buffer(
                    destBuf.bindMemory(to: UInt8.self).baseAddress!,
                    destSize,
                    srcBuf.bindMemory(to: UInt8.self).baseAddress!,
                    data.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        // ZIP uses raw deflate; COMPRESSION_ZLIB on Apple expects zlib wrapper. Try raw via skip if needed.
        if written == 0 {
            return try inflateRaw(data, expected: expected)
        }
        dest.count = written
        return dest
    }

    private static func inflateRaw(_ data: Data, expected: Int) throws -> Data {
        var src = Data([0x78, 0x01])
        src.append(data)
        // Adler32 dummy is not valid; fall back to Compression stream with raw deflate via NSData is unavailable.
        // Use zlib windowBits -15 through compression_stream.
        let destCapacity = max(expected, 1024)
        var dest = Data(count: destCapacity * 4)
        var stream = compression_stream()
        var status = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard status != COMPRESSION_STATUS_ERROR else { throw CloudError.network("Couldn’t read a Field visit package.") }
        defer { compression_stream_destroy(&stream) }
        var output = Data()
        data.withUnsafeBytes { srcBuf in
            stream.src_ptr = srcBuf.bindMemory(to: UInt8.self).baseAddress!
            stream.src_size = data.count
            dest.withUnsafeMutableBytes { destBuf in
                stream.dst_ptr = destBuf.bindMemory(to: UInt8.self).baseAddress!
                stream.dst_size = destBuf.count
                repeat {
                    status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    let produced = destBuf.count - stream.dst_size
                    if produced > 0 {
                        output.append(destBuf.bindMemory(to: UInt8.self).baseAddress!, count: produced)
                        stream.dst_ptr = destBuf.bindMemory(to: UInt8.self).baseAddress!
                        stream.dst_size = destBuf.count
                    }
                } while status == COMPRESSION_STATUS_OK
            }
        }
        if output.isEmpty { throw CloudError.network("Couldn’t expand a Field visit package.") }
        return output
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | UInt16(b[o + 1]) << 8
    }

    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }
}
