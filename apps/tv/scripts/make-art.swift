// Draws the tvOS icon layers, Top Shelf banners, launch mark and in-app mark from the brand's shapes (brand/landscape-logics-mark.svg).
// Usage: swift apps/tv/scripts/make-art.swift apps/tv/App/Assets.xcassets
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [CGFloat((h >> 16) & 255) / 255, CGFloat((h >> 8) & 255) / 255, CGFloat(h & 255) / 255, a])! }
let sweep = CGGradient(colorsSpace: space, colors: [color(0xB6F23A), color(0x19C37D), color(0x0B9FC4)] as CFArray, locations: [0, 0.55, 1])!

let letter: CGPath = {
    let p = CGMutablePath()
    p.move(to: .init(x: 308, y: 300))
    p.addArc(center: .init(x: 372, y: 300), radius: 64, startAngle: .pi, endAngle: 0, clockwise: false)
    p.addLine(to: .init(x: 436, y: 626)); p.addLine(to: .init(x: 720, y: 626))
    p.addArc(center: .init(x: 720, y: 690), radius: 64, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
    p.addLine(to: .init(x: 372, y: 754))
    p.addArc(center: .init(x: 372, y: 690), radius: 64, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
    p.closeSubpath(); return p
}()
let leaf: CGPath = {
    let p = CGMutablePath()
    p.move(to: .init(x: 488, y: 590)); p.addQuadCurve(to: .init(x: 726, y: 352), control: .init(x: 488, y: 352)); p.addQuadCurve(to: .init(x: 488, y: 590), control: .init(x: 726, y: 590)); p.closeSubpath(); return p
}()

func json(_ o: Any, _ url: URL) { try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try! JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: url) }
let info: [String: Any] = ["author": "xcode", "version": 1]

func png(_ w: Int, _ h: Int, opaque: Bool, _ url: URL, _ draw: (CGContext) -> Void) {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    c.interpolationQuality = .high
    c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)
    draw(c)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
}
/// The mark's own 1024 grid, `size` tall and centered at a point. The L and leaf sit around (546, 495).
func mark(_ c: CGContext, at p: CGPoint, size: CGFloat, _ parts: [(CGPath, CGColor)], shadow: CGFloat = 0) {
    c.saveGState()
    if shadow > 0 { c.setShadow(offset: .init(width: 0, height: -shadow * 0.5), blur: shadow, color: color(0x06231B, 0.45)) }
    c.translateBy(x: p.x, y: p.y); c.scaleBy(x: size / 1024, y: size / 1024); c.translateBy(x: -546, y: -495)
    for (path, fill) in parts { c.addPath(path); c.setFillColor(fill); c.fillPath() }
    c.restoreGState()
}
/// Big, faint leaves in the background, so the layers have something to slide over.
func foliage(_ c: CGContext, _ w: CGFloat, _ h: CGFloat, _ list: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)], _ hex: UInt32) {
    for (x, y, s, turn, a) in list {
        c.saveGState(); c.translateBy(x: w * x, y: h * y); c.rotate(by: turn); c.scaleBy(x: h * s / 238, y: h * s / 238); c.translateBy(x: -607, y: -471)
        c.addPath(leaf); c.setFillColor(color(hex, a)); c.fillPath(); c.restoreGState()
    }
}
let back = { (c: CGContext, w: CGFloat, h: CGFloat) in
    c.drawLinearGradient(sweep, start: .zero, end: .init(x: w, y: h), options: [.drawsAfterEndLocation])
    foliage(c, w, h, [(0.04, 0.95, 0.95, 0.2, 0.10), (0.98, 0.10, 1.05, 2.9, 0.10), (0.86, 1.02, 0.7, -0.6, 0.08)], 0xFFFFFF)
}

let brand = root.appendingPathComponent("AppIcon.brandassets")
let layers: [(String, (CGContext, CGFloat, CGFloat) -> Void)] = [
    ("Front", { c, w, h in mark(c, at: .init(x: w / 2, y: h / 2), size: h * 1.42, [(leaf, color(0xFFE14D))], shadow: h * 0.05) }),
    ("Middle", { c, w, h in mark(c, at: .init(x: w / 2, y: h / 2), size: h * 1.42, [(letter, color(0xFFFFFF))], shadow: h * 0.06) }),
    ("Back", back),
]
func icon(_ name: String, _ w: Int, _ h: Int, scales: [Int]) {
    let stack = brand.appendingPathComponent("\(name).imagestack")
    json(["info": info, "layers": layers.map { ["filename": "\($0.0).imagestacklayer"] }], stack.appendingPathComponent("Contents.json"))
    for (layer, draw) in layers {
        let dir = stack.appendingPathComponent("\(layer).imagestacklayer")
        json(["info": info], dir.appendingPathComponent("Contents.json"))
        json(["info": info, "images": scales.map { ["idiom": "tv", "filename": "\(layer.lowercased())@\($0)x.png", "scale": "\($0)x"] }], dir.appendingPathComponent("Content.imageset/Contents.json"))
        for s in scales { png(w * s, h * s, opaque: layer == "Back", dir.appendingPathComponent("Content.imageset/\(layer.lowercased())@\(s)x.png")) { draw($0, CGFloat(w * s), CGFloat(h * s)) } }
    }
}
icon("App Icon", 400, 240, scales: [1, 2])
icon("App Icon - App Store", 1280, 768, scales: [1])

