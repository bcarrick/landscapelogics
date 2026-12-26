// Profile surfaces (board-and-batten, standing seam metal, barrel tile, corrugated), woven fabric and
// tree bark. Roofing convention: courses run along U and "downhill" is +V (down the image); seams and
// barrels run along V. Port of src/materials/gen/misc.ts.

import Foundation

extension MaterialGen {
    static func genProfile(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let px = t.px
        let pal = Palette(p.mArr("colors") ?? [])
        let rng = ctx.rng("profile")
        let cols = max(1, jsRoundI(S / p.mNum("period", 0.3)))
        let P = S / Double(cols)
        let course = p.mNum("course")
        let rowsN = (course != nil && course! != 0) ? max(1, jsRoundI(S / course!)) : 1
        let L = S / Double(rowsN)
        let vary = p.mNum("vary", 0.04)
        var tone: [RGB] = []
        for _ in 0..<(cols * rowsN) { tone.append(jitterRgb(pal.pick(rng), rng, vary, vary * 0.4)) }
        let rough = t.ensureRough(1)
        let FN = field(ctx, 0.002, 2, 0.6)
        let ST = field(ctx, 0.003, 0.35, 2, 0.55)
        let LG = field(ctx, 0.3, 3, 0.5)
        let W = whiteNoise(ctx)
        let depth = p.mNum("depth", 20)
        let finish = p.mStr("finish") ?? "paint"
        let kind = p.mStr("kind") ?? "batten"
        var spangle: IBuf? = nil
        var spShade: [Double] = []
        if finish == "galvanized" {
            let c = cellsFor(S, 0.035, n)
            let seeds = voronoiSeeds(c, c, 0.9, ctx.seed("spg"))
            spangle = voronoiPass(n, seeds, nil, nil).id
            spShade = (0..<seeds.groups).map { _ in Double(Float(rng.normal() * 0.06)) }
        }
        for j in 0..<n {
            let y = (Double(j) + 0.5) * px
            let row = floorI(y / L)
            let v01 = (y - Double(row) * L) / L
            for i in 0..<n {
                let x = (Double(i) + 0.5) * px
                let col = floorI(x / P) % cols
                let u = (x - Double(col) * P) / P
                let q = j * n + i
                let c = tone[(row % rowsN) * cols + col]
                var h = 0.0, shade = 1.0
                if kind == "batten" {
                    let bw = min(0.35, 0.065 / P) / 2
                    let du = min(u, 1 - u)
                    let inB = 1 - smoothstep(bw - 0.004 / P, bw, du)
                    h = inB * depth
                    shade = 1 - (1 - inB) * 0.22 * (1 - smoothstep(bw, bw + 0.02 / P, du))
                } else if kind == "seam" {
                    let sw = 0.012 / P
                    let du = min(u, 1 - u)
                    let rib = 1 - smoothstep(sw * 0.4, sw, du)
                    let pencil = 0.25 * (1 - smoothstep(0, 0.006 / P, abs(u - 0.33))) + 0.25 * (1 - smoothstep(0, 0.006 / P, abs(u - 0.67)))
                    h = rib * depth + pencil * 1.5 + LG[q] * 0.35
                    shade = 1 - 0.18 * (1 - rib) * (1 - smoothstep(sw, sw + 0.03 / P, du))
                } else if kind == "barrel" {
                    let s = cos(u * Double.pi * 2)
                    h = depth * (0.5 + 0.5 * s) + v01 * 12
                    let e = 1 - smoothstep(0, 0.18, v01)
                    shade = (0.86 + 0.14 * (0.5 + 0.5 * s)) * (1 - 0.35 * pow(e, 2))
                } else {
                    let s = cos(u * Double.pi * 2)
                    h = depth * 0.5 * s
                    shade = 0.92 + 0.08 * s
                }
                var m = shade
                if finish == "clay" {
                    m *= 1 + FN[q] * 0.05 + LG[q] * 0.06 + W[q] * 0.02
                    h += FN[q] * 0.15
                    rough[q] = 0.95
                } else if finish == "wood" {
                    m *= 1 + ST[q] * 0.035 + FN[q] * 0.01
                    h += ST[q] * 0.12
                    rough[q] = 1
                } else if finish == "galvanized", let spangle {
                    let sv = spShade[spangle[q]]
                    m *= 1 + sv + ST[q] * 0.015
                    rough[q] = 0.8 + sv * 1.5
                } else if finish == "metal" {
                    m *= 1 + ST[q] * 0.012 + LG[q] * 0.015
                    rough[q] = 0.9 + 0.1 * clamp01(0.5 + ST[q] * 0.3)
                } else {
                    m *= 1 + FN[q] * 0.008 + ST[q] * 0.01
                    h += ST[q] * 0.05
                    rough[q] = 0.95
                }
                t.r[q] = c.r * m; t.g[q] = c.g * m; t.b[q] = c.b * m
                t.h[q] = h
            }
        }
        let rf = p.mNum("rough", 1)
        for q in 0..<N { rough[q] = clamp01(rough[q] * rf) }
        return t
    }

