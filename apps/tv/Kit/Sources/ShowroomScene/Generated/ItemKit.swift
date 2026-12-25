// Copied from apps/mac/Sources/GroundworkApp/Items/ItemKit.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Material specs, color helpers and the Kit accumulator for the item builders (port of the web
// app's src/items/build/prims.ts). The Kit collects geometry per material and the scene merges
// each material's parts into one mesh part.

import Foundation
import simd

/// Resolves a color slot key to a hex color (user choice, else the slot default).
typealias ColorFn = (String) -> String
/// A builder adds an item's parts to the kit. `size` is the catalog size [w, d, h].
typealias ItemBuilder = (Kit, ColorFn, ItemSpec) -> Void

struct ItemSpec {
    let id: String
    let size: [Double]
    let name: String
}

// MARK: - Materials

/// Material family and surface values, as in prims.ts `Mat`.
struct Mat {
    var color: String
    var rough: Double
    var metal: Double
    var kind: String
    var opacity: Double?
    var double = false

    var key: String {
        kind == "glow" ? "glow|" + color.lowercased()
            : "\(kind)|\(color.lowercased())|\(rough)|\(metal)|\(opacity ?? 1)|\(double ? 2 : 1)"
    }
}

enum M {
    static func wood(_ c: String) -> Mat { Mat(color: c, rough: 0.8, metal: 0, kind: "wood") }
    static func fabric(_ c: String) -> Mat { Mat(color: c, rough: 0.95, metal: 0, kind: "fabric") }
    /// Single-surface fabric (canopies, sails, slings): double sided.
    static func canvas(_ c: String) -> Mat { Mat(color: c, rough: 0.92, metal: 0, kind: "canvas", double: true) }
    static func stainless(_ c: String = "#c4c8cb") -> Mat { Mat(color: c, rough: 0.35, metal: 0.9, kind: "steel") }
    static func powder(_ c: String) -> Mat { Mat(color: c, rough: 0.6, metal: 0.3, kind: "powder") }
    static func metal(_ c: String, _ rough: Double = 0.45, _ metalness: Double = 0.8) -> Mat { Mat(color: c, rough: rough, metal: metalness, kind: "metal") }
    static func plastic(_ c: String, _ rough: Double = 0.5) -> Mat { Mat(color: c, rough: rough, metal: 0, kind: "plastic") }
    static func rubber(_ c: String = "#1d1d1d") -> Mat { Mat(color: c, rough: 0.9, metal: 0, kind: "rubber") }
    static func stone(_ c: String, _ rough: Double = 0.9) -> Mat { Mat(color: c, rough: rough, metal: 0, kind: "stone") }
    static func ceramic(_ c: String) -> Mat { Mat(color: c, rough: 0.25, metal: 0, kind: "ceramic") }
    static func clay(_ c: String) -> Mat { Mat(color: c, rough: 0.85, metal: 0, kind: "clay") }
    static func glass(_ c: String = "#b9d3df", _ opacity: Double = 0.3) -> Mat { Mat(color: c, rough: 0.05, metal: 0, kind: "glass", opacity: opacity) }
    static func darkGlass(_ c: String = "#1b2228") -> Mat { Mat(color: c, rough: 0.08, metal: 0.3, kind: "dglass") }
    static func carPaint(_ c: String) -> Mat { Mat(color: c, rough: 0.3, metal: 0.45, kind: "paint") }
    static func glow(_ c: String = "#fff1d6") -> Mat { Mat(color: c, rough: 0.4, metal: 0, kind: "glow") }
    static func water(_ c: String = "#6f9db5") -> Mat { Mat(color: c, rough: 0.05, metal: 0.1, kind: "water", opacity: 0.82) }
    static func soil(_ c: String = "#4a3828") -> Mat { Mat(color: c, rough: 1, metal: 0, kind: "soil") }
    static func netMat(_ c: String = "#f0f0f0", _ opacity: Double = 0.4) -> Mat { Mat(color: c, rough: 0.9, metal: 0, kind: "net", opacity: opacity, double: true) }
    static func matte(_ c: String) -> Mat { Mat(color: c, rough: 0.85, metal: 0, kind: "matte") }
    static func skin(_ c: String) -> Mat { Mat(color: c, rough: 0.7, metal: 0, kind: "skin") }
}

// MARK: - Colors (three.js Color semantics)

