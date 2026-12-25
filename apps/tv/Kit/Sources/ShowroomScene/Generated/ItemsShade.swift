// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsShade.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Shade: umbrellas, sails, arbors, cabana, gazebos, awning (port of src/items/build/shade.ts).

import Foundation
import simd

extension ItemLib {
    static func openCone(_ rTop: Double, _ rBot: Double, _ h: Double, _ segs: Int, _ rotY: Double = 0) -> Geo {
        G.cylinder(rTop, rBot, h, segs, 1, true).rotatedY(rotY)
    }

    static func umbrella(_ k: Kit, _ C: Mat, _ P: Mat, _ segs: Int, _ half: Double, _ H: Double) {
        let rot = segs == 4 ? PI / 4 : 0
        let R = segs == 4 ? half * SQRT2 : half
        let D = powder("#2b2b2b")
        k.lathe(D, [[0, 0], [0.25, 0], [0.25, 0.05], [0.2, 0.08], [0.05, 0.1], [0.04, 0.25], [0, 0.25]], [0, 0, 0], 24)
        k.post(P, 0.022, 0.05, H - 0.06, 0, 0, 10)
        let edgeY = H - 0.55, apexY = H - 0.14
        k.geo(C, openCone(0.06, R, apexY - edgeY, segs, rot), [0, (edgeY + apexY) / 2, 0])
        k.geo(C, openCone(R, R, 0.1, segs, rot), [0, edgeY - 0.05, 0])
        k.geo(C, openCone(0.03, 0.24, 0.09, segs, rot), [0, apexY + 0.025, 0])
        k.sphere(P, 0.025, [0, H - 0.025, 0], 8)
        for i in 0..<segs {
            let a = Double(i) / Double(segs) * TAU + rot
            let tip: V3 = [sin(a) * R * 0.99, edgeY - 0.01, cos(a) * R * 0.99]
            k.rod(P, 0.008, [0, apexY - 0.04, 0], tip, 4)
            k.rod(P, 0.006, [0, edgeY - 0.2, 0], [tip.x * 0.5, lerp(apexY - 0.04, edgeY, 0.5) - 0.01, tip.z * 0.5], 4)
        }
        k.cyl(P, 0.035, 0.08, [0, edgeY - 0.2, 0], 10)
    }

    static func umbrellaMarket(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        umbrella(k, canvas(c("canopy")), powder(c("pole")), 8, def.size[0] / 2, def.size[2])
    }

    static func umbrellaSquare(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        umbrella(k, canvas(c("canopy")), powder(c("pole")), 4, def.size[0] / 2, def.size[2])
    }

    static func umbrellaCantilever(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let C = canvas(c("canopy")), P = powder(c("pole")), D = powder("#2b2b2b")
        let half = 1.5
        let xm = -half - 0.15
        k.box(D, [1.0, 0.08, 0.12], [xm, 0.04, 0])
        k.box(D, [0.12, 0.08, 1.0], [xm, 0.04, 0])
        for (dx, dz) in [(0.36, 0.0), (-0.36, 0), (0, 0.36), (0, -0.36)] { k.box(matte("#6b6b6b"), [0.26, 0.05, 0.26], [xm + dx, 0.105, dz]) }
        k.blk(P, [0.08, 2.62, 0.08], [xm, 0.08, 0])
        k.tube(P, [[xm, 2.6, 0], [xm + 0.35, 2.73, 0], [-0.8, 2.75, 0], [-0.2, 2.72, 0], [0, 2.67, 0]], 0.03, 24, 8)
        k.rod(P, 0.02, [xm, 1.9, 0], [xm + 0.75, 2.71, 0], 8)
        let hubY = 2.62, edgeY = 2.26
        k.cyl(P, 0.04, 0.08, [0, hubY + 0.02, 0], 10)
        k.geo(C, openCone(0.05, half * SQRT2, hubY - edgeY, 4, PI / 4), [0, (hubY + edgeY) / 2, 0])
        k.geo(C, openCone(half * SQRT2, half * SQRT2, 0.08, 4, PI / 4), [0, edgeY - 0.04, 0])
        for (sx, sz) in [(1.0, 1.0), (1, -1), (-1, 1), (-1, -1)] { k.rod(P, 0.01, [0, hubY - 0.02, 0], [sx * half * 0.99, edgeY - 0.01, sz * half * 0.99], 4) }
    }

