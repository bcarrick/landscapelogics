import Foundation
import ImageIO
import SwiftUI
import UIKit

actor ImageCache {
    static let shared = ImageCache()
    private var memory: [String: UIImage] = [:]
    private let folder: URL

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        folder = base.appendingPathComponent("LLTVImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func image(for key: String, maxPixel: CGFloat = 1920) -> UIImage? {
        if let hit = memory[key] { return hit }
        let url = folder.appendingPathComponent(safe(key))
        guard let data = try? Data(contentsOf: url), let image = downsample(data, maxPixel: maxPixel) else { return nil }
        memory[key] = image
        return image
    }

    func store(_ data: Data, for key: String, maxPixel: CGFloat = 1920) -> UIImage? {
        try? data.write(to: folder.appendingPathComponent(safe(key)), options: .atomic)
        guard let image = downsample(data, maxPixel: maxPixel) else { return nil }
        memory[key] = image
        return image
    }

    private func safe(_ key: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return String(key.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }
}

func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return UIImage(data: data) }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        kCGImageSourceCreateThumbnailWithTransform: true,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return UIImage(data: data) }
    return UIImage(cgImage: cg)
}

func imageFromThumb(_ thumb: String?) -> UIImage? {
    guard let thumb, !thumb.isEmpty else { return nil }
    if thumb.hasPrefix("data:"), let comma = thumb.firstIndex(of: ",") {
        let b64 = String(thumb[thumb.index(after: comma)...])
        if let data = Data(base64Encoded: b64) { return downsample(data, maxPixel: 1280) }
    }
    if let data = Data(base64Encoded: thumb) { return downsample(data, maxPixel: 1280) }
    return nil
}

struct CachedRemoteImage: View {
    var key: String
    var data: Data?
    var url: URL?
    var maxPixel: CGFloat = 1920
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                BrandTheme.ink.overlay { ProgressView().tint(BrandTheme.lime) }
            }
        }
        .task(id: key) { await load() }
    }

    private func load() async {
        if let cached = await ImageCache.shared.image(for: key, maxPixel: maxPixel) {
            image = cached
            return
        }
        if let data, let stored = await ImageCache.shared.store(data, for: key, maxPixel: maxPixel) {
            image = stored
            return
        }
        if let url {
            if let (bytes, _) = try? await URLSession.shared.data(from: url),
               let stored = await ImageCache.shared.store(bytes, for: key, maxPixel: maxPixel) {
                image = stored
            }
        }
    }
}
