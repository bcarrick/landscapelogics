// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantTrees.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Tree generators: broadleaf forms (round, oval, columnar, weeping, vase, spreading, multi-stem),
// conifers (pyramidal, columnar, pine) and palms (fan, feather). Port of src/plants/gen/trees.ts.

import Foundation
import simd

/// Distance along a ray (from inside) to the envelope surface.
private func rayEnv(_ env: Env, _ o: V3, _ d: V3) -> Double {
    let oo = (o - env.c) / env.r, dd = d / env.r
    let a = simd_dot(dd, dd), b = 2 * simd_dot(oo, dd), c = simd_dot(oo, oo) - 1
    let disc = b * b - 4 * a * c
    if disc < 0 { return 0.3 * max(env.r.x, env.r.y) }
    return max(0.05, (-b + disc.squareRoot()) / (2 * a))
}

@MainActor private func barkColor(_ ctx: PlantCtx, _ base: RGB) -> (Double, Double) -> RGB {
    let k = ctx.rng.range(0.9, 1.1)
    return { t, _ in mul(base, k * (0.8 + 0.25 * t)) }
}

private struct Preset {
    var base: (Double, Double)
    var scaffold: (Int, Int)
    var angle: (Double, Double)
    var leader: Double
    var rise: Double
    var trunks: (Int, Int)
}

private let PRESETS: [String: Preset] = [
    "round-tree": Preset(base: (0.28, 0.36), scaffold: (5, 7), angle: (40, 60), leader: 0.55, rise: 0.15, trunks: (1, 1)),
    "oval-tree": Preset(base: (0.22, 0.3), scaffold: (6, 8), angle: (25, 42), leader: 0.75, rise: 0.12, trunks: (1, 1)),
    "columnar-tree": Preset(base: (0.1, 0.18), scaffold: (8, 10), angle: (10, 22), leader: 0.92, rise: 0.08, trunks: (1, 1)),
    "vase-tree": Preset(base: (0.24, 0.32), scaffold: (4, 6), angle: (22, 38), leader: 0.05, rise: 0.12, trunks: (1, 1)),
    "spreading-tree": Preset(base: (0.22, 0.3), scaffold: (5, 7), angle: (55, 76), leader: 0.35, rise: 0.22, trunks: (1, 1)),
    "multi-stem-tree": Preset(base: (0.22, 0.32), scaffold: (3, 4), angle: (28, 50), leader: 0.45, rise: 0.12, trunks: (3, 5)),
]

