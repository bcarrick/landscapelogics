import CoreImage
import CoreImage.CIFilterBuiltins
import CryptoKit
import ImageIO
import LLTVCore
import SwiftUI
import UIKit

/// High-performance disk + memory downsampling image cache built for 60fps Apple TV shelves and 4K galleries.
actor TVImageCache {
    static let shared = TVImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let diskDirectory: URL
    private let session: URLSession

    init() {
        memory.countLimit = 180
        memory.totalCostLimit = 220 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("LLTVImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 40 * 1024 * 1024, diskCapacity: 250 * 1024 * 1024)
        session = URLSession(configuration: config)
    }

    func image(forKey key: String) -> UIImage? {
        memory.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, rawData: Data? = nil, forKey key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * 4)
        memory.setObject(image, forKey: key as NSString, cost: cost)
        if let rawData {
            let file = diskURL(forKey: key)
            try? rawData.write(to: file, options: .atomic)
        }
    }

    func load(url: URL, authHeader: String? = nil, maxPixelSize: CGFloat = 1920) async -> UIImage? {
        let cacheKey = "\(url.absoluteString)#\(Int(maxPixelSize))"
        if let cached = memory.object(forKey: cacheKey as NSString) {
            return cached
        }
        let diskFile = diskURL(forKey: cacheKey)
        if let diskData = try? Data(contentsOf: diskFile),
           let decoded = Self.downsample(data: diskData, maxPixelSize: maxPixelSize) {
            store(decoded, forKey: cacheKey)
            return decoded
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        if let authHeader {
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        }
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = Self.downsample(data: data, maxPixelSize: maxPixelSize) else {
            return nil
        }
        store(decoded, rawData: data, forKey: cacheKey)
        return decoded
    }

    func decodeDataURL(_ dataURL: String, cacheKey: String, maxPixelSize: CGFloat = 1200) -> UIImage? {
        let fullKey = "data:\(cacheKey)#\(Int(maxPixelSize))"
        if let cached = memory.object(forKey: fullKey as NSString) {
            return cached
        }
        guard let bytes = ProjectDocument.decodeDataURLOrBase64(dataURL),
              let img = Self.downsample(data: bytes, maxPixelSize: maxPixelSize) else {
            return nil
        }
        store(img, forKey: fullKey)
        return img
    }

    nonisolated static func downsample(data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOpts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts) else {
            return UIImage(data: data)
        }
        let thumbOpts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, Int(maxPixelSize)),
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }

    private func diskURL(forKey key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(name)
    }
}

/// Generates razor-sharp scannable QR codes on Apple TV with zero blurriness.
enum TVQRCodeGenerator {
    static func image(from string: String, scale: CGFloat = 12) -> UIImage? {
        guard !string.isEmpty else { return nil }
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct QRCodeCardView: View {
    let urlString: String
    var size: CGFloat = 260
    var caption: String? = nil

    var body: some View {
        VStack(spacing: 14) {
            if let uiImage = TVQRCodeGenerator.image(from: urlString, scale: 14) {
                Image(uiImage: uiImage)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .padding(18)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            } else {
                RoundedRectangle(cornerRadius: 22)
                    .fill(Color.white.opacity(0.1))
                    .frame(width: size, height: size)
                    .overlay(ProgressView())
            }
            if let caption {
                Text(caption)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(BotanicalTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
    }
}

/// Async image view supporting Firebase Storage Bearer tokens and base64 data URLs with downsampling.
struct CachedProjectImageView: View {
    let dataURL: String?
    let remoteURL: URL?
    let rawData: Data?
    let authHeader: String?
    let cacheKey: String
    var maxPixelSize: CGFloat = 1200
    var fallbackTitle: String = ""

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: "#142A23"), Color(hex: "#102129"), Color(hex: "#15191C")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VStack(spacing: 12) {
                        BrandMarkView(size: 56)
                            .opacity(0.85)
                        if !fallbackTitle.isEmpty {
                            Text(fallbackTitle)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(BotanicalTheme.sageAccent.opacity(0.9))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 20)
                        }
                    }
                }
            }
        }
        .task(id: "\(cacheKey)|\(remoteURL?.absoluteString ?? "")|\(rawData?.count ?? 0)") {
            if let rawData, let decoded = TVImageCache.downsample(data: rawData, maxPixelSize: maxPixelSize) {
                self.image = decoded
                return
            }
            if let dataURL, !dataURL.isEmpty {
                if let decoded = await TVImageCache.shared.decodeDataURL(dataURL, cacheKey: cacheKey, maxPixelSize: maxPixelSize) {
                    self.image = decoded
                    return
                }
            }
            if let remoteURL {
                self.image = await TVImageCache.shared.load(url: remoteURL, authHeader: authHeader, maxPixelSize: maxPixelSize)
            }
        }
    }
}
