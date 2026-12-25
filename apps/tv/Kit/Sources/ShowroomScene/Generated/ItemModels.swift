// Copied from apps/mac/Sources/GroundworkApp/Items/ItemModels.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Procedural 3D object models (port of the web app's src/items: builders.ts and build/*).
// Each catalog item has a builder that adds parts to a Kit; parts are merged into one mesh part
// per material. The mesh and materials are built once per (item, colors, glow) and shared by every
// instance through the same MeshResource.
//
// The web materials are plain colors with roughness and metalness per family (wood, fabric,
// metal, glass, ceramic, stone...), so no textures or vertex colors are needed here.

import UIKit
import GroundworkCore
import simd

@MainActor
enum ItemModels {
    private struct Template {
        let mesh: MeshResource
        let materials: [any Material]
    }
    private static var templates: [String: Template] = [:]
    private static var failed: Set<String> = []

    /// An object entity at the origin, base at y = 0, facing as in the web app (front toward +z,
    /// which is plan south at rotation 0), sized by `scale`.
    static func entity(item: String, colors: [String: String], scale: Double) -> Entity {
        entity(item: item, colors: colors, scale: scale, glow: nil)
    }

    /// Like `entity(item:colors:scale:)`; `glow` is the emissive color for lamp parts when the
    /// fixture is lit (nil when lights are off).
    static func entity(item: String, colors: [String: String], scale: Double, glow: String?) -> Entity {
        let def = Catalog.shared.item(item)
        let resolved = resolve(def, colors)
        let hasGlow = glow != nil && ItemLib.registry[item] != nil
        let key = item + "|" + resolved.keys.sorted().map { "\($0)=\(resolved[$0]!)" }.joined(separator: ",") + "|" + (hasGlow ? glow! : "")
        var tpl = templates[key]
        if tpl == nil, !failed.contains(key), let def, let builder = ItemLib.registry[item] {
            tpl = build(def, builder: builder, colors: resolved, glow: hasGlow ? glow : nil)
            if let tpl { templates[key] = tpl } else { failed.insert(key) }
        }
        let e: Entity
        if let tpl {
            let m = ModelEntity(mesh: tpl.mesh, materials: tpl.materials)
            m.components.set(GroundingShadowComponent(castsShadow: true, receivesShadow: true))
            e = m
        } else {
            e = fallback(def, colors: resolved)
        }
        e.name = "item:" + item
        e.scale = SIMD3(repeating: Float(max(0.01, scale)))
        return e
    }

    /// True when a procedural builder exists for this id.
    static func hasBuilder(_ id: String) -> Bool { ItemLib.registry[id] != nil }

    /// Drops cached geometry.
    static func clearCache() { templates.removeAll(); failed.removeAll() }

    /// Slot colors: the object's choice when it is a valid hex color, else the slot default.
    static func resolve(_ def: ItemDef?, _ colors: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for s in def?.colorSlots ?? [] {
            if let v = colors[s.key], HexColor.isHex(v) { out[s.key] = v } else { out[s.key] = HexColor.isHex(s.default) ? s.default : "#8a8a8a" }
        }
        return out
    }

    // MARK: - Build

    /// Runs the builder and returns the kit's parts (exposed for tests and tools).
    static func parts(_ def: ItemDef, colors: [String: String]) -> [Kit.Bucket] {
        guard let builder = ItemLib.registry[def.id] else { return [] }
        let k = Kit()
        builder(k, colorFn(colors), ItemSpec(id: def.id, size: def.size.count == 3 ? def.size : [1, 1, 1], name: def.name))
        return k.finish()
    }

    private static func colorFn(_ colors: [String: String]) -> ColorFn {
        { key in colors[key] ?? "#8a8a8a" }
    }