@MainActor func buildBroadleaf(_ ctx: PlantCtx) {
    let def = ctx.def
    if def.form == "weeping-tree" { return buildWeeping(ctx) }
    let rng = ctx.rng, H = ctx.H, R = ctx.R, hi = ctx.hi
    let P = PRESETS[def.form] ?? PRESETS["round-tree"]!
    let small = H < 4
    let crownBase = H * rng.range(P.base.0, P.base.1) * (small ? 0.7 : 1)
    var env = Env(c: v3(0, (crownBase + H) / 2, 0), r: v3(R, max(0.2, (H - crownBase) / 2), R))
    if def.form == "vase-tree" { env.c.y += env.r.y * 0.08 }
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let bcol = barkColor(ctx, ctx.bark)
    let nTrunks = rng.int(P.trunks.0, P.trunks.1)
    let rt = min(0.8, max(0.025, 0.012 * H + 0.006 * ctx.S)) * (nTrunks > 1 ? 0.6 : 1)
    let winter = ctx.leaf == nil
    let radT = hi ? 9 : 6, radB = hi ? 6 : 4, radS = hi ? 4 : 3
    var anchors: [Clump] = []
    let clumpR = max(env.r.x, env.r.y) * (def.form == "columnar-tree" ? 0.42 : 0.36)
    var lean0 = randDir(rng)
    lean0.y = 0
    let lean = nrmz(lean0) * rng.range(0, 0.05)
    for ti in 0..<nTrunks {
        let az0 = Double(ti) / Double(nTrunks) * .pi * 2 + rng.range(-0.4, 0.4)
        let out = v3(cos(az0), 0, sin(az0))
        let base = nTrunks > 1 ? out * min(0.25, R * 0.06) : v3()
        let tilt = nTrunks > 1 ? out * rng.range(0.15, 0.4) : lean
        let topY = crownBase + (H - crownBase) * max(0.05, P.leader) * (nTrunks > 1 ? rng.range(0.8, 1.05) : 1)
        let nPts = hi ? 6 : 4
        var path: [V3] = []
        for i in 0..<nPts {
            let t = Double(i) / Double(nPts - 1)
            let y = -0.05 + (topY + 0.05) * t
            let wob = t > 0 && t < 1 ? 0.04 * rt * 4 * rng.normal() : 0
            path.append(v3(base.x + tilt.x * y + wob, y, base.z + tilt.z * y + wob * 0.7))
        }
        let radii = path.indices.map { rt * (1 - 0.55 * (Double($0) / Double(nPts - 1))) }
        var to = TubeOpts(); to.flare = nTrunks > 1 ? 0.25 : 0.5
        tube(bark, path, radii, radT, bcol, to)
        let ns = rng.int(P.scaffold.0, P.scaffold.1)
        for k in 0..<ns {
            let yA = crownBase * 0.95 + (topY - crownBase * 0.95) * (def.form == "vase-tree" ? rng.range(0.85, 1) : 0.08 + 0.85 * (Double(k) / Double(max(1, ns - 1))))
            let tA = min(1, max(0, (yA + 0.05) / (topY + 0.05)))
            let start = lerpPath(path, tA)
            let az = Double(k) * 2.39996 + az0 + rng.range(-0.35, 0.35)
            var d = dirFromAngles(az, degToRad(rng.range(P.angle.0, P.angle.1)))
            if nTrunks > 1 { d = nrmz(d + out * 0.5) }
            let L = rayEnv(env, start, d) * rng.range(0.68, 0.88)
            let rise = UP * (L * P.rise)
            let wav = def.form == "spreading-tree" ? UP * (L * 0.1 * rng.normal()) : v3()
            let sPath = bezier(start, start + d * (L * 0.5) + wav, start + d * L + rise, hi ? 4 : 3)
            let r0 = radii[min(radii.count - 1, Int((tA * Double(radii.count - 1)).rounded()))] * rng.range(0.5, 0.65)
            tube(bark, sPath, sPath.indices.map { r0 * (1 - 0.72 * (Double($0) / Double(sPath.count - 1))) }, radB, bcol)
            anchors.append(Clump(c: sPath[sPath.count - 1], r: clumpR * rng.range(0.8, 1.1)))
            let n2 = rng.int(2, 3)
            for _ in 0..<n2 {
                let t2 = rng.range(0.4, 0.85)
                let q = lerpPath(sPath, t2)
                let rd = randDir(rng) * 0.8
                let d2 = nrmz(d + rd + nrmz(v3(q.x - env.c.x, 0, q.z - env.c.z)) * 0.3 + v3(0, 0.25, 0))
                let L2 = min(rayEnv(env, q, d2) * rng.range(0.5, 0.8), L * 0.7)
                let e2 = q + d2 * L2
                let p2 = bezier(q, q + d2 * (L2 * 0.5) + v3(0, L2 * 0.08, 0), e2, 2)
                let r2 = r0 * 0.5 * (1 - t2 * 0.5)
                tube(bark, p2, [r2, r2 * 0.6, r2 * 0.25], radS, bcol)
                anchors.append(Clump(c: e2, r: clumpR * rng.range(0.7, 1)))
                if rng.chance(0.3) { anchors.append(Clump(c: p2[1], r: clumpR * 0.7)) }
                if winter {
                    for _ in 0..<3 {
                        let d3 = nrmz(d2 + randDir(rng) * 0.9 + v3(0, 0.3, 0))
                        let L3 = L2 * rng.range(0.35, 0.6)
                        let o = lerpPath(p2, rng.range(0.5, 1))
                        tube(bark, [o, o + d3 * L3], [r2 * 0.35, r2 * 0.08], 3, bcol)
                    }
                }
            }
        }
        if P.leader > 0.3 { anchors.append(Clump(c: path[path.count - 1] + v3(0, clumpR * 0.4, 0), r: clumpR)) }
    }
    let area = Double.pi * 4 * pow((env.r.x + env.r.y + env.r.z) / 3, 2)
    let N0 = Int((min(460, max(200, 150 + 12 * (env.r.x * 2 + env.r.y))) * ctx.q).rounded())
    var shell: [ShellPt] = []
    if ctx.leaf != nil {
        var o = PlantCtx.FillOpts(); o.cover = 2.4 * ctx.leafDensity
        shell = ctx.fillClumps(anchors, env, Int((Double(N0) * ctx.leafDensity).rounded()), o)
    } else {
        shell = anchors.map { ShellPt(p: $0.c, n: nrmz($0.c - env.c)) }
    }
    if ctx.bloom {
        let w = (2.4 * area / Double(N0)).squareRoot()
        let early = ctx.leafDensity < 0.5
        let dens = ctx.tr.flowerDensity
        let pts = shell.count > 10 ? shell : anchorShell(ctx, anchors, env)
        let size = w * (ctx.tr.flower == .blossom || ctx.tr.flower == .cluster ? 0.75 : 0.45) * ctx.tr.flowerScale
        ctx.addFlowers(pts, Int((Double(N0) * (early ? 0.7 : 0.28) * dens * (ctx.tr.flower == .trumpet ? 0.5 : 1)).rounded()), size, env)
    }
    ctx.addFruit(!shell.isEmpty ? shell : anchorShell(ctx, anchors, env), Int((min(45, max(12, R * 8)) * ctx.q).rounded()))
}

