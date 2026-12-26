// A plain ZIP archive: each file DEFLATE-compressed when that makes it smaller (Apple's Compression framework
// writes raw DEFLATE), stored otherwise. Files can be marked executable (Unix mode 755), as a double-clickable
// .command needs.

import Compression
import Foundation

public enum ZipWriter {
    public struct Entry {
        public var path: String
        public var data: Data
        public var executable: Bool
        public init(path: String, data: Data, executable: Bool = false) {
            self.path = path
            self.data = data
            self.executable = executable
        }
    }

    public static func archive(_ entries: [Entry]) -> Data {
        var out = Data(), central = Data()
        for e in entries {
            let name = Array(e.path.utf8)
            let crc = USDZ.crc32(e.data)
            let packed = deflate(e.data)
            let method: UInt16 = packed.map { $0.count < e.data.count } == true ? 8 : 0
            let body = method == 8 ? packed! : e.data
            let offset = UInt32(out.count)
            out.zip32(0x0403_4B50)
            out.zip16(20); out.zip16(0); out.zip16(method); out.zip16(0); out.zip16(0x21)
            out.zip32(crc); out.zip32(UInt32(body.count)); out.zip32(UInt32(e.data.count))
            out.zip16(UInt16(name.count)); out.zip16(0)
            out.append(contentsOf: name)
            out.append(body)

            let mode: UInt32 = e.path.hasSuffix("/") ? 0o040755 : e.executable ? 0o100755 : 0o100644
            central.zip32(0x0201_4B50)
            central.zip16(0x0314)                 // made by Unix (3), version 2.0
            central.zip16(20); central.zip16(0); central.zip16(method); central.zip16(0); central.zip16(0x21)
            central.zip32(crc); central.zip32(UInt32(body.count)); central.zip32(UInt32(e.data.count))
            central.zip16(UInt16(name.count)); central.zip16(0); central.zip16(0); central.zip16(0); central.zip16(0)
            central.zip32(mode << 16); central.zip32(offset)
            central.append(contentsOf: name)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        out.zip32(0x0605_4B50)
        out.zip16(0); out.zip16(0)
        out.zip16(UInt16(entries.count)); out.zip16(UInt16(entries.count))
        out.zip32(UInt32(central.count)); out.zip32(cdOffset)
        out.zip16(0)
        return out
    }

    /// Raw DEFLATE (no zlib header), or nil if it fails.
    static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let capacity = data.count + data.count / 10 + 1024
        var dst = Data(count: capacity)
        let n = dst.withUnsafeMutableBytes { d in
            data.withUnsafeBytes { s in
                compression_encode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          s.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { return nil }
        return dst.prefix(n)
    }
}

private extension Data {
    mutating func zip16(_ v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func zip32(_ v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}
