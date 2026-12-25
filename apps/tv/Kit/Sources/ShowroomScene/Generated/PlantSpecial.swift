// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantSpecial.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Bamboo and banana-family generators (banana, bird of paradise, canna, elephant ear,
// philodendron). Port of src/plants/gen/special.ts.

import Foundation
import simd

private func ri(_ x: Double) -> Int { Int(x.rounded()) }
private func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

@MainActor func buildBamboo(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, def = ctx.def
    let H = ctx.H, R = ctx.R
    let name = def.botanical
    let big = H > 6
    let culmR = has(name, "Fargesia") ? 0.009 : has(name, "oldhamii") ? 0.045 : has(name, "multiplex") ? 0.018 : 0.022
    let arch = has(name, "Fargesia") ? 0.5 : has(name, "oldhamii") ? 0.1 : 0.25
    let running = def.tags?.contains("running") == true
    let nC = ri((big ? 22 : 14) * (hi ? 1 : 0.5))
    let segs = big ? (hi ? 10 : 6) : hi ? 6 : 4
    let radial = big ? (hi ? 6 : 4) : hi ? 5 : 4
    let clumpR = R * (running ? 0.6 : 0.35)
    let bark = ctx.bucket(ctx.barkKey(.smooth), "trunk")
    let leafB = ctx.bucket(ctx.leafKey, "foliage")
    let env = Env(c: v3(0, H * 0.6, 0), r: v3(R, H * 0.45, R))
    let culmCol = ctx.bark
    let leafLen = min(0.9, max(0.32, H * 0.13)) * ctx.tr.leafScale.squareRoot()
    let perCulm = big ? (hi ? 10 : 6) : hi ? 7 : 4
    for _ in 0..<nC {
        let a = rng.range(0, .pi * 2), d = clumpR * rng.float().squareRoot()
        let out = v3(cos(a), 0, sin(a))
        let base = out * d
        let h = H * rng.range(0.55, 1) * (1 - 0.3 * (d / max(1e-3, clumpR)))
        let lean = (rng.range(0.05, 0.2) + (d / max(1e-3, clumpR)) * 0.1) * min(1, R / (H * 0.3))
        var pts: [V3] = []
        for k in 0...segs {
            let t = Double(k) / Double(segs)
            let off = lean * h * t + arch * h * t * t * t * 0.45 * min(1, R / (H * 0.25))
            pts.append(withY(base + out * off, -0.02 + h * t - arch * h * 0.12 * t * t * t))
        }
        let r0 = culmR * rng.range(0.75, 1.15)
        let k0 = rng.range(0.85, 1.1)
        tube(bark, pts, pts.indices.map { r0 * (1 - 0.35 * (Double($0) / Double(segs))) * ($0 % 2 == 0 ? 1.06 : 1) }, radial, { t, _ in
            let node = abs((t * Double(segs)).truncatingRemainder(dividingBy: 1) - 0.5) < 0.08 ? 0.75 : 1
            return mul(culmCol, k0 * node * (0.75 + 0.3 * t))
        })
        if ctx.leaf == nil { continue }
        for _ in 0..<perCulm {
            let t = rng.range(0.38, 1)
            let f = t * Double(segs), k = min(segs - 1, Int(f.rounded(.down)))
            let p = lerp3(pts[k], pts[k + 1], f - Double(k))
            let az = rng.range(0, .pi * 2)
            let dir = dirFromAngles(az, rng.range(1.0, 1.7))
            let c = p + dir * (leafLen * 0.45)
            ctx.foliageCard(leafB, c, nrmz(simd_cross(dir, UP)) + v3(0, 0.4, 0), dir + v3(0, -0.35, 0), leafLen, leafLen, env, true, ctx.leafCellRect(), ctx.leafTint())
        }
    }
}

@MainActor private func blade(_ ctx: PlantCtx, _ base: V3, _ dir: V3, _ len: Double, _ width: Double, _ droop: Double, _ rect: UVRect, _ tint: RGB, _ fold: Double = 0.15) {
    let b = ctx.bucket(ctx.leafKey, "foliage")
    let segs = ctx.hi ? 6 : 4
    var pts = [base]
    let az = atan2(dir.z, dir.x)
    let e0 = acos(clamp(dir.y, -1, 1))
    for i in 1...segs {
        let t = Double(i) / Double(segs)
        pts.append(pts[i - 1] + dirFromAngles(az, min(.pi * 0.95, e0 + droop * t * t)) * (len / Double(segs)))
    }
    var so = StripOpts(); so.fold = fold; so.normalHint = UP
    strip(b, pts, pts.map { _ in width / 2 }, rect, { t, _ in mul(tint, 0.75 + 0.35 * t) }, so)
}