    // MARK: fabric

    static func genFabric(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let t = Tex(n, S)
        let T = max(8, jsRoundI(p.mNum("threads", 200)))
        let pal = Palette(p.mArr("warp") ?? [])
        let rng = ctx.rng("fabric")
        var warpCol: [RGB] = []
        let stripes = p.mObj("stripes")
        let sCols = (stripes?.mStrs("colors") ?? []).map(hexToRgb)
        let ws = stripes?.mNums("widths") ?? []
        var stripeAt: ((Double) -> Int)? = nil
        if stripes != nil && !ws.isEmpty && !sCols.isEmpty {
            let rep = ws.reduce(0, +)
            let reps = Double(max(1, jsRoundI(S / rep)))
            let scale = S / (reps * rep)
            stripeAt = { x in
                var r = jsMod(x, rep * scale) / scale
                for k in ws.indices {
                    if r < ws[k] { return k % sCols.count }
                    r -= ws[k]
                }
                return 0
            }
        }
        for k in 0..<T {
            let base = stripeAt.map { sCols[$0(((Double(k) + 0.5) / Double(T)) * S)] } ?? pal.pick(rng)
            warpCol.append(jitterRgb(base, rng, 0.035, 0.01))
        }
        let weftBase = p.mStr("weft").map(hexToRgb) ?? pal.average()
        var weftCol: [RGB] = []
        for _ in 0..<T { weftCol.append(jitterRgb(weftBase, rng, 0.035, 0.01)) }
        let SL = field(ctx, 0.04, 0.004, 2, 0.5)
        let SLy = field(ctx, 0.004, 0.04, 2, 0.5, .fbm, "sly")
        let LG = field(ctx, 0.15, 3, 0.5)
        let slub = p.mNum("slub", 0.05)
        let weave = p.mStr("weave") ?? "plain"
        t.ensureRough(1)
        let dT = Double(T), dn = Double(n)
        for j in 0..<n {
            let fy = ((Double(j) + 0.5) * dT) / dn
            let iy = floorI(fy) % T
            let ty = fy - fy.rounded(.down)
            for i in 0..<n {
                let fx = ((Double(i) + 0.5) * dT) / dn
                let ix = floorI(fx) % T
                let tx = fx - fx.rounded(.down)
                let q = j * n + i
                let over: Bool
                if weave == "twill" { over = (ix + iy) % 4 < 2 }
                else if weave == "basket" { over = ((ix >> 1) + (iy >> 1)) % 2 == 0 }
                else { over = (ix + iy) % 2 == 0 }
                let sx = sin(tx * Double.pi), sy = sin(ty * Double.pi)
                let c: RGB
                var h: Double, m: Double
                if over {
                    c = warpCol[ix]
                    h = 0.5 + 0.5 * sx * (0.6 + 0.4 * sy)
                    m = 0.82 + 0.18 * sx + SL[q] * slub
                } else {
                    c = weftCol[iy]
                    h = 0.5 + 0.5 * sy * (0.6 + 0.4 * sx)
                    m = 0.82 + 0.18 * sy + SLy[q] * slub
                }
                m *= 1 + LG[q] * 0.02
                t.r[q] = c.r * m; t.g[q] = c.g * m; t.b[q] = c.b * m
                t.h[q] = h * 0.25
            }
        }
        return t
    }

