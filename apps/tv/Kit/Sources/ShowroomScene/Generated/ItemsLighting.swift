// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsLighting.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Landscape lighting fixtures (port of src/items/build/lighting.ts). Lamp and lens parts use the
// 'glow' material; the catalog's `light` entry tells the scene where to add the real light.

import Foundation

extension ItemLib {
    static func LENS() -> Mat { glow("#f4efe4") }
    static func finish(_ c: ColorFn) -> Mat { metal(c("finish"), 0.5, 0.7) }

    static func pyramid(_ k: Kit, _ m: Mat, _ w: Double, _ h: Double, _ y: Double, _ x: Double = 0, _ z: Double = 0) {
        k.geo(m, frustumBoxGeo(w, w, 0.004, 0.004, h), [x, y, z])
    }

    /// Small box lantern: frosted glow core, corner posts, plates, pyramid roof. Bottom at y0.
    @discardableResult
    static func boxLantern(_ k: Kit, _ F: Mat, _ w: Double, _ h: Double, _ y0: Double, _ x: Double = 0, _ z: Double = 0) -> Double {
        let p = 0.12 * w
        k.blk(F, [w, 0.02, w], [x, y0, z])
        k.blk(LENS(), [w - 0.02, h, w - 0.02], [x, y0 + 0.02, z])
        for sx in [-1.0, 1] {
            for sz in [-1.0, 1] { k.sq(F, p, y0 + 0.02, y0 + 0.02 + h, x + sx * (w / 2 - p / 2), z + sz * (w / 2 - p / 2)) }
        }
        k.blk(F, [w + 0.01, 0.02, w + 0.01], [x, y0 + 0.02 + h, z])
        let ry = y0 + 0.04 + h
        pyramid(k, F, w * 1.3, w * 0.45, ry, x, z)
        return ry + w * 0.45
    }

    static func pathMushroom(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.cone(F, 0.018, 0.03, 0.05, [0, 0.025, 0], 12)
        k.post(F, 0.011, 0.05, 0.45, 0, 0, 10)
        k.cyl(LENS(), 0.032, 0.06, [0, 0.47, 0], 16)
        k.lathe(F, [[0.03, 0.5], [0.11, 0.49], [0.11, 0.497], [0.085, 0.525], [0.04, 0.546], [0, 0.55]], [0, 0, 0], 24)
    }

    static func pathLantern(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.blk(F, [0.06, 0.03, 0.06], [0, 0, 0])
        k.sq(F, 0.032, 0.03, 0.38, 0, 0)
        let top = boxLantern(k, F, 0.11, 0.13, 0.38)
        k.sphere(F, 0.012, [0, top + 0.006, 0], 8)
    }

    static func pathModern(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.blk(F, [0.06, 0.58, 0.06], [0, 0, 0])
        k.blk(F, [0.08, 0.02, 0.08], [0, 0.58, 0])
        k.blk(LENS(), [0.045, 0.05, 0.006], [0, 0.5, 0.031])
    }

    static func pathTier(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.cone(F, 0.018, 0.03, 0.05, [0, 0.025, 0], 12)
        k.post(F, 0.011, 0.05, 0.36, 0, 0, 10)
        k.cyl(LENS(), 0.028, 0.15, [0, 0.43, 0], 14)
        for y in [0.37, 0.42, 0.47] { k.cone(F, 0.04, 0.1, 0.03, [0, y + 0.015, 0], 20, nil, true) }
        k.cone(F, 0.01, 0.1, 0.05, [0, 0.525, 0], 20)
    }

