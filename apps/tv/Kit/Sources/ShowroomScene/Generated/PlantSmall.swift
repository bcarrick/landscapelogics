// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantSmall.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Shrubs, perennials, groundcovers, grasses, ferns, vines and clipped forms (boxwood, hedge,
// topiary). Port of src/plants/gen/small.ts.

import Foundation
import simd

private func cardW(_ env: Env, _ N: Int, _ cover: Double = 2.4) -> Double {
    let a = 4 * Double.pi * pow((env.r.x + env.r.y + env.r.z) / 3, 2)
    return (cover * a / Double(max(1, N))).squareRoot()
}

private func stemRadius(_ H: Double) -> Double { min(0.05, max(0.006, 0.006 + 0.012 * H)) }
private func ri(_ x: Double) -> Int { Int(x.rounded()) }

@MainActor private func shrubFlowers(_ ctx: PlantCtx, _ shell: [ShellPt], _ env: Env, _ N: Int, _ w: Double) {
    if !ctx.bloom { return }
    let tr = ctx.tr, S = ctx.S, H = ctx.H
    let k = tr.flower
    let dens = tr.flowerDensity
    if k == .ball || k == .trumpet {
        let n = ri(min(34, max(8, 8 + 12 * S)) * dens * ctx.q)
        let size = (k == .ball ? min(0.35, max(0.08, S * 0.17)) : min(0.2, max(0.07, S * 0.09))) * tr.flowerScale
        var o = PlantCtx.FlowerOpts(); o.cross = k == .ball
        ctx.addFlowers(shell, n, size, env, o)
    } else if k == .spike || k == .plume {
        let h = min(0.4, max(0.06, H * 0.16)) * tr.flowerScale
        var o = PlantCtx.FlowerOpts(); o.aspect = 3
        ctx.addFlowers(shell, ri(Double(N) * 0.3 * dens), h / 3, env, o)
    } else {
        ctx.addFlowers(shell, ri(Double(N) * 0.45 * dens), w * 0.75 * tr.flowerScale, env)
    }
}

// MARK: - Shrubs

@MainActor func buildShrub(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, H = ctx.H, R = ctx.R
    let upright = ctx.def.form == "upright-shrub"
    let env = upright ? Env(c: v3(0, H * 0.56, 0), r: v3(R, H * 0.47, R)) : Env(c: v3(0, H * 0.47, 0), r: v3(R, H * 0.55, R))
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let sr = stemRadius(H)
    let nC = hi ? 12 : 8
    var anchors: [Clump] = []
    for i in 0..<nC {
        let z = upright ? 1 - (Double(i) + 0.5) / Double(nC) * 1.4 : 1 - (Double(i) + 0.5) / Double(nC) * 1.25
        let s = max(0, 1 - z * z).squareRoot()
        let a = Double(i) * 2.39996 + rng.range(-0.3, 0.3)
        let d = v3(cos(a) * s, z, sin(a) * s)
        var c = env.c + d * env.r * rng.range(0.45, 0.62)
        c.y = max(c.y, H * 0.15)
        anchors.append(Clump(c: c, r: min(R, H) * rng.range(0.42, 0.55)))
    }
    let nStems = hi ? 7 : 4
    let stemCol: (Double, Double) -> RGB = { t, _ in mul(ctx.bark, 0.8 + 0.3 * t) }
    for i in 0..<nStems {
        let a = anchors[(i * 3) % anchors.count].c
        let bx = rng.range(-1, 1) * R * 0.1, bz = rng.range(-1, 1) * R * 0.1
        let base = v3(bx, -0.02, bz)
        let mid = lerp3(base, a, 0.5) + v3(0, H * 0.05, 0)
        tube(bark, [base, mid, a], [sr, sr * 0.7, sr * 0.35], hi ? 4 : 3, stemCol)
        if ctx.leaf == nil {
            for _ in 0..<3 {
                let d = nrmz(nrmz(a - base) + randDir(rng) * 0.8)
                tube(bark, [a, a + d * (R * rng.range(0.3, 0.5))], [sr * 0.35, sr * 0.1], 3, stemCol)
            }
        }
    }
    let N = ri(min(215, max(120, 110 + 40 * (R + H / 2))) * ctx.q)
    let w = cardW(env, N)
    var shell: [ShellPt]
    if ctx.leaf != nil {
        var o = PlantCtx.FillOpts(); o.cover = 2.4 * ctx.leafDensity
        shell = ctx.fillClumps(anchors, env, ri(Double(N) * ctx.leafDensity), o)
    } else {
        shell = anchors.map { a in ShellPt(p: a.c + nrmz(a.c - env.c) * (a.r * 0.8), n: nrmz(a.c - env.c)) }
    }
    shrubFlowers(ctx, shell, env, N, w)
    ctx.addFruit(shell, ri(min(16, 8 + 5 * ctx.S) * ctx.q))
}

