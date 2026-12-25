// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsLounge.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Lounge seating, low tables, benches, swings (port of src/items/build/lounge.ts).

import Foundation

extension ItemLib {
    struct SofaOpts {
        var w: Double, d: Double, h: Double
        var seats: Int
        var frame: Mat, cushion: Mat
        var armL = false, armR = false
        var armW = 0.13, armH = 0.62
        var back = true
        var seatTop = 0.45, cushT = 0.13, legH = 0.05, backT = 0.12
    }

    /// Deep-seating row: base, optional arms and back, seat and back cushions. Back toward -z.
    static func sofaRow(_ k: Kit, _ o: SofaOpts) {
        let legH = o.legH, armW = o.armW, armH = o.armH
        let hasBack = o.back
        let backT = hasBack ? o.backT : 0
        let seatTop = o.seatTop, cushT = o.cushT
        let platTop = seatTop - cushT
        let hw = o.w / 2, hd = o.d / 2
        let xL = -hw + (o.armL ? armW : 0)
        let xR = hw - (o.armR ? armW : 0)
        let zB = -hd + backT
        let F = o.frame, C = o.cushion
        for x in [-hw + 0.035, hw - 0.035] { for z in [-hd + 0.035, hd - 0.035] { k.sq(F, 0.05, 0, legH + 0.01, x, z) } }
        k.rbox(F, [xR - xL + 0.01, platTop - legH, hd - zB], 0.02, [(xL + xR) / 2, (legH + platTop) / 2, (zB + hd) / 2])
        if o.armL { k.rbox(F, [armW, armH - legH, o.d], 0.035, [-hw + armW / 2, (legH + armH) / 2, 0]) }
        if o.armR { k.rbox(F, [armW, armH - legH, o.d], 0.035, [hw - armW / 2, (legH + armH) / 2, 0]) }
        let n = o.seats
        let gap = 0.008
        let cw = (xR - xL - gap * Double(n - 1)) / Double(n)
        if hasBack {
            let backTop = o.h - 0.1
            k.rbox(F, [xR - xL + 0.01, backTop - legH, backT], 0.03, [(xL + xR) / 2, (legH + backTop) / 2, -hd + backT / 2])
        }
        for i in 0..<n {
            let x = xL + cw / 2 + Double(i) * (cw + gap)
            k.cushion(C, [cw, cushT, hd - zB - 0.012], [x, platTop + cushT / 2, (zB + hd) / 2])
            if hasBack {
                let bh = o.h - 0.012 - seatTop
                k.cushion(C, [cw, bh, 0.15], [x, seatTop + bh / 2 - 0.004, zB + 0.085], [-0.16, 0, 0])
            }
        }
    }

    static func adirondack(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let W = wood(c("wood"))
        for s in [-1.0, 1] {
            k.board(W, [s * 0.3, 0.375, 0.445], [s * 0.3, 0.068, -0.33], 0.13, 0.035, [0, 1, 0])
            k.blk(W, [0.035, 0.575, 0.09], [s * 0.335, 0, 0.34])
            k.rblk(W, [0.14, 0.022, 0.75], 0.008, [s * 0.33, 0.575, 0.095])
            k.board(W, [s * 0.36, 0.5, 0.36], [s * 0.36, 0.57, 0.43], 0.02, 0.03, [0, 0, 1])
        }
        let ang = atan2(0.375 - 0.068, 0.445 + 0.33)
        for i in 0..<6 {
            let t = 0.03 + Double(i) * 0.105
            let z = 0.44 - t * cos(ang)
            let y = 0.375 + 0.064 + 0.011 - t * sin(ang)
            k.box(W, [0.66, 0.022, 0.07], [0, y, z], [-ang, 0, 0])
        }
        k.box(W, [0.62, 0.07, 0.03], [0, 0.25, -0.15], [-0.4, 0, 0])
        k.box(W, [0.72, 0.06, 0.035], [0, 0.545, -0.295])
        for i in -2...2 {
            let fi = Double(i)
            let top = 0.945 - abs(fi) * abs(fi) * 0.018
            let t = (top - 0.22) / 0.73
            let zTop = -0.13 - t * 0.335
            k.board(W, [fi * 0.098, 0.22, -0.13], [fi * 0.118, top, zTop], 0.085, 0.02, [1, 0, 0])
        }
    }