@MainActor private func anchorShell(_ ctx: PlantCtx, _ anchors: [Clump], _ env: Env) -> [ShellPt] {
    var out: [ShellPt] = []
    for a in anchors {
        for _ in 0..<6 {
            let d = randDir(ctx.rng)
            let p = a.c + d * (a.r * 0.9)
            if envDist(env, p) > 0.7 { out.append(ShellPt(p: p, n: d)) }
        }
    }
    return out
}

@MainActor private func buildWeeping(_ ctx: PlantCtx) {
    let rng = ctx.rng, H = ctx.H, R = ctx.R, hi = ctx.hi
    let small = H < 4
    let trunkTop = H * (small ? rng.range(0.28, 0.4) : rng.range(0.42, 0.55))
    let env = Env(c: v3(0, H * 0.55, 0), r: v3(R, H * 0.47, R))
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let bcol = barkColor(ctx, ctx.bark)
    let rt = min(0.6, max(0.03, 0.013 * H + 0.006 * ctx.S))
    let tilt = rng.range(-0.05, 0.05)
    let path = [v3(0, -0.05, 0), v3(tilt * trunkTop * 0.5, trunkTop * 0.5, 0), v3(tilt * trunkTop, trunkTop, 0.02)]
    var to = TubeOpts(); to.flare = 0.4
    tube(bark, path, [rt, rt * 0.8, rt * 0.6], hi ? 8 : 6, bcol, to)
    let ns = rng.int(5, 7)
    var strands: [[V3]] = []
    for k in 0..<ns {
        let az = Double(k) * 2.39996 + rng.range(-0.3, 0.3)
        let dirH = v3(cos(az), 0, sin(az))
        let s = path[2]
        let peak = v3(dirH.x * R * 0.45, H * rng.range(0.82, 0.92), dirH.z * R * 0.45)
        let e0 = rng.range(0.8, 0.95), ey = H * rng.range(0.35, 0.6), e1 = rng.range(0.8, 0.95)
        let end = v3(dirH.x * R * e0, ey, dirH.z * R * e1)
        let sp = bezier(s, peak, end, hi ? 5 : 3)
        tube(bark, sp, sp.indices.map { rt * 0.45 * (1 - 0.75 * (Double($0) / Double(sp.count - 1))) }, hi ? 5 : 4, bcol)
        let nst = hi ? 5 : 3
        for _ in 0..<nst {
            let q = lerpPath(sp, rng.range(0.25, 1))
            let outward = nrmz(v3(q.x, 0, q.z))
            let bottom = max(0.08, H * rng.range(small ? 0.02 : 0.06, 0.3))
            var e = q + outward * (R * rng.range(0.05, 0.2))
            e.y = bottom
            let st = bezier(q, q + outward * (R * 0.15) + v3(0, H * 0.05, 0), e, 3)
            strands.append(st)
            if ctx.leaf == nil { tube(bark, st, [rt * 0.12, rt * 0.08, rt * 0.05, rt * 0.02], 3, bcol) }
        }
    }
    let b = ctx.bucket(ctx.leafKey, "foliage")
    var shell: [ShellPt] = []
    if ctx.leaf != nil {
        let N = Int((min(440, 160 + 14 * (R * 2 + H * 0.5)) * ctx.q * ctx.leafDensity).rounded())
        let perStrand = max(2, Int((Double(N) * 0.7 / Double(strands.count)).rounded()))
        let w = (2.6 * .pi * 4 * pow((R * 2 + H * 0.47) / 3, 2) / Double(max(40, N))).squareRoot() * ctx.tr.leafScale.squareRoot()
        for st in strands {
            for _ in 0..<perStrand {
                let p = lerpPath(st, rng.range(0.1, 1)) + randDir(rng) * (w * 0.25)
                let jx = rng.normal() * 0.3, jz = rng.normal() * 0.3
                let out = nrmz(nrmz(v3(p.x, 0, p.z)) + v3(jx, 0, jz))
                ctx.foliageCard(b, p, out, v3(0, -1, 0), w * 0.8, w * 1.5, env, true, ctx.leafCellRect(), ctx.leafTint())
                shell.append(ShellPt(p: p, n: out))
            }
        }
        let domeN = Int((Double(N) * 0.3).rounded())
        let cr = min(R * 0.5, H * 0.22)
        let clumps = [Clump(c: v3(0, H * 0.78 - cr * 0.3, 0), r: cr), Clump(c: v3(R * 0.3, H * 0.72 - cr * 0.3, 0), r: cr * 0.85),
                      Clump(c: v3(-R * 0.3, H * 0.72 - cr * 0.3, R * 0.2), r: cr * 0.85)]
        var o = PlantCtx.FillOpts(); o.upBias = -0.2
        shell += ctx.fillClumps(clumps, env, domeN, o)
    } else {
        shell = strands.map { ShellPt(p: $0[$0.count - 1], n: nrmz(v3($0[3].x, 0, $0[3].z))) }
    }
    if ctx.bloom { ctx.addFlowers(shell, Int((140 * ctx.q * ctx.tr.flowerDensity).rounded()), max(0.2, R * 0.18), env) }
    ctx.addFruit(shell, Int((20 * ctx.q).rounded()))
}

