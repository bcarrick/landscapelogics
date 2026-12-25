// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsDecor.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Garden decor: birdbaths, sculpture, signage, small accessories (port of src/items/build/decor.ts).

import Foundation

extension ItemLib {
    static func birdbath(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let S = stone(c("stone"), 0.85)
        let R = w / 2
        k.lathe(S, [[0, 0], [0.17, 0], [0.17, 0.05], [0.1, 0.1], [0.07, 0.2], [0.065, h - 0.2], [0.12, h - 0.13], [R * 0.75, h - 0.07], [R, h - 0.03], [R, h], [R - 0.03, h], [R - 0.05, h - 0.04], [0, h - 0.06]], [0, 0, 0], 28)
        k.cyl(water(), R - 0.045, 0.006, [0, h - 0.035, 0], 24)
    }

    static func statueAbstract(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let w = 0.45, h = 1.5
        let S = stone(c("stone"), 0.6), P = stone(c("plinth"), 0.9)
        k.rblk(P, [w * 0.85, 0.3, w * 0.85], 0.01, [0, 0, 0])
        let n = 8
        let sh = (h - 0.3) / Double(n)
        for i in 0..<n {
            let fi = Double(i)
            let s = 1 - abs(fi - Double(n) * 0.55) / Double(n)
            k.rbox(S, [w * 0.95 * (0.6 + 0.4 * s), sh * 0.9, w * 0.3], 0.03, [sin(fi * 0.7) * 0.03, 0.3 + sh * (fi + 0.5), 0], [0, fi * 0.32, 0], 2)
        }
    }