    /// Bullet uplight; returns the lens position.
    @discardableResult
    static func bullet(_ k: Kit, _ F: Mat, _ s: Double, _ tilt: Double, _ oz: Double) -> V3 {
        let K: V3 = [0, 0.065 * s, oz]
        let a: V3 = [0, cos(tilt), sin(tilt)]
        func at(_ t: Double) -> V3 { K + a * (t * s) }
        k.cone(F, 0.016 * s, 0.022 * s, 0.03 * s, [0, 0.015 * s, oz], 10)
        k.rod(F, 0.008 * s, [0, 0.03 * s, oz], K, 6)
        k.sphere(F, 0.017 * s, K, 8)
        k.rod(F, 0.034 * s, at(-0.025), at(0.125), 14)
        k.rod(LENS(), 0.029 * s, at(0.125), at(0.13), 14)
        k.add(F, G.cylinder(0.037 * s, 0.037 * s, 0.05 * s, 14, 1, true).applying(Xf.compose(at(0.15), Xf.fromUnitVectors([0, 1, 0], a), [1, 1, 1])))
        return at(0.13)
    }

    static func spotLight(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) { bullet(k, finish(c), 1, 0.42, -0.025) }
    static func accentLight(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) { bullet(k, finish(c), 0.55, 0.5, -0.014) }

    static func wellLight(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.lathe(F, [[0.062, 0], [0.08, 0], [0.08, 0.018], [0.072, 0.026], [0.062, 0.026], [0.062, 0.012], [0.0, 0.012]], [0, 0, 0], 24)
        k.cyl(LENS(), 0.06, 0.008, [0, 0.018, 0], 20)
        for i in -2...2 { k.box(F, [0.004, 0.006, 0.11 - abs(Double(i)) * 0.015], [Double(i) * 0.022, 0.024, 0]) }
    }

    static func floodLight(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        let oz = 0.0
        k.cone(F, 0.018, 0.026, 0.04, [0, 0.02, oz], 10)
        k.post(F, 0.01, 0.04, 0.11, 0, oz, 8)
        k.box(F, [0.2, 0.012, 0.02], [0, 0.11, oz])
        for s in [-1.0, 1] { k.box(F, [0.012, 0.09, 0.02], [s * 0.094, 0.15, oz]) }
        let tilt = -40 * (PI / 180)
        let H: V3 = [0, 0.18, oz]
        k.rbox(F, [0.17, 0.13, 0.07], 0.01, H, [tilt, 0, 0])
        let n: V3 = [0, sin(-tilt), cos(-tilt)]
        k.box(LENS(), [0.15, 0.11, 0.006], [0, H.y + n.y * 0.036, H.z + n.z * 0.036], [tilt, 0, 0])
    }

    static func floodWall(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        let oy = -0.042
        k.cyl(F, 0.06, 0.03, [0, 0.12 + oy, -0.085], 18, [PI / 2, 0, 0])
        for s in [-1.0, 1] {
            let head: V3 = [s * 0.08, 0.1 + oy, 0.02]
            k.rod(F, 0.012, [0, 0.12 + oy, -0.07], head, 6)
            let q = Xf.quat([-0.55, s * 0.45, 0], order: "YXZ")
            let body = G.cylinder(0.05, 0.04, 0.09, 16).applying(Xf.rotX(PI / 2)).applying(Xf.compose(head, q, [1, 1, 1]))
            k.add(F, body)
            let fwd = q.act(V3(0, 0, 0.046))
            let lens = G.cylinder(0.044, 0.044, 0.006, 16).applying(Xf.rotX(PI / 2)).applying(Xf.compose(head + fwd, q, [1, 1, 1]))
            k.add(LENS(), lens)
        }
    }

    static func wallSconce(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.rblk(F, [0.1, 0.24, 0.02], 0.006, [0, 0, -0.11])
        k.box(F, [0.025, 0.025, 0.11], [0, 0.04, -0.05])
        let top = boxLantern(k, F, 0.15, 0.22, 0.01, 0, 0.015)
        k.sphere(F, 0.012, [0, top + 0.006, 0.015], 8)
    }

    static func wallUpDown(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.rblk(F, [0.08, 0.14, 0.015], 0.004, [0, 0.06, -0.0675])
        k.box(F, [0.03, 0.03, 0.04], [0, 0.13, -0.04])
        k.post(F, 0.045, 0.004, 0.256, 0, 0.03, 20)
        k.cyl(LENS(), 0.036, 0.004, [0, 0.002, 0.03], 16)
        k.cyl(LENS(), 0.036, 0.004, [0, 0.258, 0.03], 16)
    }

