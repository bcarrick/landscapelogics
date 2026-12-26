// Procedural material textures: public entry point, spec loading and conversion to CGImages.
// Port of the web app's src/materials/textures.ts. Generator parameters come from the `spec` field of
// each entry in materials.json (the export of the web SPECS table), so both apps stay in sync.
//
// Using the maps in RealityKit (PhysicallyBasedMaterial):
// - albedo: sRGB color. Load with semantic .color.
// - normal: tangent-space, OpenGL convention (red = +U, green = +V up, i.e. toward image row 0),
//   stored as linear data. Load with semantic .normal.
// - roughness: linear grayscale, white = rough. Multiply by baseRoughness (roughness.scale).
// - Texture coordinates: world meters / tileSize, so one tile covers tileSize meters.

import CoreGraphics
import Foundation

public struct MaterialMaps: @unchecked Sendable {
    /// sRGB color map.
    public var albedo: CGImage
    /// Tangent-space normal map (OpenGL convention, green = up), if the web app makes one.
    public var normal: CGImage?
    /// Grayscale roughness (white = rough), if the web app makes one. Multiply by `baseRoughness`.
    public var roughness: CGImage?
    /// Real-world width of one tile in meters (def.size).
    public var tileSize: Double
    /// def.roughness
    public var baseRoughness: Double
}

public enum MaterialGenerator {
    /// Generates (and caches by id+size) the maps for a catalog material. nil for unknown ids.
    public static func maps(for id: String, size: Int = 512) -> MaterialMaps? {
        let n = sanitizeSize(size)
        let key = "\(id)@\(n)"
        lock.lock()
        if let m = cache[key] { lock.unlock(); return m }
        lock.unlock()
        guard let entry = MaterialSpecStore.shared.entry(id) else { return nil }
        let maps = generate(entry, n)
        lock.lock()
        cache[key] = maps
        lock.unlock()
        return maps
    }

    /// Native ground textures use a wider repeat with deterministic broad color variation and snow.
    public static func groundMaps(for id: String, varied: Bool, snow: Double) -> MaterialMaps? {
        let cover = max(0, min(10, Int((snow * 10).rounded())))
        guard varied || cover > 0 else { return maps(for: id) }
        guard let entry = MaterialSpecStore.shared.entry(id) else { return nil }
        let vary = varied && ["grass", "mulch", "gravel", "soil", "sand"].contains(entry.def.category)
        guard vary || cover > 0 else { return maps(for: id) }
        let key = "\(id)|ground|\(vary)|\(cover)"
        lock.lock()
        if let cached = cache[key] { lock.unlock(); return cached }
        lock.unlock()

        let n = vary ? 1024 : 512
        let size = entry.def.size * (vary ? 4 : 1)
        let ctx = MaterialGen.Ctx(id: vary ? id + "-natural" : id, n: n, S: size)
        let pixels = MaterialGen.run(ctx, entry.gen, entry.params)
        let patches = MaterialGen.field(ctx, size / 3, 3, 0.48)
        for i in 0..<(n * n) {
            let variation = vary ? max(0.87, min(1.12, 1 + patches[i] * 0.07)) : 1
            let threshold = 1 - 2 * Double(cover) / 10
            let frost = cover == 0 ? 0 : cover == 10 ? 1 : MaterialGen.smoothstep(threshold - 0.15, threshold + 0.22, patches[i])
            pixels.r[i] = pixels.r[i] * variation * (1 - frost) + 0.88 * frost
            pixels.g[i] = pixels.g[i] * variation * (1 - frost) + 0.91 * frost
            pixels.b[i] = pixels.b[i] * variation * (1 - frost) + 0.94 * frost
            pixels.h[i] *= 1 - frost * 0.68
        }
        let maps = MaterialMaps(albedo: MaterialImage.color(pixels), normal: entry.normal ? MaterialImage.normal(pixels, bump: entry.bump) : nil,
                                roughness: pixels.rough.map { MaterialImage.gray($0, n) }, tileSize: size,
                                baseRoughness: cover > 0 ? max(0.9, entry.def.roughness) : entry.def.roughness)
        lock.lock()
        cache[key] = maps
        lock.unlock()
        return maps
    }

    /// Ids of every material that has generator parameters, in catalog order.
    public static var materialIDs: [String] { MaterialSpecStore.shared.ids }

    /// Drops all cached maps (for example on memory pressure).
    public static func clearCache() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: MaterialMaps] = [:]

    private static func sanitizeSize(_ size: Int) -> Int { size <= 0 ? 512 : max(16, min(4096, size)) }

    /// Generates without caching (used by tests and timing).
    static func generate(_ e: MaterialSpecStore.Entry, _ n: Int) -> MaterialMaps {
        let ctx = MaterialGen.Ctx(id: e.def.id, n: n, S: e.def.size)
        let tex = MaterialGen.run(ctx, e.gen, e.params)
        return MaterialMaps(
            albedo: MaterialImage.color(tex),
            normal: e.normal ? MaterialImage.normal(tex, bump: e.bump) : nil,
            roughness: tex.rough.map { MaterialImage.gray($0, n) },
            tileSize: e.def.size,
            baseRoughness: e.def.roughness
        )
    }
}