// MARK: - Perennials

@MainActor func buildFlowerMound(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi
    if ctx.tr.leaf == .bigleaf { return buildRosetteLeaves(ctx) }
    let s = ctx.sizeScale
    let H = ctx.H * s, R = ctx.R * (0.6 + 0.4 * s)
    let env = Env(c: v3(0, H * 0.4, 0), r: v3(R, H * 0.62, R))
    let nC = hi ? 9 : 6
    var clumps = [Clump(c: v3(0, H * 0.55, 0), r: min(R, H) * 0.7)]
    for i in 0..<nC {
        let a = Double(i) / Double(nC) * .pi * 2 + rng.range(-0.3, 0.3)
        let y = H * rng.range(0.3, 0.5)
        clumps.append(Clump(c: v3(cos(a) * R * 0.5, y, sin(a) * R * 0.5), r: min(R, H * 1.2) * rng.range(0.45, 0.6)))
    }
    let N = ri(min(150, max(60, 70 + 90 * R)) * ctx.q * (ctx.dormant ? 0.5 : 1))
    var fo = PlantCtx.FillOpts(); fo.minY = 0.005; fo.maxW = max(0.05, H * 0.75)
    let shell = ctx.fillClumps(clumps, env, N, fo)
    if ctx.bloom {
        let k = ctx.tr.flower
        if k == .spike {
            let h = min(0.3, max(0.05, ctx.H * 0.38)) * ctx.tr.flowerScale
            let top = shell.filter { $0.n.y > 0.2 }
            var o = PlantCtx.FlowerOpts(); o.aspect = 3; o.push = 0.1
            ctx.addFlowers(top.isEmpty ? shell : top, ri((hi ? 40 : 20) * ctx.tr.flowerDensity), h / 3, env, o)
        } else if k == .ball || k == .trumpet {
            var o = PlantCtx.FlowerOpts(); o.cross = k == .ball
            ctx.addFlowers(shell, ri((6 + 10 * ctx.S) * ctx.tr.flowerDensity * ctx.q), min(0.2, max(0.05, ctx.S * 0.15)) * ctx.tr.flowerScale, env, o)
        } else {
            ctx.addFlowers(shell.filter { $0.n.y > -0.2 }, ri(Double(N) * 0.5 * ctx.tr.flowerDensity), cardW(env, N) * 0.75 * ctx.tr.flowerScale, env)
        }
    }
}

/// Hosta-like rosette of large single leaves on petioles.
@MainActor private func buildRosetteLeaves(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi
    let s = ctx.sizeScale
    let H = ctx.H * s, R = ctx.R * (0.6 + 0.4 * s)
    let b = ctx.bucket(ctx.leafKey, "foliage")
    let env = Env(c: v3(0, H * 0.35, 0), r: v3(R, H * 0.65, R))
    let nL = ri((hi ? 22 : 12) * (ctx.dormant ? 0.5 : 1))
    let L = (R * R + H * H).squareRoot() * 0.8
    for i in 0..<nL {
        let az = Double(i) * 2.39996 + rng.range(-0.2, 0.2)
        let outer = (Double(i) + 0.5) / Double(nL)
        let horiz = v3(cos(az), 0, sin(az))
        let reach = R * (0.45 + 0.5 * outer) * rng.range(0.85, 1.05)
        let tipY = H * (0.95 - 0.55 * outer) * rng.range(0.85, 1.05)
        let p0 = v3(horiz.x * 0.02, 0.02, horiz.z * 0.02)
        let ctrl = withY(horiz * (reach * 0.35), tipY * 1.1)
        let end = withY(horiz * reach, max(0.03, tipY * 0.75))
        let pts = bezier(p0, ctrl, end, 3)
        let hw = pts.map { _ in L * 0.3 }
        let tint = ctx.leafTint()
        var so = StripOpts(); so.normalHint = UP
        so.nrm = { p, n in nrmz(n + nrmz(v3(p.x, 0.6, p.z))) }
        strip(b, pts, hw, ctx.leafCellRect(), { t, _ in mul(tint, 0.6 + 0.45 * t) }, so)
    }
    if ctx.bloom {
        let fb = ctx.bucket(ctx.flowerKey, "flowers")
        let n = hi ? 6 : 3
        for _ in 0..<n {
            let a = rng.range(0, .pi * 2)
            let top = v3(cos(a) * R * 0.25, ctx.H * rng.range(1.0, 1.15), sin(a) * R * 0.25)
            let sc = mul(ctx.leaf ?? RGB(0.3, 0.4, 0.2), 0.8)
            tube(ctx.bucket("solid", "stems"), [v3(0, 0, 0), top], [0.006, 0.004], 3, { _, _ in sc })
            let h = ctx.H * 0.4 * ctx.tr.flowerScale
            ctx.foliageCard(fb, top + v3(0, -h * 0.35, 0), v3(cos(a), 0, sin(a)), UP, h / 3, h, env, true, ctx.flowerCellRect(), ctx.flowerTint(), 0.2)
        }
    }
}