// MARK: - Conifers

@MainActor func buildPyramidal(_ ctx: PlantCtx) {
    let rng = ctx.rng, H = ctx.H, R = ctx.R, hi = ctx.hi
    let yb = H * rng.range(0.03, 0.1)
    let env = Env(c: v3(0, H * 0.4, 0), r: v3(R, H * 0.58, R))
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let bcol = barkColor(ctx, ctx.bark)
    let rt = min(0.7, max(0.025, 0.01 * H + 0.012 * ctx.S))
    let lx = rng.range(-0.02, 0.02), lz = rng.range(-0.02, 0.02)
    let lean = v3(lx, 0, lz)
    let trunkPts = [0, 0.3, 0.65, 0.97].map { t in v3(lean.x * H * t, -0.05 + (H * 0.97 + 0.05) * t, lean.z * H * t) }
    var to = TubeOpts(); to.flare = 0.3
    tube(bark, trunkPts, [rt, rt * 0.7, rt * 0.35, rt * 0.08], hi ? 8 : 5, bcol, to)
    let nW = Int((min(15, max(6, H / (0.4 + 0.03 * H))) * (hi ? 1 : 0.65)).rounded())
    let nb = hi ? 6 : 4
    let leafy = ctx.leaf != nil
    let b = ctx.bucket(ctx.leafKey, "foliage")
    var shell: [ShellPt] = []
    let profile: (Double) -> Double = { h in R * pow(max(0, 1 - h), 0.92) }
    for i in 0..<nW {
        let h = pow(Double(i) / Double(nW), 0.95)
        let y = yb + (H * 0.94 - yb) * h
        let L0 = profile(h)
        for j in 0..<nb {
            let az = Double(j) / Double(nb) * .pi * 2 + Double(i) * 0.7 + rng.range(-0.25, 0.25)
            let droop = rng.range(0.05, 0.3) * (1 - h)
            let dir = v3(cos(az) * cos(droop), -sin(droop), sin(az) * cos(droop))
            let L = L0 * rng.range(0.72, 0.88)
            let start = v3(lean.x * y, y, lean.z * y)
            let end = start + dir * L + v3(0, L * 0.08, 0)
            if !leafy || h < 0.5 {
                tube(bark, [start, lerp3(start, end, 0.55) + v3(0, -L * 0.04, 0), end], [rt * 0.25 * (1 - h) + 0.008, rt * 0.12 + 0.005, 0.004], 3, bcol)
            }
            if !leafy { continue }
            let side = nrmz(v3(-dir.z, 0, dir.x))
            let nc = hi ? 3 : 2
            for c in 0..<nc {
                let t = nc == 3 ? [0.38, 0.68, 0.95][c] : [0.5, 0.9][c]
                var p = lerp3(start, end, t)
                let w = max(0.12, L * 0.85 * (1.15 - 0.35 * t))
                p.y = max(p.y, w * 0.4)
                let tint = ctx.leafTint()
                let rect = ctx.leafCellRect()
                for s in [-1.0, 1.0] {
                    let f = nrmz(UP * 0.6 + side * (0.8 * s))
                    ctx.foliageCard(b, p, f, dir, w, w * 1.05, env, false, rect, tint)
                }
                if t > 0.8 { shell.append(ShellPt(p: p, n: nrmz(dir + v3(0, 0.3, 0)))) }
            }
        }
    }
    if leafy {
        // Spire and a dark core so the cone reads solid.
        let spireW = max(0.15, R * 0.35)
        for k in 0..<3 {
            let kk = Double(k)
            let p = v3(lean.x * H, H - spireW * (0.55 + kk * 0.75), lean.z * H)
            ctx.foliageCard(b, p, v3(cos(kk * 2.1), 0, sin(kk * 2.1)), UP, spireW * (0.8 + kk * 0.3), spireW * 1.2, env, true, ctx.leafCellRect(), ctx.leafTint())
        }
        let core = mul(ctx.leaf!, 0.35)
        gridSurface(bark, hi ? 8 : 6, 3, { u, v in
            let y = yb + (H * 0.85 - yb) * v
            let r = profile((y - yb) / (H - yb)) * 0.62
            return v3(cos(u * .pi * 2) * r + lean.x * y, y, sin(u * .pi * 2) * r + lean.z * y)
        }, { _, _, _ in core })
    }
    if ctx.bloom { ctx.addFlowers(shell, Int((60 * ctx.q).rounded()), max(0.1, R * 0.15), env) }
    ctx.addFruit(shell, Int((min(40, 10 + R * 6) * ctx.q).rounded()))
}

