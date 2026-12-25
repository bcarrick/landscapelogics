// Pictures for a 4K screen: decoded off the main thread at the size they're shown, kept in memory while on screen and
// on disk between launches. tvOS may empty the disk cache at any time, so everything here can be made again.

import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// A decoded picture that may cross threads (CGImage is immutable).
public struct Picture: @unchecked Sendable, Equatable {
    public let image: CGImage
    public init(_ image: CGImage) { self.image = image }
    public static func == (a: Picture, b: Picture) -> Bool { a.image === b.image }
    public var aspect: CGFloat { CGFloat(image.width) / CGFloat(max(1, image.height)) }
}

public enum ImageCoding {
    /// Decodes no larger than `maxPixels` on the long side, turned upright, without loading the full picture first.
    public static func downsample(_ data: Data, maxPixels: Int) -> Picture? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary).map(Picture.init)
    }

    public static func jpeg(_ image: CGImage, quality: CGFloat = 0.9) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// The bytes of a `data:image/…;base64,…` URL.
    public static func bytes(dataURL: String) -> Data? {
        guard dataURL.hasPrefix("data:"), let comma = dataURL.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]), options: .ignoreUnknownCharacters)
    }
}

public final class ImageStore: @unchecked Sendable {
    public static let shared = ImageStore()
    private final class Box { let picture: Picture; init(_ p: Picture) { picture = p } }

    private let memory = NSCache<NSString, Box>()
    private let folder: URL
    private let diskLimit: Int
    private let lock = NSLock()
    private var running: [String: Task<Picture?, Error>] = [:]

    public init(folder: URL? = nil, diskLimit: Int = 900 * 1024 * 1024, memoryLimit: Int = 320 * 1024 * 1024) {
        self.folder = folder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Pictures", isDirectory: true)
        self.diskLimit = diskLimit
        memory.totalCostLimit = memoryLimit
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    private func file(_ key: String) -> URL {
        folder.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    /// The original bytes kept for a key, or nil.
    public func data(_ key: String) -> Data? {
        let url = file(key)
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return d
    }
    public func has(_ key: String) -> Bool { FileManager.default.fileExists(atPath: file(key).path) }
    public func keep(_ data: Data, for key: String) { try? data.write(to: file(key), options: .atomic) }

    public func cached(_ key: String, maxPixels: Int) -> Picture? { memory.object(forKey: "\(key)@\(maxPixels)" as NSString)?.picture }

    /// The picture for a key at a size: from memory, disk, or `make` (whose bytes are kept). Two views asking for the
    /// same picture share one load.
    public func picture(_ key: String, maxPixels: Int, make: @escaping @Sendable () async throws -> Data?) async throws -> Picture? {
        if let hit = cached(key, maxPixels: maxPixels) { return hit }
        let slot = "\(key)@\(maxPixels)"
        let task: Task<Picture?, Error> = lock.withLock {
            if let t = running[slot] { return t }
            let t = Task.detached(priority: .userInitiated) { [self] () throws -> Picture? in
                defer { lock.withLock { running[slot] = nil } }
                var bytes = data(key)
                if bytes == nil {
                    bytes = try await make()
                    if let bytes { keep(bytes, for: key) }
                }
                guard let bytes, let p = ImageCoding.downsample(bytes, maxPixels: maxPixels) else { return nil }
                memory.setObject(Box(p), forKey: slot as NSString, cost: p.image.bytesPerRow * p.image.height)
                return p
            }
            running[slot] = t
            return t
        }
        return try await task.value
    }

    public var diskBytes: Int { files().reduce(0) { $0 + $1.size } }

    private func files() -> [(url: URL, size: Int, used: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []).map {
            let v = try? $0.resourceValues(forKeys: keys)
            return ($0, v?.fileSize ?? 0, v?.contentModificationDate ?? .distantPast)
        }
    }

    /// Removes the pictures used longest ago until the folder fits its limit.
    public func trim() {
        let all = files().sorted { $0.used < $1.used }
        var total = all.reduce(0) { $0 + $1.size }
        for f in all where total > diskLimit {
            try? FileManager.default.removeItem(at: f.url)
            total -= f.size
        }
    }

    public func clear() {
        memory.removeAllObjects()
        for f in files() { try? FileManager.default.removeItem(at: f.url) }
    }
}