enum HexColor {
    static func isHex(_ s: String?) -> Bool {
        guard let s, s.hasPrefix("#") else { return false }
        let body = s.dropFirst()
        return (body.count == 3 || body.count == 6) && body.allSatisfy { $0.isHexDigit }
    }

    /// sRGB components 0...1.
    static func parse(_ hex: String) -> SIMD3<Double> {
        var s = isHex(hex) ? String(hex.dropFirst()) : "888888"
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        var v: UInt64 = 0x888888
        Scanner(string: s).scanHexInt64(&v)
        return SIMD3(Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
    }

    static func hex(_ c: SIMD3<Double>) -> String {
        func b(_ x: Double) -> Int { Int((clamp(x, 0, 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", b(c.x), b(c.y), b(c.z))
    }

    static func toLinear(_ x: Double) -> Double { x < 0.04045 ? x * 0.0773993808 : pow(x * 0.9478672986 + 0.0521327014, 2.4) }
    static func toSRGB(_ x: Double) -> Double { x < 0.0031308 ? x * 12.92 : 1.055 * pow(x, 0.41666) - 0.055 }

    /// Scales HSL lightness (sRGB): f < 1 darkens, f > 1 lightens.
    static func shade(_ hex: String, _ f: Double) -> String {
        let c = parse(hex)
        let mx = max(c.x, c.y, c.z), mn = min(c.x, c.y, c.z)
        var h = 0.0, s = 0.0
        let l = (mx + mn) / 2
        if mx != mn {
            let d = mx - mn
            s = l <= 0.5 ? d / (mx + mn) : d / (2 - mx - mn)
            switch mx {
            case c.x: h = (c.y - c.z) / d + (c.y < c.z ? 6 : 0)
            case c.y: h = (c.z - c.x) / d + 2
            default: h = (c.x - c.y) / d + 4
            }
            h /= 6
        }
        let L = clamp(l * f, 0, 1)
        if s == 0 { return HexColor.hex(SIMD3(L, L, L)) }
        let p = L <= 0.5 ? L * (1 + s) : L + s - L * s
        let q = 2 * L - p
        func hue(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return q + (p - q) * 6 * t }
            if t < 0.5 { return p }
            if t < 2.0 / 3 { return q + (p - q) * 6 * (2.0 / 3 - t) }
            return q
        }
        return HexColor.hex(SIMD3(hue(h + 1.0 / 3), hue(h), hue(h - 1.0 / 3)))
    }

    /// Blend of two hex colors (three.js Color.lerp, which works in linear space).
    static func mix(_ a: String, _ b: String, _ t: Double) -> String {
        let ca = parse(a), cb = parse(b)
        func m(_ x: Double, _ y: Double) -> Double { toSRGB(toLinear(x) + (toLinear(y) - toLinear(x)) * t) }
        return HexColor.hex(SIMD3(m(ca.x, cb.x), m(ca.y, cb.y), m(ca.z, cb.z)))
    }
}

// MARK: - Kit

/// Collects geometry per material (prims.ts Kit).
final class Kit {
    struct Bucket { var mat: Mat; var geos: [Geo] }
    private(set) var buckets: [Bucket] = []
    private var bucketIndex: [String: Int] = [:]
    private var stack: [simd_double4x4] = []
    /// When true, the result is shifted so its bounding box is centered in x/z with min y = 0.
    var recenter = false

    /// Adds an already positioned geometry.
    func add(_ m: Mat, _ g0: Geo) {
        guard !g0.isEmpty else { return }
        var g = g0
        if g.n.count != g.p.count { g.computeNormals() }
        if let top = stack.last { g.apply(top) }
        let key = m.key
        if let i = bucketIndex[key] { buckets[i].geos.append(g) }
        else { bucketIndex[key] = buckets.count; buckets.append(Bucket(mat: m, geos: [g])) }
    }

    /// Runs fn with an extra transform (translate + yaw, optional uniform scale).
    func group(_ pos: V3, _ rotY: Double, _ scale: Double = 1, _ fn: () -> Void) {
        var m = Xf.compose(pos, simd_quatd(angle: rotY, axis: V3(0, 1, 0)), V3(repeating: scale))
        if let parent = stack.last { m = parent * m }
        stack.append(m)
        fn()
        stack.removeLast()
    }

    func geo(_ m: Mat, _ g: Geo, _ pos: V3? = nil, _ rot: V3? = nil, _ scale: V3? = nil) {
        if pos == nil && rot == nil && scale == nil { add(m, g) } else { add(m, g.applying(Xf.trs(pos, rot, scale))) }
    }
    func geo(_ m: Mat, _ g: Geo, _ pos: V3?, _ rot: V3?, _ scale: Double) { geo(m, g, pos, rot, V3(repeating: scale)) }

    /// Box centered at pos.
    func box(_ m: Mat, _ s: V3, _ pos: V3, _ rot: V3? = nil) { geo(m, G.box(s.x, s.y, s.z), pos, rot) }
    /// Box whose bottom sits at pos.y.
    func blk(_ m: Mat, _ s: V3, _ pos: V3, _ rot: V3? = nil) { box(m, s, V3(pos.x, pos.y + s.y / 2, pos.z), rot) }
    /// Rounded box centered at pos (k = 1: chamfer-like, k = 2: smooth).
    func rbox(_ m: Mat, _ s: V3, _ r: Double, _ pos: V3, _ rot: V3? = nil, _ k: Int = 1) {
        geo(m, G.roundedBox(s.x, s.y, s.z, r, k, (1, 1, 1)), pos, rot)
    }
    func rblk(_ m: Mat, _ s: V3, _ r: Double, _ pos: V3, _ rot: V3? = nil, _ k: Int = 1) {
        rbox(m, s, r, V3(pos.x, pos.y + s.y / 2, pos.z), rot, k)
    }
    /// Soft cushion (rounded box with a crowned top), centered at pos.
    func cushion(_ m: Mat, _ s: V3, _ pos: V3, _ rot: V3? = nil, _ r: Double? = nil, _ bulge: Double? = nil) {
        let rr = r ?? min(0.045, s.y * 0.42, s.x * 0.3, s.z * 0.3)
        let bb = bulge ?? min(0.018, s.y * 0.12)
        geo(m, G.roundedBox(s.x, s.y, s.z, rr, 2, (2, 1, 2), bb), pos, rot)
    }
    /// Cylinder centered at pos (axis Y before rotation).
    func cyl(_ m: Mat, _ r: Double, _ h: Double, _ pos: V3, _ segs: Int = 16, _ rot: V3? = nil) {
        geo(m, G.cylinder(r, r, h, segs), pos, rot)
    }
    /// Truncated cone centered at pos.
    func cone(_ m: Mat, _ rTop: Double, _ rBot: Double, _ h: Double, _ pos: V3, _ segs: Int = 16, _ rot: V3? = nil, _ open: Bool = false) {
        geo(m, G.cylinder(rTop, rBot, h, segs, 1, open), pos, rot)
    }
    /// Vertical cylinder from y0 to y1 at (x, z).
    func post(_ m: Mat, _ r: Double, _ y0: Double, _ y1: Double, _ x: Double, _ z: Double, _ segs: Int = 12) {
        cyl(m, r, y1 - y0, V3(x, (y0 + y1) / 2, z), segs)
    }
    /// Square post from y0 to y1 at (x, z).
    func sq(_ m: Mat, _ s: Double, _ y0: Double, _ y1: Double, _ x: Double, _ z: Double) {
        box(m, V3(s, y1 - y0, s), V3(x, (y0 + y1) / 2, z))
    }
    func rod(_ m: Mat, _ r: Double, _ a: V3, _ b: V3, _ segs: Int = 8, _ rEnd: Double? = nil) { add(m, G.rod(a, b, r, segs, rEnd)) }
    /// Polyline of rods with ball joints.
    func rods(_ m: Mat, _ r: Double, _ path: [V3], _ segs: Int = 8, _ joints: Bool = true) {
        guard path.count > 1 else { return }
        for i in 0..<(path.count - 1) { rod(m, r, path[i], path[i + 1], segs) }
        if joints && path.count > 2 { for i in 1..<(path.count - 1) { sphere(m, r, path[i], max(6, segs)) } }
    }
    func sphere(_ m: Mat, _ r: Double, _ pos: V3, _ segs: Int = 12, _ scale: V3? = nil, _ rot: V3? = nil) {
        geo(m, G.sphere(r, segs, max(4, Int((Double(segs) * 0.66).rounded()))), pos, rot, scale)
    }
    func lathe(_ m: Mat, _ prof: [P2], _ pos: V3 = .zero, _ segs: Int = 24, _ rot: V3? = nil, _ phiStart: Double = 0, _ phiLength: Double = .pi * 2) {
        geo(m, G.lathe(prof.map { P2(max(0, $0.x), $0.y) }, segs, phiStart, phiLength), pos, rot)
    }
    /// Torus (ring in the XY plane before rotation).
    func torus(_ m: Mat, _ R: Double, _ r: Double, _ pos: V3, _ rot: V3? = nil, _ radial: Int = 8, _ tubular: Int = 24, _ arc: Double = .pi * 2) {
        geo(m, G.torus(R, r, radial, tubular, arc), pos, rot)
    }
    /// Horizontal ring at height y.
    func ring(_ m: Mat, _ R: Double, _ r: Double, _ y: Double, _ x: Double = 0, _ z: Double = 0, _ tubular: Int = 24, _ radial: Int = 6) {
        torus(m, R, r, V3(x, y, z), V3(.pi / 2, 0, 0), radial, tubular)
    }
    func tube(_ m: Mat, _ path: [V3], _ r: Double, _ tubular: Int = 24, _ radial: Int = 8, _ closed: Bool = false) {
        add(m, G.tube(path, r, tubular, radial, closed))
    }
    func board(_ m: Mat, _ a: V3, _ b: V3, _ w: Double, _ t: Double, _ widthDir: V3 = V3(1, 0, 0)) { add(m, G.board(a, b, w, t, widthDir)) }
    /// Rounded slab (rounded plan corners and beveled edges), bottom at pos.y.
    func slab(_ m: Mat, _ w: Double, _ d: Double, _ h: Double, _ r: Double, _ pos: V3, _ rotY: Double = 0, _ bevel: Double = 0.006) {
        geo(m, Shapes.slab(w, d, h, r, bevel), pos, V3(0, rotY, 0))
    }

    /// Applies `recenter` and returns the buckets with their final geometry.
    func finish() -> [Bucket] {
        if recenter {
            var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
            for b in buckets { for g in b.geos { let (l, h) = g.bbox(); lo = simd_min(lo, l); hi = simd_max(hi, h) } }
            if lo.x.isFinite {
                let d = V3(-(lo.x + hi.x) / 2, -lo.y, -(lo.z + hi.z) / 2)
                for i in buckets.indices { for j in buckets[i].geos.indices { buckets[i].geos[j] = buckets[i].geos[j].translated(d.x, d.y, d.z) } }
            }
            recenter = false
        }
        return buckets
    }
}

// MARK: - Shapes and extrusions (prims.ts)

enum Shapes {
    static func poly(_ pts: [P2]) -> PShape { PShape(pts) }
    /// Plan polygon given as (x, z) pairs; use with extrudeUp.
    static func plan(_ pts: [P2]) -> PShape { PShape(pts.map { P2($0.x, -$0.y) }) }

    static func roundRect(_ w: Double, _ h: Double, _ r0: Double, _ cx: Double = 0, _ cy: Double = 0) -> PShape {
        let s = PShape()
        let r = max(0, min(r0, w / 2 - 1e-4, h / 2 - 1e-4))
        let x0 = cx - w / 2, x1 = cx + w / 2, y0 = cy - h / 2, y1 = cy + h / 2
        if r <= 1e-4 {
            s.moveTo(x0, y0); s.lineTo(x1, y0); s.lineTo(x1, y1); s.lineTo(x0, y1); s.closePath()
            return s
        }
        let pi = Double.pi
        s.moveTo(x0 + r, y0)
        s.lineTo(x1 - r, y0)
        s.absarc(x1 - r, y0 + r, r, -pi / 2, 0, false)
        s.lineTo(x1, y1 - r)
        s.absarc(x1 - r, y1 - r, r, 0, pi / 2, false)
        s.lineTo(x0 + r, y1)
        s.absarc(x0 + r, y1 - r, r, pi / 2, pi, false)
        s.lineTo(x0, y0 + r)
        s.absarc(x0 + r, y0 + r, r, pi, pi * 1.5, false)
        return s
    }

    /// Rectangle of width w with an elliptical arch on top; bottom at y0, springing at y0 + hRect, crown at + rise.
    static func arch(_ w: Double, _ hRect: Double, _ rise: Double, _ y0: Double = 0, _ segs: Int = 12) -> PShape {
        let s = PShape()
        s.moveTo(-w / 2, y0)
        s.lineTo(w / 2, y0)
        s.lineTo(w / 2, y0 + hRect)
        for i in 1..<segs {
            let a = Double(i) / Double(segs) * .pi
            s.lineTo(cos(a) * w / 2, y0 + hRect + sin(a) * rise)
        }
        s.lineTo(-w / 2, y0 + hRect)
        s.closePath()
        return s
    }

    static func circlePath(_ r: Double, _ cx: Double, _ cy: Double, _ segs: Int = 12) -> PShape {
        let p = PShape()
        for i in 0..<segs {
            let a = Double(i) / Double(segs) * .pi * 2
            let x = cx + cos(a) * r, y = cy + sin(a) * r
            if i == 0 { p.moveTo(x, y) } else { p.lineTo(x, y) }
        }
        p.closePath()
        return p
    }

    private static func bevel(_ b: Extrude.Bevel?, _ total: Double) -> (Double, Extrude.Bevel?) {
        guard let b else { return (0, nil) }
        let t = min(b.t, total / 2.2)
        return (t, Extrude.Bevel(t: t, s: b.s, seg: b.seg))
    }

    /// Extrudes a plan shape (shape x = world x, shape y = world -z) from y = 0 up to y = h.
    static func extrudeUp(_ s: PShape, _ h: Double, _ b: Extrude.Bevel? = nil, _ curve: Int = 8) -> Geo {
        let (t, bb) = bevel(b, h)
        return Extrude.raw(s, depth: max(1e-4, h - 2 * t), bevel: bb, curve: curve).translated(0, 0, t).rotatedX(-.pi / 2)
    }

    /// Extrudes a side profile (shape x = world z, shape y = world y) across x, centered, total width w.
    static func extrudeSide(_ s: PShape, _ w: Double, _ b: Extrude.Bevel? = nil, _ curve: Int = 8) -> Geo {
        let (t, bb) = bevel(b, w)
        return Extrude.raw(s, depth: max(1e-4, w - 2 * t), bevel: bb, curve: curve).translated(0, 0, -(w - 2 * t) / 2).rotatedY(-.pi / 2)
    }

    /// Extrudes a front profile (shape x = world x, shape y = world y) along z, centered, total depth d.
    static func extrudeFront(_ s: PShape, _ d: Double, _ b: Extrude.Bevel? = nil, _ curve: Int = 8) -> Geo {
        let (t, bb) = bevel(b, d)
        return Extrude.raw(s, depth: max(1e-4, d - 2 * t), bevel: bb, curve: curve).translated(0, 0, -(d - 2 * t) / 2)
    }

    /// Rounded-corner slab with beveled edges: exactly w x h x d, bottom at y = 0.
    static func slab(_ w: Double, _ d: Double, _ h: Double, _ r: Double, _ bevel: Double = 0.006, _ curve: Int = 6) -> Geo {
        let b = min(bevel, h / 2.5, w / 4, d / 4)
        let shape = roundRect(w - 2 * b, d - 2 * b, max(0, r - b))
        return extrudeUp(shape, h, b > 0 ? Extrude.Bevel(t: b, s: b, seg: 2) : nil, curve)
    }
}

/// Bevel shorthand matching the web `{ t, s, seg }` objects.
func bev(_ t: Double, _ s: Double? = nil, _ seg: Int? = nil) -> Extrude.Bevel { Extrude.Bevel(t: t, s: s, seg: seg) }

// MARK: - Shared furniture parts

enum Parts {
    /// Four square (or round) legs from y0 to y1, inset from a w x d rectangle.
    static func legs4(_ k: Kit, _ m: Mat, _ w: Double, _ d: Double, _ y0: Double, _ y1: Double, _ s: Double, _ inset: Double = 0, _ round: Bool = false) {
        let x = w / 2 - inset - s / 2, z = d / 2 - inset - s / 2
        for sx in [-1.0, 1] {
            for sz in [-1.0, 1] {
                if round { k.post(m, s / 2, y0, y1, sx * x, sz * z, 10) } else { k.sq(m, s, y0, y1, sx * x, sz * z) }
            }
        }
    }

    /// Rectangle of rails (apron) at height y with outer size w x d.
    static func apron(_ k: Kit, _ m: Mat, _ w: Double, _ d: Double, _ y: Double, _ h: Double, _ t: Double) {
        k.box(m, V3(w, h, t), V3(0, y, d / 2 - t / 2))
        k.box(m, V3(w, h, t), V3(0, y, -d / 2 + t / 2))
        k.box(m, V3(t, h, d - 2 * t), V3(w / 2 - t / 2, y, 0))
        k.box(m, V3(t, h, d - 2 * t), V3(-w / 2 + t / 2, y, 0))
    }
}