@MainActor func buildColumnar(_ ctx: PlantCtx) {
    let rng = ctx.rng, H = ctx.H, R = ctx.R, hi = ctx.hi
    let noise = ValueNoise2D(ctx.seed ^ 0x5bd1)
    let twisted = ctx.def.botanical.contains("Torulosa")
    let amp = twisted ? 0.45 : 0.18
    let y0 = H * 0.03
    let prof: (Double) -> Double = { h in pow(max(0, 1 - pow(h, 2.4)), 0.55) * (0.78 + 0.22 * min(1, h / 0.12)) }
    let surf: (Double, Double) -> V3 = { u, v in
        let n = noise.fbm(u * 5, v * max(2, H * 1.2), 3, 5)
        let r = R * prof(v) * (1 + amp * (n - 0.5) * 2)
        let y = y0 + (H - y0) * v
        return v3(cos(u * .pi * 2) * r, y, sin(u * .pi * 2) * r)
    }
    let env = Env(c: v3(0, H * 0.5, 0), r: v3(R, H * 0.5, R))
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    tube(bark, [v3(0, -0.05, 0), v3(0, y0 + 0.2, 0)], [R * 0.13, R * 0.1], 6, barkColor(ctx, ctx.bark))
    guard let leaf = ctx.leaf else { return }
    let shellB = ctx.bucket("shell:" + ctx.tr.shell.rawValue, "foliage")
    let tile = 0.35
    gridSurface(shellB, hi ? 16 : 10, hi ? 14 : 8, surf, { _, u, v in
        let n = noise.noise(u * 9, v * H * 2)
        return mul(leaf, (0.62 + 0.45 * n) * (0.75 + 0.3 * v))
    }, (Double(max(2, Int((2 * .pi * R / tile).rounded()))), Double(max(2, Int((H / tile).rounded())))))
    let b = ctx.bucket(ctx.leafKey, "foliage2")
    let N = Int(((hi ? 90.0 : 40.0) * min(1.3, max(0.5, H / 4))).rounded())
    let w = min(R * 0.55, 1.2, max(0.08, (2 * .pi * R * H * 0.9 / Double(N)).squareRoot() * 0.9))
    var pts: [ShellPt] = []
    for _ in 0..<N {
        let u = rng.float(), v = pow(rng.float(), 0.85) * 0.97
        let p = surf(u, v) * v3(0.97, 1, 0.97)
        let n = nrmz(v3(cos(u * .pi * 2), 0.3, sin(u * .pi * 2)))
        ctx.foliageCard(b, p, n + randDir(rng) * 0.4, UP + n * 0.4, w, w * 1.15, env, true, ctx.leafCellRect(), ctx.leafTint(), 0.5)
        pts.append(ShellPt(p: p, n: n))
    }
    if ctx.bloom { ctx.addFlowers(pts, Int((30 * ctx.q).rounded()), max(0.08, R * 0.25), env) }
    ctx.addFruit(pts, Int((16 * ctx.q).rounded()))
}

