// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsPlay.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Play and recreation equipment (port of src/items/build/play.ts).

import Foundation
import simd

extension ItemLib {
    static func swingSet(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let W = wood(c("wood")), Cn = canvas(c("canopy")), Sl = plastic(c("slide"), 0.4), R = matte("#4a4a4a")
        let tx = -1.8
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(W, 0.09, 0, 2.35, tx + sx * 0.6, sz * 0.6) } }
        k.blk(W, [1.3, 0.05, 1.3], [tx, 1.48, 0])
        for sz in [-1.0, 1] { k.box(W, [1.2, 0.07, 0.04], [tx, 2.1, sz * 0.6]) }
        k.box(W, [0.04, 0.07, 1.2], [tx - 0.6, 2.1, 0])
        for s in [-1.0, 1] { k.board(Cn, [tx + s * 0.75, 2.35, 0], [tx, 2.95, 0], 1.45, 0.02, [0, 0, 1]) }
        let top: V3 = [tx, 1.52, 0.62]
        let low: V3 = [tx, 0.3, 2.45]
        k.board(Sl, top, low, 0.5, 0.025, [1, 0, 0])
        k.board(Sl, low, [tx, 0.26, 2.85], 0.5, 0.025, [1, 0, 0])
        for s in [-1.0, 1] {
            k.board(Sl, [tx + s * 0.25, top.y + 0.08, top.z], [tx + s * 0.25, low.y + 0.08, low.z], 0.02, 0.16, [1, 0, 0])
            k.board(Sl, [tx + s * 0.25, low.y + 0.06, low.z], [tx + s * 0.25, 0.32, 2.85], 0.02, 0.12, [1, 0, 0])
            k.board(W, [tx + s * 0.22, 0.02, -1.05], [tx + s * 0.22, 1.5, -0.62], 0.08, 0.04, [0, 0, 1])
        }
        for i in 1..<6 {
            let t = Double(i) / 6
            k.box(W, [0.44, 0.03, 0.07], [tx, lerp(0.02, 1.5, t), lerp(-1.05, -0.62, t)])
        }
        k.board(W, [-1.2, 2.26, 0], [1.42, 2.26, 0], 0.1, 0.14, [0, 0, 1])
        for sz in [-1.0, 1] { k.board(W, [1.3, 0.03, sz * 1.0], [1.3, 2.2, sz * 0.05], 0.09, 0.09, [0, 0, 1]) }
        k.box(W, [0.05, 0.08, 1.4], [1.3, 0.8, 0])
        for x in [-0.45, 0.45] {
            for s in [-1.0, 1] { k.rod(metal("#888888", 0.5, 0.7), 0.006, [x + s * 0.22, 2.19, 0], [x + s * 0.22, 0.47, 0], 4) }
            k.box(R, [0.48, 0.025, 0.18], [x, 0.46, 0])
        }
    }

    static func trampoline(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let R = def.size[0] / 2 - 0.02
        let H = def.size[2]
        let P = fabric(c("pad")), F = powder(c("frame")), N = netMat("#2a2a2a", 0.3)
        let y = 0.86
        k.cyl(matte("#1a1a1a"), R - 0.35, 0.01, [0, y - 0.005, 0], 40)
        k.lathe(P, [[R - 0.36, y - 0.01], [R, y - 0.01], [R, y + 0.04], [R - 0.36, y + 0.04], [R - 0.36, y - 0.01]], [0, 0, 0], 40)
        k.ring(F, R - 0.04, 0.03, y - 0.04, 0, 0, 40)
        k.ring(F, R - 0.04, 0.025, 0.03, 0, 0, 40)
        for i in 0..<8 {
            let a = Double(i) / 8 * TAU
            let x = sin(a) * (R - 0.04), z = cos(a) * (R - 0.04)
            k.rod(F, 0.025, [x, 0.03, z], [x, y - 0.04, z], 8)
            k.rod(P, 0.035, [x * 0.97, y + 0.04, z * 0.97], [x * 0.95, H - 0.05, z * 0.95], 8)
        }
        k.ring(F, (R - 0.04) * 0.95, 0.02, H - 0.05, 0, 0, 40)
        k.add(N, G.cylinder((R - 0.04) * 0.95, (R - 0.04) * 0.97, H - y - 0.1, 32, 1, true).translated(0, (H + y - 0.06) / 2, 0))
    }

    static func basketball(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let P = powder(c("pole")), B = plastic(c("board"), 0.3), Rm = powder(c("rim"))
        k.post(P, 0.07, 0, 3.0, 0, -0.62, 16)
        k.board(P, [0, 2.95, -0.62], [0, 3.05, -0.04], 0.12, 0.08, [1, 0, 0])
        k.cyl(fabric("#1d3d6b"), 0.12, 1.4, [0, 0.7, -0.62], 16)
        k.blk(B, [1.2, 0.75, 0.03], [0, 2.85, 0])
        let O = matte("#222222")
        for (w, h, x, y) in [(0.6, 0.025, 0.0, 3.05), (0.6, 0.025, 0, 3.5), (0.025, 0.45, -0.29, 3.275), (0.025, 0.45, 0.29, 3.275)] {
            k.box(O, [w, h, 0.004], [x, y, 0.017])
        }
        k.ring(Rm, 0.23, 0.01, 3.05, 0, 0.41, 24)
        k.box(Rm, [0.1, 0.03, 0.18], [0, 3.04, 0.1])
        k.add(netMat("#f2f2f2", 0.55), G.cylinder(0.23, 0.15, 0.42, 16, 1, true).translated(0, 2.84, 0.41))
    }

    static func sandbox(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        let t = 0.04
        k.blk(W, [w, h - 0.03, t], [0, 0, d / 2 - t / 2])
        k.blk(W, [w, h - 0.03, t], [0, 0, -d / 2 + t / 2])
        k.blk(W, [t, h - 0.03, d - 2 * t], [w / 2 - t / 2, 0, 0])
        k.blk(W, [t, h - 0.03, d - 2 * t], [-w / 2 + t / 2, 0, 0])
        let s = 0.32
        for sx in [-1.0, 1] {
            for sz in [-1.0, 1] {
                let cx = sx * (w / 2), cz = sz * (d / 2)
                k.geo(W, extrudeUp(planShape([[cx, cz], [cx - sx * s, cz], [cx, cz - sz * s]]), 0.03), [0, h - 0.03, 0])
            }
        }
        k.blk(matte(c("sand")), [w - 2 * t, 0.02, d - 2 * t], [0, h - 0.11, 0])
    }

    static func soccer(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let F = powder(c("frame")), N = netMat(c("net"), 0.4)
        let hx = w / 2 - 0.03, zf = d / 2 - 0.03, zb = -d / 2 + 0.03
        for s in [-1.0, 1] {
            k.rod(F, 0.03, [s * hx, 0, zf], [s * hx, h - 0.03, zf], 10)
            k.rod(F, 0.02, [s * hx, 0.02, zf], [s * hx, 0.02, zb], 8)
            k.rod(F, 0.02, [s * hx, h - 0.03, zf], [s * hx, 0.02, zb], 8)
            k.geo(N, extrudeSide(polyShape([[zf, 0.02], [zf, h - 0.03], [zb, 0.02]]), 0.004), [s * hx, 0, 0])
        }
        k.rod(F, 0.03, [-hx, h - 0.03, zf], [hx, h - 0.03, zf], 10)
        k.rod(F, 0.02, [-hx, 0.02, zb], [hx, 0.02, zb], 8)
        k.board(N, [0, h - 0.03, zf], [0, 0.02, zb], 2 * hx, 0.004, [1, 0, 0])
    }

    static func cornhole(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d) = (def.size[0], def.size[1])
        let B = wood(c("board")), A = plastic(c("accent"), 0.6)
        let zf = d / 2 - 0.01, zb = -d / 2 + 0.01
        let yf = 0.1, yb = def.size[2] - 0.015
        let len = hypot(zf - zb, yb - yf)
        let dir = V3(0, (yb - yf) / len, (zb - zf) / len)
        var nrm = V3(0, -dir.z, dir.y)
        if nrm.y < 0 { nrm = -nrm }
        func at(_ t: Double, _ up: Double = 0) -> V3 { [0, yf + dir.y * t + nrm.y * up, zf + dir.z * t + nrm.z * up] }
        let ang = atan2(yb - yf, zf - zb)
        k.board(B, at(0), at(len), w, 0.02, [1, 0, 0])
        for s in [-1.0, 1] {
            let a = at(0, -0.055), b = at(len, -0.055)
            k.board(B, [s * (w / 2 - 0.01), a.y, a.z], [s * (w / 2 - 0.01), b.y, b.z], 0.09, 0.02, [0, -dir.z, dir.y])
            k.board(B, [s * (w / 2 - 0.04), 0, zb + 0.06], [s * (w / 2 - 0.04), yb - 0.06, zb + 0.06], 0.06, 0.02, [0, 0, 1])
        }
        let hole = at(len - 0.23, 0.0105)
        k.cyl(matte("#111111"), 0.076, 0.002, hole, 24, [ang, 0, 0])
        let stripe = at(len * 0.45, 0.0105)
        k.box(A, [w - 0.01, 0.002, 0.1], stripe, [ang, 0, 0])
        for t in [0.3, 0.5] {
            let p = at(len * t, 0.03)
            k.rbox(fabric(c("bags")), [0.15, 0.035, 0.15], 0.015, [p.x + (t - 0.4) * 0.6, p.y, p.z], [ang, t * 2, 0], 2)
        }
    }

    static func pingPong(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let w = def.size[0]
        let h = 0.76, d = 1.525
        let T = plastic(c("top"), 0.45), F = powder(c("frame")), L = matte("#f4f4f4")
        k.blk(T, [w, 0.025, d], [0, h - 0.025, 0])
        for (sw, sd, x, z) in [(w, 0.02, 0.0, d / 2 - 0.01), (w, 0.02, 0, -d / 2 + 0.01), (0.02, d, w / 2 - 0.01, 0), (0.02, d, -w / 2 + 0.01, 0), (w, 0.003, 0, 0)] {
            k.blk(L, [sw, 0.002, sd], [x, h, z])
        }
        for sx in [-1.0, 1] {
            for sz in [-1.0, 1] { k.sq(F, 0.04, 0, h - 0.025, sx * (w / 2 - 0.35), sz * (d / 2 - 0.12)) }
            k.box(F, [0.03, 0.03, d - 0.24], [sx * (w / 2 - 0.35), 0.15, 0])
        }
        k.box(F, [w - 0.7, 0.03, 0.03], [0, 0.15, 0])
        let nz = d / 2 + 0.08
        k.box(netMat("#f0f0f0", 0.5), [0.004, 0.15, 2 * nz], [0, h + 0.075, 0])
        k.box(L, [0.006, 0.012, 2 * nz], [0, h + 0.152, 0])
        for s in [-1.0, 1] { k.box(F, [0.02, 0.16, 0.02], [0, h + 0.07, s * nz]) }
    }

    static func puttingFlag(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        k.cyl(matte("#4f8a3a"), 0.25, 0.008, [0, 0.004, 0], 24)
        k.ring(matte("#f4f4f4"), 0.054, 0.006, 0.008, 0, 0, 20, 4)
        k.cyl(matte("#111111"), 0.05, 0.002, [0, 0.009, 0], 16)
        k.post(plastic(c("pin"), 0.4), 0.006, 0, 2.1, 0, 0, 6)
        k.geo(canvas(c("flag")), surfaceGeo(8, 3) { u, v in [0.006 + u * 0.45, 2.08 - v * 0.32 - u * 0.03, sin(u * PI * 1.5) * 0.03] })
    }

    static func tetherball(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        k.torus(rubber(), 0.22, 0.08, [0, 0.08, 0], [PI / 2, 0, 0], 8, 20)
        k.cyl(matte("#9a958d"), 0.2, 0.12, [0, 0.07, 0], 20)
        k.post(powder(c("pole")), 0.03, 0.12, 3.0, 0, 0, 10)
        k.rod(matte("#e8e0cc"), 0.004, [0.03, 2.95, 0], [0.13, 1.1, 0], 4)
        k.sphere(plastic(c("ball"), 0.5), 0.11, [0.14, 1.0, 0], 16)
    }

    static func climbingDome(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let R = 1.5
        let F = powder(c("bars"))
        let ico = G.icosahedron(1, 1).rotatedX(-atan((1 + 5.0.squareRoot()) / 2))
        var verts: [V3] = []
        func idOf(_ v: V3) -> Int {
            if let i = verts.firstIndex(where: { simd_distance_squared($0, v) < 1e-6 }) { return i }
            verts.append(v)
            return verts.count - 1
        }
        var edges: [SIMD2<Int>] = []
        var seen = Set<SIMD2<Int>>()
        var i = 0
        while i + 2 < ico.p.count {
            let ids = (0..<3).map { idOf(nrmz(ico.p[i + $0])) }
            for j in 0..<3 {
                let e = SIMD2(min(ids[j], ids[(j + 1) % 3]), max(ids[j], ids[(j + 1) % 3]))
                if seen.insert(e).inserted { edges.append(e) }
            }
            i += 3
        }
        func P(_ v: V3) -> V3 { [v.x * R, max(0, v.y) * R + 0.035, v.z * R] }
        for e in edges {
            if verts[e.x].y < -1e-4 || verts[e.y].y < -1e-4 { continue }
            k.rod(F, 0.022, P(verts[e.x]), P(verts[e.y]), 6)
        }
        for v in verts where v.y > -1e-4 { k.sphere(F, 0.035, P(v), 6) }
    }

    static func toddlerSlide(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let S = plastic(c("slide"), 0.4), Fr = plastic(c("frame"), 0.5)
        let zb = -d / 2
        let top = h - 0.2
        k.blk(Fr, [w, top, 0.4], [0, 0, zb + 0.2])
        for i in 0..<3 { k.blk(S, [w - 0.1, 0.03, 0.12], [0, top / 3 * Double(i + 1) - 0.03, zb + 0.06]) }
        for s in [-1.0, 1] { k.blk(Fr, [0.05, 0.25, 0.4], [s * (w / 2 - 0.025), top, zb + 0.2]) }
        k.board(S, [0, top, zb + 0.4], [0, 0.05, d / 2 - 0.05], w - 0.1, 0.03, [1, 0, 0])
        for s in [-1.0, 1] { k.board(S, [s * (w / 2 - 0.05), top + 0.06, zb + 0.4], [s * (w / 2 - 0.05), 0.1, d / 2 - 0.05], 0.03, 0.12, [1, 0, 0]) }
    }

    static func seesaw(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (2.4, 0.4, 0.6)
        let B = plastic(c("board"), 0.45), F = powder(c("frame"))
        let py = h - 0.2
        for s in [-1.0, 1] { k.board(F, [0, 0.0, s * (d / 2 - 0.03)], [0, py, s * 0.02], 0.06, 0.04, [1, 0, 0]) }
        k.rod(F, 0.03, [0, py, -d / 2 + 0.05], [0, py, d / 2 - 0.05], 10)
        let a = 0.1
        k.box(B, [w - 0.1, 0.05, 0.25], [0, py + 0.05, 0], [0, 0, a])
        for s in [-1.0, 1] {
            let x = s * (w / 2 - 0.35)
            let y = py + 0.05 + tan(a) * x
            k.rod(F, 0.015, [x, y, -0.1], [x, y + 0.18, -0.1], 6)
            k.rod(F, 0.015, [x, y, 0.1], [x, y + 0.18, 0.1], 6)
            k.rod(F, 0.015, [x, y + 0.18, -0.12], [x, y + 0.18, 0.12], 6)
        }
    }

    static func volleyball(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let F = powder(c("poles"))
        let hx = w / 2 - 0.04
        for s in [-1.0, 1] {
            k.post(F, 0.04, 0, h, s * hx, 0, 10)
            k.blk(F, [0.35, 0.02, 0.35], [s * hx, 0, 0])
        }
        k.box(netMat("#202020", 0.4), [2 * hx, 0.9, 0.004], [0, h - 0.52, 0])
        k.box(matte("#f2f2f2"), [2 * hx, 0.05, 0.008], [0, h - 0.05, 0])
    }

    static let play: [String: ItemBuilder] = [
        "swing-set": swingSet,
        "trampoline": trampoline,
        "basketball-hoop": basketball,
        "sandbox": sandbox,
        "soccer-goal": soccer,
        "cornhole": cornhole,
        "ping-pong-table": pingPong,
        "putting-flag": puttingFlag,
        "tetherball": tetherball,
        "climbing-dome": climbingDome,
        "toddler-slide": toddlerSlide,
        "seesaw": seesaw,
        "volleyball-net": volleyball,
    ]
}
