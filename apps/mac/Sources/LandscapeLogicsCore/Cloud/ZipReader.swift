// Reads files out of a ZIP archive in memory: stored and deflated entries (what Landscape Logics Field and the web app
// write), from the central directory. ZIP64 isn't supported; visit packages are at most 120 MB.

import Compression
import Foundation

public struct ZipReader {
    public struct Entry: Equatable {
        public let name: String
        public let method: UInt16
        public let compressedSize: Int
        public let size: Int
        let localHeaderOffset: Int
    }

    public enum ZipError: LocalizedError, Equatable {
        case notAZip
        case unsupported(String)
        case tooLarge(String)
        case corrupt(String)
        public var errorDescription: String? {
            switch self {
            case .notAZip: "This isn’t a readable ZIP file."
            case .unsupported(let name): "“\(name)” is stored in a way this app can’t read."
            case .tooLarge(let name): "“\(name)” is too large to open."
            case .corrupt(let name): "“\(name)” is damaged in the ZIP file."
            }
        }
    }

    public let entries: [Entry]
    private let data: Data

    public init(_ data: Data) throws {
        self.data = data
        entries = try Self.centralDirectory(data)
    }

    /// The uncompressed contents of an entry, refused if it's bigger than `maxBytes`.
    public func contents(of entry: Entry, maxBytes: Int = 256 * 1024 * 1024) throws -> Data {
        guard entry.size <= maxBytes else { throw ZipError.tooLarge(entry.name) }
        let local = entry.localHeaderOffset
        guard u32(local) == 0x0403_4b50 else { throw ZipError.corrupt(entry.name) }
        let start = local + 30 + Int(u16(local + 26)) + Int(u16(local + 28))
        guard start >= 0, start + entry.compressedSize <= data.count else { throw ZipError.corrupt(entry.name) }
        let raw = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + entry.compressedSize))
        switch entry.method {
        case 0:
            return raw
        case 8:
            if entry.size == 0 { return Data() }
            var out = Data(count: entry.size)
            let written = out.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, entry.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.size else { throw ZipError.corrupt(entry.name) }
            return out
        default:
            throw ZipError.unsupported(entry.name)
        }
    }

    // MARK: - Parsing

    private static func centralDirectory(_ data: Data) throws -> [Entry] {
        let reader = Bytes(data: data)
        // End of central directory: 22 bytes plus up to 64 KB of comment, at the end of the file.
        guard data.count >= 22 else { throw ZipError.notAZip }
        var eocd = -1
        var i = data.count - 22
        let floor = max(0, data.count - 22 - 65_535)
        while i >= floor {
            if reader.u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let count = Int(reader.u16(eocd + 10))
        var offset = Int(reader.u32(eocd + 16))
        var entries: [Entry] = []
        for _ in 0..<count {
            guard offset + 46 <= data.count, reader.u32(offset) == 0x0201_4b50 else { throw ZipError.notAZip }
            let method = reader.u16(offset + 10)
            let compressed = Int(reader.u32(offset + 20))
            let size = Int(reader.u32(offset + 24))
            let nameLength = Int(reader.u16(offset + 28))
            let extraLength = Int(reader.u16(offset + 30))
            let commentLength = Int(reader.u16(offset + 32))
            let local = Int(reader.u32(offset + 42))
            guard offset + 46 + nameLength <= data.count else { throw ZipError.notAZip }
            let nameData = data.subdata(in: (data.startIndex + offset + 46)..<(data.startIndex + offset + 46 + nameLength))
            let name = String(decoding: nameData, as: UTF8.self)
            entries.append(Entry(name: name, method: method, compressedSize: compressed, size: size, localHeaderOffset: local))
            offset += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    private func u16(_ at: Int) -> UInt16 { Bytes(data: data).u16(at) }
    private func u32(_ at: Int) -> UInt32 { Bytes(data: data).u32(at) }

    private struct Bytes {
        let data: Data
        func u16(_ at: Int) -> UInt16 {
            guard at >= 0, at + 2 <= data.count else { return 0 }
            let i = data.startIndex + at
            return UInt16(data[i]) | UInt16(data[i + 1]) << 8
        }
        func u32(_ at: Int) -> UInt32 {
            guard at >= 0, at + 4 <= data.count else { return 0 }
            let i = data.startIndex + at
            return UInt32(data[i]) | UInt32(data[i + 1]) << 8 | UInt32(data[i + 2]) << 16 | UInt32(data[i + 3]) << 24
        }
    }
}
