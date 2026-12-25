#!/usr/bin/env swift
// Generates real layered tvOS App Icon (.brandassets / .imagestack), Top Shelf wide banners,
// and BrandMark assets derived directly from `brand/make_logo.py` and `apps/mac/scripts/make-icon.swift`.
// Usage: swift apps/tv/scripts/generate-tv-assets.swift apps/tv/LandscapeLogicsTV/Assets.xcassets

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate-tv-assets.swift <Assets.xcassets path>\n", stderr)
    exit(1)
}

let assetsRoot = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default

func ensureDir(_ url: URL) throws {
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
}

func writeJSON(_ obj: Any, to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: url, options: .atomic)
}

func cgColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    CGColor(
        colorSpace: CGColorSpaceCreateDeviceRGB(),
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255.0,
            CGFloat((hex >> 8) & 0xFF) / 255.0,
            CGFloat(hex & 0xFF) / 255.0,
            alpha,
        ]
    )!
}

func renderPNG(width: Int, height: Int, opaque: Bool = false, draw: (CGContext, CGSize) -> Void) -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = opaque
        ? CGImageAlphaInfo.noneSkipLast.rawValue
        : CGImageAlphaInfo.premultipliedLast.rawValue
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    // Flip to top-down coordinates for clean vector math matching brand/make_logo.py
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    draw(ctx, CGSize(width: width, height: height))

    let cgImage = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cgImage, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

/// Draws the Landscape Logics white L + yellow leaf glyph inside `rect` (preserving the 1024-grid proportions).
func drawBrandGlyph(in ctx: CGContext, rect: CGRect, drawL: Bool = true, drawLeaf: Bool = true, shadow: Bool = false) {
    ctx.saveGState()
    ctx.translateBy(x: rect.minX, y: rect.minY)
    ctx.scaleBy(x: rect.width / 1024.0, y: rect.height / 1024.0)

    if shadow {
        ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 32, color: cgColor(0x081C16, alpha: 0.42))
    }

    if drawL {
        let l = CGMutablePath()
        l.move(to: CGPoint(x: 308, y: 300))
        l.addArc(center: CGPoint(x: 372, y: 300), radius: 64, startAngle: .pi, endAngle: 0, clockwise: false)
        l.addLine(to: CGPoint(x: 436, y: 626))
        l.addLine(to: CGPoint(x: 720, y: 626))
        l.addArc(center: CGPoint(x: 720, y: 690), radius: 64, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        l.addLine(to: CGPoint(x: 372, y: 754))
        l.addArc(center: CGPoint(x: 372, y: 690), radius: 64, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
        l.closeSubpath()
        ctx.addPath(l)
        ctx.setFillColor(cgColor(0xFFFFFF))
        ctx.fillPath()
    }

    if drawLeaf {
        let leaf = CGMutablePath()
        leaf.move(to: CGPoint(x: 488, y: 590))
        leaf.addQuadCurve(to: CGPoint(x: 726, y: 352), control: CGPoint(x: 488, y: 352))
        leaf.addQuadCurve(to: CGPoint(x: 488, y: 590), control: CGPoint(x: 726, y: 590))
        leaf.closeSubpath()
        ctx.addPath(leaf)
        ctx.setFillColor(cgColor(0xFFE14D))
        ctx.fillPath()
    }

    ctx.restoreGState()
}

/// Draws subtle botanical topographic contour arcs across a wide canvas.
func drawTopography(in ctx: CGContext, size: CGSize, strokeAlpha: CGFloat) {
    ctx.saveGState()
    ctx.setStrokeColor(cgColor(0xFFFFFF, alpha: strokeAlpha))
    ctx.setLineWidth(max(1.5, size.height * 0.004))
    for i in 0..<7 {
        let offset = CGFloat(i) * size.height * 0.14
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -size.width * 0.1, y: size.height * 0.85 - offset))
        path.addCurve(
            to: CGPoint(x: size.width * 1.1, y: size.height * 0.35 + offset * 0.4),
            control1: CGPoint(x: size.width * 0.30, y: size.height * 0.15 + offset * 0.35),
            control2: CGPoint(x: size.width * 0.68, y: size.height * 1.05 - offset * 0.55)
        )
        ctx.addPath(path)
        ctx.strokePath()
    }
    ctx.restoreGState()
}

