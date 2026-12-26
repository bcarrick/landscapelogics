// Reading house numbers in street photos with Apple's Vision text recognition, for the shared capture
// engine's address check (SharedCapture answers its "numbers" messages with this). Finding panoramas and
// aiming the shots is in the shared engine (packages/studio src/gis/propertyCapture.ts, captureExtras.ts).

import CoreGraphics
import Foundation
import ImageIO
import Vision

public struct StreetViewPano: Sendable, Equatable {
    public var id: String
    public var lat: Double
    public var lon: Double
    public var date: String?
}

public enum HouseNumberReader {
    /// House-number-like strings (1–6 digits, optional letter) Vision reads in an image.
    /// When `expected` is among Vision's alternative readings of a line, it is returned instead of the
    /// top reading: house-number fonts often make 7 read as 1, and the alternatives usually include it.
    public static func numbers(in image: CGImage, expected: String? = nil) -> [String] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.minimumTextHeight = 0.015
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([req])) != nil, let obs = req.results else { return [] }
        var out: [String] = []
        for o in obs {
            // Skip the provider's watermark ("© 2026 Google") and other copyright lines.
            if let best = o.topCandidates(1).first?.string.lowercased(), best.contains("google") || best.contains("©") || best.contains("(c)") || best.contains("apple") { continue }
            let cands = o.topCandidates(5)
            if let e = expected, cands.contains(where: { $0.string.split(whereSeparator: { !$0.isNumber && !$0.isLetter }).map { String($0).uppercased() }.contains(e) }) {
                if !out.contains(e) { out.append(e) }
                continue
            }
            for cand in cands.prefix(2) where cand.confidence >= 0.3 {
                for token in cand.string.split(whereSeparator: { !$0.isNumber && !$0.isLetter }) {
                    let t = String(token).uppercased()
                    guard let n = houseNumber(t), !out.contains(n) else { continue }
                    out.append(n)
                }
            }
        }
        return out
    }

    /// "472" or "12B" → itself; years, phone fragments and long numbers → nil.
    static func houseNumber(_ t: String) -> String? {
        let digits = t.prefix { $0.isASCII && $0.isNumber }
        guard (1...6).contains(digits.count), t.count - digits.count <= 1, digits.first != "0",
              t.dropFirst(digits.count).allSatisfy({ $0.isASCII && $0.isUppercase }) else { return nil }
        if digits.count == 1 { return nil } // single digits are mostly noise (signs, plates)
        return t
    }

    public static func numbers(at url: URL, expected: String? = nil, upscaleIfEmpty: Bool = false) -> [String] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
        let n = numbers(in: img, expected: expected)
        guard n.isEmpty || (expected != nil && !n.contains(expected!)), upscaleIfEmpty, let up = upscaled(img, 2) else { return n }
        let m = numbers(in: up, expected: expected)
        return m.isEmpty ? n : m
    }

    /// Same length and one digit apart: likely the same number misread.
    public static func probablyMisread(_ a: String, _ b: String) -> Bool {
        guard a.count == b.count, a != b else { return false }
        return zip(a, b).filter { $0 != $1 }.count == 1
    }

    public static func image(at url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func upscaled(_ img: CGImage, _ k: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: img.width * k, height: img.height * k, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width * k, height: img.height * k))
        return ctx.makeImage()
    }
}