@MainActor func buildPine(_ ctx: PlantCtx) {
    let rng = ctx.rng, H = ctx.H, R = ctx.R, hi = ctx.hi
    let umbrella = ctx.S >= 0.75 * H
    let crownBase = H * (umbrella ? 0.55 : rng.range(0.28, 0.42)) * (H < 3 ? 0.4 : 1)
    let env = Env(c: v3(0, (crownBase + H) / 2, 0), r: v3(R, (H - crownBase) / 2 + 0.3, R))
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let bcol = barkColor(ctx, ctx.bark)
    let rt = min(0.8, max(0.03, 0.012 * H + 0.01 * ctx.S))
    let lx = rng.range(-0.05, 0.05), lz = rng.range(-0.05, 0.05)
    let lean = v3(lx, 0, lz)
    let top = H * 0.93
    let trunk = [0, 0.25, 0.5, 0.75, 1].map { t in
        v3(lean.x * top * t + (t > 0 ? rng.normal() * rt * 0.4 : 0), -0.05 + (top + 0.05) * t, lean.z * top * t)
    }
    var to = TubeOpts(); to.flare = 0.35
    tube(bark, trunk, [rt, rt * 0.8, rt * 0.6, rt * 0.35, rt * 0.1], hi ? 8 : 6, bcol, to)
    let nb = hi ? 12 : 8
    let tuftR = min(2.8, max(0.25, R * 0.3))
    var tufts: [V3] = []
    for k in 0..<nb {
        let h = umbrella ? 0.55 + 0.45 * (Double(k) / Double(nb)) : Double(k) / Double(nb)
        let y = crownBase + (top - crownBase) * (umbrella ? rng.range(0.7, 1) : h)
        let prof = umbrella ? R * rng.range(0.55, 0.95) : R * (0.5 + 0.5 * sin(.pi * min(1, 0.25 + h * 0.85))) * (1 - 0.6 * h)
        let az = Double(k) * 2.39996 + rng.range(-0.4, 0.4)
        let elev = degToRad(umbrella ? rng.range(20, 45) : rng.range(-12, 25))
        let dir = v3(cos(az) * cos(elev), sin(elev), sin(az) * cos(elev))
        let start = lerpPath(trunk, (y + 0.05) / (top + 0.05))
        let L = max(tuftR, prof - tuftR * 0.5) * rng.range(0.8, 1)
        let end = start + dir * L + v3(0, L * 0.12, 0)
        let bp = bezier(start, start + dir * (L * 0.5) + v3(0, rng.normal() * L * 0.06, 0), end, hi ? 3 : 2)
        tube(bark, bp, bp.indices.map { rt * 0.35 * (1 - 0.8 * (Double($0) / Double(bp.count - 1))) }, hi ? 5 : 4, bcol)
        tufts.append(end)
        let subs = rng.int(1, 2)
        for _ in 0..<subs {
            let q = lerpPath(bp, rng.range(0.55, 0.85))
            let jx = rng.normal() * 0.7, jz = rng.normal() * 0.7
            let d2 = nrmz(dir + v3(jx, 0.25, jz))
            let e2 = q + d2 * (L * rng.range(0.25, 0.4))
            tube(bark, [q, e2], [rt * 0.12, rt * 0.04], 3, bcol)
            tufts.append(e2)
        }
    }
    tufts.append(trunk[trunk.count - 1] + v3(0, tuftR * 0.3, 0))
    if ctx.leaf == nil { return }
    let b = ctx.bucket(ctx.leafKey, "foliage")
    let per = hi ? 7 : 4
    var pts: [ShellPt] = []
    for t in tufts {
        for _ in 0..<per {
            var d = randDir(rng)
            d.y *= 0.55
            let p = t + d * (tuftR * rng.range(0.2, 0.9))
            let f = nrmz(d + v3(0, 0.7, 0))
            ctx.foliageCard(b, p, f, d + v3(0, 0.5, 0), tuftR * 1.2, tuftR * 1.2, env, true, ctx.leafCellRect(), ctx.leafTint())
            pts.append(ShellPt(p: p, n: nrmz(d)))
        }
    }
    ctx.addFruit(pts, Int((10 * ctx.q).rounded()))
}