func drawBrandGradientBackground(in ctx: CGContext, size: CGSize, darkBotanical: Bool) {
    let space = CGColorSpaceCreateDeviceRGB()
    let colors: [CGColor] = darkBotanical
        ? [cgColor(0x0B1E18), cgColor(0x11362B), cgColor(0x0A252E)]
        : [cgColor(0xB6F23A), cgColor(0x19C37D), cgColor(0x0B9FC4)]
    let grad = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.52, 1])!
    ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
}

func makeImageStackLayer(
    at stackURL: URL,
    name: String,
    sizes: [(filename: String, w: Int, h: Int, scale: String)],
    opaque: Bool,
    draw: (CGContext, CGSize) -> Void
) throws {
    let layerURL = stackURL.appendingPathComponent("\(name).imagestacklayer", isDirectory: true)
    let contentURL = layerURL.appendingPathComponent("Content.imageset", isDirectory: true)
    try ensureDir(contentURL)
    try writeJSON(["info": ["author": "xcode", "version": 1]], to: layerURL.appendingPathComponent("Contents.json"))

    var imagesJSON: [[String: Any]] = []
    for item in sizes {
        let png = renderPNG(width: item.w, height: item.h, opaque: opaque, draw: draw)
        try png.write(to: contentURL.appendingPathComponent(item.filename), options: .atomic)
        imagesJSON.append([
            "filename": item.filename,
            "idiom": "tv",
            "scale": item.scale,
        ])
    }
    try writeJSON([
        "images": imagesJSON,
        "info": ["author": "xcode", "version": 1],
    ], to: contentURL.appendingPathComponent("Contents.json"))
}

func makeImageStack(at brandURL: URL, name: String, sizes: [(suffix: String, w: Int, h: Int, scale: String)]) throws {
    let stackURL = brandURL.appendingPathComponent("\(name).imagestack", isDirectory: true)
    try ensureDir(stackURL)
    try writeJSON([
        "info": ["author": "xcode", "version": 1],
        "layers": [
            ["filename": "Front.imagestacklayer"],
            ["filename": "Middle.imagestacklayer"],
            ["filename": "Back.imagestacklayer"],
        ],
    ], to: stackURL.appendingPathComponent("Contents.json"))

    // Back layer (MUST be opaque for tvOS App Icon validation!)
    try makeImageStackLayer(
        at: stackURL,
        name: "Back",
        sizes: sizes.map { ("back\($0.suffix).png", $0.w, $0.h, $0.scale) },
        opaque: true
    ) { ctx, size in
        drawBrandGradientBackground(in: ctx, size: size, darkBotanical: false)
        drawTopography(in: ctx, size: size, strokeAlpha: 0.14)
    }

    // Middle layer: dark botanical architectural frame glow & soft elevation shadow
    try makeImageStackLayer(
        at: stackURL,
        name: "Middle",
        sizes: sizes.map { ("middle\($0.suffix).png", $0.w, $0.h, $0.scale) },
        opaque: false
    ) { ctx, size in
        let space = CGColorSpaceCreateDeviceRGB()
        let glow = CGGradient(
            colorsSpace: space,
            colors: [cgColor(0x0E2A22, alpha: 0.0), cgColor(0x0E2A22, alpha: 0.34)] as CFArray,
            locations: [0.35, 1.0]
        )!
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: size.height * 0.12, endCenter: center, endRadius: size.width * 0.65, options: [.drawsAfterEndLocation])

        // Architectural subtle framing tile behind the glyph
        let tileH = size.height * 0.68
        let tileRect = CGRect(x: (size.width - tileH) * 0.5, y: (size.height - tileH) * 0.5, width: tileH, height: tileH)
        let rounded = CGPath(roundedRect: tileRect, cornerWidth: tileH * 0.24, cornerHeight: tileH * 0.24, transform: nil)
        ctx.addPath(rounded)
        ctx.setFillColor(cgColor(0x0E2A22, alpha: 0.20))
        ctx.fillPath()
        ctx.addPath(rounded)
        ctx.setStrokeColor(cgColor(0xFFFFFF, alpha: 0.22))
        ctx.setLineWidth(max(1.5, size.height * 0.006))
        ctx.strokePath()
    }

    // Front layer: crisp white L + golden leaf floating in parallax
    try makeImageStackLayer(
        at: stackURL,
        name: "Front",
        sizes: sizes.map { ("front\($0.suffix).png", $0.w, $0.h, $0.scale) },
        opaque: false
    ) { ctx, size in
        let glyphSize = size.height * 0.72
        let rect = CGRect(
            x: (size.width - glyphSize) * 0.5,
            y: (size.height - glyphSize) * 0.5,
            width: glyphSize,
            height: glyphSize
        )
        drawBrandGlyph(in: ctx, rect: rect, drawL: true, drawLeaf: true, shadow: true)
    }
}