extension MaterialGen {
    static func run(_ ctx: Ctx, _ gen: String, _ p: JSONValue) -> Tex {
        switch gen {
        case "units": return genUnits(ctx, p)
        case "lumber": return genLumber(ctx, p)
        case "surface": return genSurface(ctx, p)
        case "metal": return genMetal(ctx, p)
        case "glass": return genGlass(ctx, p)
        case "pebbles": return genPebbles(ctx, p)
        case "strokes": return genStrokes(ctx, p)
        case "ground": return genGround(ctx, p)
        case "slab": return genSlab(ctx, p)
        case "profile": return genProfile(ctx, p)
        case "fabric": return genFabric(ctx, p)
        case "bark": return genBark(ctx, p)
        default:
            let t = Tex(ctx.n, ctx.S)
            t.r.fill(0.6); t.g.fill(0.6); t.b.fill(0.6)
            return t
        }
    }
}

/// Generator parameters for each material, read from materials.json.
final class MaterialSpecStore: @unchecked Sendable {
    struct Entry {
        var def: MaterialDef
        var gen: String
        var params: JSONValue
        var normal: Bool
        var bump: Double
    }

    static let shared = MaterialSpecStore()

    let ids: [String]
    private let byId: [String: Entry]

    private struct RawEntry: Decodable {
        var def: MaterialDef
        var spec: JSONValue
        var normal: Bool?
        var bump: Double?
    }

    init() {
        let raw = (try? JSONDecoder().decode([RawEntry].self, from: MaterialSpecStore.data())) ?? []
        var list: [Entry] = []
        for r in raw {
            guard let gen = r.spec["gen"]?.stringValue else { continue }
            list.append(Entry(def: r.def, gen: gen, params: r.spec["p"] ?? .object([:]), normal: r.normal ?? true, bump: r.bump ?? 1))
        }
        ids = list.map(\.def.id)
        byId = Dictionary(list.map { ($0.def.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func entry(_ id: String) -> Entry? { byId[id] }

    /// Same lookup as Catalog: the app's Resources/Catalog folder, else the package bundle.
    private static func data() -> Data {
        if let url = Bundle.main.url(forResource: "materials", withExtension: "json", subdirectory: "Catalog"), let d = try? Data(contentsOf: url) { return d }
        if let url = Bundle.module.url(forResource: "Resources/materials", withExtension: "json"), let d = try? Data(contentsOf: url) { return d }
        return Data("[]".utf8)
    }
}

/// Conversion of generator buffers to CGImages, matching the web canvas output byte for byte
/// (Uint8ClampedArray rounding: clamp to 0...255, round half to even).
enum MaterialImage {
    @inline(__always) static func byte(_ v: Double) -> UInt8 {
        if !(v > 0) { return 0 }
        if v >= 255 { return 255 }
        return UInt8(v.rounded(.toNearestOrEven))
    }

    static func color(_ t: MaterialGen.Tex) -> CGImage {
        let n = t.n
        var px = [UInt8](repeating: 255, count: n * n * 4)
        for k in 0..<(n * n) {
            px[k * 4] = byte(t.r[k] * 255)
            px[k * 4 + 1] = byte(t.g[k] * 255)
            px[k * 4 + 2] = byte(t.b[k] * 255)
        }
        return rgbImage(px, n, CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    /// Tangent-space normal map from the height field (mm) with a wrapped 3x3 Sobel filter.
    static func normal(_ t: MaterialGen.Tex, bump: Double) -> CGImage {
        let n = t.n
        let h = t.h
        let s = bump / (8 * t.px * 1000)
        var px = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            let r0 = ((y - 1 + n) % n) * n, r1 = y * n, r2 = ((y + 1) % n) * n
            for x in 0..<n {
                let a = (x - 1 + n) % n, b = (x + 1) % n
                let tl = h[r0 + a], tc = h[r0 + x], tr = h[r0 + b]
                let ml = h[r1 + a], mr = h[r1 + b]
                let bl = h[r2 + a], bc = h[r2 + x], br = h[r2 + b]
                let gx = tr + 2 * mr + br - (tl + 2 * ml + bl)
                let gy = bl + 2 * bc + br - (tl + 2 * tc + tr)
                let nx = -gx * s
                let ny = gy * s
                let inv = 1 / (nx * nx + ny * ny + 1).squareRoot()
                let o = (r1 + x) * 4
                px[o] = byte((nx * inv * 0.5 + 0.5) * 255)
                px[o + 1] = byte((ny * inv * 0.5 + 0.5) * 255)
                px[o + 2] = byte((inv * 0.5 + 0.5) * 255)
            }
        }
        return rgbImage(px, n, CGColorSpace(name: CGColorSpace.linearSRGB)!)
    }

    static func gray(_ f: MaterialGen.FBuf, _ n: Int) -> CGImage {
        var px = [UInt8](repeating: 0, count: n * n)
        for k in 0..<(n * n) { px[k] = byte(f[k] * 255) }
        let provider = CGDataProvider(data: Data(px) as CFData)!
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                       space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    private static func rgbImage(_ px: [UInt8], _ n: Int, _ space: CGColorSpace) -> CGImage {
        let provider = CGDataProvider(data: Data(px) as CFData)!
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}