@MainActor func buildTallFlower(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, tr = ctx.tr
    let s = ctx.sizeScale
    let H = ctx.H * s, R = ctx.R
    let env = Env(c: v3(0, H * 0.18, 0), r: v3(R * 0.8, max(0.05, H * 0.28), R * 0.8))
    var basal: [Clump] = []
    for i in 0..<5 {
        let a = Double(i) / 5 * .pi * 2
        basal.append(Clump(c: v3(cos(a) * R * 0.35, H * 0.14, sin(a) * R * 0.35), r: max(0.05, min(R * 0.5, H * 0.25))))
    }
    var fo = PlantCtx.FillOpts(); fo.minY = 0.005; fo.cover = 2.6
    ctx.fillClumps(basal, env, ri((hi ? 55 : 28) * (ctx.dormant ? 0.5 : 1)), fo)
    if ctx.dormant { return }
    let nS = max(4, ri(min(28, 8 + 14 * ctx.S) * ctx.q))
    let sr = min(0.02, 0.004 + 0.004 * H)
    let stemB = ctx.bucket("solid", "stems")
    let leafB = ctx.bucket(ctx.leafKey, "foliage")
    let flB = ctx.bucket(ctx.flowerKey, "flowers")
    let stemCol = mul(ctx.leaf ?? rgb("#6a7a40"), 0.75)
    let envF = Env(c: v3(0, H * 0.6, 0), r: v3(R, H * 0.5, R))
    let k = tr.flower
    let lw = max(0.03, min(0.2, H * 0.12)) * tr.leafScale.squareRoot()
    for _ in 0..<nS {
        let a = rng.range(0, .pi * 2), rr = R * 0.3 * rng.float().squareRoot()
        let base = v3(cos(a) * rr, 0, sin(a) * rr)
        let out = v3(cos(a), 0, sin(a))
        let spikeK = k == .spike || k == .plume ? 0.78 : 0.95
        let reach = R * rng.range(0.1, 0.45)
        let top = withY(base + out * reach, H * rng.range(0.75, 1) * spikeK)
        let mid = lerp3(base, top, 0.5) + out * (-R * 0.05)
        tube(stemB, [base, mid, top], [sr, sr * 0.8, sr * 0.6], 3, { _, _ in stemCol })
        if ctx.leaf != nil {
            for _ in 0..<2 {
                let p = lerp3(base, top, rng.range(0.25, 0.6))
                var d = randDir(rng)
                d.y = 0.3
                d = nrmz(d)
                ctx.foliageCard(leafB, p + d * (lw * 0.4), nrmz(simd_cross(d, UP)), d, lw * 0.6, lw, envF, false, ctx.leafCellRect(), ctx.leafTint(), 0.4)
            }
        }
        if !ctx.bloom { continue }
        let tint = ctx.flowerTint()
        if k == .spike || k == .plume {
            let h = min(0.5, max(0.06, ctx.H * 0.3)) * tr.flowerScale
            ctx.foliageCard(flB, top + v3(0, h * 0.25, 0), out, UP + out * 0.1, h / 3, h, envF, true, ctx.flowerCellRect(), tint, 0.2)
        } else {
            let size = (k == .daisy ? 0.09 : k == .trumpet ? 0.16 : k == .ball ? 0.11 : 0.09) * tr.flowerScale * min(1.4, max(0.6, ctx.S / 0.6))
            let facing = nrmz(out * 0.6 + v3(0, 0.8, 0))
            ctx.foliageCard(flB, top + v3(0, size * 0.15, 0), facing, UP, size, size, envF, k == .ball, ctx.flowerCellRect(), tint, 0.15)
        }
    }
}

// MARK: - Groundcover