    // MARK: bark

    static func genBark(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let plate = hexToRgb(p.mStr("plate") ?? "#6a5a4a")
        let furrow = hexToRgb(p.mStr("furrow") ?? "#3a3028")
        let depth = p.mNum("depth", 4)
        let FN = field(ctx, 0.003, 2, 0.6)
        let LG = field(ctx, 0.12, 3, 0.5)
        let W = whiteNoise(ctx)
        t.ensureRough(1)
        if p.mTruthy("birch") {
            let LEN = field(ctx, 0.03, 0.0025, 2, 0.5, .ridge, "len")
            let PATCH = field(ctx, 0.06, 4, 0.6, .fbm, "bpatch")
            for q in 0..<N {
                var r = plate.r, g = plate.g, b = plate.b
                let m0 = 1 + LG[q] * 0.04 + FN[q] * 0.02
                let len = smoothstep(2.0, 2.8, LEN[q])
                let pat = smoothstep(1.3, 1.7, PATCH[q])
                let dark = max(len * 0.85, pat * 0.9)
                r += (furrow.r - r) * dark
                g += (furrow.g - g) * dark
                b += (furrow.b - b) * dark
                t.r[q] = r * m0; t.g[q] = g * m0; t.b[q] = b * m0
                t.h[q] = -dark * depth + FN[q] * 0.1
            }
            return t
        }
        let plateW = p.mNum("plateW", 0.05), plateL = p.mNum("plateL", 0.2)
        let cx = cellsFor(S, plateW, n), cy = cellsFor(S, plateL, n)
        let seeds = voronoiSeeds(cx, cy, 0.85, ctx.seed("bark"))
        let WX = field(ctx, 0.05, 0.2, 3, 0.5, .fbm, "bwx")
        let amp = (plateW * 0.25) / S
        let wx = FBuf(N), wy = FBuf(N)
        for q in 0..<N { wx[q] = WX[q] * amp }
        let v = voronoiPass(n, seeds, wx, wy)
        let RID = field(ctx, 0.006, 0.08, 3, 0.5, .ridge, "brid")
        let pal = p.mArr("colors").map { Palette($0) }
        let seed = Int(ctx.seed("btone"))
        let fw = plateW * 0.42
        for q in 0..<N {
            let e = v.edge[q] * S
            let pl = smoothstep(0, fw, e)
            let tone = (Double(hashInt(v.id[q], seed, 1, 2) % 1000) / 1000 - 0.5) * 0.18
            var r = plate.r, g = plate.g, b = plate.b
            if let pal {
                let c = pal.colors[Int(hashInt(v.id[q], seed, 5, 9) % UInt32(pal.colors.count))]
                r = (r + c.r) / 2
                g = (g + c.g) / 2
                b = (b + c.b) / 2
            }
            let m = (1 + tone + RID[q] * 0.05 + FN[q] * 0.04 + W[q] * 0.02) * (0.75 + 0.25 * pl)
            t.r[q] = (furrow.r + (r - furrow.r) * pl) * m
            t.g[q] = (furrow.g + (g - furrow.g) * pl) * m
            t.b[q] = (furrow.b + (b - furrow.b) * pl) * m
            t.h[q] = depth * (pl.squareRoot() - 1) + RID[q] * 0.8 * pl + FN[q] * 0.3 + LG[q] * 0.5
        }
        if let li = p.mObj("lichen") {
            let LI = field(ctx, 0.04, 4, 0.6, .fbm, "blichen")
            let lc = hexToRgb(li.mStr("color") ?? "#a0a080")
            let th = 1.6 - li.mNum("amount", 0.1) * 2
            for q in 0..<N {
                let s = smoothstep(th, th + 0.3, LI[q] + W[q] * 0.3) * 0.8
                if s <= 0 { continue }
                t.r[q] += (lc.r - t.r[q]) * s
                t.g[q] += (lc.g - t.g[q]) * s
                t.b[q] += (lc.b - t.b[q]) * s
            }
        }
        return t
    }
}