// MARK: - Palms

@MainActor private func fanBlade(_ ctx: PlantCtx, _ b: MeshBuilder, _ hast: V3, _ fwd: V3, _ R: Double, _ droop: Double, _ tint: RGB, _ rect: UVRect) {
    let x = nrmz(fwd)
    var side = simd_cross(x, UP)
    if lenSq(side) < 1e-6 { side = v3(1, 0, 0) }
    side = nrmz(side)
    var nrm = nrmz(simd_cross(side, x))
    if nrm.y < 0 { nrm = -nrm }
    let segA = ctx.hi ? 12 : 8, rings = ctx.hi ? 3 : 2
    let start = UInt32(b.vcount)
    for ri in 0...rings {
        let r = 0.06 + 0.94 * Double(ri) / Double(rings)
        for ai in 0...segA {
            let th = degToRad(-95 + 190 * Double(ai) / Double(segA))
            let tA = degToRad(170 - 160 * Double(ai) / Double(segA))
            let pleat = (ai % 2 == 1 ? 1.0 : -1.0) * R * 0.03 * r
            let p = hast + x * (cos(th) * R * r) + side * (sin(th) * R * r) + nrm * (pleat + R * 0.1 * r) + UP * (-droop * R * r * r)
            let cu = 0.5 + 0.46 * r * cos(tA), cv = 0.97 - 0.92 * r * sin(tA)
            let n = nrmz(nrm + x * (0.25 * r))
            b.vert(p, n, rect.0 + cu * (rect.2 - rect.0), rect.1 + cv * (rect.3 - rect.1), mul(tint, 0.8 + 0.25 * r))
        }
    }
    let row = UInt32(segA + 1)
    for ri in 0..<rings {
        b.newGroup()
        for ai in 0..<segA {
            let a = start + UInt32(ri) * row + UInt32(ai)
            b.quad(a, a + 1, a + row + 1, a + row)
        }
    }
}

