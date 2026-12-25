// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsStructures.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Garden structures: sheds, greenhouse, playhouse, coop, beds, screens, bridge
// (port of src/items/build/structures.ts).

import Foundation

extension ItemLib {
    /// Gable house body: walls w x d x wallH with the ridge along z, roof overhang o. Front gable faces +z.
    static func gableHouse(_ k: Kit, _ Wl: Mat, _ Rf: Mat, _ Tr: Mat, _ w: Double, _ d: Double, _ wallH: Double, _ rise: Double, _ o: Double = 0.1, _ y0: Double = 0) {
        k.blk(Wl, [w, wallH, d], [0, y0, 0])
        k.geo(Wl, extrudeFront(polyShape([[-w / 2, 0], [w / 2, 0], [0, rise]]), d), [0, y0 + wallH, 0])
        for s in [-1.0, 1] {
            k.board(Rf, [s * (w / 2 + o), y0 + wallH - o * (rise / (w / 2)) + 0.02, 0], [0, y0 + wallH + rise + 0.03, 0], d + 2 * o, 0.04, [0, 0, 1])
        }
        k.board(Tr, [0, y0 + wallH + rise + 0.05, -d / 2 - o], [0, y0 + wallH + rise + 0.05, d / 2 + o], 0.08, 0.03, [1, 0, 0])
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.blk(Tr, [0.06, wallH, 0.06], [sx * (w / 2 - 0.02), y0, sz * (d / 2 - 0.02)]) } }
    }

    static func shed(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let Wl = wood(c("walls")), Rf = matte(c("roof")), Tr = wood(c("trim"))
        let w = 2.4, d = 2.4, wallH = 1.95
        gableHouse(k, Wl, Rf, Tr, w, d, wallH, 0.6, 0.12, 0.05)
        k.blk(Tr, [w + 0.04, 0.05, d + 0.04], [0, 0, 0])
        let zf = d / 2
        k.blk(Tr, [1.3, 1.8, 0.03], [0, 0.05, zf + 0.005])
        for s in [-1.0, 1] {
            k.blk(wood(c("door")), [0.58, 1.7, 0.03], [s * 0.3, 0.1, zf + 0.02])
            k.board(Tr, [s * 0.06, 0.15, zf + 0.04], [s * 0.54, 1.75, zf + 0.04], 0.08, 0.02, [0, 0, 1])
            k.board(Tr, [s * 0.06, 1.75, zf + 0.04], [s * 0.54, 0.15, zf + 0.04], 0.08, 0.02, [0, 0, 1])
        }
        k.box(darkGlass(), [0.02, 0.5, 0.7], [w / 2 + 0.01, 1.3, 0])
        k.box(Tr, [0.03, 0.6, 0.08], [w / 2 + 0.02, 1.3, 0.38])
        k.box(Tr, [0.03, 0.6, 0.08], [w / 2 + 0.02, 1.3, -0.38])
        k.box(Tr, [0.04, 0.06, 0.84], [w / 2 + 0.02, 1.02, 0])
    }

    static func greenhouse(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let F = powder(c("frame")), Gl = glass("#d8e8ee", 0.25)
        let w = 1.9, d = 2.5, wallH = 1.6, rise = 0.7
        k.blk(matte("#8f8a82"), [w, 0.15, d], [0, 0, 0])
        let y0 = 0.15
        let hw = w / 2, hd = d / 2
        k.box(Gl, [w - 0.02, wallH, 0.006], [0, y0 + wallH / 2, hd - 0.01])
        k.box(Gl, [w - 0.02, wallH, 0.006], [0, y0 + wallH / 2, -hd + 0.01])
        k.box(Gl, [0.006, wallH, d - 0.02], [hw - 0.01, y0 + wallH / 2, 0])
        k.box(Gl, [0.006, wallH, d - 0.02], [-hw + 0.01, y0 + wallH / 2, 0])
        for sz in [-1.0, 1] { k.geo(Gl, extrudeFront(polyShape([[-hw, 0], [hw, 0], [0, rise]]), 0.006), [0, y0 + wallH, sz * (hd - 0.01)]) }
        for s in [-1.0, 1] { k.board(Gl, [s * hw, y0 + wallH, 0], [0, y0 + wallH + rise, 0], d, 0.006, [0, 0, 1]) }
        let n = 6
        for i in 0..<n {
            let z = lerp(-hd + 0.02, hd - 0.02, Double(i) / Double(n - 1))
            for s in [-1.0, 1] {
                k.box(F, [0.04, wallH, 0.04], [s * (hw - 0.02), y0 + wallH / 2, z])
                k.board(F, [s * hw, y0 + wallH, z], [0, y0 + wallH + rise, z], 0.04, 0.04, [0, 0, 1])
            }
        }
        for s in [-1.0, 1] {
            k.box(F, [0.05, 0.05, d], [s * (hw - 0.02), y0 + wallH, 0])
            k.box(F, [0.04, 0.04, d], [s * (hw - 0.02), y0 + 0.8, 0])
        }
        k.box(F, [0.06, 0.06, d], [0, y0 + wallH + rise, 0])
        for s in [-1.0, 1] { k.box(F, [0.04, 1.85, 0.04], [s * 0.35, y0 + 0.925, hd]) }
        k.box(F, [0.74, 0.04, 0.04], [0, y0 + 1.85, hd])
    }

    static func playhouse(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let Wl = wood(c("walls")), Rf = matte(c("roof")), Tr = wood(c("trim"))
        let w = 1.4, d = 1.2
        gableHouse(k, Wl, Rf, Tr, w, d, 1.2, 0.55, 0.1, 0.05)
        k.blk(Tr, [w + 0.1, 0.05, d + 0.1], [0, 0, 0])
        k.geo(matte("#3a2f28"), extrudeFront(archShape(0.5, 0.6, 0.18), 0.02), [-0.25, 0.05, d / 2 + 0.005])
        k.blk(darkGlass(), [0.36, 0.34, 0.02], [0.3, 0.6, d / 2 + 0.005])
        for s in [-1.0, 1] { k.blk(wood(c("trim")), [0.12, 0.38, 0.025], [0.3 + s * 0.25, 0.58, d / 2 + 0.01]) }
        k.blk(darkGlass(), [0.02, 0.36, 0.42], [w / 2 + 0.005, 0.55, 0])
        k.blk(Tr, [0.5, 0.04, 0.12], [0.3, 0.55, d / 2 + 0.06])
    }

    static func coop(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let W = wood(c("wood")), Rf = matte(c("roof")), Tr = wood(c("trim"))
        let N = netMat("#bfc3c6", 0.35)
        let cx = -0.7
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(Tr, 0.07, 0, 0.5, cx + sx * 0.46, sz * 0.46) } }
        k.group([cx, 0, 0], 0) { gableHouse(k, W, Rf, Tr, 1.0, 1.0, 0.8, 0.4, 0.08, 0.5) }
        k.blk(matte("#2e2620"), [0.28, 0.32, 0.02], [cx + 0.3, 0.55, 0.505])
        k.board(W, [cx + 0.55, 0.55, 0.2], [cx + 1.05, 0.02, 0.2], 0.25, 0.025, [0, 0, 1])
        let x0 = -0.2, x1 = 1.2, rh = 1.2
        for x in [x0, x1] { for z in [-0.5, 0.5] { k.sq(Tr, 0.06, 0, rh, x, z) } }
        for z in [-0.5, 0.5] {
            k.box(Tr, [x1 - x0, 0.05, 0.05], [(x0 + x1) / 2, rh - 0.025, z])
            k.box(N, [x1 - x0, rh, 0.004], [(x0 + x1) / 2, rh / 2, z])
        }
        k.box(Tr, [0.05, 0.05, 1.0], [x1, rh - 0.025, 0])
        k.box(N, [0.004, rh, 1.0], [x1, rh / 2, 0])
        k.box(N, [x1 - x0, 0.004, 1.0], [(x0 + x1) / 2, rh, 0])
    }

    static func dogHouse(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d) = (def.size[0], def.size[1])
        let Wl = wood(c("walls")), Rf = matte(c("roof"))
        let bw = w - 0.16, bd = d - 0.16
        gableHouse(k, Wl, Rf, Wl, bw, bd, 0.55, 0.25, 0.08, 0.02)
        k.blk(Wl, [bw + 0.04, 0.02, bd + 0.04], [0, 0, 0])
        k.geo(matte("#221c18"), extrudeFront(archShape(0.32, 0.25, 0.16), 0.02), [0, 0.06, bd / 2 + 0.005])
    }

    static func raisedBed(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        let t = 0.04
        for i in 0..<2 {
            let y = Double(i) * (h / 2)
            let bh = h / 2 - 0.005
            k.blk(W, [w, bh, t], [0, y, d / 2 - t / 2])
            k.blk(W, [w, bh, t], [0, y, -d / 2 + t / 2])
            k.blk(W, [t, bh, d - 2 * t], [w / 2 - t / 2, y, 0])
            k.blk(W, [t, bh, d - 2 * t], [-w / 2 + t / 2, y, 0])
        }
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(W, 0.07, 0, h, sx * (w / 2 - t - 0.035), sz * (d / 2 - t - 0.035)) } }
        k.blk(soil(), [w - 2 * t, 0.02, d - 2 * t], [0, h - 0.06, 0])
    }

    static func compost(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(W, 0.07, 0, h, sx * (w / 2 - 0.035), sz * (d / 2 - 0.035)) } }
        var y = 0.04
        while y < h - 0.05 {
            for s in [-1.0, 1] {
                k.blk(W, [w - 0.02, 0.09, 0.02], [0, y, s * (d / 2 - 0.01)])
                k.blk(W, [0.02, 0.09, d - 0.04], [s * (w / 2 - 0.01), y, 0])
            }
            y += 0.13
        }
        k.blk(matte("#3a2c20"), [w - 0.1, h * 0.6, d - 0.1], [0, 0, 0])
    }

    static func arborBench(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        let px = w / 2 - 0.12, pz = d / 2 - 0.12
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(W, 0.09, 0, h - 0.24, sx * px, sz * pz) } }
        for sz in [-1.0, 1] { k.blk(W, [w, 0.14, 0.045], [0, h - 0.26, sz * (pz + 0.07)]) }
        for i in 0..<6 { k.blk(W, [0.045, 0.1, d], [lerp(-px, px, Double(i) / 5), h - 0.1, 0]) }
        for sx in [-1.0, 1] {
            k.group([sx * px, 0, 0], PI / 2) { lattice(k, W, -pz + 0.05, pz - 0.05, 1.0, h - 0.4, 0, 0.12) }
        }
        for i in 0..<4 { k.blk(W, [2 * px - 0.09, 0.025, 0.08], [0, 0.43, 0.12 - Double(i) * 0.1]) }
        for sx in [-1.0, 1] { k.blk(W, [0.05, 0.05, 0.42], [sx * (px - 0.07), 0.38, -0.03]) }
        for i in 0..<3 { k.blk(W, [2 * px - 0.09, 0.08, 0.025], [0, 0.55 + Double(i) * 0.13, -pz + 0.06]) }
    }

    static func trellis(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let W = wood(c("wood"))
        for s in [-1.0, 1] { k.sq(W, 0.07, 0, h, s * (w / 2 - 0.035), 0) }
        var y = 0.35
        while y < h - 0.05 { k.box(W, [w - 0.14, 0.02, 0.02], [0, y, 0]); y += 0.15 }
        var x = -w / 2 + 0.17
        while x < w / 2 - 0.12 { k.box(W, [0.02, h - 0.4, 0.02], [x, 0.3 + (h - 0.4) / 2, 0.02]); x += 0.15 }
        k.blk(W, [w, 0.04, 0.1], [0, h - 0.04, 0])
    }

    static func privacy(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        for s in [-1.0, 1] { k.sq(W, 0.1, 0, h - 0.03, s * (w / 2 - 0.05), 0) }
        let n = 10
        let sh = (h - 0.15) / Double(n)
        for i in 0..<n { k.blk(W, [w - 0.2, sh - 0.02, 0.025], [0, 0.1 + Double(i) * sh, 0]) }
        k.blk(W, [w, 0.03, d], [0, h - 0.03, 0])
    }

    static func shower(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood")), S = stainless(c("metal"))
        for i in 0..<8 { k.blk(W, [w, 0.03, d / 8 - 0.012], [0, 0.07, -d / 2 + d / 8 * (Double(i) + 0.5)]) }
        for s in [-1.0, 1] { k.blk(W, [0.06, 0.07, d], [s * (w / 2 - 0.03), 0, 0]) }
        let pz = -d / 2 + 0.1
        k.post(S, 0.03, 0.1, h - 0.15, 0, pz, 14)
        k.tube(S, [[0, h - 0.2, pz], [0, h - 0.05, pz + 0.05], [0, h - 0.04, pz + 0.3]], 0.016, 12, 8)
        k.cyl(S, 0.1, 0.03, [0, h - 0.06, pz + 0.32], 20)
        k.cyl(S, 0.03, 0.06, [0, 1.1, pz + 0.04], 10, [PI / 2, 0, 0])
        k.rod(S, 0.01, [0, 1.1, pz + 0.07], [0.08, 1.1, pz + 0.09], 6)
    }

    static func pottingBench(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        let zb = -d / 2
        for sx in [-1.0, 1] {
            k.sq(W, 0.05, 0, 0.9, sx * (w / 2 - 0.025), d / 2 - 0.025)
            k.sq(W, 0.05, 0, h, sx * (w / 2 - 0.025), zb + 0.025)
        }
        k.blk(W, [w, 0.03, d], [0, 0.9, 0])
        k.blk(W, [w - 0.05, 0.02, d - 0.05], [0, 0.25, 0])
        k.blk(W, [w - 0.05, 0.5 - 0.03, 0.015], [0, 0.93, zb + 0.01])
        k.blk(W, [w, 0.02, 0.2], [0, h - 0.15, zb + 0.1])
        for x in [-0.35, -0.1] { k.lathe(matte("#b5653d"), [[0, 0], [0.05, 0], [0.065, 0.11], [0, 0.11]], [x, 0.93, 0.05], 12) }
    }

    static func firewood(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (1.2, 0.4, 1.2)
        let F = powder(c("frame")), L = wood(c("wood"))
        for s in [-1.0, 1] {
            k.box(F, [0.03, h, 0.03], [s * (w / 2 - 0.015), h / 2, -d / 2 + 0.05])
            k.box(F, [0.03, h, 0.03], [s * (w / 2 - 0.015), h / 2, d / 2 - 0.05])
        }
        for z in [-d / 2 + 0.05, d / 2 - 0.05] { k.box(F, [w, 0.03, 0.03], [0, 0.08, z]) }
        let r = 0.055
        var row = 0
        var y = 0.11 + r
        while y < h - r {
            var x = -w / 2 + 0.04 + r + Double(row % 2) * r
            while x < w / 2 - 0.04 - r {
                k.cyl(L, r, d - 0.02, [x, y, 0], 8, [PI / 2, 0, 0])
                x += 2 * r + 0.004
            }
            row += 1
            y += 2 * r * 0.92
        }
    }

    static func bridge(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let (w, d, h) = (2.4, 1.0, 0.9)
        let W = wood(c("wood"))
        let rise = h - 0.62
        func yAt(_ x: Double) -> Double { 0.08 + rise * (1 - pow(2 * x / w, 2)) }
        let n = 18
        for i in 0..<n {
            let x = lerp(-w / 2 + 0.07, w / 2 - 0.07, Double(i) / Double(n - 1))
            k.box(W, [0.11, 0.03, d - 0.1], [x, yAt(x) + 0.015, 0])
        }
        for s in [-1.0, 1] {
            var pts: [V3] = []
            for i in 0...10 {
                let x = lerp(-w / 2, w / 2, Double(i) / 10)
                pts.append([x, yAt(x) - 0.05, s * (d / 2 - 0.08)])
            }
            for i in 0..<10 { k.board(W, pts[i], pts[i + 1], 0.04, 0.14, [0, 0, 1]) }
            var rail: [V3] = []
            for i in 0...6 {
                let x = lerp(-w / 2 + 0.12, w / 2 - 0.12, Double(i) / 6)
                k.box(W, [0.07, 0.6, 0.07], [x, yAt(x) + 0.3, s * (d / 2 - 0.035)])
                rail.append([x, yAt(x) + 0.58, s * (d / 2 - 0.035)])
            }
            for i in 0..<6 { k.board(W, rail[i], rail[i + 1], 0.07, 0.04, [0, 0, 1]) }
        }
    }

    static let structures: [String: ItemBuilder] = [
        "shed-garden": shed,
        "greenhouse": greenhouse,
        "playhouse": playhouse,
        "chicken-coop": coop,
        "dog-house": dogHouse,
        "raised-bed": raisedBed,
        "compost-bin": compost,
        "arbor-bench": arborBench,
        "trellis": trellis,
        "privacy-screen": privacy,
        "outdoor-shower": shower,
        "potting-bench": pottingBench,
        "firewood-rack": firewood,
        "garden-bridge": bridge,
    ]
}