    static func loungeChair(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        sofaRow(k, SofaOpts(w: w, d: d, h: h, seats: 1, frame: powder(c("frame")), cushion: fabric(c("cushion")), armL: true, armR: true))
    }

    static func sofaN(_ seats: Int) -> ItemBuilder {
        { k, c, def in
            let (w, d, h) = (def.size[0], def.size[1], def.size[2])
            sofaRow(k, SofaOpts(w: w, d: d, h: h, seats: seats, frame: powder(c("frame")), cushion: fabric(c("cushion")), armL: true, armR: true))
        }
    }

    static func sectional(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (W, D, H) = (def.size[0], def.size[1], def.size[2])
        let F = powder(c("frame")), C = fabric(c("cushion"))
        let sd = 0.9
        k.group([0, 0, -D / 2 + sd / 2], 0) { sofaRow(k, SofaOpts(w: W, d: sd, h: H, seats: 3, frame: F, cushion: C, armL: true)) }
        let retLen = D - sd
        k.group([W / 2 - sd / 2, 0, D / 2 - retLen / 2], -PI / 2) {
            sofaRow(k, SofaOpts(w: retLen, d: sd, h: H, seats: 2, frame: F, cushion: C, armR: true))
        }
        let zc = -D / 2 + sd / 2
        k.rbox(F, [0.12, H - 0.15, sd - 0.12], 0.03, [W / 2 - 0.06, (H - 0.1 + 0.05) / 2, zc + 0.06])
        let bh = H - 0.012 - 0.45
        k.cushion(C, [0.15, bh, sd - 0.3], [W / 2 - 0.12 - 0.085, 0.45 + bh / 2 - 0.004, zc + 0.08], [0, 0, -0.16])
    }

    static func ottoman(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let F = powder(c("frame"))
        legs4(k, F, w, d, 0, 0.05, 0.05, 0.01)
        k.rblk(F, [w, h - 0.17, d], 0.03, [0, 0.04, 0], nil, 2)
        k.cushion(fabric(c("cushion")), [w - 0.02, 0.13, d - 0.02], [0, h - 0.065, 0])
    }

    static func coffeeTable(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let T = wood(c("top")), F = powder(c("frame"))
        k.slab(T, w, d, 0.04, 0.025, [0, h - 0.04, 0])
        legs4(k, F, w, d, 0, h - 0.04, 0.05, 0.035)
        apron(k, F, w - 0.09, d - 0.09, h - 0.07, 0.05, 0.025)
        k.slab(T, w - 0.17, d - 0.17, 0.02, 0.01, [0, 0.1, 0])
        for sx in [-1.0, 1] { k.box(F, [0.025, 0.025, d - 0.12], [sx * (w / 2 - 0.06), 0.09, 0]) }
    }

    static func roundTop(_ k: Kit, _ m: Mat, _ r: Double, _ top: Double, _ t: Double, _ segs: Int = 36) {
        k.lathe(m, [[0, top - t], [r - 0.008, top - t], [r, top - t + 0.008], [r, top - 0.008], [r - 0.008, top], [0, top]], [0, 0, 0], segs)
    }

    static func coffeeTableRound(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let T = wood(c("top")), F = powder(c("frame"))
        roundTop(k, T, w / 2, h, 0.04)
        for i in 0..<4 {
            let a = Double(i) / 4 * TAU + PI / 4
            k.rod(F, 0.018, [sin(a) * w * 0.43, 0, cos(a) * w * 0.43], [sin(a) * w * 0.33, h - 0.04, cos(a) * w * 0.33], 8)
        }
        k.ring(F, w * 0.36, 0.012, 0.12, 0, 0, 28)
    }