func makeTopShelfImageSet(at brandURL: URL, name: String, sizes: [(filename: String, w: Int, h: Int, scale: String)]) throws {
    let setURL = brandURL.appendingPathComponent("\(name).imageset", isDirectory: true)
    try ensureDir(setURL)

    var imagesJSON: [[String: Any]] = []
    for item in sizes {
        let png = renderPNG(width: item.w, height: item.h, opaque: true) { ctx, size in
            drawBrandGradientBackground(in: ctx, size: size, darkBotanical: true)
            // Emerald-to-lime atmospheric radial glow on right
            let space = CGColorSpaceCreateDeviceRGB()
            let glow = CGGradient(
                colorsSpace: space,
                colors: [cgColor(0x19C37D, alpha: 0.36), cgColor(0x0B9FC4, alpha: 0.14), cgColor(0x0B1E18, alpha: 0.0)] as CFArray,
                locations: [0.0, 0.45, 1.0]
            )!
            ctx.drawRadialGradient(
                glow,
                startCenter: CGPoint(x: size.width * 0.76, y: size.height * 0.42),
                startRadius: 10,
                endCenter: CGPoint(x: size.width * 0.76, y: size.height * 0.42),
                endRadius: size.width * 0.52,
                options: []
            )
            drawTopography(in: ctx, size: size, strokeAlpha: 0.12)

            // Rounded brand tile on left
            let tileDim = size.height * 0.48
            let tileX = size.width * 0.10
            let tileY = (size.height - tileDim) * 0.5
            let tileRect = CGRect(x: tileX, y: tileY, width: tileDim, height: tileDim)
            let tilePath = CGPath(roundedRect: tileRect, cornerWidth: tileDim * 0.23, cornerHeight: tileDim * 0.23, transform: nil)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: tileDim * 0.05), blur: tileDim * 0.15, color: cgColor(0x000000, alpha: 0.45))
            ctx.addPath(tilePath)
            ctx.setFillColor(cgColor(0x19C37D))
            ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(tilePath)
            ctx.clip()
            let tileGrad = CGGradient(colorsSpace: space, colors: [cgColor(0xB6F23A), cgColor(0x19C37D), cgColor(0x0B9FC4)] as CFArray, locations: [0, 0.55, 1])!
            ctx.drawLinearGradient(tileGrad, start: CGPoint(x: tileRect.minX, y: tileRect.minY), end: CGPoint(x: tileRect.maxX, y: tileRect.maxY), options: [])
            ctx.restoreGState()
            drawBrandGlyph(in: ctx, rect: tileRect)

            // Crisp typography drawn via CoreText / NSAttributedString (flip back briefly for NSString draw)
            ctx.saveGState()
            let textX = tileRect.maxX + size.height * 0.10
            let titleFont = NSFont.systemFont(ofSize: size.height * 0.145, weight: .bold)
            let subFont = NSFont.systemFont(ofSize: size.height * 0.062, weight: .medium)
            let titleStr = NSAttributedString(string: "Landscape Logics", attributes: [
                .font: titleFont,
                .foregroundColor: NSColor.white,
            ])
            let subStr = NSAttributedString(string: "STUDIO & 4K CLIENT SHOWROOM  ·  LL TV (GEMINI)", attributes: [
                .font: subFont,
                .foregroundColor: NSColor(red: 0.65, green: 0.80, blue: 0.69, alpha: 0.95),
                .kern: size.height * 0.008,
            ])
            // CoreText uses bottom-up; since ctx is flipped, draw with inverted text matrix
            let titleLine = CTLineCreateWithAttributedString(titleStr)
            let subLine = CTLineCreateWithAttributedString(subStr)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: textX, y: size.height * 0.49)
            CTLineDraw(titleLine, ctx)
            ctx.textPosition = CGPoint(x: textX, y: size.height * 0.62)
            CTLineDraw(subLine, ctx)
            ctx.restoreGState()
        }
        try png.write(to: setURL.appendingPathComponent(item.filename), options: .atomic)
        imagesJSON.append([
            "filename": item.filename,
            "idiom": "tv",
            "scale": item.scale,
        ])
    }
    try writeJSON([
        "images": imagesJSON,
        "info": ["author": "xcode", "version": 1],
    ], to: setURL.appendingPathComponent("Contents.json"))
}