    private static func build(_ def: ItemDef, builder: ItemBuilder, colors: [String: String], glow: String?) -> Template? {
        let buckets = parts(def, colors: colors)
        var descriptors: [MeshDescriptor] = []
        var materials: [any Material] = []
        for b in buckets {
            var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = []
            for g in b.geos {
                let base = UInt32(pos.count)
                pos += g.p.map { SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z)) }
                nrm += g.n.map { SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z)) }
                idx += g.triangles.map { $0 + base }
            }
            guard !idx.isEmpty, pos.count == nrm.count else { continue }
            var d = MeshDescriptor(name: b.mat.kind)
            d.positions = MeshBuffers.Positions(pos)
            d.normals = MeshBuffers.Normals(nrm)
            d.primitives = .triangles(idx)
            d.materials = .allFaces(UInt32(materials.count))
            descriptors.append(d)
            materials.append(material(b.mat, glow: glow))
        }
        guard !descriptors.isEmpty, let mesh = try? MeshResource.generate(from: descriptors) else { return nil }
        return Template(mesh: mesh, materials: materials)
    }

    private static func nsColor(_ hex: String) -> NSColor {
        let c = HexColor.parse(hex)
        return NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }

    private static var materialCache: [String: PhysicallyBasedMaterial] = [:]

    private static func material(_ m: Mat, glow: String?) -> PhysicallyBasedMaterial {
        let lit = m.kind == "glow" ? glow : nil
        let key = m.key + "|" + (lit ?? "")
        if let mat = materialCache[key] { return mat }
        var p = PhysicallyBasedMaterial()
        p.baseColor = .init(tint: nsColor(m.color))
        p.roughness = .init(floatLiteral: Float(m.rough))
        p.metallic = .init(floatLiteral: Float(m.metal))
        if let o = m.opacity, o < 1 { p.blending = .transparent(opacity: .init(floatLiteral: Float(o))) }
        if m.double { p.faceCulling = .none }
        if let lit {
            p.emissiveColor = .init(color: nsColor(lit))
            p.emissiveIntensity = 3
        }
        materialCache[key] = p
        return p
    }

    /// The rounded box used before the procedural models existed, for unknown items.
    private static func fallback(_ def: ItemDef?, colors: [String: String]) -> Entity {
        let size = (def?.size.count == 3 ? def!.size : [0.6, 0.6, 0.6]).map { Float(max(0.01, $0)) }
        let color = def?.colorSlots?.first.flatMap { colors[$0.key] } ?? "#8a8f98"
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: nsColor(color))
        m.roughness = 0.7
        let box = ModelEntity(mesh: .generateBox(size: SIMD3(size[0], size[2], size[1]), cornerRadius: min(size[0], size[1], size[2]) * 0.08), materials: [m])
        box.components.set(GroundingShadowComponent(castsShadow: true, receivesShadow: true))
        box.position.y = size[2] / 2
        let root = Entity()
        root.addChild(box)
        return root
    }
}

/// Namespace for the builders: material shorthands, constants and helpers named as in prims.ts so
/// the builder code reads like the web source.
enum ItemLib {
    static let PI = Double.pi
    static let TAU = Double.pi * 2
    static let DEG = Double.pi / 180
    static let SQRT2 = 2.0.squareRoot()

    @inline(__always) static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    static func wood(_ c: String) -> Mat { M.wood(c) }
    static func fabric(_ c: String) -> Mat { M.fabric(c) }
    static func canvas(_ c: String) -> Mat { M.canvas(c) }
    static func stainless(_ c: String = "#c4c8cb") -> Mat { M.stainless(c) }
    static func powder(_ c: String) -> Mat { M.powder(c) }
    static func metal(_ c: String, _ rough: Double = 0.45, _ metalness: Double = 0.8) -> Mat { M.metal(c, rough, metalness) }
    static func plastic(_ c: String, _ rough: Double = 0.5) -> Mat { M.plastic(c, rough) }
    static func rubber(_ c: String = "#1d1d1d") -> Mat { M.rubber(c) }
    static func stone(_ c: String, _ rough: Double = 0.9) -> Mat { M.stone(c, rough) }
    static func ceramic(_ c: String) -> Mat { M.ceramic(c) }
    static func clay(_ c: String) -> Mat { M.clay(c) }
    static func glass(_ c: String = "#b9d3df", _ opacity: Double = 0.3) -> Mat { M.glass(c, opacity) }
    static func darkGlass(_ c: String = "#1b2228") -> Mat { M.darkGlass(c) }
    static func carPaint(_ c: String) -> Mat { M.carPaint(c) }
    static func glow(_ c: String = "#fff1d6") -> Mat { M.glow(c) }
    static func water(_ c: String = "#6f9db5") -> Mat { M.water(c) }
    static func soil(_ c: String = "#4a3828") -> Mat { M.soil(c) }
    static func netMat(_ c: String = "#f0f0f0", _ opacity: Double = 0.4) -> Mat { M.netMat(c, opacity) }
    static func matte(_ c: String) -> Mat { M.matte(c) }
    static func skin(_ c: String) -> Mat { M.skin(c) }