    static func sideTable(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let T = wood(c("top")), F = powder(c("frame"))
        roundTop(k, T, w / 2, h, 0.03, 32)
        k.post(F, 0.022, 0.015, h - 0.03, 0, 0, 12)
        k.lathe(F, [[0, 0], [w * 0.36, 0], [w * 0.36, 0.012], [w * 0.3, 0.022], [0, 0.026]], [0, 0, 0], 28)
    }

    static func gardenStool(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let r = w / 2
        k.lathe(ceramic(c("glaze")), [[0, 0], [r * 0.74, 0], [r * 0.82, h * 0.06], [r, h * 0.42], [r, h * 0.58], [r * 0.82, h * 0.94], [r * 0.74, h], [0, h]], [0, 0, 0], 28)
    }

    static func rockingChair(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let W = wood(c("wood"))
        let D = def.size[1]
        let R = 1.25
        let zEnd = D / 2 - 0.005
        let p0 = -asin(zEnd / R), p1 = asin(zEnd / R)
        var outer: [P2] = [], inner: [P2] = []
        for i in 0...16 {
            let p = lerp(p0, p1, Double(i) / 16)
            outer.append([R * sin(p), R - R * cos(p)])
            inner.append([(R - 0.045) * sin(p), R - (R - 0.045) * cos(p)])
        }
        let rocker = polyShape(outer + inner.reversed())
        let sx = 0.27
        func top(_ z: Double) -> Double { R - (R * R - z * z).squareRoot() + 0.045 }
        for s in [-1.0, 1] {
            k.geo(W, extrudeSide(rocker, 0.035), [s * sx, 0, 0])
            k.rod(W, 0.02, [s * sx, top(0.24) - 0.01, 0.24], [s * sx, 0.64, 0.25], 8)
            k.rod(W, 0.021, [s * sx, top(-0.22) - 0.01, -0.22], [s * sx, 1.08, -0.4], 8)
            k.rod(W, 0.012, [s * sx, 0.2, 0.24], [s * sx, 0.2, -0.243], 6)
            k.rblk(W, [0.085, 0.025, 0.66], 0.008, [s * (sx + 0.012), 0.64, -0.02])
        }
        func zb(_ y: Double) -> Double { -0.22 - (y - 0.07) / 1.01 * 0.18 }
        k.rblk(W, [0.52, 0.03, 0.47], 0.01, [0, 0.42, 0.01])
        k.box(W, [0.54, 0.05, 0.03], [0, 0.4, 0.25])
        k.board(W, [-sx, 1.03, zb(1.03)], [sx, 1.03, zb(1.03)], 0.09, 0.025, [0, 1, -0.18])
        k.board(W, [-sx, 0.53, zb(0.53)], [sx, 0.53, zb(0.53)], 0.05, 0.022, [0, 1, -0.18])
        for i in 0..<6 {
            let x = -0.19 + Double(i) * 0.076
            k.rod(W, 0.01, [x, 0.55, zb(0.55)], [x, 1.0, zb(1.0)], 6)
        }
    }

    static func swingBench(_ k: Kit, _ W: Mat, _ F: Mat, _ topY: Double) {
        let sw = 1.5
        let hx = sw / 2
        for i in 0..<6 { k.box(W, [sw - 0.04, 0.022, 0.068], [0, 0.455 - Double(i) * 0.006, 0.24 - Double(i) * 0.082]) }
        for s in [-1.0, 1] {
            k.box(W, [0.04, 0.07, 0.56], [s * (hx - 0.04), 0.41, 0.02])
            k.box(W, [0.04, 0.04, 0.56], [s * (hx - 0.02), 0.655, 0.04])
            k.box(W, [0.04, 0.24, 0.04], [s * (hx - 0.02), 0.535, 0.28])
            k.board(W, [s * (hx - 0.04), 0.42, -0.2], [s * (hx - 0.04), 0.9, -0.3], 0.06, 0.04, [0, 0, 1])
            k.rod(F, 0.005, [s * (hx - 0.02), 0.68, 0.28], [s * (hx - 0.02), topY, 0.0], 4)
            k.rod(F, 0.005, [s * (hx - 0.04), 0.9, -0.3], [s * (hx - 0.02), topY, 0.0], 4)
        }
        k.box(W, [sw, 0.05, 0.03], [0, 0.4, 0.3])
        for i in 0..<5 {
            let t = Double(i) / 4
            k.box(W, [sw - 0.1, 0.07, 0.02], [0, lerp(0.5, 0.86, t), lerp(-0.215, -0.29, t)], [-0.2, 0, 0])
        }
    }

