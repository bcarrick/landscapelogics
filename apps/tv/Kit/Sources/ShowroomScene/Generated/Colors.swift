// Copied from apps/mac/Sources/GroundworkApp/Colors.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Hex color helpers and the colors used for object types in the plan.

import UIKit
import GroundworkCore

extension NSColor {
    /// Parses "#rrggbb" (or "rrggbb"); falls back to gray.
    convenience init(hex: String, alpha: CGFloat = 1) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0x9a9a9a
        if s.count == 6 { Scanner(string: s).scanHexInt64(&v) }
        self.init(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: alpha)
    }

    /// Mixes toward another color by t (0...1).
    func mixed(with other: NSColor, _ t: CGFloat) -> NSColor {
        guard let a = usingColorSpace(.sRGB), let b = other.usingColorSpace(.sRGB) else { return self }
        return NSColor(srgbRed: a.redComponent + (b.redComponent - a.redComponent) * t,
                       green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
                       blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t,
                       alpha: a.alphaComponent + (b.alphaComponent - a.alphaComponent) * t)
    }
}

enum Palette {
    static func material(_ ref: MatRef) -> NSColor { NSColor(hex: Catalog.shared.color(of: ref)) }
    static let siteFill = NSColor(srgbRed: 0.42, green: 0.58, blue: 0.33, alpha: 1)
    static let outside = NSColor(srgbRed: 0.36, green: 0.50, blue: 0.29, alpha: 1)
    static let property = NSColor(srgbRed: 0.90, green: 0.40, blue: 0.12, alpha: 1)
    static let selection = NSColor.controlAccentColor
}