func text(_ c: CGContext, _ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ fill: CGColor, at p: CGPoint) {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(cgColor: fill)!]))
    c.saveGState(); c.textMatrix = CGAffineTransform(scaleX: 1, y: -1); c.textPosition = p; CTLineDraw(line, c); c.restoreGState()
}
func banner(_ name: String, _ w: Int, _ h: Int) {
    let dir = brand.appendingPathComponent("\(name).imageset")
    json(["info": info, "images": [1, 2].map { ["idiom": "tv", "filename": "banner@\($0)x.png", "scale": "\($0)x"] }], dir.appendingPathComponent("Contents.json"))
    for s in [1, 2] {
        png(w * s, h * s, opaque: true, dir.appendingPathComponent("banner@\(s)x.png")) { c in
            let W = CGFloat(w * s), H = CGFloat(h * s)
            c.drawLinearGradient(CGGradient(colorsSpace: space, colors: [color(0x071712), color(0x0E2A22), color(0x0C5A4A)] as CFArray, locations: [0, 0.55, 1])!, start: .zero, end: .init(x: W, y: H), options: [])
            foliage(c, W, H, [(0.80, 0.86, 1.2, 0.25, 0.20), (0.64, 1.02, 0.7, -0.35, 0.16)], 0x19C37D)
            foliage(c, W, H, [(0.96, 0.42, 0.95, -0.1, 0.22)], 0x0B9FC4)
            foliage(c, W, H, [(0.72, 0.30, 0.42, 0.5, 0.75)], 0xB6F23A)
            foliage(c, W, H, [(0.86, 0.22, 0.20, 0.1, 0.95)], 0xFFE14D)
            // Text stays in the 1920-wide middle that every shape of banner shows.
            let left = (W - 1920 * CGFloat(s)) / 2 + 150 * CGFloat(s), k = CGFloat(s), tile: CGFloat = 200 * k, top = H / 2 - tile / 2
            c.saveGState(); c.addPath(CGPath(roundedRect: .init(x: left, y: top, width: tile, height: tile), cornerWidth: tile * 0.2265, cornerHeight: tile * 0.2265, transform: nil)); c.clip()
            c.drawLinearGradient(sweep, start: .init(x: left, y: top), end: .init(x: left + tile, y: top + tile), options: []); c.restoreGState()
            c.saveGState(); c.translateBy(x: left, y: top); c.scaleBy(x: tile / 1024, y: tile / 1024); c.addPath(letter); c.setFillColor(color(0xFFFFFF)); c.fillPath(); c.addPath(leaf); c.setFillColor(color(0xFFE14D)); c.fillPath(); c.restoreGState()
            text(c, "Landscape Logics", 92 * k, .bold, color(0xFFFFFF), at: .init(x: left + tile + 50 * k, y: H / 2 + 8 * k))
            text(c, "Studio and client showroom", 42 * k, .medium, color(0xB6F23A), at: .init(x: left + tile + 54 * k, y: H / 2 + 76 * k))
        }
    }
}
banner("Top Shelf Image", 1920, 720)
banner("Top Shelf Image Wide", 2320, 720)
json(["info": info, "assets": [
    ["filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"], ["filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"],
    ["filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"], ["filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"],
]], brand.appendingPathComponent("Contents.json"))

for (name, size) in [("Mark", 256), ("LaunchMark", 220)] {
    let dir = root.appendingPathComponent("\(name).imageset")
    json(["info": info, "images": [1, 2].map { ["idiom": "tv", "filename": "mark@\($0)x.png", "scale": "\($0)x"] }], dir.appendingPathComponent("Contents.json"))
    for s in [1, 2] {
        png(size * s, size * s, opaque: false, dir.appendingPathComponent("mark@\(s)x.png")) { c in
            let W = CGFloat(size * s)
            c.addPath(CGPath(roundedRect: .init(x: 0, y: 0, width: W, height: W), cornerWidth: W * 0.2265, cornerHeight: W * 0.2265, transform: nil)); c.clip()
            c.drawLinearGradient(sweep, start: .zero, end: .init(x: W, y: W), options: [])
            c.scaleBy(x: W / 1024, y: W / 1024); c.addPath(letter); c.setFillColor(color(0xFFFFFF)); c.fillPath(); c.addPath(leaf); c.setFillColor(color(0xFFE14D)); c.fillPath()
        }
    }
}
json(["info": info, "colors": [["idiom": "universal", "color": ["color-space": "srgb", "components": ["red": "0.022", "green": "0.062", "blue": "0.050", "alpha": "1.000"]]]]], root.appendingPathComponent("LaunchBackground.colorset/Contents.json"))
json(["info": info], root.appendingPathComponent("Contents.json"))
print("Wrote \(root.path)")