@MainActor func buildGroundcover(_ ctx: PlantCtx) {
    let rng = ctx.rng
    if ctx.tr.leaf == .grass { return buildGrass(ctx, mat: true) }
    let R = ctx.R, H = max(0.03, ctx.H * (ctx.dormant ? 0.6 : 1))
    let noise = ValueNoise2D(ctx.seed ^ 0x9e37)
    let N = ri(min(200, max(50, 40 + 160 * R)) * ctx.q)
    let w = (2.4 * .pi * R * R / Double(N)).squareRoot() * ctx.tr.leafScale.squareRoot()
    let env = Env(c: v3(0, H * 0.2, 0), r: v3(R, max(0.05, H), R))
    let b = ctx.bucket(ctx.leafKey, "foliage")
    var shell: [ShellPt] = []
    for _ in 0..<N {
        let a = rng.range(0, .pi * 2)
        let edge = 0.78 + 0.3 * noise.noise(cos(a) * 2 + 5, sin(a) * 2 + 5)
        let rr = R * rng.float().squareRoot() * edge
        let py = H * rng.range(0.3, 0.8) * (1 - 0.4 * (rr / R)) + min(H * 0.3, w * 0.1)
        let p = v3(cos(a) * rr, py, sin(a) * rr)
        let tilt = min(0.45, (H / w) * 0.4)
        let fx = rng.normal() * tilt, fz = rng.normal() * tilt
        let facing = nrmz(v3(fx, 1, fz))
        let up = v3(cos(a), 0, sin(a))
        let cross = rng.chance(0.25)
        ctx.foliageCard(b, p, facing, up, w, w, env, cross, ctx.leafCellRect(), ctx.leafTint(), 0.5)
        shell.append(ShellPt(p: p, n: v3(0, 1, 0)))
    }
    if ctx.bloom {
        var o = PlantCtx.FlowerOpts(); o.cross = false; o.push = 0.05
        ctx.addFlowers(shell, ri(Double(N) * 0.5 * ctx.tr.flowerDensity), w * 0.7 * ctx.tr.flowerScale, env, o)
    }
}

// MARK: - Grasses and ferns