    /// Triangular or quad sail with concave edges and a slight sag; corners in world coordinates.
    static func sailGeo(_ P: [V3], _ n: Int = 12, _ curve: Double = 0.07, _ sag: Double = 0.12) -> Geo {
        let Gc = P.reduce(V3.zero, +) / Double(P.count)
        let edges: [(len: Double, inward: V3)] = P.indices.map { i in
            let a = P[i], b = P[(i + 1) % P.count]
            let mid = (a + b) * 0.5
            var inward = Gc - mid
            inward.y = 0
            return (simd_distance(a, b), nrmz(inward))
        }
        func displace(_ p: inout V3, _ w: [Double], _ u: [Double]) {
            for e in edges.indices {
                let amt = curve * edges[e].len * 4 * u[e] * (1 - u[e]) * pow(w[e], 4)
                p += edges[e].inward * amt
            }
        }
        if P.count == 3 {
            var g = Geo()
            var idx: [UInt32] = []
            func id(_ i: Int, _ j: Int) -> UInt32 {
                var base = 0
                for r in 0..<i { base += n - r + 1 }
                return UInt32(base + j)
            }
            for i in 0...n {
                for j in 0...(n - i) {
                    let b = Double(i) / Double(n), cc = Double(j) / Double(n)
                    let a = 1 - b - cc
                    var p = P[0] * a + P[1] * b + P[2] * cc
                    let ab = a + b > 1e-6 ? b / (a + b) : 0.5
                    let bc = b + cc > 1e-6 ? cc / (b + cc) : 0.5
                    let ca = cc + a > 1e-6 ? a / (cc + a) : 0.5
                    displace(&p, [1 - cc, 1 - a, 1 - b], [ab, bc, ca])
                    p.y -= sag * 27 * a * b * cc
                    g.p.append(p)
                }
            }
            for i in 0..<n {
                for j in 0..<(n - i) {
                    idx += [id(i, j), id(i + 1, j), id(i, j + 1)]
                    if j < n - i - 1 { idx += [id(i + 1, j), id(i + 1, j + 1), id(i, j + 1)] }
                }
            }
            g.idx = idx
            g.computeNormals()
            return g
        }
        return surfaceGeo(n, n) { u, v in
            var p = P[0] * ((1 - u) * (1 - v)) + P[1] * (u * (1 - v)) + P[2] * (u * v) + P[3] * ((1 - u) * v)
            displace(&p, [1 - v, u, v, 1 - u], [u, v, 1 - u, 1 - v])
            p.y -= sag * 16 * u * (1 - u) * v * (1 - v)
            return p
        }
    }

    static func sail(_ k: Kit, _ C: Mat, _ P: Mat, _ posts: [(Double, Double, Double)]) {
        k.recenter = true
        var Gc = P2(0, 0)
        for p in posts { Gc += P2(p.0, p.1) / Double(posts.count) }
        var corners: [V3] = []
        let wire = metal("#9a9a9a", 0.4, 0.8)
        for (x, z, h) in posts {
            k.post(P, 0.06, 0, h, x, z, 12)
            k.cyl(P, 0.07, 0.02, [x, h + 0.01, z], 12)
            k.blk(matte("#8f8a82"), [0.3, 0.03, 0.3], [x, 0, z])
            let dx = Gc.x - x, dz = Gc.y - z
            let l = hypot(dx, dz)
            let cpt: V3 = [x + dx / l * 0.35, h - 0.12, z + dz / l * 0.35]
            corners.append(cpt)
            k.rod(wire, 0.006, [x, h - 0.05, z], cpt, 4)
        }
        k.geo(C, sailGeo(corners, posts.count == 3 ? 14 : 12, 0.06, 0.14))
    }

    static func sailTri(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        sail(k, canvas(c("fabric")), powder(c("posts")), [(-2.1, -1.8, 3.0), (2.1, -1.8, 2.6), (0.1, 1.95, 2.4)])
    }

    static func sailSquare(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        sail(k, canvas(c("fabric")), powder(c("posts")), [(-2.2, -2.2, 3.0), (2.2, -2.2, 2.4), (2.2, 2.2, 3.0), (-2.2, 2.2, 2.4)])
    }