    static func porchSwing(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let W = wood(c("wood")), Fr = wood(c("frame"))
        let Mt = powder("#2b2b2b")
        swingBench(k, W, Mt, 2.0)
        for s in [-1.0, 1] {
            let x = s * 1.12
            k.board(Fr, [x, 0.017, 0.755], [x, 2.0, 0.02], 0.09, 0.09, [0, 0, 1])
            k.board(Fr, [x, 0.017, -0.755], [x, 2.0, -0.02], 0.09, 0.09, [0, 0, 1])
            k.box(Fr, [0.05, 0.09, 0.9], [x, 0.85, 0])
            k.board(Fr, [x, 1.55, 0], [s * 0.85, 2.0, 0], 0.07, 0.05, [0, 0, 1])
        }
        k.blk(Fr, [2.4, 0.12, 0.1], [0, 2.0, 0])
    }

    static func hammock(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let S = powder(c("frame")), Fb = canvas(c("fabric"))
        let Wd = wood("#9a7650"), Rope = matte("#d8ccb4")
        k.rod(S, 0.032, [-1.5, 0.035, 0], [1.5, 0.035, 0], 10)
        for s in [-1.0, 1] {
            k.rod(S, 0.03, [s * 1.0, 0.03, -0.57], [s * 1.0, 0.03, 0.57], 10)
            k.tube(S, [[s * 1.35, 0.035, 0], [s * 1.62, 0.09, 0], [s * 1.84, 0.42, 0], [s * 1.94, 0.85, 0], [s * 1.95, 1.12, 0]], 0.032, 24, 8)
            k.torus(S, 0.03, 0.008, [s * 1.92, 1.11, 0], [0, 0, 0], 6, 12)
            k.rod(Wd, 0.018, [s * 1.3, 0.97, -0.47], [s * 1.3, 0.97, 0.47], 8)
            for i in 0..<5 { k.rod(Rope, 0.004, [s * 1.3, 0.97, -0.44 + Double(i) * 0.22], [s * 1.9, 1.1, 0], 3) }
        }
        k.geo(Fb, surfaceGeo(18, 6) { u, v in
            let su = sin(PI * u)
            return [lerp(-1.29, 1.29, u), 0.97 - 0.47 * su - 0.07 * sin(PI * v) * pow(su, 0.6), lerp(-0.45, 0.45, v)]
        })
    }