@MainActor func buildGrass(_ ctx: PlantCtx, mat: Bool = false) {
    let rng = ctx.rng, hi = ctx.hi, tr = ctx.tr, def = ctx.def
    let habit = tr.grass
    let s = ctx.sizeScale
    let hasPlume = def.category == "grass" && def.flower != nil
    let strapFlowers = habit == .strap && def.flower != nil && !mat
    let H = ctx.H * s
    let Hf = H * (hasPlume ? 0.72 : strapFlowers ? 0.6 : 1)
    let R = ctx.R * (0.55 + 0.45 * s)
    let leafB = ctx.bucket(ctx.leafKey, "foliage")
    let env = Env(c: v3(0, Hf * 0.45, 0), r: v3(R, max(0.05, Hf * 0.6), R))
    let base0: [GrassHabit: Double] = [.upright: 44, .arching: 46, .tuft: 52, .strap: 26]
    var centers: [V3] = []
    if mat {
        let n = hi ? 9 : 5
        for _ in 0..<n {
            let a = rng.range(0, .pi * 2), rr = ctx.R * 0.8 * rng.float().squareRoot()
            centers.append(v3(cos(a) * rr, 0, sin(a) * rr))
        }
    } else { centers.append(v3()) }
    let perCenter = max(6, ri(base0[habit]! * ctx.q * (ctx.dormant ? 0.6 : 1) / Double(centers.count)))
    let segs = mat ? 3 : hi ? 4 : 3
    let crown = mat ? 0.03 : ctx.S * 0.12
    let halfW = habit == .strap ? min(0.04, max(0.012, 0.01 + 0.02 * ctx.S)) : min(0.06, max(0.012, ctx.S * 0.045))
    let reachMax = mat ? max(0.06, ctx.R * 0.35) : R
    let hMax = mat ? max(0.03, ctx.H) : Hf
    let layout = leafLayout(.grass)
    for c0 in centers {
        for _ in 0..<perCenter {
            let a = rng.range(0, .pi * 2), rr = crown * rng.float().squareRoot()
            let base = c0 + v3(cos(a) * rr, 0, sin(a) * rr)
            let az = rng.range(0, .pi * 2)
            var th0: Double, dth: Double
            switch habit {
            case .upright: th0 = rng.range(0.03, 0.3); dth = rng.range(0.15, 0.45)
            case .tuft: th0 = rng.range(0.08, 1.3); dth = rng.range(0.15, 0.5)
            case .strap: th0 = rng.range(0.25, 0.95); dth = rng.range(0.5, 1.2)
            case .arching: th0 = rng.range(0.15, 0.85); dth = rng.range(0.7, 1.6)
            }
            var raw: [V3] = [v3()]
            for k in 1...segs {
                let t = Double(k) / Double(segs)
                let ang = min(.pi * 0.85, th0 + dth * pow(t, 1.5))
                raw.append(raw[k - 1] + dirFromAngles(az, ang) * (1 / Double(segs)))
            }
            var maxY = 0.01, maxH = 0.01
            for p in raw { maxY = max(maxY, p.y); maxH = max(maxH, hypot(p.x, p.z)) }
            let sa = hMax * rng.range(0.7, 1.05) / maxY
            let sb = reachMax * rng.range(0.8, 1.05) / maxH
            let sc = min(sa, sb)
            let pts = raw.map { $0 * sc + base }
            let tint = ctx.leafTint()
            let tipK = ctx.season == "fall" || ctx.season == "winter" ? 1.2 : 1.05
            let rect = cellRect(layout, habit == .strap ? 3 : rng.int(0, 2))
            let outward = nrmz(v3(cos(az), 0.8, sin(az)))
            var so = StripOpts()
            so.twist = rng.range(-0.7, 0.7)
            so.normalHint = outward
            so.nrm = { _, n in nrmz(n * 0.4 + outward) }
            strip(leafB, pts, pts.map { _ in halfW }, rect, { t, _ in mul(tint, 0.55 + (tipK - 0.55) * t) }, so)
        }
    }
    if mat { return }
    if hasPlume && ctx.plumes {
        let counts: [GrassHabit: Double] = [.upright: 24, .arching: 16, .tuft: 12, .strap: 0]
        let np = ri(counts[habit]! * ctx.q * tr.flowerDensity)
        let cloud = (tr.flowerCells ?? [0])[0] == 2
        let straw = mix(ctx.flowerBase, rgb("#d8c8a0"), ctx.bloom ? 0.1 : 0.65)
        let b = ctx.bucket(ctx.flowerKey, "flowers")
        for _ in 0..<max(0, np) {
            let a = rng.range(0, .pi * 2)
            let tilt = habit == .upright ? rng.range(0.02, 0.18) : rng.range(0.15, 0.5)
            let dir = dirFromAngles(a, tilt)
            let bottom = Hf * 0.35
            let topY = H * rng.range(0.82, 1.0)
            let hgt = (topY - bottom) / max(0.3, dir.y)
            let wdt = (hgt / 4) * (cloud ? 2.2 : 1) * tr.flowerScale
            let center = v3(cos(a) * ctx.S * 0.06, bottom, sin(a) * ctx.S * 0.06) + dir * (hgt / 2)
            ctx.foliageCard(b, center, v3(-sin(a), 0, cos(a)), dir, wdt, hgt, env, true, ctx.flowerCellRect(), mul(straw, rng.range(0.9, 1.08)), 0.15)
        }
    }
    if strapFlowers && ctx.bloom {
        let stemB = ctx.bucket("solid", "stems")
        let n = hi ? 8 : 4
        let k = tr.flower
        let b = ctx.bucket(ctx.flowerKey, "flowers")
        for _ in 0..<n {
            let a = rng.range(0, .pi * 2)
            let out = v3(cos(a), 0, sin(a))
            let reach = R * rng.range(0.1, 0.35)
            let top = withY(out * reach, H * rng.range(0.8, 1))
            let sc = mul(ctx.leaf ?? RGB(0.3, 0.4, 0.2), 0.8)
            tube(stemB, [v3(0, 0, 0), top], [0.006, 0.004], 3, { _, _ in sc })
            let tint = ctx.flowerTint()
            if k == .spike {
                let h = max(0.06, ctx.H * 0.3) * tr.flowerScale
                ctx.foliageCard(b, top + v3(0, -h * 0.3, 0), out, UP, h / 3, h, env, true, ctx.flowerCellRect(), tint, 0.1)
            } else if k == .ball {
                let sz = 0.16 * tr.flowerScale
                ctx.foliageCard(b, top, out, UP, sz, sz, env, true, ctx.flowerCellRect(), tint, 0.1)
            } else {
                for j in 0..<2 {
                    let sz = 0.1 * tr.flowerScale
                    let d = nrmz(rotate(out, axis: UP, angle: (Double(j) - 0.5) * 1.6) + v3(0, 0.6, 0))
                    ctx.foliageCard(b, top + d * (sz * 0.4), d, UP, sz, sz, env, false, ctx.flowerCellRect(), tint, 0.1)
                }
            }
        }
    }
}

