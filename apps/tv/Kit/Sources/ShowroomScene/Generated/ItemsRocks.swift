// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsRocks.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Rocks, boulders, stepping stones, stumps and logs (port of src/items/build/rocks.ts). Seeded
// with the same generator as the web app, so each rock has the same shape.

import Foundation

extension ItemLib {
    static func boulder(_ opts: G.RockOpts) -> ItemBuilder {
        { k, c, def in k.geo(stone(c("stone")), rockGeo(def.id, [def.size[0], def.size[1], def.size[2]], opts)) }
    }

    static func rockOpts(detail: Int = 2, cuts: Int = 5, flatTop: Double? = nil) -> G.RockOpts {
        var o = G.RockOpts()
        o.detail = detail
        o.cuts = cuts
        o.flatTop = flatTop
        return o
    }

    static func rockCluster(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let S = stone(c("stone")), S2 = stone(shade(c("stone"), 0.85))
        k.geo(S, rockGeo("cl-a", [1.1, 0.95, 0.9]), [-0.45, 0, -0.2])
        k.geo(S2, rockGeo("cl-b", [0.8, 0.7, 0.55]), [0.42, 0, -0.25])
        k.geo(S, rockGeo("cl-c", [0.5, 0.45, 0.32]), [0.25, 0, 0.4])
        k.geo(S2, rockGeo("cl-d", [0.38, 0.32, 0.22]), [-0.2, 0, 0.5])
    }

    static func outcrop(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let S = stone(c("stone"))
        k.geo(S, rockGeo("oc-a", [1.6, 1.3, 0.8], rockOpts(cuts: 6, flatTop: 0.35)), [-0.4, 0, 0])
        k.geo(S, rockGeo("oc-b", [1.2, 1.1, 0.55], rockOpts(cuts: 6, flatTop: 0.3)), [0.6, 0, 0.2])
        k.geo(stone(shade(c("stone"), 0.9)), rockGeo("oc-c", [0.7, 0.6, 0.35]), [0.3, 0, -0.45])
    }

    static func column(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        var g = G.cylinder(0.5, 0.55, 1, 6, 3)
        let rng = Rng(def.id)
        for i in g.p.indices where g.p[i].y > 0.49 {
            g.p[i].y = 0.5 - rng.range(0, 0.12) - g.p[i].x * 0.15
        }
        var f = g.flat()
        let (lo, hi) = f.bbox()
        f = f.translated(0, -lo.y, 0).scaled(w / (hi.x - lo.x), h / (hi.y - lo.y), d / (hi.z - lo.z))
        k.geo(stone(c("stone")), f)
    }

    static func stonePoly(_ seed: String, _ w: Double, _ d: Double) -> [P2] {
        let rng = Rng(seed)
        let n = 9
        return (0..<n).map { i in
            let a = Double(i) / Double(n) * TAU
            let r = rng.range(0.82, 1.0)
            return [cos(a) * r * w / 2, sin(a) * r * d / 2]
        }
    }

    static func fitXZ(_ pts: [P2], _ w: Double, _ d: Double) -> [P2] {
        let x0 = pts.map(\.x).min()!, x1 = pts.map(\.x).max()!
        let z0 = pts.map(\.y).min()!, z1 = pts.map(\.y).max()!
        return pts.map { [(($0.x - x0) / (x1 - x0) - 0.5) * w, (($0.y - z0) / (z1 - z0) - 0.5) * d] }
    }

    static func steppingStone(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let b = 0.012
        let p = fitXZ(stonePoly(def.id, w, d), w - 2 * b, d - 2 * b)
        k.geo(stone(c("stone")), extrudeUp(polyShape(p), h, bev(b, b, 2)))
    }

    static func steppingPath(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let S = stone(c("stone"))
        for i in 0..<4 {
            let p = fitXZ(stonePoly("sp-\(i)", 0.55, 0.42), 0.53, 0.4)
            k.geo(S, extrudeUp(polyShape(p), 0.05, bev(0.01, 0.01, 2)), [i % 2 == 1 ? 0.06 : -0.06, 0, -0.9 + Double(i) * 0.6], [0, Double(i) * 0.5, 0])
        }
    }