    static func shade(_ hex: String, _ f: Double) -> String { HexColor.shade(hex, f) }
    static func mixHex(_ a: String, _ b: String, _ t: Double) -> String { HexColor.mix(a, b, t) }

    static func legs4(_ k: Kit, _ m: Mat, _ w: Double, _ d: Double, _ y0: Double, _ y1: Double, _ s: Double, _ inset: Double = 0, _ round: Bool = false) {
        Parts.legs4(k, m, w, d, y0, y1, s, inset, round)
    }
    static func apron(_ k: Kit, _ m: Mat, _ w: Double, _ d: Double, _ y: Double, _ h: Double, _ t: Double) { Parts.apron(k, m, w, d, y, h, t) }

    static func polyShape(_ pts: [P2]) -> PShape { Shapes.poly(pts) }
    static func planShape(_ pts: [P2]) -> PShape { Shapes.plan(pts) }
    static func roundRectShape(_ w: Double, _ h: Double, _ r: Double, _ cx: Double = 0, _ cy: Double = 0) -> PShape { Shapes.roundRect(w, h, r, cx, cy) }
    static func archShape(_ w: Double, _ hRect: Double, _ rise: Double, _ y0: Double = 0, _ segs: Int = 12) -> PShape { Shapes.arch(w, hRect, rise, y0, segs) }
    static func circlePath(_ r: Double, _ cx: Double, _ cy: Double, _ segs: Int = 12) -> PShape { Shapes.circlePath(r, cx, cy, segs) }
    static func extrudeUp(_ s: PShape, _ h: Double, _ b: Extrude.Bevel? = nil, _ curve: Int = 8) -> Geo { Shapes.extrudeUp(s, h, b, curve) }
    static func extrudeSide(_ s: PShape, _ w: Double, _ b: Extrude.Bevel? = nil, _ curve: Int = 8) -> Geo { Shapes.extrudeSide(s, w, b, curve) }
    static func extrudeFront(_ s: PShape, _ d: Double, _ b: Extrude.Bevel? = nil, _ curve: Int = 8) -> Geo { Shapes.extrudeFront(s, d, b, curve) }
    static func frustumBoxGeo(_ w0: Double, _ d0: Double, _ w1: Double, _ d1: Double, _ h: Double, _ dzTop: Double = 0) -> Geo { G.frustumBox(w0, d0, w1, d1, h, dzTop) }
    static func surfaceGeo(_ nu: Int, _ nv: Int, _ fn: (Double, Double) -> V3) -> Geo { G.surface(nu, nv, fn) }
    static func latheGeo(_ prof: [P2], _ segs: Int = 24, _ phiStart: Double = 0, _ phiLength: Double = .pi * 2) -> Geo {
        G.lathe(prof.map { P2(max(0, $0.x), $0.y) }, segs, phiStart, phiLength)
    }
    static func offsetPoly(_ p: [P2], _ d: Double) -> [P2] { G.offsetPoly(p, d) }
    static func rockGeo(_ seed: String, _ size: V3, _ o: G.RockOpts = G.RockOpts()) -> Geo { G.rock(seed, size, o) }
    static func flat(_ g: Geo) -> Geo { g.flat() }

    /// Every builder, by item id.
    static let registry: [String: ItemBuilder] = {
        var r: [String: ItemBuilder] = [:]
        for part in [lounge, dining, kitchen, fire, lighting, shade, pots, decor, structures, play, utility, rocks, vehicles, people, animals] {
            r.merge(part) { a, _ in a }
        }
        return r
    }()
}