    static func wallCap(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.rblk(F, [0.18, 0.03, 0.08], 0.006, [0, 0.008, 0])
        k.blk(LENS(), [0.15, 0.008, 0.02], [0, 0, 0.022])
    }

    static func postLantern(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.rblk(F, [0.26, 0.08, 0.26], 0.01, [0, 0, 0])
        k.geo(F, frustumBoxGeo(0.2, 0.2, 0.12, 0.12, 0.25), [0, 0.08, 0])
        k.post(F, 0.045, 0.33, 2.15, 0, 0, 16)
        k.ring(F, 0.05, 0.012, 0.6, 0, 0, 16, 6)
        k.cone(F, 0.08, 0.05, 0.06, [0, 2.17, 0], 16)
        let top = boxLantern(k, F, 0.24, 0.32, 2.2)
        k.sphere(F, 0.022, [0, top + 0.012, 0], 10)
    }

    static func lampPostDouble(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        let hx = def.size[0] / 2 - 0.12
        k.rblk(F, [0.26, 0.08, 0.26], 0.01, [0, 0, 0])
        k.geo(F, frustumBoxGeo(0.2, 0.2, 0.12, 0.12, 0.25), [0, 0.08, 0])
        k.post(F, 0.045, 0.33, 2.38, 0, 0, 16)
        k.sphere(F, 0.03, [0, 2.4, 0], 10)
        for s in [-1.0, 1] {
            k.tube(F, [[0, 2.22, 0], [s * hx * 0.5, 2.3, 0], [s * hx, 2.28, 0], [s * hx, 2.24, 0]], 0.014, 16, 6)
            k.rod(F, 0.006, [s * hx, 2.24, 0], [s * hx, 2.17, 0], 4)
            k.cone(F, 0.03, 0.1, 0.05, [s * hx, 2.145, 0], 12)
            k.cyl(LENS(), 0.08, 0.2, [s * hx, 2.02, 0], 12)
            k.cone(F, 0.08, 0.04, 0.05, [s * hx, 1.895, 0], 12)
        }
    }

    static func bollard(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.cyl(F, 0.08, 0.02, [0, 0.01, 0], 20)
        k.post(F, 0.07, 0.02, 0.66, 0, 0, 20)
        k.cyl(LENS(), 0.062, 0.08, [0, 0.7, 0], 20)
        for y in [0.68, 0.72] { k.ring(F, 0.066, 0.006, y, 0, 0, 20, 4) }
        k.cyl(F, 0.08, 0.06, [0, 0.77, 0], 20)
    }

    static func stepLight(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.blk(F, [0.1, 0.05, 0.032], [0, 0.01, -0.004])
        k.rblk(F, [0.12, 0.07, 0.008], 0.003, [0, 0, 0.016])
        k.blk(LENS(), [0.09, 0.026, 0.004], [0, 0.01, 0.02])
        for i in 0..<3 { k.box(F, [0.092, 0.004, 0.006], [0, 0.017 + Double(i) * 0.008, 0.021]) }
    }

    static func pendant(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.cone(F, 0.09, 0.03, 0.04, [0, 0.02, 0], 6)
        k.cone(LENS(), 0.11, 0.09, 0.3, [0, 0.19, 0], 6)
        for i in 0..<6 {
            let a = Double(i) / 6 * TAU
            k.rod(F, 0.006, [sin(a) * 0.09, 0.04, cos(a) * 0.09], [sin(a) * 0.11, 0.34, cos(a) * 0.11], 4)
        }
        k.cone(F, 0.03, 0.14, 0.1, [0, 0.39, 0], 6)
        k.torus(F, 0.022, 0.006, [0, 0.465, 0], [0, 0, 0], 6, 12)
        for i in 0..<7 { k.torus(F, 0.016, 0.004, [0, 0.505 + Double(i) * 0.05, 0], [0, i % 2 == 1 ? PI / 2 : 0, 0], 4, 10) }
        k.cyl(F, 0.06, 0.03, [0, 0.885, 0], 16)
    }