// MARK: - Build Assets.xcassets

try ensureDir(assetsRoot)
try writeJSON(["info": ["author": "xcode", "version": 1]], to: assetsRoot.appendingPathComponent("Contents.json"))

// AccentColor
let accentURL = assetsRoot.appendingPathComponent("AccentColor.colorset", isDirectory: true)
try ensureDir(accentURL)
try writeJSON([
    "colors": [[
        "color": [
            "color-space": "srgb",
            "components": ["alpha": "1.000", "blue": "0.690", "green": "0.796", "red": "0.651"],
        ],
        "idiom": "universal",
    ]],
    "info": ["author": "xcode", "version": 1],
], to: accentURL.appendingPathComponent("Contents.json"))

// BrandMark imageset
let markURL = assetsRoot.appendingPathComponent("BrandMark.imageset", isDirectory: true)
try ensureDir(markURL)
for (name, px, scale) in [("mark.png", 512, "1x"), ("mark@2x.png", 1024, "2x")] {
    let png = renderPNG(width: px, height: px, opaque: false) { ctx, size in
        let path = CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: size.width * 0.23, cornerHeight: size.height * 0.23, transform: nil)
        ctx.addPath(path)
        ctx.clip()
        drawBrandGradientBackground(in: ctx, size: size, darkBotanical: false)
        drawBrandGlyph(in: ctx, rect: CGRect(origin: .zero, size: size))
    }
    try png.write(to: markURL.appendingPathComponent(name), options: .atomic)
}
try writeJSON([
    "images": [
        ["filename": "mark.png", "idiom": "universal", "scale": "1x"],
        ["filename": "mark@2x.png", "idiom": "universal", "scale": "2x"],
    ],
    "info": ["author": "xcode", "version": 1],
], to: markURL.appendingPathComponent("Contents.json"))

// Brand Assets bundle (App Icon + App Store Icon + Top Shelf Image + Top Shelf Wide)
let brandURL = assetsRoot.appendingPathComponent("App Icon & Top Shelf Image.brandassets", isDirectory: true)
try ensureDir(brandURL)
try writeJSON([
    "assets": [
        ["filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"],
        ["filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"],
        ["filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"],
        ["filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"],
    ],
    "info": ["author": "xcode", "version": 1],
], to: brandURL.appendingPathComponent("Contents.json"))

try makeImageStack(at: brandURL, name: "App Icon", sizes: [
    ("", 400, 240, "1x"),
    ("@2x", 800, 480, "2x"),
])
try makeImageStack(at: brandURL, name: "App Icon - App Store", sizes: [
    ("", 1280, 768, "1x"),
])
try makeTopShelfImageSet(at: brandURL, name: "Top Shelf Image", sizes: [
    ("topshelf.png", 1920, 720, "1x"),
    ("topshelf@2x.png", 3840, 1440, "2x"),
])
try makeTopShelfImageSet(at: brandURL, name: "Top Shelf Image Wide", sizes: [
    ("topshelf-wide.png", 2320, 720, "1x"),
    ("topshelf-wide@2x.png", 4640, 1440, "2x"),
])

print("Generated tvOS Assets.xcassets at \(assetsRoot.path)")