    static func sculptureRing(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d) = (def.size[0], def.size[1])
        let Mt = metal(c("metal"), 0.25, 0.9)
        let R = w / 2 - 0.05
        k.rblk(stone(c("base"), 0.85), [0.6, 0.1, d], 0.01, [0, 0, 0])
        k.torus(Mt, R, 0.05, [0, 0.1 + R + 0.02, 0], [0, 0, 0], 12, 40)
    }

    static func sundial(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let S = stone(c("stone"), 0.85), B = metal(c("dial"), 0.45, 0.8)
        k.lathe(S, [[0, 0], [0.2, 0], [0.2, 0.06], [0.13, 0.1], [0.1, 0.18], [0.09, 0.7], [0.14, 0.78], [0.16, 0.83], [0, 0.83]], [0, 0, 0], 24)
        k.cyl(B, 0.17, 0.02, [0, 0.84, 0], 32)
        for i in 0..<12 {
            let a = Double(i) / 12 * TAU
            k.box(B, [0.008, 0.006, 0.03], [sin(a) * 0.14, 0.853, cos(a) * 0.14], [0, a, 0])
        }
        k.geo(B, extrudeSide(polyShape([[0.12, 0], [-0.12, 0], [0.1, 0.1]]), 0.008), [0, 0.85, 0])
    }

    static func obelisk(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let F = powder(c("frame"))
        let b = w / 2 - 0.015
        let top = h - 0.12
        func at(_ y: Double) -> Double { lerp(b, 0.03, y / top) }
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.rod(F, 0.012, [sx * b, 0, sz * b], [sx * 0.03, top, sz * 0.03], 6) } }
        var y = 0.25
        while y < top - 0.1 {
            let r = at(y)
            for s in [-1.0, 1] {
                k.rod(F, 0.007, [-r, y, s * r], [r, y, s * r], 4)
                k.rod(F, 0.007, [s * r, y, -r], [s * r, y, r], 4)
            }
            y += 0.3
        }
        k.post(F, 0.012, top - 0.02, top + 0.05, 0, 0, 6)
        k.sphere(F, 0.05, [0, h - 0.05, 0], 10)
    }

    static func armillary(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let S = stone(c("stone"), 0.85), Mt = metal(c("metal"), 0.5, 0.7)
        k.lathe(S, [[0, 0], [0.22, 0], [0.22, 0.06], [0.14, 0.1], [0.1, 0.2], [0.09, 0.6], [0.15, 0.66], [0.15, 0.7], [0, 0.7]], [0, 0, 0], 24)
        let cy = 1.0
        k.post(Mt, 0.015, 0.7, cy - 0.28, 0, 0, 8)
        k.torus(Mt, 0.28, 0.012, [0, cy, 0], [0, 0, 0], 6, 36)
        k.torus(Mt, 0.27, 0.01, [0, cy, 0], [PI / 2, 0, 0.4], 6, 36)
        k.torus(Mt, 0.27, 0.01, [0, cy, 0], [PI / 2 + 0.41, 0, 0], 6, 36)
        k.torus(Mt, 0.27, 0.01, [0, cy, 0], [0, PI / 2, 0], 6, 36)
        let a = 0.7
        k.rod(Mt, 0.008, [0, cy - cos(a) * 0.3, -sin(a) * 0.3], [0, cy + cos(a) * 0.3, sin(a) * 0.3], 6)
    }

    static func gazingBall(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let h = def.size[2]
        let S = stone(c("stand"), 0.85)
        let r = 0.13
        let top = h - 2 * r + 0.02
        k.lathe(S, [[0, 0], [0.15, 0], [0.15, 0.04], [0.09, 0.08], [0.06, 0.2], [0.05, top - 0.12], [0.09, top - 0.04], [0.08, top], [0, top]], [0, 0, 0], 24)
        k.sphere(metal(c("ball"), 0.08, 0.9), r, [0, h - r, 0], 24)
    }

    static func windChime(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let F = powder("#2b2b2b"), Mt = metal(c("chime"), 0.3, 0.9)
        let hx = 0.15
        k.tube(F, [[-0.2, 0, 0], [-0.2, 1.4, 0], [-0.15, 1.55, 0], [0, 1.6, 0], [0.12, 1.55, 0], [hx, 1.48, 0]], 0.01, 24, 6)
        k.rod(F, 0.003, [hx, 1.48, 0], [hx, 1.35, 0], 4)
        k.cyl(wood(c("wood")), 0.06, 0.02, [hx, 1.34, 0], 16)
        for i in 0..<5 {
            let a = Double(i) / 5 * TAU
            let L = 0.3 + Double(i) * 0.06
            let x = hx + sin(a) * 0.045, z = cos(a) * 0.045
            k.rod(F, 0.002, [x, 1.33, z], [x, 1.28, z], 3)
            k.post(Mt, 0.009, 1.28 - L, 1.28, x, z, 8)
        }
        k.cyl(wood(c("wood")), 0.025, 0.008, [hx, 1.05, 0], 12)
        k.box(wood(c("wood")), [0.05, 0.12, 0.004], [hx, 0.85, 0])
    }

    static func gnome(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let H = canvas(c("hat"))
        var Co = fabric(c("coat"))
        Co.kind = "resin"
        let W = matte("#efece6")
        k.sphere(rubber("#3a2a20"), 0.035, [-0.035, 0.02, 0.02], 10, [1, 0.6, 1.4])
        k.sphere(rubber("#3a2a20"), 0.035, [0.035, 0.02, 0.02], 10, [1, 0.6, 1.4])
        k.cone(Co, 0.055, 0.085, 0.18, [0, 0.12, 0], 14)
        k.cyl(matte("#2b2b2b"), 0.067, 0.02, [0, 0.16, 0], 14)
        k.sphere(skin("#e8b996"), 0.05, [0, 0.25, 0.005], 12)
        k.cone(W, 0.045, 0.012, 0.09, [0, 0.2, 0.035], 10, [0.35, 0, 0])
        k.sphere(skin("#e0907a"), 0.014, [0, 0.25, 0.05], 8)
        k.cone(H, 0.003, 0.055, 0.15, [0, 0.33, -0.01], 14, [-0.15, 0, 0])
    }

    static func flagPole(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let (w, h) = (def.size[0], def.size[2])
        let P = metal(c("pole"), 0.3, 0.85), Fl = canvas(c("flag"))
        k.cone(P, 0.03, 0.05, h - 0.06, [0, (h - 0.06) / 2, 0], 12)
        k.sphere(metal("#c9a54a", 0.3, 0.9), 0.04, [0, h - 0.04, 0], 10)
        let fw = w - 0.1
        k.geo(Fl, surfaceGeo(16, 6) { u, v in [0.04 + u * fw, h - 0.15 - v * fw * 0.6 - u * 0.12, sin(u * PI * 2.2) * 0.07 * u] })
    }

    static func decorPanel(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (1.0, 0.3, 1.8)
        let Mt = metal(c("metal"), 0.8, 0.4)
        let pw = w - 0.1, ph = h - 0.15
        let sh = polyShape([[-pw / 2, 0], [pw / 2, 0], [pw / 2, ph], [-pw / 2, ph]])
        for i in 0..<6 {
            for j in 0..<11 {
                let fi = Double(i), fj = Double(j)
                let x = -pw / 2 + 0.09 + fi * ((pw - 0.18) / 5) + Double(j % 2) * 0.04
                let y = 0.09 + fj * ((ph - 0.18) / 10)
                let r = 0.018 + 0.022 * (0.5 + 0.5 * sin(fi * 1.3 + fj * 0.7))
                if x + r < pw / 2 - 0.03 { sh.holes.append(circlePath(r, x, y, 10)) }
            }
        }
        k.geo(Mt, extrudeFront(sh, 0.008), [0, 0.12, 0])
        for sx in [-1.0, 1] {
            k.blk(Mt, [0.05, 0.03, d], [sx * (w / 2 - 0.08), 0, 0])
            k.blk(Mt, [0.04, 0.16, 0.03], [sx * (pw / 2 - 0.02), 0.02, 0])
        }
    }

    /// Clips the line y = x * s + b to a rectangle; returns the end points.
    static func clipDiag(_ s: Double, _ b: Double, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double) -> (P2, P2)? {
        var pts: [P2] = []
        for x in [x0, x1] {
            let y = s * x + b
            if y >= y0 - 1e-9 && y <= y1 + 1e-9 { pts.append([x, y]) }
        }
        for y in [y0, y1] {
            let x = (y - b) / s
            if x > x0 + 1e-9 && x < x1 - 1e-9 { pts.append([x, y]) }
        }
        return pts.count >= 2 ? (pts[0], pts[1]) : nil
    }

    static func lattice(_ k: Kit, _ m: Mat, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, _ z: Double, _ step: Double = 0.12) {
        for s in [1.0, -1] {
            let span = (x1 - x0) + (y1 - y0)
            var t = -span
            while t <= span {
                defer { t += step }
                guard let (a, b) = clipDiag(s, t, x0, x1, y0, y1) else { continue }
                if hypot(b.x - a.x, b.y - a.y) < 0.03 { continue }
                k.board(m, [a.x, a.y, z + s * 0.006], [b.x, b.y, z + s * 0.006], 0.03, 0.01, [0, 0, 1])
            }
        }
    }

    static func latticeScreen(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        let f = 0.06
        k.blk(W, [f, h, f], [-w / 2 + f / 2, 0, 0])
        k.blk(W, [f, h, f], [w / 2 - f / 2, 0, 0])
        k.blk(W, [w, f, f], [0, h - f, 0])
        k.blk(W, [w, f, f], [0, 0.08, 0])
        for sx in [-1.0, 1] { k.blk(W, [0.07, 0.05, d], [sx * (w / 2 - 0.035), 0, 0]) }
        lattice(k, W, -w / 2 + f, w / 2 - f, 0.08 + f, h - f, 0, 0.14)
    }

    static func rug(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        k.slab(fabric(c("border")), w, d, h - 0.002, 0.02, [0, 0, 0], 0, 0.002)
        k.slab(fabric(c("field")), w - 0.24, d - 0.24, h, 0.01, [0, 0, 0], 0, 0.002)
        k.slab(fabric(c("border")), w - 0.6, d - 0.6, h + 0.0005, 0.01, [0, 0, 0], 0, 0.001)
        k.slab(fabric(c("field")), w - 0.7, d - 0.7, h + 0.001, 0.01, [0, 0, 0], 0, 0.001)
    }

    static func pillows(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let A = fabric(c("pillow")), B = fabric(c("accent"))
        for (x, m, ry) in [(-0.3, A, 0.12), (0, B, -0.05), (0.3, A, -0.1)] {
            k.cushion(m, [0.4, 0.4, 0.12], [x * 0.95, 0.226, -0.01], [-0.2, ry, 0], 0.055, 0.02)
        }
    }

    static func floorLantern(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let F = metal(c("finish"), 0.5, 0.7)
        let hw = w / 2
        k.rblk(F, [w, 0.04, w], 0.005, [0, 0, 0])
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(F, 0.02, 0.04, h - 0.14, sx * (hw - 0.02), sz * (hw - 0.02)) } }
        let Gl = glass("#e8eef0", 0.25)
        let gh = h - 0.18
        k.blk(Gl, [w - 0.04, gh, 0.004], [0, 0.04, hw - 0.02])
        k.blk(Gl, [w - 0.04, gh, 0.004], [0, 0.04, -hw + 0.02])
        k.blk(Gl, [0.004, gh, w - 0.04], [hw - 0.02, 0.04, 0])
        k.blk(Gl, [0.004, gh, w - 0.04], [-hw + 0.02, 0.04, 0])
        k.cyl(glow("#fff0d0"), 0.045, 0.16, [0, 0.12, 0], 16)
        k.rblk(F, [w, 0.03, w], 0.005, [0, h - 0.14, 0])
        k.cone(F, 0.03, hw * 1.2, 0.07, [0, h - 0.075, 0], 4, [0, PI / 4, 0])
        k.torus(F, 0.035, 0.007, [0, h - 0.035, 0], [0, 0, 0], 6, 14)
    }

    static func houseNumber(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let P = stone(c("plaque"), 0.6), D = metal(c("digits"), 0.35, 0.85)
        k.rbox(P, [w, h, d * 0.6], 0.008, [0, h / 2, -d * 0.2])
        let dw = 0.07, dh = 0.12, t = 0.012
        let z = d * 0.1 + 0.004
        let SEG: [Character: String] = ["1": "bc", "2": "abged", "3": "abgcd"]
        for (i, ch) in "123".enumerated() {
            let x = Double(i - 1) * 0.11
            let y = h / 2
            let segs: [Character: (Double, Double, Double, Double)] = [
                "a": (x, y + dh / 2, dw, t),
                "d": (x, y - dh / 2, dw, t),
                "g": (x, y, dw, t),
                "b": (x + dw / 2, y + dh / 4, t, dh / 2),
                "c": (x + dw / 2, y - dh / 4, t, dh / 2),
                "e": (x - dw / 2, y - dh / 4, t, dh / 2),
                "f": (x - dw / 2, y + dh / 4, t, dh / 2),
            ]
            for sg in SEG[ch] ?? "" {
                guard let (sx, sy, sw, sh) = segs[sg] else { continue }
                k.box(D, [sw, sh, 0.008], [sx, sy, z])
            }
        }
    }

    static func archShape2(_ w: Double, _ hRect: Double, _ rise: Double) -> PShape {
        var pts: [P2] = [[-w / 2, 0], [w / 2, 0], [w / 2, hRect]]
        for i in 1..<10 {
            let a = Double(i) / 10 * PI
            pts.append([cos(a) * w / 2, hRect + sin(a) * rise])
        }
        pts.append([-w / 2, hRect])
        return polyShape(pts)
    }

    static func mailbox(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let d = 0.6, h = 1.3
        let B = powder(c("box")), P = wood(c("post"))
        let by = h - 0.22
        k.sq(P, 0.09, 0, by, 0, -d / 2 + 0.15)
        k.blk(P, [0.09, 0.08, 0.45], [0, by - 0.08, -d / 2 + 0.3])
        k.board(P, [0, 0.55, -d / 2 + 0.15], [0, by - 0.08, -d / 2 + 0.38], 0.05, 0.04, [1, 0, 0])
        let L = 0.48
        k.geo(B, extrudeFront(archShape2(0.18, 0.11, 0.09), L, bev(0.006)), [0, by, d / 2 - L / 2 - 0.01])
        k.geo(powder("#3a3a3a"), extrudeFront(archShape2(0.19, 0.115, 0.095), 0.012), [0, by - 0.003, d / 2 - 0.006])
        k.blk(powder("#c0392b"), [0.006, 0.12, 0.03], [0.096, by + 0.08, 0.0])
        k.box(powder("#c0392b"), [0.006, 0.03, 0.08], [0.096, by + 0.18, 0.03])
    }

    static func birdFeeder(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let h = def.size[2]
        let P = powder("#2b2b2b"), W = wood(c("feeder")), R = wood(c("roof"))
        k.post(P, 0.015, 0, h - 0.38, 0, 0, 8)
        let y0 = h - 0.38
        k.blk(W, [0.3, 0.025, 0.3], [0, y0, 0])
        k.blk(glass("#e8eef0", 0.3), [0.18, 0.2, 0.14], [0, y0 + 0.025, 0])
        k.blk(matte("#b59a64"), [0.17, 0.12, 0.13], [0, y0 + 0.025, 0])
        for s in [-1.0, 1] { k.blk(W, [0.02, 0.22, 0.18], [s * 0.1, y0 + 0.025, 0]) }
        for s in [-1.0, 1] { k.box(R, [0.34, 0.015, 0.2], [0, y0 + 0.31, s * 0.08], [s * 0.6, 0, 0]) }
    }

    static func birdhouse(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let h = def.size[2]
        let W = wood(c("house")), R = wood(c("roof")), Pw = wood("#6b5640")
        k.sq(Pw, 0.07, 0, h - 0.3, 0, 0)
        let y0 = h - 0.3
        k.blk(W, [0.18, 0.18, 0.18], [0, y0, 0])
        k.geo(W, extrudeFront(polyShape([[-0.09, 0], [0.09, 0], [0, 0.07]]), 0.18), [0, y0 + 0.18, 0])
        for s in [-1.0, 1] { k.box(R, [0.12, 0.012, 0.22], [s * 0.055, y0 + 0.215, 0], [0, 0, -s * 0.66]) }
        k.cyl(matte("#1b1612"), 0.025, 0.005, [0, y0 + 0.12, 0.091], 12, [PI / 2, 0, 0])
        k.rod(Pw, 0.005, [0, y0 + 0.07, 0.09], [0, y0 + 0.07, 0.125], 5)
    }

    static func wheelbarrow(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let d = def.size[1]
        let T = powder(c("tray")), H = wood(c("handles")), Mt = metal("#3a3a3a", 0.6, 0.6)
        let zf = d / 2
        let wy = 0.2, wz = zf - 0.2
        k.torus(rubber(), 0.17, 0.035, [0, wy, wz], [0, PI / 2, 0], 8, 20)
        k.cyl(Mt, 0.06, 0.07, [0, wy, wz], 12, [0, 0, PI / 2])
        for s in [-1.0, 1] {
            k.rod(H, 0.018, [s * 0.05, wy, wz], [s * 0.26, 0.5, -zf + 0.04], 8)
            k.rod(Mt, 0.012, [s * 0.2, 0.38, -0.22], [s * 0.22, 0, -0.3], 6)
        }
        let y0 = 0.33
        let top = def.size[2]
        k.geo(T, frustumBoxGeo(0.34, 0.45, 0.6, 0.78, top - y0, 0.06), [0, y0, -0.03])
        k.blk(matte("#1f3a24"), [0.52, 0.004, 0.68], [0, top - 0.002, 0.03])
    }

    static func stoneSphere(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let r = def.size[2] / 2
        k.sphere(stone(c("stone"), 0.8), r, [0, r, 0], 24)
    }

    static let decor: [String: ItemBuilder] = [
        "birdbath": birdbath,
        "statue-abstract": statueAbstract,
        "sculpture-ring": sculptureRing,
        "sundial": sundial,
        "obelisk": obelisk,
        "armillary": armillary,
        "gazing-ball": gazingBall,
        "wind-chime": windChime,
        "garden-gnome": gnome,
        "flag-pole": flagPole,
        "decor-panel": decorPanel,
        "lattice-screen": latticeScreen,
        "outdoor-rug": rug,
        "throw-pillows": pillows,
        "floor-lantern": floorLantern,
        "house-number-sign": houseNumber,
        "mailbox": mailbox,
        "bird-feeder": birdFeeder,
        "birdhouse": birdhouse,
        "wheelbarrow": wheelbarrow,
        "stone-sphere": stoneSphere,
    ]
}
