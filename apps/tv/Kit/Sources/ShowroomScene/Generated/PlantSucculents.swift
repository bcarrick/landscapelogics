// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantSucculents.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Succulent and cactus generators: spiky, rosette, yucca, barrel, columnar and paddle cactus.
// Solid geometry with colored ribs and leaves. Port of src/plants/gen/succulents.ts.

import Foundation
import simd

private func ri(_ x: Double) -> Int { Int(x.rounded()) }
private func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

/// Leaf path bending away from vertical by `bend` radians over its length.
private func bentPath(_ base: V3, _ az: Double, _ elev: Double, _ bend: Double, _ len: Double, _ segs: Int) -> [V3] {
    var pts = [base]
    for i in 1...segs {
        let t = Double(i) / Double(segs)
        let d = dirFromAngles(az, min(.pi * 0.97, elev + bend * t * t))
        pts.append(pts[i - 1] + d * (len / Double(segs)))
    }
    return pts
}

/// Scales a path about its base so it fits within height h and reach r.
private func fitPath(_ pts: [V3], _ h: Double, _ r: Double) -> [V3] {
    let b = pts[0]
    var my = 1e-3, mr = 1e-3
    for p in pts { my = max(my, p.y - b.y); mr = max(mr, hypot(p.x - b.x, p.z - b.z)) }
    let s = min(h / my, r / mr)
    return pts.map { ($0 - b) * s + b }
}

