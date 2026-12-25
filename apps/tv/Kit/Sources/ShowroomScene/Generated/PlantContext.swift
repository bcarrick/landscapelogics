// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantContext.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Per-build context: seeded RNG, seasonal appearance, geometry buckets and the shared foliage
// helpers (port of src/plants/gen/context.ts).

import Foundation
import GroundworkCore
import simd

/// Ellipsoid used for canopy shading, normals and bounds.
struct Env {
    var c: V3
    var r: V3
}

func envDist(_ e: Env, _ p: V3) -> Double { simd_length((p - e.c) / e.r) }
func envNormal(_ e: Env, _ p: V3) -> V3 {
    let n = (p - e.c) / (e.r * e.r)
    return lenSq(n) < 1e-10 ? UP : simd_normalize(n)
}
/// Approximate ellipsoid surface area (Knud Thomsen).
func envArea(_ e: Env) -> Double {
    let p = 1.6075, a = e.r.x, b = e.r.y, c = e.r.z
    return 4 * .pi * pow((pow(a * b, p) + pow(a * c, p) + pow(b * c, p)) / 3, 1 / p)
}
private func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = clamp((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
}

struct ShellPt {
    var p: V3
    var n: V3
}

struct Clump {
    var c: V3
    var r: Double
}

// MARK: - Atlas layouts

struct AtlasLayout {
    var cols: Int
    var rows: Int
}

let ATLAS_SIZE = 512.0

func leafLayout(_ k: LeafKind) -> AtlasLayout {
    switch k {
    case .grass: AtlasLayout(cols: 4, rows: 1)
    case .palmFeather, .fern, .banana: AtlasLayout(cols: 2, rows: 1)
    case .palmFan: AtlasLayout(cols: 1, rows: 2)
    default: AtlasLayout(cols: 2, rows: 2)
    }
}
func flowerLayout(_ k: FlowerKind) -> AtlasLayout {
    k == .spike || k == .plume ? AtlasLayout(cols: 4, rows: 1) : AtlasLayout(cols: 2, rows: 2)
}
/// UV rect (u0, vTop, u1, vBottom) of an atlas cell; v = 0 is the image's top row.
func cellRect(_ l: AtlasLayout, _ cell: Int) -> UVRect {
    let c = cell % l.cols, r = (cell / l.cols) % l.rows
    let e = 0.5 / ATLAS_SIZE
    return (Double(c) / Double(l.cols) + e, Double(r) / Double(l.rows) + e, Double(c + 1) / Double(l.cols) - e, Double(r + 1) / Double(l.rows) - e)
}

// MARK: - Context

private let SEASON_MONTHS: [String: [Int]] = ["spring": [3, 4, 5], "summer": [6, 7, 8], "fall": [9, 10, 11], "winter": [12, 1, 2]]
private let HERBACEOUS: Set<String> = ["perennial", "annual", "fern", "tropical", "groundcover"]
private let WOODY_FLOWERING: Set<String> = ["ornamental-tree", "shade-tree", "fruit-tree", "flowering-shrub", "shrub", "vine", "evergreen-tree"]
private let MIX_PALETTE = ["#f6f2f4", "#d8304a", "#8a4ab8", "#f2a0c0", "#f0a020", "#e86a3a"]

final class Bucket {
    let key: String
    let name: String
    let b = MeshBuilder()
    init(key: String, name: String) { self.key = key; self.name = name }
}

@MainActor
final class PlantCtx {
    let def: PlantDef
    let tr: Traits
    let rng: Rng
    let seed: UInt32
    let hi: Bool
    /// 1 at high quality, 0.5 at low.
    let q: Double
    let H: Double, S: Double, R: Double
    let season: String
    /// Current foliage color, or nil when leafless (deciduous winter).
    var leaf: RGB? = nil
    var leaf2: RGB? = nil
    var leafDensity = 1.0
    var bloom = false
    var flowerBase = RGB(1, 1, 1)
    var fruit: RGB? = nil
    var dormant = false
    var sizeScale = 1.0
    var plumes = false
    let bark: RGB
    private(set) var buckets: [Bucket] = []

    init(def: PlantDef, seed: UInt32, season: String, hi: Bool) {
        self.def = def
        self.tr = plantTraits(def)
        self.seed = seed
        self.rng = Rng(seed ^ plantHash(def.id))
        self.hi = hi
        self.q = hi ? 1 : 0.5
        self.season = SEASON_MONTHS[season] != nil ? season : "summer"
        H = max(0.02, def.height)
        S = max(0.02, def.spread)
        R = S / 2
        bark = rgb(def.bark ?? "#6b5a4a")
        computeSeason()
    }

    private func computeSeason() {
        let d = def, s = season
        let months = SEASON_MONTHS[s]!
        let fol = rgb(d.foliage)
        let fall = d.fall.map(rgb) ?? mix(fol, rgb("#c8a040"), 0.6)
        leaf2 = d.foliage2.map(rgb)
        bloom = d.flower != nil && (d.bloom ?? []).contains { months.contains($0) }
        if let f = d.flower { flowerBase = rgb(f) }
        let isGrass = d.category == "grass"
        let herb = HERBACEOUS.contains(d.category) && !d.evergreen && d.form != "spreading-tree"
        leaf = fol
        if d.evergreen {
            // unchanged foliage
        } else if isGrass {
            if s == "spring" { sizeScale = 0.4; leaf = mix(fol, rgb("#9ccc58"), 0.2) }
            else if s == "fall" { leaf = mix(fol, fall, 0.75) }
            else if s == "winter" { leaf = mix(fall, rgb("#c8b48a"), 0.65); leaf2 = nil }
        } else if herb {
            if s == "spring" {
                leaf = mix(fol, rgb("#a8d060"), 0.15)
                if !bloom, let b = d.bloom, b.allSatisfy({ $0 >= 6 }) { sizeScale = 0.7 }
            } else if s == "fall" { leaf = mix(fol, fall, 0.45) }
            else if s == "winter" && !bloom {
                dormant = true
                leaf = rgb("#8a7a58")
                leaf2 = nil
                sizeScale = 0.3
            }
        } else {
            if s == "spring" {
                leaf = mix(fol, rgb("#a8d060"), 0.22)
                let early = bloom && WOODY_FLOWERING.contains(d.category) && (d.bloom ?? []).allSatisfy { $0 >= 2 && $0 <= 4 }
                if early { leafDensity = 0.35 }
            } else if s == "fall" {
                leaf = fall
                leaf2 = nil
            } else if s == "winter" {
                leaf2 = nil
                if tr.marcescent { leaf = rgb("#8a6a42"); leafDensity = 0.14 } else { leaf = nil }
            }
        }
        if dormant { bloom = false }
        if isGrass, d.flower != nil, let b = d.bloom, !b.isEmpty {
            let last = b.map { $0 < 3 ? $0 + 12 : $0 }.max()!
            plumes = bloom || ((s == "fall" || s == "winter") && last >= 8 && !d.evergreen)
        }
        if let f = tr.fruit, tr.fruitSeasons.contains(s), !dormant { fruit = rgb(f) }
    }

    func bucket(_ key: String, _ name: String) -> MeshBuilder {
        if let e = buckets.first(where: { $0.key == key }) { return e.b }
        let e = Bucket(key: key, name: name)
        buckets.append(e)
        return e.b
    }

    var leafKey: String { "leaf:" + tr.leaf.rawValue }
    var flowerKey: String { "flower:" + tr.flower.rawValue }
    func barkKey(_ kind: BarkKind? = nil) -> String { "bark:" + (kind ?? tr.bark).rawValue }

    func leafCellRect(_ cell: Int? = nil) -> UVRect {
        let l = leafLayout(tr.leaf)
        let c = cell ?? (tr.leafCells.map { rng.pick($0) } ?? rng.int(0, l.cols * l.rows - 1))
        return cellRect(l, c)
    }
    func flowerCellRect() -> UVRect {
        let l = flowerLayout(tr.flower)
        return cellRect(l, tr.flowerCells.map { rng.pick($0) } ?? rng.int(0, l.cols * l.rows - 1))
    }

    /// Leaf tint for one card: base color with variation and an occasional secondary color.
    func leafTint() -> RGB {
        let base = leaf ?? rgb("#7a6a50")
        var c = base
        if let l2 = leaf2, rng.chance(0.28) { c = mix(base, l2, rng.range(0.6, 1)) }
        let k = rng.range(0.86, 1.12)
        let warm = rng.range(-0.05, 0.05)
        return RGB(c.x * k * (1 + warm), c.y * k, c.z * k * (1 - warm))
    }
    func flowerTint() -> RGB {
        var c = flowerBase
        if tr.colorMix && rng.chance(0.6) { c = rgb(rng.pick(MIX_PALETTE)) }
        return mul(c, rng.range(0.9, 1.06))
    }

    /// One leaf (or flower) card, optionally crossed, shaded by the canopy envelope.
    func foliageCard(_ b: MeshBuilder, _ p: V3, _ facing: V3, _ upHint: V3, _ w: Double, _ h: Double, _ env: Env, _ cross: Bool,
                     _ rect: UVRect, _ tint: RGB, _ aoStrength: Double = 1) {
        let f = nrmz(facing)
        var u = upHint - f * simd_dot(upHint, f)
        if lenSq(u) < 1e-6 { u = abs(f.y) < 0.9 ? V3(0, 1, 0) - f * f.y : V3(1, 0, 0) }
        u = nrmz(u)
        let r = nrmz(simd_cross(u, f))
        let col: (V3, Int) -> RGB = { pt, _ in
            let d = envDist(env, pt)
            let rel = (pt.y - env.c.y) / env.r.y
            let ao = 0.5 + 0.55 * smooth(0.2, 1.0, d) + 0.1 * clamp(rel, -1, 1)
            let k = 1 - aoStrength + aoStrength * clamp(ao, 0.42, 1.12)
            return mul(tint, k)
        }
        let nrm: (V3) -> V3 = { pt in nrmz(envNormal(env, pt) * 0.8 + V3(0, 0.25, 0) + f * 0.12) }
        card(b, p, r * (w / 2), u * (h / 2), rect, col, nrm)
        if cross { card(b, p, f * (w / 2), u * (h / 2), rect, col, nrm) }
    }

    struct FillOpts {
        var cross = true
        var cover = 2.4
        var minY = 0.02
        var aspect = 1.0
        var upBias = 0.6
        var maxW: Double? = nil
    }

    /// Fills clumps with leaf cards. Returns sample points on the outer shell (for flowers and fruit).
    @discardableResult
    func fillClumps(_ clumps: [Clump], _ env: Env, _ N: Int, _ o: FillOpts = FillOpts()) -> [ShellPt] {
        let b = bucket(leafKey, "foliage")
        var shell: [ShellPt] = []
        if clumps.isEmpty || N <= 0 { return shell }
        let w0 = (o.cover * envArea(env) / Double(max(1, N))).squareRoot() * tr.leafScale.squareRoot()
        let w = o.maxW.map { min($0, w0) } ?? w0
        let weights = clumps.map { $0.r * $0.r * $0.r }
        let tw = weights.reduce(0, +)
        for ci in clumps.indices {
            let cl = clumps[ci]
            let n = max(1, Int((Double(N) * weights[ci] / tw).rounded()))
            for _ in 0..<n {
                let dir = nrmz(V3(rng.normal(), rng.normal(), rng.normal()))
                let rr = cl.r * (0.35 + 0.65 * rng.float().squareRoot())
                var p = cl.c + dir * rr
                let d = envDist(env, p)
                if d > 1.08 { p = (p - env.c) * (1.08 / d) + env.c }
                if p.y < o.minY + w * 0.3 { p.y = o.minY + w * 0.3 * rng.range(0.8, 1.2) }
                let out = nrmz(p - cl.c) * 0.6 + envNormal(env, p) * 0.5
                let facing = nrmz(out + V3(rng.normal(), rng.normal(), rng.normal()) * 0.45)
                let up = out + V3(0, o.upBias, 0)
                let s = rng.range(0.8, 1.15)
                foliageCard(b, p, facing, up, w * s, w * s * o.aspect, env, o.cross, leafCellRect(), leafTint())
                if envDist(env, p) > 0.78 { shell.append(ShellPt(p: p, n: envNormal(env, p))) }
            }
        }
        return shell
    }

    struct FlowerOpts {
        var cross: Bool? = nil
        var aspect: Double? = nil
        var up: V3? = nil
        var push = 0.25
    }

    /// Flower cards at shell points.
    func addFlowers(_ pts: [ShellPt], _ count: Int, _ size: Double, _ env: Env, _ o: FlowerOpts = FlowerOpts()) {
        if !bloom || pts.isEmpty || count <= 0 { return }
        let b = bucket(flowerKey, "flowers")
        let aspect = o.aspect ?? (tr.flower == .spike || tr.flower == .plume ? 3 : 1)
        for _ in 0..<count {
            let s = pts[rng.int(0, pts.count - 1)]
            var p = s.p + s.n * (size * o.push) + V3(rng.normal(), rng.normal(), rng.normal()) * (size * 0.15)
            let sz = size * rng.range(0.8, 1.2)
            var facing: V3, up: V3
            if tr.hanging {
                facing = nrmz(V3(s.n.x, 0, s.n.z))
                up = V3(0, -1, 0)
                p.y -= sz * aspect * 0.5
            } else if aspect > 1.5 {
                facing = nrmz(V3(s.n.x + rng.normal() * 0.3, 0, s.n.z + rng.normal() * 0.3))
                up = (o.up ?? V3(0, 1, 0)) + s.n * 0.25
                p.y += sz * aspect * 0.3
            } else {
                let jx = rng.normal(), jy = rng.normal(), jz = rng.normal()
                facing = nrmz(s.n + V3(jx, jy + 0.4, jz) * 0.35)
                up = V3(0, 1, 0) + s.n
            }
            foliageCard(b, p, facing, up, sz, sz * aspect, env, o.cross ?? (aspect > 1.5), flowerCellRect(), flowerTint(), 0.35)
        }
    }

    /// Fruit or berries as small solid blobs at shell points.
    func addFruit(_ pts: [ShellPt], _ count0: Int) {
        guard let fruit, !pts.isEmpty, count0 > 0 else { return }
        let b = bucket("solid", "fruit")
        let r = max(0.018, tr.fruitSize * 0.6)
        let segs = hi ? 5 : 4
        let count = min(count0, hi ? 24 : 12)
        for _ in 0..<count {
            let s = pts[rng.int(0, pts.count - 1)]
            var p = s.p + s.n * (r * 0.5)
            p.y -= r * 0.8
            blob(b, p, V3(r, r * 1.08, r), mul(fruit, rng.range(0.85, 1.1)), segs, segs == 5 ? 3 : 2)
        }
    }
}