    static func daybed(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (W, D, H) = (def.size[0], def.size[1], def.size[2])
        let F = wood(c("frame")), C = fabric(c("cushion")), Cn = canvas(c("canopy"))
        let hw = W / 2 - 0.03, hd = D / 2 - 0.03
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(F, 0.06, 0, H - 0.03, sx * hw, sz * hd) } }
        k.rblk(F, [W - 0.06, 0.28, D - 0.06], 0.02, [0, 0.08, 0])
        k.cushion(C, [W - 0.16, 0.16, D - 0.14], [0, 0.44, 0.01])
        k.blk(F, [W - 0.12, 0.42, 0.05], [0, 0.36, -hd])
        for sx in [-1.0, 1] { k.blk(F, [0.05, 0.26, D - 0.12], [sx * hw, 0.36, 0]) }
        for i in -1...1 { k.cushion(C, [0.6, 0.44, 0.14], [Double(i) * 0.62, 0.74, -hd + 0.12], [-0.18, 0, 0]) }
        apron(k, F, W, D, H - 0.06, 0.06, 0.05)
        k.box(Cn, [W, 0.02, D], [0, H - 0.01, 0])
        let vh = 0.16
        k.box(Cn, [W, vh, 0.01], [0, H - vh / 2, D / 2 - 0.005])
        k.box(Cn, [W, vh, 0.01], [0, H - vh / 2, -D / 2 + 0.005])
        k.box(Cn, [0.01, vh, D], [W / 2 - 0.005, H - vh / 2, 0])
        k.box(Cn, [0.01, vh, D], [-W / 2 + 0.005, H - vh / 2, 0])
        for sx in [-1.0, 1] {
            for sz in [-1.0, 1] {
                k.lathe(Cn, [[0.13, 0.3], [0.1, 0.7], [0.045, 1.0], [0.09, 1.3], [0.12, H - 0.16], [0, H - 0.16]], [sx * (hw - 0.12), 0, sz * (hd - 0.1)], 10)
            }
        }
    }

    static func eggChair(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        var shell = matte(c("frame"))
        shell.double = true
        let C = fabric(c("cushion")), St = powder("#2a2a2a")
        k.lathe(St, [[0, 0], [0.33, 0], [0.33, 0.025], [0.3, 0.045], [0.06, 0.065], [0, 0.065]], [0, 0, 0], 28)
        k.tube(St, [[0, 0.05, -0.27], [0, 0.45, -0.5], [0, 1.1, -0.56], [0, 1.62, -0.42], [0, 1.9, -0.14], [0, 1.95, 0.02]], 0.03, 40, 8)
        k.rod(St, 0.008, [0, 1.94, 0.02], [0, 1.74, 0], 6)
        let low: [P2] = [[0, 0.3], [0.2, 0.32], [0.32, 0.4], [0.4, 0.55]]
        let mid: [P2] = [[0.4, 0.55], [0.43, 0.75], [0.42, 0.95], [0.38, 1.15], [0.3, 1.38]]
        let hi: [P2] = [[0.3, 1.38], [0.18, 1.6], [0.07, 1.72], [0, 1.75]]
        k.lathe(shell, low, [0, 0, 0], 28)
        k.lathe(shell, mid, [0, 0, 0], 28, nil, 0.95, TAU - 1.9)
        k.lathe(shell, hi, [0, 0, 0], 28)
        k.ring(shell, 0.4, 0.02, 0.55, 0, 0, 28)
        k.sphere(C, 1, [0, 0.45, 0.02], 16, [0.34, 0.08, 0.32])
        k.cushion(C, [0.48, 0.5, 0.12], [0, 0.82, -0.26], [-0.22, 0, 0])
    }

    static func gardenBench(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let W = wood(c("wood"))
        var F = powder(c("frame"))
        F.rough = 0.7
        let hx = def.size[0] / 2
        for s in [-1.0, 1] {
            let x = s * (hx - 0.05)
            k.board(F, [x, 0, 0.27], [x, 0.64, 0.25], 0.05, 0.04, [0, 0, 1])
            k.board(F, [x, 0, -0.2], [x, 0.42, -0.17], 0.05, 0.04, [0, 0, 1])
            k.board(F, [x, 0.4, -0.17], [x, 0.85, -0.3], 0.05, 0.04, [0, 0, 1])
            k.board(F, [x, 0.39, 0.29], [x, 0.37, -0.2], 0.05, 0.04, [0, 1, 0])
            k.board(F, [x, 0.64, 0.3], [x, 0.64, -0.24], 0.05, 0.035, [1, 0, 0])
            k.cyl(F, 0.03, 0.05, [x, 0.615, 0.3], 12, [0, 0, PI / 2])
        }
        for i in 0..<5 { k.box(W, [hx * 2, 0.025, 0.07], [0, 0.415 - Double(i) * 0.004, 0.25 - Double(i) * 0.09]) }
        for i in 0..<4 {
            let t = Double(i) / 3
            let y = lerp(0.5, 0.8, t)
            let z = lerp(-0.2, -0.29, t) + 0.025
            k.board(W, [-hx, y, z], [hx, y, z], 0.07, 0.022, [0, 0.44, -0.13])
        }
    }

    static func benchBackless(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        let n = 4
        let g = 0.02
        let sw = (d - g * Double(n - 1)) / Double(n)
        for i in 0..<n { k.rblk(W, [w, 0.03, sw], 0.005, [0, h - 0.03, -d / 2 + sw / 2 + Double(i) * (sw + g)]) }
        for s in [-1.0, 1] {
            let x = s * (w / 2 - 0.15)
            for z in [-d / 2 + 0.06, d / 2 - 0.06] { k.sq(W, 0.065, 0, h - 0.09, x, z) }
            k.blk(W, [0.065, 0.06, d - 0.03], [x, h - 0.09, 0])
        }
        k.blk(W, [w - 0.3, 0.06, 0.04], [0, 0.12, 0])
    }

    static func benchStone(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let S = stone(c("stone"))
        k.rblk(S, [w, 0.09, d], 0.015, [0, h - 0.09, 0])
        for s in [-1.0, 1] { k.rblk(S, [0.3, h - 0.09, d - 0.08], 0.012, [s * (w / 2 - 0.25), 0, 0]) }
    }

    static func glider(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d) = (def.size[0], def.size[1])
        let F = powder(c("frame")), C = fabric(c("cushion"))
        let hx = w / 2 - 0.03, hz = d / 2 - 0.03
        for s in [-1.0, 1] {
            k.rod(F, 0.018, [s * hx, 0.02, -hz], [s * hx, 0.02, hz], 8)
            k.rod(F, 0.016, [s * hx, 0.02, hz - 0.05], [s * hx, 0.3, 0.2], 8)
            k.rod(F, 0.016, [s * hx, 0.02, -hz + 0.05], [s * hx, 0.3, -0.2], 8)
            k.rod(F, 0.014, [s * hx, 0.3, 0.2], [s * (hx - 0.05), 0.36, 0.24], 6)
            k.rod(F, 0.014, [s * hx, 0.3, -0.2], [s * (hx - 0.05), 0.36, -0.2], 6)
            k.tube(F, [[s * (hx - 0.04), 0.4, 0.26], [s * (hx - 0.03), 0.6, 0.27], [s * (hx - 0.03), 0.63, 0.05], [s * (hx - 0.04), 0.62, -0.22]], 0.016, 16, 8)
        }
        for z in [-hz, hz] { k.rod(F, 0.018, [-hx, 0.02, z], [hx, 0.02, z], 8) }
        k.rblk(F, [w - 0.14, 0.05, 0.56], 0.015, [0, 0.36, 0.02])
        k.rbox(F, [w - 0.14, 0.5, 0.035], 0.012, [0, 0.66, -0.27], [-0.2, 0, 0])
        k.cushion(C, [w - 0.18, 0.08, 0.52], [0, 0.45, 0.04])
        k.cushion(C, [w - 0.18, 0.4, 0.08], [0, 0.69, -0.22], [-0.2, 0, 0])
    }

    static func slingChair(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let w = def.size[0]
        let F = powder(c("frame")), S = canvas(c("sling"))
        let hx = w / 2 - 0.02
        for s in [-1.0, 1] {
            let x = s * hx
            k.rod(F, 0.014, [x, 0, 0.32], [x, 0.62, 0.3], 8)
            k.rod(F, 0.014, [x, 0, -0.27], [x, 0.94, -0.36], 8)
            k.rod(F, 0.013, [x, 0.62, 0.33], [x, 0.62, -0.32], 8)
            k.rod(F, 0.012, [x, 0.38, 0.3], [x, 0.32, -0.3], 6)
        }
        k.rod(F, 0.013, [-hx, 0.38, 0.3], [hx, 0.38, 0.3], 8)
        k.rod(F, 0.013, [-hx, 0.92, -0.355], [hx, 0.92, -0.355], 8)
        k.rod(F, 0.012, [-hx, 0.1, -0.29], [hx, 0.1, -0.29], 6)
        let path: [P2] = [[0.92, -0.35], [0.66, -0.31], [0.46, -0.24], [0.37, -0.1], [0.36, 0.1], [0.38, 0.29]]
        func at(_ u: Double) -> P2 {
            let f = u * Double(path.count - 1)
            let i = min(path.count - 2, Int(f.rounded(.down)))
            let t = f - Double(i)
            return [lerp(path[i].x, path[i + 1].x, t), lerp(path[i].y, path[i + 1].y, t)]
        }
        k.geo(S, surfaceGeo(10, 6) { u, v in
            let p = at(u)
            return [lerp(-hx + 0.01, hx - 0.01, v), p.x - 0.035 * sin(PI * v), p.y]
        })
    }

    static func beanBag(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let C = fabric(c("fabric"))
        k.sphere(C, 1, [0, 0.21, 0.03], 18, [w / 2, 0.21, d / 2 - 0.03])
        k.sphere(C, 1, [0, h - 0.3, -d / 2 + 0.26], 18, [w * 0.47, 0.3, 0.26], [-0.5, 0, 0])
        k.sphere(C, 1, [0, 0.36, 0.05], 14, [w * 0.36, 0.08, d * 0.32])
    }

    static func chaise(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (W, D) = (def.size[0], def.size[1])
        let F = powder(c("frame")), C = fabric(c("cushion"))
        let hw = W / 2, hd = D / 2
        let railY = 0.28
        for s in [-1.0, 1] {
            k.rbox(F, [0.04, 0.06, D - 0.02], 0.012, [s * (hw - 0.02), railY, 0])
            k.sq(F, 0.04, 0, railY, s * (hw - 0.02), hd - 0.06)
            k.sq(F, 0.04, 0, railY, s * (hw - 0.02), -hd + 0.08)
        }
        k.box(F, [W - 0.08, 0.04, 0.04], [0, railY, hd - 0.04])
        k.box(F, [W - 0.08, 0.04, 0.04], [0, railY, -hd + 0.06])
        let hingeZ = -0.28
        let base = railY + 0.03
        k.box(F, [W - 0.08, 0.02, hd - 0.02 - hingeZ], [0, base - 0.01, (hingeZ + hd - 0.02) / 2])
        k.cushion(C, [W - 0.06, 0.09, hd - 0.02 - hingeZ], [0, base + 0.045, (hingeZ + hd - 0.02) / 2])
        let a = 40 * DEG
        let L = 0.76
        let ny = cos(a), nz = sin(a)
        let cz = hingeZ - cos(a) * L / 2
        let cy = base + sin(a) * L / 2
        k.box(F, [W - 0.08, 0.02, L], [0, cy - ny * 0.01, cz - nz * 0.01], [a, 0, 0])
        k.cushion(C, [W - 0.06, 0.09, L], [0, cy + ny * 0.045, cz + nz * 0.045], [a, 0, 0])
        for s in [-1.0, 1] { k.rod(F, 0.012, [s * (hw - 0.06), railY, -0.62], [s * (hw - 0.06), cy - 0.05, cz + 0.05], 6) }
    }

    static let lounge: [String: ItemBuilder] = [
        "adirondack-chair": adirondack,
        "lounge-chair": loungeChair,
        "chaise-lounge": chaise,
        "outdoor-sofa": sofaN(3),
        "loveseat": sofaN(2),
        "sectional-sofa": sectional,
        "ottoman": ottoman,
        "coffee-table": coffeeTable,
        "coffee-table-round": coffeeTableRound,
        "side-table": sideTable,
        "garden-stool": gardenStool,
        "rocking-chair": rockingChair,
        "porch-swing": porchSwing,
        "hammock": hammock,
        "daybed": daybed,
        "egg-chair": eggChair,
        "garden-bench": gardenBench,
        "bench-backless": benchBackless,
        "bench-stone": benchStone,
        "glider": glider,
        "sling-chair": slingChair,
        "bean-bag": beanBag,
    ]
}