@MainActor func buildFern(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, def = ctx.def
    let s = ctx.sizeScale
    let H = ctx.H * s, R = ctx.R * (0.5 + 0.5 * s)
    let vase = def.botanical.range(of: "Matteuccia|Osmund|Asparagus", options: .regularExpression) != nil
    let b = ctx.bucket(ctx.leafKey, "foliage")
    let n = ri((hi ? 20 : 10) * (ctx.dormant ? 0.5 : 1))
    let segs = hi ? 6 : 4
    for i in 0..<n {
        let az = Double(i) / Double(n) * .pi * 2 + rng.range(-0.25, 0.25)
        let th0 = vase ? rng.range(0.2, 0.55) : rng.range(0.45, 1.15)
        let dth = vase ? rng.range(0.3, 0.7) : rng.range(0.5, 1.0)
        var raw: [V3] = [v3()]
        for k in 1...segs {
            let t = Double(k) / Double(segs)
            raw.append(raw[k - 1] + dirFromAngles(az, min(2.6, th0 + dth * t * t)) * (1 / Double(segs)))
        }
        var maxY = 0.01, maxR = 0.01
        for p in raw { maxY = max(maxY, p.y); maxR = max(maxR, hypot(p.x, p.z)) }
        let sy = H * rng.range(0.8, 1.0) / maxY, sxz = R * rng.range(0.8, 1.0) / maxR
        let pts = raw.map { p in v3(p.x * sxz, p.y * sy, p.z * sxz) + v3(cos(az) * 0.02, 0.01, sin(az) * 0.02) }
        let len = hypot(H, R) * 0.9
        let tint = ctx.leafTint()
        let outward = nrmz(v3(cos(az), 1, sin(az)))
        var so = StripOpts()
        so.twist = rng.range(-0.4, 0.4)
        so.normalHint = outward
        so.nrm = { _, nn in nrmz(nn * 0.5 + outward) }
        strip(b, pts, pts.map { _ in len * 0.17 }, ctx.leafCellRect(), { t, _ in mul(tint, 0.6 + 0.45 * t) }, so)
    }
}

// MARK: - Vines

@MainActor func buildVine(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi
    let H = ctx.H, W = ctx.S
    let D = min(0.35, W * 0.25)
    let env = Env(c: v3(0, H * 0.55, 0), r: v3(W / 2, H * 0.5, max(D, 0.3)))
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let sr = min(0.05, 0.01 + 0.004 * H)
    var lines: [[V3]] = []
    let nMain = hi ? 5 : 3
    let col: (Double, Double) -> RGB = { t, _ in mul(ctx.bark, 0.85 + 0.25 * t) }
    for i in 0..<nMain {
        let fi = Double(i)
        let xt = (fi / Double(nMain - 1) - 0.5) * W * 0.85
        let topY = H * rng.range(0.8, 1)
        var pts: [V3] = []
        let n = hi ? 6 : 4
        for k in 0..<n {
            let t = Double(k) / Double(n - 1)
            pts.append(v3(xt * pow(t, 0.7) + sin(t * 7 + fi) * W * 0.04, -0.02 + topY * t, sin(t * 5 + fi * 2) * D * 0.3))
        }
        tube(bark, pts, pts.indices.map { sr * (1 - 0.7 * (Double($0) / Double(n - 1))) }, hi ? 4 : 3, col)
        lines.append(pts)
        for _ in 0..<3 {
            let t = rng.range(0.3, 0.85)
            let f = t * Double(n - 1), k = min(n - 2, Int(f.rounded(.down)))
            let q = lerp3(pts[k], pts[k + 1], f - Double(k))
            let ex = rng.range(-1, 1) * W * 0.25, ey = H * rng.range(0.08, 0.2), ez = rng.range(-1, 1) * D * 0.4
            let e = q + v3(ex, ey, ez)
            tube(bark, [q, e], [sr * 0.4, sr * 0.15], 3, col)
            lines.append([q, e])
        }
    }
    var shell: [ShellPt] = []
    if ctx.leaf != nil {
        let b = ctx.bucket(ctx.leafKey, "foliage")
        let N = ri(min(200, 120 + 15 * H * W * 0.5) * ctx.q * ctx.leafDensity)
        let w = (2.2 * W * H * 0.8 / max(1, Double(N) / ctx.leafDensity)).squareRoot() * ctx.tr.leafScale.squareRoot()
        for _ in 0..<N {
            let l = lines[rng.int(0, lines.count - 1)]
            let f = rng.float() * Double(l.count - 1), k = min(l.count - 2, Int(f.rounded(.down)))
            let jx = rng.normal() * w * 0.4, jy = rng.normal() * w * 0.3, jz = rng.normal() * D * 0.3
            var p = lerp3(l[k], l[k + 1], f - Double(k)) + v3(jx, jy, jz)
            if p.y < w * 0.55 { p.y = w * 0.55 }
            let zs: Double = rng.chance(0.5) ? 1 : -1
            let fx = rng.normal() * 0.5, fy = rng.normal() * 0.3 + 0.2
            let facing = nrmz(v3(fx, fy, zs))
            let ux = rng.normal() * 0.4
            ctx.foliageCard(b, p, facing, v3(ux, 1, 0), w, w, env, true, ctx.leafCellRect(), ctx.leafTint())
            shell.append(ShellPt(p: p, n: nrmz(v3(0, 0.2, zs))))
        }
        if ctx.bloom { ctx.addFlowers(shell, ri(Double(N) * 0.4 * ctx.tr.flowerDensity), w * 0.7 * ctx.tr.flowerScale, env) }
    } else {
        shell = lines.map { ShellPt(p: $0[$0.count - 1], n: v3(0, 0, 1)) }
    }
    ctx.addFruit(shell, ri(12 * ctx.q))
}