@MainActor func buildPalm(_ ctx: PlantCtx) {
    let rng = ctx.rng, H = ctx.H, R = ctx.R, hi = ctx.hi, tr = ctx.tr
    let fan = ctx.def.form == "fan-palm"
    let pt = tr.palm ?? PalmTraits(trunkR: 0.2, fronds: 16, droop: 0.5, trunks: 1)
    let nT = pt.trunks < 0 ? rng.int(1, -pt.trunks) : max(1, pt.trunks)
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let leafB = ctx.bucket(ctx.leafKey, "foliage")
    let fol = ctx.leaf ?? rgb("#8a7a50")
    let layout = leafLayout(tr.leaf)
    for ti in 0..<nT {
        let Ht = ti == 0 ? H : H * rng.range(0.45, 0.9)
        let crownR = R / (nT > 1 ? 1.25 : 1)
        let Lf = crownR * (fan ? 0.95 : 1.12)
        let trunkTop = Ht < 2.5 ? Ht * 0.25 : max(Ht * 0.3, Ht - Lf * (fan ? 0.55 : 0.32 + 0.35 * (1 - pt.droop)))
        let az = rng.range(0, .pi * 2)
        let out = v3(cos(az), 0, sin(az))
        let base = nT > 1 ? out * (R * rng.range(0.04, 0.15)) : v3()
        let leanK = (nT > 1 ? rng.range(0.08, 0.25) : rng.range(0, 0.04)) + (pt.curve ?? 0.03) * rng.range(0.5, 1.2)
        let n = hi ? 8 : 5
        var path: [V3] = []
        for i in 0..<n {
            let t = Double(i) / Double(n - 1)
            let y = -0.05 + (trunkTop + 0.05) * t
            let off = leanK * trunkTop * (0.6 * t + 0.4 * t * t)
            path.append(withY(base + out * off, y))
        }
        let r0 = pt.trunkR * (nT > 1 ? 0.75 : 1) * min(1, max(0.35, trunkTop / 3 + 0.3))
        let radii = path.indices.map { i -> Double in
            let t = Double(i) / Double(n - 1)
            var r = r0 * (1 + 0.35 * max(0, 1 - t * 8)) * (1 - 0.12 * t)
            if pt.swollen { r *= 1 + 0.22 * sin(.pi * min(1, t * 1.3)) }
            if pt.crownshaft != nil && t > 0.82 { r *= 1.08 }
            return r
        }
        let cs = pt.crownshaft.map(rgb)
        var to = TubeOpts(); to.uRepeat = 2
        tube(bark, path, radii, hi ? 10 : 6, { t, _ in (cs != nil && t > 0.8) ? cs! : mul(ctx.bark, 0.85 + 0.2 * t) }, to)
        let top = path[path.count - 1]
        let nF = max(5, Int((Double(pt.fronds) / Double(nT).squareRoot() * (hi ? 1 : 0.6)).rounded()))
        let rect = cellRect(layout, pt.frondCell ?? rng.int(0, layout.cols * layout.rows - 1))
        for k in 0..<nF {
            let a = Double(k) * 2.39996 + rng.range(-0.2, 0.2)
            let frac = (Double(k) + 0.5) / Double(nF)
            let e = (fan ? 0.2 + 1.55 * frac : 0.15 + 1.35 * pow(frac, 0.85)) + rng.range(-0.1, 0.1)
            let d = dirFromAngles(a, e)
            let tint = mul(frac > 0.9 && !fan ? mix(fol, rgb("#9a8a50"), 0.4) : fol, rng.range(0.85, 1.1))
            if fan {
                let Lp = Lf * 0.42
                let pe = top + d * Lp + v3(0, -Lp * 0.1 * pt.droop, 0)
                tube(bark, [top, pe], [r0 * 0.12, r0 * 0.06], 3, { _, _ in mul(fol, 0.7) })
                let fwd = v3(d.x, d.y * 0.4, d.z)
                fanBlade(ctx, leafB, pe, lenSq(fwd) > 1e-4 ? fwd : out, Lf * 0.62, 0.15 + pt.droop * 0.5, tint, rect)
            } else {
                var pts: [V3] = [top]
                let segs = hi ? 7 : 4
                var dir = d
                let droopRate = (0.25 + 1.2 * pt.droop) / Double(segs)
                for i in 1...segs {
                    var horiz = v3(dir.x, 0, dir.z)
                    if lenSq(horiz) < 1e-6 { horiz = out }
                    horiz = nrmz(horiz)
                    let ang = acos(clamp(dir.y, -1, 1)) + droopRate * (1 + Double(i) * 0.25)
                    dir = dirFromAngles(atan2(horiz.z, horiz.x), min(.pi * 0.95, ang))
                    pts.append(pts[i - 1] + dir * (Lf / Double(segs)))
                }
                let hw = pts.indices.map { i -> Double in
                    let t = Double(i) / Double(segs)
                    return t < 0.1 ? Lf * 0.02 : Lf * 0.2 * pow(sin(.pi * (0.05 + 0.92 * t)), 0.6)
                }
                var so = StripOpts(); so.fold = pt.droop > 0.6 ? -0.35 : 0.3; so.normalHint = UP
                strip(leafB, pts, hw, rect, { t, _ in mul(tint, 0.75 + 0.35 * t) }, so)
            }
        }
        if fan && pt.skirt && trunkTop > 3 && rng.chance(0.65) {
            let dead = rgb("#8a7350")
            let skirtLen = min(trunkTop * 0.5, rng.range(1, 3.5))
            for k in 0..<(hi ? 9 : 5) {
                let a = Double(k) / 9 * .pi * 2 + rng.range(-0.2, 0.2)
                let o = v3(cos(a), 0, sin(a))
                let hp = top + o * (r0 * 1.2) + v3(0, -0.2, 0)
                fanBlade(ctx, leafB, hp, o + v3(0, -3, 0), skirtLen * 0.8, 0.05, mul(dead, rng.range(0.8, 1.1)), rect)
            }
        }
        if let fruit = ctx.fruit, ti == 0 {
            let fb = ctx.bucket("solid", "fruit")
            for _ in 0..<(hi ? 8 : 4) {
                let a = rng.range(0, .pi * 2)
                let fr = tr.fruitSize / 2
                let c = top + v3(cos(a) * r0 * 1.3, -fr * rng.range(0.5, 2), sin(a) * r0 * 1.3)
                blob(fb, c, v3(fr, fr * 1.1, fr), mul(fruit, rng.range(0.8, 1.1)))
            }
        }
    }
}