@MainActor private func flowerSpike(_ ctx: PlantCtx, _ top: V3, _ h: Double, _ env: Env, _ out: V3) {
    ctx.foliageCard(ctx.bucket(ctx.flowerKey, "flowers"), top + v3(0, -h * 0.3, 0), out, UP, h / 3, h, env, true, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
}

@MainActor func buildSpiky(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, tr = ctx.tr
    let H = ctx.H, R = ctx.R, S = ctx.S
    let style = tr.leafStyle ?? .agave
    let leaf = ctx.leaf ?? rgb("#7a7050")
    let leaf2 = ctx.leaf2 ?? rgb("#3a2a24")
    let env = Env(c: v3(0, H * 0.4, 0), r: v3(R, H * 0.6, R))
    struct Style { var n: Double; var w: Double; var thick: Bool; var e0: Double; var e1: Double; var bend: Double; var cup: Double }
    let p: Style = switch style {
    case .agave: Style(n: 28, w: S * 0.085, thick: true, e0: 0.15, e1: 1.35, bend: 0.25, cup: 0.35)
    case .aloe: Style(n: 18, w: S * 0.1, thick: true, e0: 0.2, e1: 1.2, bend: 0.6, cup: 0.25)
    case .strap: Style(n: 28, w: min(0.07, max(0.03, S * 0.05)), thick: false, e0: 0.05, e1: 0.7, bend: 0.7, cup: 0)
    case .sword: Style(n: 12, w: min(0.045, S * 0.08), thick: false, e0: 0.0, e1: 0.28, bend: 0.06, cup: 0)
    case .vase: Style(n: 16, w: S * 0.08, thick: false, e0: 0.25, e1: 0.95, bend: 0.8, cup: 0)
    case .cane: Style(n: 14, w: 0.03, thick: true, e0: 0.08, e1: 0.45, bend: 0.05, cup: 0)
    }
    let n = ri(p.n * (hi ? 1 : 0.6))
    let segs = hi ? 5 : 3
    let solid = ctx.bucket(p.thick ? "solid" : "solid-ds", "foliage")
    var tips: [ShellPt] = []
    for k in 0..<n {
        let frac = (Double(k) + 0.5) / Double(n)
        let az = Double(k) * 2.39996 + rng.range(-0.15, 0.15)
        let elev = p.e0 + (p.e1 - p.e0) * pow(frac, 0.8) + rng.range(-0.08, 0.08)
        let raw = bentPath(v3(cos(az) * R * 0.03, 0.01, sin(az) * R * 0.03), az, elev, p.bend * rng.range(0.7, 1.3), 1, segs)
        let fh = H * rng.range(0.75, 1) * (style == .cane ? 1 : 0.4 + 0.6 * (1 - frac * 0.5))
        let pts = fitPath(raw, fh, R * rng.range(0.85, 1))
        let hw = pts.indices.map { i -> Double in
            let t = Double(i) / Double(segs)
            return i == segs ? 0.0005 : p.w * pow(1 - t, 0.8) * (0.85 + 0.35 * sin(.pi * t)) * (style == .cane ? 0.5 : 1)
        }
        let stripe = style == .strap && ctx.leaf2 != nil && k % 2 == 1
        let base = stripe ? leaf2 : leaf
        let col: (Double) -> RGB = { t in
            var c = mul(base, 0.7 + 0.4 * t)
            if style == .agave && t > 0.9 { c = mix(c, leaf2, (t - 0.9) * 8) }
            if style == .sword, let l2 = ctx.leaf2 { c = mix(c, l2, 0.25 * abs(sin(t * 20))) }
            return c
        }
        if p.thick {
            thickLeaf(solid, pts, hw, hw.map { $0 * (style == .cane ? 2 : 0.55) }, p.cup, col)
        } else {
            var so = StripOpts(); so.normalHint = UP
            strip(solid, pts, hw, (0, 0, 1, 1), { t, _ in col(t) }, so)
        }
        tips.append(ShellPt(p: pts[pts.count - 1], n: dirFromAngles(az, elev)))
    }
    if ctx.bloom {
        if style == .cane {
            for t in tips where rng.chance(0.7) { flowerSpike(ctx, t.p + v3(0, 0.12, 0), 0.25, env, t.n) }
        } else if style == .vase {
            let sz = max(0.12, S * 0.3)
            ctx.foliageCard(ctx.bucket(ctx.flowerKey, "flowers"), v3(0, H * 0.75, 0), v3(1, 0.3, 0), UP, sz, sz, env, true, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
        } else {
            let ns = hi ? 3 : 2
            let stemB = ctx.bucket("solid", "foliage")
            for _ in 0..<ns {
                let a = rng.range(0, .pi * 2)
                let top = v3(cos(a) * R * 0.3, H * rng.range(1.3, 1.6), sin(a) * R * 0.3)
                tube(stemB, [v3(0, 0.05, 0), top], [0.012, 0.007], 4, { _, _ in mul(leaf, 0.8) })
                flowerSpike(ctx, top, H * 0.5, env, v3(cos(a), 0, sin(a)))
            }
        }
    }
}

@MainActor func buildRosette(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, def = ctx.def
    let H = ctx.H, R = ctx.R
    let name = def.botanical
    let leaf = ctx.leaf ?? rgb("#7a7050")
    let tipC = ctx.leaf2
    let solid = ctx.bucket("solid", "foliage")
    let env = Env(c: v3(0, H * 0.4, 0), r: v3(R, max(0.05, H * 0.6), R))
    let tall = H > ctx.S * 0.9
    struct Ros { var c: V3; var r: Double; var n: Int; var flat: Bool }
    var ros: [Ros] = []
    if tall {
        // Aeonium-like: branching stems with flat rosettes on top.
        let bark = ctx.bucket(ctx.barkKey(.smooth), "trunk")
        let k = rng.int(3, 5)
        for i in 0..<k {
            let a = Double(i) / Double(k) * .pi * 2 + rng.range(-0.3, 0.3)
            let tx = rng.range(0.3, 0.7), ty = H * rng.range(0.6, 0.92), tz = rng.range(0.3, 0.7)
            let top = v3(cos(a) * R * tx, ty, sin(a) * R * tz)
            let mid = v3(top.x * 0.3, top.y * 0.45, top.z * 0.3)
            tube(bark, [v3(0, -0.02, 0), mid, top], [0.03, 0.022, 0.018], hi ? 5 : 4, { _, _ in ctx.bark })
            ros.append(Ros(c: top, r: min(R * 0.42, 0.14), n: 24, flat: true))
        }
    } else {
        let isSemp = has(name, "Sempervivum"), isAgave = has(name, "Agave")
        ros.append(Ros(c: v3(0, 0.01, 0), r: R * (isSemp ? 0.55 : 0.85), n: isAgave ? 34 : 32, flat: !isAgave))
        let pups = isSemp ? rng.int(4, 6) : rng.int(1, isAgave ? 3 : 2)
        for i in 0..<pups {
            let a = Double(i) / Double(pups) * .pi * 2 + rng.range(-0.4, 0.4)
            let d = R * rng.range(0.6, 0.85)
            ros.append(Ros(c: v3(cos(a) * d, 0.01, sin(a) * d), r: R * rng.range(0.2, 0.35), n: 12, flat: !isAgave))
        }
    }
    let segs = hi ? 3 : 2
    let budget = Double(((hi ? 950 : 420) / (segs * 8)))
    let total = Double(ros.reduce(0) { $0 + $1.n })
    let scale = min(1, budget / total)
    let wk = has(name, "parryi") ? 0.34 : has(name, "attenuata") ? 0.3 : has(name, "Sempervivum") ? 0.28 : 0.38
    struct LeafRec { var pts: [V3]; var hw: [Double]; var frac: Double; var base: Double }
    var leaves: [LeafRec] = []
    for r in ros {
        let n = max(6, ri(Double(r.n) * scale))
        for k in 0..<n {
            let frac = (Double(k) + 0.5) / Double(n)
            let az = Double(k) * 2.39996 + rng.range(-0.1, 0.1)
            let elev = 0.12 + (r.flat ? 1.38 : 1.15) * pow(frac, 0.8)
            let len = r.r * (0.45 + 0.55 * frac)
            let base = r.c + v3(cos(az) * r.r * 0.05 * frac, 0, sin(az) * r.r * 0.05 * frac)
            let d = dirFromAngles(az, elev)
            let end = base + d * len + v3(0, len * 0.12 * frac, 0)
            let pts = bezier(base, base + d * (len * 0.55), end, segs)
            let W = len * wk
            let hw = pts.indices.map { i -> Double in
                let t = Double(i) / Double(segs)
                return i == segs ? W * 0.08 : W * pow(sin(.pi * (0.18 + 0.62 * t)), 0.7)
            }
            leaves.append(LeafRec(pts: pts, hw: hw, frac: frac, base: r.c.y))
        }
    }
    // Stretch low rosettes vertically so the tallest leaf reaches the catalog height.
    var maxY = 1e-3
    for l in leaves { for p in l.pts { maxY = max(maxY, p.y - l.base) } }
    let ys = tall ? 1 : max(1, min(3, H * 0.95 / maxY))
    for l in leaves {
        let pts = l.pts.map { v3($0.x, l.base + ($0.y - l.base) * ys, $0.z) }
        let frac = l.frac
        thickLeaf(solid, pts, l.hw, l.hw.map { $0 * 0.45 }, 0.2) { t in
            var c = mul(leaf, 0.75 + 0.35 * t)
            if let tipC, t > 0.6 { c = mix(c, tipC, (t - 0.6) * 1.6) }
            return mul(c, 0.85 + 0.25 * (1 - frac))
        }
    }
    if ctx.bloom {
        let fb = ctx.bucket(ctx.flowerKey, "flowers")
        let stemB = ctx.bucket("solid", "foliage")
        for i in 0..<(hi ? 3 : 2) {
            let r = ros[i % ros.count]
            let a = rng.range(0, .pi * 2)
            let out = v3(cos(a), 0, sin(a))
            let top = r.c + out * (r.r * 1.1) + v3(0, max(0.12, r.r * 1.6), 0)
            tube(stemB, bezier(r.c, r.c + v3(0, r.r * 1.4, 0), top, 3), [0.006, 0.005, 0.004, 0.003], 3, { _, _ in mul(leaf, 0.85) })
            let sz = max(0.06, r.r * 0.8)
            ctx.foliageCard(fb, top, out, UP, sz, sz, env, true, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
        }
    }
}

@MainActor func buildYucca(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, def = ctx.def
    let H = ctx.H, R = ctx.R
    let name = def.botanical
    let leaf = ctx.leaf ?? rgb("#7a7050")
    let leafB = ctx.bucket("solid-ds", "foliage")
    let bark = ctx.bucket(ctx.barkKey(), "trunk")
    let env = Env(c: v3(0, H * 0.5, 0), r: v3(R, H * 0.5, R))
    let q = hi ? 1.0 : 0.55
    let bcol: (Double, Double) -> RGB = { t, _ in mul(ctx.bark, 0.75 + 0.3 * t) }
    func rosette(_ c: V3, _ rr: Double, _ n: Int, _ w0: Double, _ e0: Double, _ e1: Double, _ bend: Double, _ color: (Int) -> RGB) {
        let segs = hi ? 3 : 2
        for k in 0..<n {
            let frac = (Double(k) + 0.5) / Double(n)
            let az = Double(k) * 2.39996 + rng.range(-0.2, 0.2)
            let elev = e0 + (e1 - e0) * frac + rng.range(-0.1, 0.1)
            let bk = bend * rng.range(0.7, 1.3)
            let pts = bentPath(c, az, elev, bk, rr * rng.range(0.75, 1.05), segs)
            let tint = color(k)
            var so = StripOpts(); so.normalHint = dirFromAngles(az, elev) + UP
            strip(leafB, pts, pts.indices.map { i in i == segs ? 0.0005 : w0 * (1 - pow(Double(i) / Double(segs), 1.5) * 0.85) }, (0, 0, 1, 1),
                  { t, _ in mul(tint, 0.7 + 0.4 * t) }, so)
        }
    }
    let plain: (Int) -> RGB = { _ in mul(leaf, rng.range(0.88, 1.1)) }
    func stalk(_ h: Double, _ spike: Bool) {
        let a = rng.range(0, .pi * 2)
        let top = v3(cos(a) * R * 0.15, h, sin(a) * R * 0.15)
        tube(ctx.bucket("solid", "stems"), [v3(0, 0.05, 0), top], [0.015, 0.008], 4, { _, _ in mul(leaf, 0.75) })
        let fh = h * 0.35
        ctx.foliageCard(ctx.bucket(ctx.flowerKey, "flowers"), top + v3(0, -fh * 0.35, 0), v3(cos(a), 0, sin(a)), UP, spike ? fh / 3 : fh * 0.7, fh, env, true, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
    }
    if has(name, "Hesperaloe") {
        rosette(v3(0, 0.01, 0), hypot(R, H * 0.6) * 0.9, ri(40 * q), 0.012, 0.1, 0.9, 0.7, plain)
        if ctx.bloom { for _ in 0..<ri(8 * q) { stalk(H * rng.range(0.8, 1), true) } }
    } else if has(name, "filamentosa|Dasylirion") {
        let sph = has(name, "Dasylirion")
        rosette(v3(0, sph ? H * 0.25 : 0.01, 0), hypot(R, H * 0.5) * 0.85, ri((sph ? 70 : 36) * q), sph ? 0.01 : 0.022, sph ? 0.05 : 0.1, sph ? 2.2 : 1.3, 0.2, plain)
        if ctx.bloom { stalk(sph ? H * 1.6 : H, sph) }
    } else if has(name, "rostrata") {
        let rr = R * 0.95
        let top = H - rr
        tube(bark, [v3(0, -0.05, 0), v3(rng.range(-0.05, 0.05), top * 0.5, 0), v3(0, top, 0)], [0.14, 0.12, 0.11], hi ? 7 : 5, bcol)
        rosette(v3(0, top, 0), rr, ri(70 * q), 0.009, 0.0, 2.5, 0.15, { _ in mul(leaf, rng.range(0.9, 1.1)) })
        if ctx.bloom { stalk(H * 1.3, false) }
    } else if has(name, "Beaucarnea") {
        let baseR = min(0.5, R * 0.45)
        gridSurface(bark, hi ? 12 : 8, hi ? 6 : 4, { u, v in
            let r = baseR * max(0.2, sin(.pi * (0.25 + 0.75 * v)))
            return v3(cos(u * .pi * 2) * r, v * baseR * 1.3 - 0.03, sin(u * .pi * 2) * r)
        }, { _, _, _ in ctx.bark }, (2, 1))
        let top = H * 0.72
        tube(bark, [v3(0, baseR, 0), v3(0.05, top * 0.7, 0), v3(0, top, 0)], [baseR * 0.3, 0.07, 0.05], hi ? 6 : 4, bcol)
        rosette(v3(0, top, 0), R * 1.1, ri(50 * q), 0.008, 0.3, 1.4, 1.6, plain)
    } else if has(name, "fruticosa") {
        let k = rng.int(2, 4)
        for i in 0..<k {
            let a = Double(i) / Double(k) * .pi * 2
            let top = v3(cos(a) * R * 0.2, H * rng.range(0.5, 0.82), sin(a) * R * 0.2)
            tube(bark, [v3(cos(a) * 0.04, -0.02, sin(a) * 0.04), top], [0.025, 0.02], 5, bcol)
            rosette(top, R * 0.65, ri(14 * q), 0.05, 0.3, 1.3, 0.6, { j in (ctx.leaf2 != nil && j % 3 == 0) ? ctx.leaf2! : leaf })
        }
    } else {
        // Joshua tree, spineless yucca, cabbage tree: trunks with rosette heads.
        let joshua = has(name, "brevifolia"), cordy = has(name, "australis")
        let rr = joshua ? min(0.45, R * 0.22) : R * (cordy ? 0.5 : 0.45)
        var heads: [V3] = []
        if joshua || cordy {
            let tTop = H * (joshua ? 0.35 : 0.55)
            let trunkR = joshua ? 0.18 : 0.12
            var to = TubeOpts(); to.flare = 0.3
            tube(bark, [v3(0, -0.05, 0), v3(0, tTop * 0.5, 0.02), v3(0, tTop, 0)], [trunkR * 1.2, trunkR, trunkR * 0.9], hi ? 7 : 5, bcol, to)
            let nb = rng.int(2, joshua ? 4 : 3)
            for i in 0..<nb {
                let a = Double(i) / Double(nb) * .pi * 2 + rng.range(-0.3, 0.3)
                var out = v3(cos(a), 0, sin(a))
                let ex = R * rng.range(0.35, 0.6)
                let e = withY(out * ex, tTop + (H - tTop - rr) * rng.range(0.55, 0.95))
                let s0 = v3(0, tTop, 0)
                tube(bark, bezier(s0, s0 + out * (R * 0.3) + v3(0, 0.1, 0), e, 3), [trunkR * 0.8, trunkR * 0.7, trunkR * 0.6, trunkR * 0.55], hi ? 6 : 4, bcol)
                if joshua && rng.chance(0.7) {
                    out = rotate(out, axis: UP, angle: rng.range(-1, 1))
                    let e2 = e + out * (R * 0.25) + v3(0, rr * 0.8, 0)
                    tube(bark, [e, e2], [trunkR * 0.55, trunkR * 0.45], 4, bcol)
                    heads.append(e2)
                }
                heads.append(e)
            }
        } else {
            let k = rng.int(3, 5)
            for i in 0..<k {
                let a = Double(i) / Double(k) * .pi * 2 + rng.range(-0.3, 0.3)
                let out = v3(cos(a), 0, sin(a))
                let reach = R * rng.range(0.15, 0.4)
                let top = withY(out * reach, (H - rr * 0.6) * (i == 0 ? 1 : rng.range(0.5, 0.95)))
                tube(bark, [withY(out * 0.05, -0.03), withY(top * 0.5, top.y * 0.5), top], [0.1, 0.085, 0.075], hi ? 6 : 4, bcol)
                heads.append(top)
            }
        }
        let per = max(8, ri((joshua ? 22 : 26) * q * 4 / Double(max(4, heads.count))))
        for h in heads { rosette(h, rr, per, joshua ? 0.012 : 0.03, 0.0, joshua ? 2.0 : 1.7, joshua ? 0.1 : 0.5, plain) }
        if ctx.bloom {
            let fb = ctx.bucket(ctx.flowerKey, "flowers")
            for h in heads.prefix(3) {
                let fh = max(0.3, rr * 1.4)
                ctx.foliageCard(fb, h + v3(0, rr * 0.7 + fh * 0.4, 0), v3(1, 0, 0), UP, fh * 0.6, fh, env, true, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
            }
        }
    }
}

// MARK: - Cacti

@MainActor private func ribColor(_ ctx: PlantCtx, _ ribs: Int) -> (V3, Double, Double) -> RGB {
    let leaf = ctx.leaf ?? rgb("#6a8a4a")
    let spine = rgb(ctx.tr.spine ?? "#d8d0b8")
    let soil = rgb("#8a7a5a")
    return { _, u, v in
        let crest = 0.5 + 0.5 * cos(u * .pi * 2 * Double(ribs))
        var c = mix(mul(leaf, 0.7 + 0.3 * crest), spine, 0.12 + 0.3 * crest)
        if v > 0.93 { c = mix(c, spine, (v - 0.93) * 8) }
        if v < 0.06 { c = mix(c, soil, (0.06 - v) * 8) }
        return c
    }
}

@MainActor func buildBarrel(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, def = ctx.def
    let H = ctx.H, R = ctx.R
    let name = def.botanical
    let solid = ctx.bucket("solid", "foliage")
    let ribs = has(name, "Echinocactus") ? 24 : has(name, "Ferocactus") ? 20 : has(name, "Echinocereus") ? 10 : has(name, "Mammillaria") ? 16 : 14
    let depth = has(name, "Mammillaria") ? 0.04 : 0.1
    struct Head { var c: V3; var r: Double; var h: Double }
    var heads: [Head] = []
    if ctx.S > H * 1.5 {
        let n = max(3, min(12, ri(ctx.S / H * 3)))
        let rh = min(H * 0.35, ctx.S * 0.18)
        for _ in 0..<n {
            let a = rng.range(0, .pi * 2), d = (R - rh) * rng.float().squareRoot()
            let r = rh * rng.range(0.75, 1.05)
            heads.append(Head(c: v3(cos(a) * d, 0, sin(a) * d), r: r, h: H * rng.range(0.55, 1)))
        }
    } else { heads.append(Head(c: v3(), r: R, h: H)) }
    let radialMax = hi ? 48 : 24
    let rings = heads.count > 3 ? (hi ? 6 : 4) : hi ? 9 : 6
    let perHead = Double(hi ? 900 : 420) / Double(heads.count)
    for hd in heads {
        let radial = max(8, min(radialMax, ribs * 2, Int((perHead / Double(rings * 2)).rounded(.down))))
        let glob = hd.h <= hd.r * 2.6
        let prof: (Double) -> Double = { v in
            glob ? pow(sin(.pi * (0.12 + 0.88 * v)), 0.55) : pow(max(0, 1 - pow(v, 6)), 0.5) * (0.92 + 0.08 * sin(.pi * v))
        }
        gridSurface(solid, radial, rings, { u, v in
            let a = u * .pi * 2
            let r = hd.r * (glob ? 1 : 0.5 + 0.5 * min(1, hd.r * 2 / hd.h + 0.5)) * prof(v) * (1 - depth * (0.5 - 0.5 * cos(a * Double(ribs))))
            return v3(hd.c.x + cos(a) * r, hd.c.y + v * hd.h - 0.01, hd.c.z + sin(a) * r)
        }, ribColor(ctx, ribs))
    }
    if ctx.bloom {
        let env = Env(c: v3(0, H / 2, 0), r: v3(R, H / 2, R))
        let fb = ctx.bucket(ctx.flowerKey, "flowers")
        for hd in heads.prefix(4) {
            let n = hi ? 6 : 4
            for i in 0..<n {
                let a = Double(i) / Double(n) * .pi * 2 + rng.range(-0.3, 0.3)
                let sz = max(0.04, hd.r * 0.45)
                let p = hd.c + v3(cos(a) * hd.r * 0.3, hd.h * 0.98, sin(a) * hd.r * 0.3)
                ctx.foliageCard(fb, p, v3(cos(a) * 0.5, 1, sin(a) * 0.5), v3(cos(a), 0, sin(a)), sz, sz, env, false, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
            }
        }
    }
}

@MainActor func buildColumnarCactus(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi, def = ctx.def
    let H = ctx.H, R = ctx.R
    let name = def.botanical
    let solid = ctx.bucket("solid", "foliage")
    var tips: [V3] = []
    let leaf = ctx.leaf ?? rgb("#5a7a4a")
    let spine = rgb(ctx.tr.spine ?? "#d8d0b8")
    let tubeCol: (Double, Double) -> RGB = { t, a in
        mix(mul(leaf, 0.75 + 0.25 * (0.5 + 0.5 * cos(a * 12))), spine, 0.15 + (t > 0.9 ? (t - 0.9) * 4 : 0))
    }
    if has(name, "Carnegiea") {
        let rc = min(0.4, max(0.1, 0.025 * H + 0.03))
        let ribs = 16
        gridSurface(solid, hi ? 32 : 16, hi ? 12 : 7, { u, v in
            let a = u * .pi * 2
            var r = rc * (0.88 + 0.12 * sin(.pi * min(1, v * 3)))
            if v > 0.93 { r *= max(0, 1 - pow((v - 0.93) / 0.07, 2)).squareRoot() }
            r *= 1 - 0.1 * (0.5 - 0.5 * cos(a * Double(ribs)))
            return v3(cos(a) * r, v * H - 0.02, sin(a) * r)
        }, ribColor(ctx, ribs))
        tips.append(v3(0, H, 0))
        let arms = H >= 5 ? rng.int(1, 4) : 0
        for i in 0..<arms {
            let ya = H * rng.range(0.35, 0.6)
            let a = Double(i) / Double(max(1, arms)) * .pi * 2 + rng.range(-0.5, 0.5)
            let out = v3(cos(a), 0, sin(a))
            let reach = max(rc * 2, min(R - rc * 0.8, R * rng.range(0.6, 0.95)))
            let top = ya + H * rng.range(0.18, 0.32)
            let pts = [withY(out * (rc * 0.3), ya), withY(out * (reach * 0.75), ya + rc * 0.2), withY(out * reach, ya + rc * 1.4),
                       withY(out * reach, (ya + top) / 2), withY(out * reach, top - rc * 0.3), withY(out * reach, top)]
            let ra = rc * 0.75
            var to = TubeOpts(); to.ribs = 12; to.ribDepth = 0.1; to.capEnd = true
            tube(solid, pts, [ra, ra, ra, ra, ra * 0.85, ra * 0.3], hi ? 24 : 12, tubeCol, to)
            tips.append(pts[5])
        }
    } else {
        let fence = has(name, "Pachycereus")
        let n = fence ? rng.int(3, 6) : ri((hi ? 10 : 6) * min(1.3, ctx.S / 3 + 0.4))
        let rc = fence ? rng.range(0.07, 0.09) : min(0.12, max(0.07, 0.06 + 0.01 * H))
        for i in 0..<n {
            let a = Double(i) / Double(n) * .pi * 2 + rng.range(-0.3, 0.3)
            let out = v3(cos(a), 0, sin(a))
            let h = H * (i == 0 ? 1 : rng.range(0.5, 0.98))
            let base = out * (fence ? (R - rc) * (i == 0 ? 0 : rng.range(0.5, 1)) : ctx.S * 0.05)
            let topP = withY(base + out * (fence ? rng.range(0, 0.05) : R * rng.range(0.35, 0.85)), h)
            let pts = fence ? [withY(base, -0.02), lerp3(base, topP, 0.5), topP]
                : bezier(withY(base, -0.02), withY(base + out * (R * 0.35), h * 0.15), topP, hi ? 5 : 3)
            let radii = pts.indices.map { $0 == pts.count - 1 ? rc * 0.35 : rc }
            var to = TubeOpts(); to.ribs = fence ? 6 : 12; to.ribDepth = fence ? 0.25 : 0.12; to.capEnd = true
            tube(solid, pts, radii, fence ? 12 : hi ? 16 : 10, tubeCol, to)
            tips.append(topP)
        }
    }
    if ctx.bloom {
        let env = Env(c: v3(0, H / 2, 0), r: v3(R, H / 2, R))
        let fb = ctx.bucket(ctx.flowerKey, "flowers")
        for t in tips {
            for _ in 0..<(hi ? 3 : 2) {
                let a = rng.range(0, .pi * 2)
                let sz = 0.1
                ctx.foliageCard(fb, t + v3(cos(a) * 0.05, 0.03, sin(a) * 0.05), v3(cos(a), 1.2, sin(a)), v3(cos(a), 0, sin(a)), sz, sz, env, false, ctx.flowerCellRect(), ctx.flowerTint(), 0.1)
            }
        }
    }
}

@MainActor func buildPaddle(_ ctx: PlantCtx) {
    let rng = ctx.rng, hi = ctx.hi
    let H = ctx.H, R = ctx.R
    let solid = ctx.bucket("solid", "foliage")
    let leaf = ctx.leaf ?? rgb("#6a8a4a")
    let spine = rgb(ctx.tr.spine ?? "#d8d0b8")
    let padW = min(0.36, max(0.1, 0.1 * (ctx.S * H).squareRoot() + 0.08))
    let padH = padW * 1.25, th = padW * 0.17
    let maxPads = ri((hi ? 19 : 10) * min(1, max(0.5, ctx.S * H / 3)))
    struct Pad { var c: V3; var up: V3; var side: V3; var n: V3; var gen: Int }
    var pads: [Pad] = []
    var queue: [Pad] = []
    let nb = max(2, min(4, ri(ctx.S / (padW * 2.2))))
    for i in 0..<nb {
        let a = rng.range(0, .pi * 2)
        let ux = rng.normal() * 0.25, uz = rng.normal() * 0.25
        let up = nrmz(v3(ux, 1, uz))
        let n = nrmz(v3(cos(a), 0, sin(a)))
        let side = nrmz(simd_cross(up, n))
        let nn = nrmz(simd_cross(side, up))
        let ba = Double(i) / Double(nb) * .pi * 2 + rng.range(-0.4, 0.4)
        let p = Pad(c: v3(cos(ba) * R * 0.45, padH * 0.38, sin(ba) * R * 0.45), up: up, side: side, n: nn, gen: 0)
        pads.append(p)
        queue.append(p)
    }
    while !queue.isEmpty && pads.count < maxPads {
        let par = queue.removeFirst()
        let kids = rng.int(1, 3)
        var k = 0
        while k < kids && pads.count < maxPads {
            k += 1
            let alpha = rng.range(-1.1, 1.1)
            let attach = par.c + par.up * (cos(alpha) * padH * 0.45) + par.side * (sin(alpha) * padW * 0.45)
            var up = rotate(par.up, axis: par.n, angle: -alpha * 0.8 + rng.range(-0.3, 0.3)) + nrmz(v3(par.c.x, 0, par.c.z)) * 0.35
            up.y = max(0.15, up.y)
            up = nrmz(up)
            let nn = rotate(par.n, axis: up, angle: rng.range(-0.8, 0.8))
            let side = nrmz(simd_cross(up, nn))
            let n = nrmz(simd_cross(side, up))
            let c = attach + up * (padH * 0.45)
            if c.y + padH * 0.5 > H * 1.05 || hypot(c.x, c.z) + padW * 0.5 > R * 1.05 { continue }
            let p = Pad(c: c, up: up, side: side, n: n, gen: par.gen + 1)
            pads.append(p)
            queue.append(p)
        }
    }
    let segs = hi ? 8 : 6, rings = 4
    for p in pads {
        gridSurface(solid, segs, rings, { u, v in
            let t = u * .pi * 2, ph = -Double.pi / 2 + .pi * v
            return p.c + p.side * (cos(ph) * cos(t) * padW * 0.5) + p.up * (sin(ph) * padH * 0.5) + p.n * (cos(ph) * sin(t) * th * 0.5)
        }, { pt, _, v in
            let speck = sin(pt.x * 91 + pt.y * 57) * sin(pt.z * 73 + pt.y * 31) > 0.6 ? 0.35 : 0
            return mix(mul(leaf, 0.8 + 0.25 * v), spine, speck)
        })
    }
    let maxGen = pads.map(\.gen).max() ?? 0
    let rim = pads.filter { $0.gen == maxGen || $0.gen >= 2 }.map { ShellPt(p: $0.c + $0.up * (padH * 0.48), n: $0.up) }
    let env = Env(c: v3(0, H / 2, 0), r: v3(R, H / 2, R))
    if ctx.bloom {
        var o = PlantCtx.FlowerOpts(); o.cross = false; o.push = 0.1
        ctx.addFlowers(rim, ri((hi ? 10 : 5) * ctx.tr.flowerDensity), padW * 0.4, env, o)
    }
    if let fruit = ctx.fruit, !rim.isEmpty {
        let fb = ctx.bucket("solid", "foliage")
        for _ in 0..<min(rim.count * 2, hi ? 6 : 3) {
            let r = rim[rng.int(0, rim.count - 1)]
            let ox = rng.normal(), oz = rng.normal()
            let off = v3(ox, 0, oz) * (padW * 0.2)
            blob(fb, r.p + off + v3(0, 0.02, 0), v3(0.022, 0.032, 0.022), mul(fruit, rng.range(0.85, 1.1)), 5, 3)
        }
    }
}