@MainActor func buildBanana(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, def = ctx.def
    let s = ctx.sizeScale
    let H = ctx.H * s, R = ctx.R * (0.5 + 0.5 * s)
    let name = def.botanical
    let fol = ctx.leaf ?? rgb("#7a6a48")
    let bark = ctx.bucket(ctx.barkKey(.smooth), "trunk")
    let stemCol = def.bark != nil ? ctx.bark : mul(fol, 0.7)
    let layout = leafLayout(ctx.tr.leaf)
    let env = Env(c: v3(0, H * 0.6, 0), r: v3(R, H * 0.45, R))
    let q = hi ? 1.0 : 0.6
    let tint: () -> RGB = {
        let c = ctx.leafTint()
        if let l2 = ctx.leaf2, rng.chance(0.3) { return mix(c, l2, 0.5) }
        return c
    }
    if has(name, "Musa") {
        let stems = 1 + (rng.chance(0.6) ? 1 : 0) + (rng.chance(0.3) ? 1 : 0)
        for i in 0..<stems {
            let main = i == 0
            let a = rng.range(0, .pi * 2)
            let base = main ? v3() : v3(cos(a), 0, sin(a)) * (R * 0.25)
            let sh = H * (main ? 0.5 : rng.range(0.2, 0.35))
            let r0 = (0.06 + 0.02 * H) * (main ? 1 : 0.6)
            let tx = rng.range(-0.05, 0.05), tz = rng.range(-0.05, 0.05)
            let top = base + v3(tx, sh, tz)
            tube(bark, [withY(base, -0.02), lerp3(base, top, 0.5), top], [r0 * 1.2, r0, r0 * 0.8], hi ? 7 : 5, { t, _ in mul(stemCol, 0.75 + 0.3 * t) })
            if ctx.dormant { continue }
            let nL = ri((main ? 9 : 4) * q)
            let Lb = min(H * 0.5, R * 1.05) * (main ? 1 : 0.7)
            for k in 0..<nL {
                let frac = (Double(k) + 0.5) / Double(nL)
                let d = dirFromAngles(Double(k) * 2.39996 + a, 0.15 + 1.1 * frac)
                let pb = top + d * (Lb * 0.12)
                tube(bark, [top, pb], [r0 * 0.35, r0 * 0.25], 3, { _, _ in mul(fol, 0.7) })
                let old = frac > 0.85 ? mix(tint(), rgb("#8a7a4a"), 0.4) : tint()
                blade(ctx, pb, d, Lb, Lb * 0.38, 0.3 + 1.0 * frac, ctx.leafCellRect(), old)
            }
        }
        return
    }
    if has(name, "nicolai") {
        let n = rng.int(3, 5)
        for i in 0..<n {
            let a = Double(i) / Double(n) * .pi * 2 + rng.range(-0.3, 0.3)
            let base = v3(cos(a), 0, sin(a)) * (R * 0.12)
            let top = base + v3(cos(a) * 0.1, H * rng.range(0.5, 0.82) * (i == 0 ? 1.1 : 1), sin(a) * 0.1)
            tube(bark, [withY(base, -0.02), lerp3(base, top, 0.5), top], [0.09, 0.075, 0.065], hi ? 6 : 4, { t, _ in mul(ctx.bark, 0.8 + 0.25 * t) })
            let plane = rng.range(0, .pi * 2)
            let nL = ri(7 * q)
            let kL = min(1, R / (H * 0.45))
            for k in 0..<nL {
                let ang = -1.2 + 2.4 * Double(k) / Double(max(1, nL - 1))
                let d = dirFromAngles(ang < 0 ? plane + .pi : plane, abs(ang) + 0.1)
                let pe = top + d * (H * 0.18 * kL)
                tube(bark, [top, pe], [0.025, 0.018], 3, { _, _ in mul(fol, 0.65) })
                blade(ctx, pe, d, H * 0.3 * kL, H * 0.1 * kL, 0.4, ctx.leafCellRect(), tint())
            }
            if ctx.bloom && i < 2 {
                let sz = 0.35
                ctx.foliageCard(ctx.bucket(ctx.flowerKey, "flowers"), top + v3(0, -0.15, 0), v3(cos(plane + 1.57), 0, sin(plane + 1.57)), UP, sz, sz, env, false, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
            }
        }
        return
    }
    if has(name, "Canna|Heliconia") {
        let n = ri((hi ? 6 : 4) * (ctx.dormant ? 0.5 : 1))
        let stemB = ctx.bucket("solid", "stems")
        for _ in 0..<n {
            let a = rng.range(0, .pi * 2)
            let base = v3(cos(a), 0, sin(a)) * (R * 0.25 * rng.float().squareRoot())
            let tx = rng.range(-0.05, 0.05), ty = H * rng.range(0.7, 1), tz = rng.range(-0.05, 0.05)
            let top = base + v3(tx, ty, tz)
            tube(stemB, [base, top], [0.015, 0.01], 4, { _, _ in mul(fol, 0.7) })
            if ctx.dormant { continue }
            for k in 0..<4 {
                let t = 0.2 + 0.18 * Double(k)
                let p = lerp3(base, top, t)
                let d = dirFromAngles(a + Double(k) * 2.4, rng.range(0.4, 0.75))
                blade(ctx, p, d, H * 0.32, H * 0.11, 0.5, cellRect(layout, 1), tint(), 0.1)
            }
            if ctx.bloom {
                let fh = has(name, "Heliconia") ? 0.3 : 0.14
                let k = ctx.tr.flower
                ctx.foliageCard(ctx.bucket(ctx.flowerKey, "flowers"), top + v3(0, fh * 0.3, 0), v3(cos(a), 0, sin(a)), UP, k == .spike ? fh / 3 : fh, fh, env, true, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
            }
        }
        return
    }
    // Stemless rosettes of big leaves on petioles: bird of paradise, elephant ear, philodendron.
    let bird = has(name, "reginae")
    let paddle = ctx.tr.leaf == .banana
    let colo = has(name, "Colocasia")
    let nL = ri((bird ? 18 : colo ? 9 : 16) * q * (ctx.dormant ? 0.4 : 1))
    let stemB = ctx.bucket("solid", "stems")
    let petCol = mul(fol, 0.75)
    for k in 0..<nL {
        let frac = (Double(k) + 0.5) / Double(nL)
        let a = Double(k) * 2.39996 + rng.range(-0.2, 0.2)
        let out = v3(cos(a), 0, sin(a))
        let d = dirFromAngles(a, bird ? 0.15 + 0.5 * frac : colo ? 0.15 + 0.55 * frac : 0.35 + 0.75 * frac)
        let pl = (bird ? min(H * 0.6, R * 0.9) : H * 0.6) * rng.range(0.8, 1.05)
        let mid = d * (pl * 0.55) + v3(0, pl * 0.1, 0)
        let tip = d * pl
        tube(stemB, [v3(out.x * 0.03, 0, out.z * 0.03), mid, tip], [0.012, 0.01, 0.008], 3, { _, _ in petCol })
        if paddle {
            blade(ctx, tip, nrmz(d + v3(0, 0.3, 0)), H * 0.38, H * 0.13, 0.25, ctx.leafCellRect(), tint(), 0.1)
        } else {
            let sz = H * (colo ? 0.48 : 0.55) * rng.range(0.85, 1.1)
            let facing = nrmz(out + v3(0, 1.2, 0))
            let rect = ctx.leafCellRect()
            ctx.foliageCard(ctx.bucket(ctx.leafKey, "foliage"), tip + out * (sz * 0.35) + v3(0, -sz * 0.12, 0), facing, out + v3(0, -0.4, 0), sz * 0.85, sz, env, false, rect, tint(), 0.4)
        }
    }
    if bird && ctx.bloom {
        let fb = ctx.bucket(ctx.flowerKey, "flowers")
        for _ in 0..<(hi ? 5 : 3) {
            let a = rng.range(0, .pi * 2)
            let top = v3(cos(a) * R * 0.3, H * rng.range(0.7, 0.9), sin(a) * R * 0.3)
            tube(stemB, [v3(0, 0, 0), top], [0.01, 0.008], 3, { _, _ in petCol })
            let sz = 0.22
            ctx.foliageCard(fb, top + v3(0, sz * 0.25, 0), v3(-sin(a), 0, cos(a)), UP, sz, sz, env, false, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
        }
    }
}