    static func shepherdLantern(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        let x0 = -0.195, lx = 0.135
        k.tube(F, [[x0, 0, 0], [x0, 1.25, 0], [x0 + 0.04, 1.42, 0], [x0 + 0.17, 1.48, 0], [x0 + 0.3, 1.42, 0], [lx, 1.36, 0]], 0.011, 32, 6)
        k.rod(F, 0.004, [lx, 1.36, 0], [lx, 1.24, 0], 4)
        k.torus(F, 0.02, 0.005, [lx, 1.23, 0], [0, 0, 0], 6, 10)
        boxLantern(k, F, 0.13, 0.17, 0.99, lx, 0)
    }

    static func stringPole(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = powder(c("finish"))
        let H = def.size[2]
        let hx = def.size[0] / 2 - 0.03
        k.cyl(F, 0.1, 0.025, [0, 0.0125, 0], 20)
        k.post(F, 0.03, 0.02, H - 0.05, 0, 0, 12)
        k.torus(F, 0.03, 0.008, [0, H - 0.03, 0], [0, 0, 0], 6, 12)
        let wire = metal("#111111", 0.6, 0.2)
        for s in [-1.0, 1] {
            var pts: [V3] = []
            for i in 0...8 {
                let t = Double(i) / 8
                pts.append([s * t * hx, H - 0.08 - sin(t * PI * 0.75) * 0.22, 0])
            }
            k.tube(wire, pts, 0.004, 24, 4)
            for t in [0.3, 0.6, 0.9] {
                let x = s * t * hx
                let y = H - 0.08 - sin(t * PI * 0.75) * 0.22
                k.cyl(wire, 0.012, 0.03, [x, y - 0.02, 0], 8)
                k.sphere(LENS(), 0.026, [x, y - 0.06, 0], 10, [1, 1.25, 1])
            }
        }
    }

    static func postCap(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = finish(c)
        k.rblk(F, [0.15, 0.03, 0.15], 0.006, [0, 0, 0])
        k.blk(LENS(), [0.1, 0.05, 0.1], [0, 0.03, 0])
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(F, 0.014, 0.03, 0.08, sx * 0.05, sz * 0.05) } }
        pyramid(k, F, 0.16, 0.04, 0.08)
        k.sphere(F, 0.01, [0, 0.122, 0], 8)
    }

    static func solarStake(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = powder(c("finish"))
        k.cone(F, 0.006, 0.01, 0.3, [0, 0.15, 0], 8)
        k.cyl(F, 0.02, 0.012, [0, 0.306, 0], 12)
        k.cyl(LENS(), 0.034, 0.06, [0, 0.342, 0], 16)
        k.cyl(F, 0.046, 0.02, [0, 0.382, 0], 16)
        k.blk(Mat(color: "#1d2b4a", rough: 0.2, metal: 0.3, kind: "solar"), [0.06, 0.006, 0.06], [0, 0.392, 0])
    }

    static let lighting: [String: ItemBuilder] = [
        "path-light": pathMushroom,
        "path-light-lantern": pathLantern,
        "path-light-modern": pathModern,
        "path-light-tier": pathTier,
        "spot-light": spotLight,
        "accent-light": accentLight,
        "well-light": wellLight,
        "flood-light": floodLight,
        "flood-light-wall": floodWall,
        "wall-sconce": wallSconce,
        "wall-light-updown": wallUpDown,
        "wall-cap-light": wallCap,
        "post-lantern": postLantern,
        "lamp-post-double": lampPostDouble,
        "bollard-light": bollard,
        "step-light": stepLight,
        "pendant-lantern": pendant,
        "shepherd-hook-lantern": shepherdLantern,
        "string-light-pole": stringPole,
        "post-cap-light": postCap,
        "solar-stake-light": solarStake,
    ]
}