    static func arborArch(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let F = wood(c("frame"))
        let hx = w / 2 - 0.035, hz = d / 2 - 0.1
        let spring = h - 0.42
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(F, 0.07, 0, spring, sx * hx, sz * hz) } }
        var arch: [V3] = []
        for i in 0...12 {
            let t = Double(i) / 12 * PI
            arch.append([cos(t) * hx, spring + sin(t) * (h - spring - 0.07), 0])
        }
        for sz in [-1.0, 1] {
            for i in 0..<12 {
                let a = arch[i], b = arch[i + 1]
                k.board(F, [a.x, a.y, sz * hz], [b.x, b.y, sz * hz], 0.05, 0.08, [0, 0, 1])
            }
        }
        var i = 1.0
        while i < 12 {
            let t = i / 12 * PI
            let x = cos(t) * hx
            let y = spring + sin(t) * (h - spring - 0.07) + 0.05
            k.board(F, [x, y, -d / 2], [x, y, d / 2], 0.035, 0.03, [1, 0, 0])
            i += 1.5
        }
        for sx in [-1.0, 1] {
            var y = 0.35
            while y < spring - 0.05 { k.box(F, [0.025, 0.025, 2 * hz], [sx * hx, y, 0]); y += 0.3 }
            k.box(F, [0.02, spring - 0.3, 0.02], [sx * hx, (spring + 0.3) / 2, 0])
        }
    }

    static func arborFlat(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let F = wood(c("frame"))
        let px = w / 2 - 0.18, pz = d / 2 - 0.16
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(F, 0.09, 0, h - 0.27, sx * px, sz * pz) } }
        let L = w / 2
        let beam = PShape()
        beam.moveTo(-L, 0.06)
        beam.lineTo(-L + 0.08, 0)
        beam.lineTo(L - 0.08, 0)
        beam.lineTo(L, 0.06)
        beam.lineTo(L, 0.16)
        beam.lineTo(-L, 0.16)
        beam.closePath()
        for sz in [-1.0, 1] {
            let g = Extrude.raw(beam, depth: 0.045, bevel: nil, curve: 12).translated(0, 0, -0.0225)
            k.geo(F, g, [0, h - 0.28, sz * (pz + 0.07)])
        }
        let n = 6
        for i in 0..<n {
            let x = lerp(-px - 0.05, px + 0.05, Double(i) / Double(n - 1))
            k.blk(F, [0.045, 0.12, d], [x, h - 0.12, 0])
        }
        for sx in [-1.0, 1] {
            var y = 0.4
            while y < h - 0.4 { k.box(F, [0.02, 0.03, 2 * pz], [sx * px, y, 0]); y += 0.22 }
            for z in [-pz / 3, pz / 3] { k.box(F, [0.02, h - 0.9, 0.03], [sx * px, 0.3 + (h - 0.9) / 2, z]) }
        }
    }

    static func drape(_ k: Kit, _ C: Mat, _ x: Double, _ z: Double, _ top: Double) {
        k.lathe(C, [[0.11, 0.02], [0.09, 0.5], [0.04, 1.0], [0.08, 1.4], [0.1, top - 0.02], [0, top - 0.02]], [x, 0, z], 10)
    }

    static func cabana(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let F = powder(c("frame")), C = canvas(c("fabric"))
        let px = w / 2 - 0.05, pz = d / 2 - 0.05
        let eave = h - 0.38
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(F, 0.08, 0, eave, sx * px, sz * pz) } }
        apron(k, F, w - 0.02, d - 0.02, eave - 0.05, 0.1, 0.05)
        let R = w / 2 * SQRT2
        k.geo(C, openCone(0.04, R, h - eave, 4, PI / 4), [0, (eave + h) / 2, 0])
        let vh = 0.15
        k.box(C, [w, vh, 0.01], [0, eave - vh / 2, d / 2 - 0.005])
        k.box(C, [w, vh, 0.01], [0, eave - vh / 2, -d / 2 + 0.005])
        k.box(C, [0.01, vh, d], [w / 2 - 0.005, eave - vh / 2, 0])
        k.box(C, [0.01, vh, d], [-w / 2 + 0.005, eave - vh / 2, 0])
        for sx in [-1.0, 1] {
            drape(k, C, sx * (px - 0.16), pz - 0.06, eave - 0.1)
            drape(k, C, sx * (px - 0.06), pz - 0.16, eave - 0.1)
        }
        k.geo(C, surfaceGeo(24, 1) { u, v in [lerp(-px + 0.06, px - 0.06, u), lerp(0.02, eave - 0.12, v), -pz + 0.06 + sin(u * PI * 14) * 0.04] })
    }

    static func octRing(_ R: Double, _ i: Int, _ off: Double) -> (Double, Double) {
        let a = off + Double(i) / 8 * TAU
        return (sin(a) * R, cos(a) * R)
    }

    static func gazeboOct(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let F = wood(c("frame"))
        var Rf = matte(c("roof"))
        Rf.rough = 0.9
        Rf.double = true
        let off = PI / 8
        let Rroof = w / 2 / cos(PI / 8)
        let Rfloor = Rroof * 0.9
        let Rpost = Rfloor - 0.12
        let floorH = 0.2
        let eave = h - 1.15
        k.geo(F, G.cylinder(Rfloor, Rfloor, floorH, 8).rotatedY(off), [0, floorH / 2, 0])
        let fz = Rfloor * cos(PI / 8)
        k.blk(F, [1.0, 0.1, 0.22], [0, 0, fz + 0.1])
        for i in 0..<8 {
            let (x, z) = octRing(Rpost, i, off)
            k.sq(F, 0.11, floorH, eave + 0.05, x, z)
            let (x2, z2) = octRing(Rpost, i + 1, off)
            k.board(F, [x, eave, z], [x2, eave, z2], 0.12, 0.08, [0, 1, 0])
            let mid = Double(i) / 8 * TAU + off + PI / 8
            let front = abs(atan2(sin(mid), cos(mid))) < 0.1
            if !front {
                for y in [floorH + 0.12, 0.98] { k.board(F, [x, y, z], [x2, y, z2], 0.06, 0.05, [0, 1, 0]) }
                for b in 1..<7 {
                    let t = Double(b) / 7
                    k.box(F, [0.025, 0.86 - floorH - 0.06, 0.025], [lerp(x, x2, t), (floorH + 0.98) / 2 + 0.03, lerp(z, z2, t)])
                }
            }
        }
        k.geo(Rf, openCone(0.18, Rroof, h - 0.3 - eave, 8, off), [0, (eave + h - 0.3) / 2 + 0.05, 0])
        k.geo(Rf, openCone(Rroof, Rroof, 0.1, 8, off), [0, eave + 0.05, 0])
        k.geo(F, G.cylinder(0.26, 0.26, 0.2, 8).rotatedY(off), [0, h - 0.3 + 0.1, 0])
        k.geo(Rf, openCone(0.02, 0.36, 0.12, 8, off), [0, h - 0.06, 0])
        k.sphere(F, 0.02, [0, h - 0.02, 0], 8)
    }

    static func gazeboSquare(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let F = powder(c("frame"))
        var Rf = metal(c("roof"), 0.55, 0.4)
        Rf.double = true
        let C = canvas(c("curtain"))
        let p = w / 2 - 0.15
        let eave = h - 0.7
        for sx in [-1.0, 1] {
            for sz in [-1.0, 1] {
                k.sq(F, 0.12, 0, eave, sx * p, sz * p)
                k.blk(F, [0.24, 0.02, 0.24], [sx * p, 0, sz * p])
                drape(k, C, sx * (p - 0.18), sz * (p - 0.04), eave - 0.12)
                drape(k, C, sx * (p - 0.04), sz * (p - 0.18), eave - 0.12)
            }
        }
        apron(k, F, 2 * p + 0.12, 2 * p + 0.12, eave - 0.07, 0.16, 0.08)
        let half = w / 2
        k.geo(Rf, openCone(0.62 * SQRT2, half * SQRT2, 0.45, 4, PI / 4), [0, eave + 0.225, 0])
        k.geo(Rf, openCone(0.01, 0.8 * SQRT2, 0.27, 4, PI / 4), [0, h - 0.135, 0])
        for sx in [-1.0, 1] {
            for sz in [-1.0, 1] { k.rod(F, 0.012, [sx * 0.62, eave + 0.45, sz * 0.62], [sx * 0.62, h - 0.2, sz * 0.62], 4) }
        }
    }

    static func awning(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let A = canvas(c("fabric")), B = canvas(c("stripe")), F = powder(c("frame"))
        let zb = -d / 2, zf = d / 2
        k.rbox(F, [w, 0.16, 0.16], 0.03, [0, h - 0.08, zb + 0.08])
        let n = 12
        let sw = w / Double(n)
        let yTop = h - 0.12, yFront = 0.26
        for i in 0..<n {
            let m = i % 2 == 1 ? B : A
            let x = -w / 2 + sw / 2 + Double(i) * sw
            k.board(m, [x, yTop, zb + 0.15], [x, yFront, zf - 0.05], sw, 0.006, [1, 0, 0])
            k.box(m, [sw, 0.2, 0.006], [x, 0.1, zf - 0.003])
        }
        k.box(F, [w, 0.06, 0.07], [0, yFront, zf - 0.045])
        for s in [-1.0, 1] {
            let wall: V3 = [s * (w / 2 - 0.4), h - 0.18, zb + 0.1]
            let elbow: V3 = [s * (w / 2 - 1.1), lerp(h - 0.18, yFront, 0.45) - 0.02, lerp(zb, zf, 0.5)]
            let front: V3 = [s * (w / 2 - 0.4), yFront + 0.01, zf - 0.07]
            k.rod(F, 0.018, wall, elbow, 8)
            k.rod(F, 0.018, elbow, front, 8)
            k.sphere(F, 0.026, elbow, 8)
        }
    }

    static let shade: [String: ItemBuilder] = [
        "umbrella-market": umbrellaMarket,
        "umbrella-square": umbrellaSquare,
        "umbrella-cantilever": umbrellaCantilever,
        "sail-shade": sailTri,
        "sail-shade-square": sailSquare,
        "arbor-arch": arborArch,
        "arbor-flat": arborFlat,
        "cabana": cabana,
        "gazebo-octagon": gazeboOct,
        "gazebo-square": gazeboSquare,
        "awning-retractable": awning,
    ]
}