    static func riverPile(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (1.0, 0.9, 0.25)
        let rng = Rng(def.id)
        let mats = [stone(c("stone"), 0.6), stone(shade(c("stone"), 0.8), 0.6), stone(shade(c("stone"), 1.18), 0.6)]
        for i in 0..<26 {
            let a = rng.range(0, TAU)
            let r = rng.float().squareRoot() * 0.85
            let x = cos(a) * r * w / 2.3
            let z = sin(a) * r * d / 2.3
            let s = rng.range(0.07, 0.12)
            let y = (1 - r) * (h - 0.08) + s * 0.4
            let sz = rng.range(0.7, 1)
            let ry = rng.range(0, PI)
            k.sphere(mats[i % 3], s, [x, y, z], 10, [1, 0.6, sz], [0, ry, 0])
        }
        k.recenter = true
    }

    static func cairn(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let w = 0.35
        let rng = Rng(def.id)
        let S = stone(c("stone"), 0.6), S2 = stone(shade(c("stone"), 0.85), 0.6)
        var y = 0.0
        for i in 0..<6 {
            let r = lerp(w / 2, w * 0.18, Double(i) / 5)
            let t = lerp(0.075, 0.05, Double(i) / 5)
            let px = rng.range(-0.015, 0.015)
            let pz = rng.range(-0.015, 0.015)
            let ry = rng.range(0, PI)
            k.sphere(i % 2 == 1 ? S2 : S, 1, [px, y + t, pz], 14, [r, t, r * 0.85], [0, ry, 0])
            y += t * 1.85
        }
    }

    static func stump(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let w = 0.6
        let h = def.size[2]
        let B = wood(c("bark")), Wd = wood(c("wood"))
        let R = w / 2 - 0.08
        k.lathe(B, [[0, 0], [R * 1.25, 0], [R * 1.05, 0.08], [R, 0.2], [R * 0.98, h - 0.01], [R * 0.9, h], [0, h]], [0, 0, 0], 16)
        k.cyl(Wd, R * 0.9, 0.006, [0, h, 0], 16)
        for f in [0.3, 0.55, 0.78] { k.ring(stone(shade(c("wood"), 0.75)), R * 0.9 * f, 0.004, h + 0.003, 0, 0, 16, 3) }
        for i in 0..<5 {
            let a = Double(i) / 5 * TAU + 0.4
            k.rod(B, 0.06, [sin(a) * R * 0.8, 0.1, cos(a) * R * 0.8], [sin(a) * (w / 2 - 0.025), 0.025, cos(a) * (w / 2 - 0.025)], 7, 0.025)
        }
    }

    static func log(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let B = wood(c("bark")), Wd = wood(c("wood"))
        let r = h / 2
        k.cyl(B, r, w - 0.02, [0, r, 0], 14, [0, 0, PI / 2])
        for s in [-1.0, 1] { k.cyl(Wd, r * 0.92, 0.012, [s * (w / 2 - 0.006), r, 0], 14, [0, 0, PI / 2]) }
        k.rod(B, 0.05, [0.3, r + 0.1, 0.05], [0.42, r * 2 - 0.03, 0.14], 7, 0.03)
    }

    static let rocks: [String: ItemBuilder] = [
        "boulder-small": boulder(rockOpts(detail: 2)),
        "boulder-medium": boulder(rockOpts(detail: 2, cuts: 6)),
        "boulder-large": boulder(rockOpts(detail: 3, cuts: 7)),
        "boulder-flat": boulder(rockOpts(detail: 2, cuts: 4, flatTop: 0.3)),
        "boulder-column": column,
        "boulder-cluster": rockCluster,
        "rock-outcrop": outcrop,
        "stepping-stone": steppingStone,
        "stepping-stones-path": steppingPath,
        "river-rock-pile": riverPile,
        "cairn": cairn,
        "stump": stump,
        "log": log,
    ]
}