// MARK: - Clipped forms

private func sp(_ x: Double, _ e: Double) -> Double { (x > 0 ? 1 : x < 0 ? -1 : 0) * pow(abs(x), e) }

@MainActor func buildClipped(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, def = ctx.def, tr = ctx.tr
    let H = ctx.H, R = ctx.R
    let nz = ValueNoise2D(ctx.seed ^ 0x2545)
    let n3: (V3, Double) -> Double = { p, f in
        (nz.noise(p.x * f + 11, p.y * f) + nz.noise(p.y * f + 3, p.z * f + 5) + nz.noise(p.z * f + 7, p.x * f + 1)) / 3
    }
    let leaf = ctx.leaf ?? rgb("#6a6a40")
    let shellB = ctx.bucket("shell:" + tr.shell.rawValue, "foliage")
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let tile = 0.28
    let env = Env(c: v3(0, H / 2, 0), r: v3(R, H / 2, R))
    let shade: (V3) -> RGB = { p in
        let n = n3(p, 3)
        let yk = min(1, max(0, p.y / max(0.2, H * 0.4)))
        return mul(leaf, (0.66 + 0.4 * n) * (0.55 + 0.45 * yk))
    }
    let many = def.tags?.contains("pompon") == true
    let segs = ri((hi ? 20 : 12) * (many ? 0.65 : 1)), rings = ri((hi ? 12 : 8) * (many ? 0.7 : 1))
    var fuzz: [ShellPt] = []
    func addEllipsoid(_ c: V3, _ r: V3, _ amp: Double, _ flat: Bool = true) {
        let pos: (Double, Double) -> V3 = { u, v in
            let th = u * .pi * 2, ph = -Double.pi / 2 + .pi * v
            let d = v3(cos(ph) * cos(th), sin(ph), cos(ph) * sin(th))
            let k = 1 + amp * ((n3(d, 1.6) - 0.5) * 2 + 0.4 * (n3(d, 5) - 0.5) * 2)
            var p = c + d * r * k
            if flat && p.y < 0.02 { p.y = 0.02 }
            return p
        }
        gridSurface(shellB, segs, rings, pos, { p, _, _ in shade(p) },
                    (Double(max(2, ri(2 * .pi * max(r.x, r.z) / tile))), Double(max(1, ri(.pi * r.y / tile)))))
        let nf = ri((hi ? 40 : 16) * min(1.5, max(0.5, r.x / 0.5)))
        for _ in 0..<nf {
            let u = rng.float(), v = rng.range(0.3, 0.98)
            let p = pos(u, v)
            fuzz.append(ShellPt(p: p, n: nrmz((p - c) / r)))
        }
    }
    if def.form == "boxwood" {
        addEllipsoid(v3(0, H * 0.5, 0), v3(R, H * 0.52, R), 0.09)
    } else if def.form == "hedge-block" {
        let e = 0.32, Rz = R * 0.9
        let pos: (Double, Double) -> V3 = { u, v in
            let th = u * .pi * 2, ph = -Double.pi / 2 + .pi * v
            var p = v3(R * sp(cos(ph), e) * sp(cos(th), e), H * 0.5 + H * 0.5 * sp(sin(ph), e), Rz * sp(cos(ph), e) * sp(sin(th), e))
            let k = 1 + 0.035 * (n3(p, 2) - 0.5) * 2
            p.x *= k; p.z *= k
            p.y = max(0.02, p.y * (1 + 0.02 * (n3(p, 3) - 0.5)))
            return p
        }
        gridSurface(shellB, hi ? 24 : 14, hi ? 14 : 8, pos, { p, _, _ in shade(p) },
                    (Double(max(2, ri(4 * ctx.S / tile))), Double(max(1, ri(H * 1.5 / tile)))))
        for _ in 0..<(hi ? 60 : 24) {
            let u = rng.float(), v = rng.range(0.35, 0.97)
            let p = pos(u, v)
            let n = v > 0.85 ? v3(0, 1, 0) : nrmz(v3(p.x / R, 0.2, p.z / Rz))
            fuzz.append(ShellPt(p: p, n: n))
        }
    } else if def.form == "topiary-ball" {
        let pompon = def.tags?.contains("pompon") == true
        var balls: [Clump] = []
        if pompon {
            balls = [Clump(c: v3(0, H * 0.22, 0), r: R), Clump(c: v3(0, H * 0.58, 0), r: R * 0.72), Clump(c: v3(0, H - R * 0.48, 0), r: R * 0.48)]
        } else if H > ctx.S * 1.35 { balls = [Clump(c: v3(0, H - R, 0), r: R)] }
        else { balls = [Clump(c: v3(0, H / 2 + 0.01, 0), r: R)] }
        let topBall = balls[balls.count - 1]
        if balls.count > 1 || topBall.c.y - topBall.r > 0.05 {
            tube(bark, [v3(0, -0.05, 0), v3(0, topBall.c.y, 0)], [max(0.02, R * 0.08), max(0.015, R * 0.06)], hi ? 6 : 4, { _, _ in ctx.bark })
        }
        for (i, bl) in balls.enumerated() {
            addEllipsoid(bl.c, v3(bl.r, balls.count == 1 && H <= ctx.S * 1.35 ? H / 2 : bl.r, bl.r), 0.025, i == 0)
        }
    } else if def.form == "topiary-cone" {
        let y0 = 0.05
        let pos: (Double, Double) -> V3 = { u, v in
            let th = u * .pi * 2
            let r = R * pow(1 - v, 0.95) * (1 + 0.06 * sin(.pi * v)) * min(1, 0.6 + v * 8)
            var p = v3(cos(th) * r, y0 + (H - y0) * v, sin(th) * r)
            let k = 1 + 0.05 * (n3(p, 3) - 0.5) * 2
            p.x *= k; p.z *= k
            return p
        }
        tube(bark, [v3(0, -0.05, 0), v3(0, y0 + 0.1, 0)], [R * 0.1, R * 0.08], 5, { _, _ in ctx.bark })
        gridSurface(shellB, segs, rings, pos, { p, _, _ in shade(p) }, (Double(max(2, ri(2 * .pi * R / tile))), Double(max(1, ri(H / tile)))))
        for _ in 0..<(hi ? 36 : 14) {
            let u = rng.float(), v = rng.range(0.05, 0.95)
            let p = pos(u, v)
            fuzz.append(ShellPt(p: p, n: nrmz(v3(cos(u * .pi * 2), R / H, sin(u * .pi * 2)))))
        }
    } else {
        // Spiral.
        let turns = 3.5, M = hi ? 46 : 28
        var path: [V3] = [], radii: [Double] = []
        for i in 0..<M {
            let t = Double(i) / Double(M - 1)
            let ang = t * turns * .pi * 2
            let rh = R * 0.5 * (1 - 0.6 * t)
            path.append(v3(cos(ang) * rh, 0.15 + (H - 0.15 - R * 0.25) * t, sin(ang) * rh))
            radii.append(R * 0.48 * (1 - 0.6 * t) + 0.02)
        }
        tube(bark, [v3(0, -0.05, 0), v3(0, H * 0.98, 0)], [max(0.015, R * 0.07), 0.01], 5, { _, _ in ctx.bark })
        var to = TubeOpts(); to.uRepeat = 3; to.capEnd = true
        tube(shellB, path, radii, hi ? 8 : 6, { t, a in shade(path[Int((t * Double(M - 1)).rounded())] + v3(cos(a), 0, sin(a)) * 0.1) }, to)
        for _ in 0..<(hi ? 36 : 14) {
            let k = rng.int(0, M - 1)
            let p = path[k]
            let n = nrmz(v3(p.x, rng.range(-0.3, 0.6), p.z))
            fuzz.append(ShellPt(p: p + n * (radii[k] * 0.95), n: n))
        }
    }
    let lb = ctx.bucket(ctx.leafKey, "foliage2")
    let fw = min(0.4, max(0.06, R * (def.form.hasPrefix("topiary") ? 0.22 : 0.26)))
    for f in fuzz {
        let tang = nrmz(simd_cross(f.n, randDir(rng)))
        ctx.foliageCard(lb, f.p + f.n * (-fw * 0.1), tang, f.n, fw, fw * 0.8, env, true, ctx.leafCellRect(), mul(ctx.leafTint(), 0.95), 0.3)
    }
    if ctx.bloom && !fuzz.isEmpty {
        ctx.addFlowers(fuzz, ri(Double(fuzz.count) * 0.8 * tr.flowerDensity), fw * 0.6, env)
    }
    ctx.addFruit(fuzz, ri(12 * ctx.q))
}
