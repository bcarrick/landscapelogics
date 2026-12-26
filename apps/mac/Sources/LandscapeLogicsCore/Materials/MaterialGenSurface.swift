// Continuous surfaces without units: concrete finishes, asphalt, stucco, paint, metal, glass.
// Port of src/materials/gen/surface.ts.

import Foundation

extension MaterialGen {
    static func genSurface(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let px = t.px
        let base = hexToRgb(p.mStr("base") ?? "#808080")
        let cols = (p.mStrs("colors") ?? []).map(hexToRgb)
        let mottle = p.mNum("mottle", 0.06) * 0.6
        let LG = field(ctx, p.mNum("mottleSize", 0.35), 4, 0.55)
        let MD = field(ctx, 0.06, 3, 0.5)
        let FN = field(ctx, 0.0018, 2, 0.6)
        let W = whiteNoise(ctx)
        let rough = t.ensureRough(1)
        let rv = p.mNum("roughVary", 0.08)
        let relief = p.mNum("relief", 1)
        for q in 0..<N {
            var r = base.r, g = base.g, b = base.b
            for c in cols.indices {
                let v = c == 0 ? LG[q] : (c == 1 ? -LG[q] : MD[q])
                let sm = smoothstep(0.6, 2.0, v) * 0.35
                r += (cols[c].r - r) * sm
                g += (cols[c].g - g) * sm
                b += (cols[c].b - b) * sm
            }
            let m = 1 + mottle * (0.7 * LG[q] + 0.3 * MD[q])
            t.r[q] = r * m; t.g[q] = g * m; t.b[q] = b * m
            rough[q] = 1 - rv * (0.5 + 0.5 * MD[q])
        }
        let f = p.mStr("finish") ?? "smooth"
        if f == "broom" {
            let ST = field(ctx, 0.5, 0.0016, 2, 0.6)
            let WP = field(ctx, 0.4, 2, 0.5)
            let bands = Double(max(1, jsRoundI(S / 0.6)))
            let shift = 0.012 * t.k
            for j in 0..<n {
                for i in 0..<n {
                    let q = j * n + i
                    var jj = j + jsRoundI(WP[q] * shift)
                    jj = wrapI(jj, n)
                    let v = ST[jj * n + i] * 0.8 + W[q] * 0.25
                    let band = sin((Double(j) / Double(n)) * Double.pi * 2 * bands + WP[q]) * 0.015
                    t.h[q] = (v * 0.3 + FN[q] * 0.08) * relief
                    let m = 1 + v * 0.035 + band + FN[q] * 0.015
                    t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                    rough[q] *= 1 - 0.04 * v
                }
            }
        } else if f == "smooth" || f == "trowel" || f == "polished" {
            let TR = field(ctx, 0.18, 3, 0.5, .ridge)
            let polished = f == "polished"
            for q in 0..<N {
                let sw = TR[q]
                t.h[q] = (MD[q] * 0.06 + FN[q] * (polished ? 0.005 : 0.025)) * relief
                let m = 1 + sw * (f == "trowel" ? 0.035 : 0.018) + FN[q] * 0.01 + W[q] * 0.006
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                rough[q] *= 1 - (f == "trowel" ? 0.18 : 0.1) * clamp01(sw * 0.5 + 0.3)
            }
        } else if f == "salt" || f == "sandblast" {
            let sb = f == "sandblast"
            for q in 0..<N {
                t.h[q] = (FN[q] * (sb ? 0.12 : 0.04) + W[q] * (sb ? 0.06 : 0.01)) * relief
                let m = 1 + FN[q] * 0.02 + W[q] * (sb ? 0.03 : 0.008)
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
            }
        } else if f == "sand" {
            for q in 0..<N {
                let v = FN[q] * 0.75 + W[q] * 0.45
                t.h[q] = (v * 0.3 + MD[q] * 0.1) * relief
                let m = 1 + v * 0.04
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
            }
        } else if f == "lace" || f == "knockdown" {
            let lace = f == "lace"
            let BL = field(ctx, lace ? 0.07 : 0.05, 4, 0.55, .fbm, "blobs")
            let th = lace ? 0.35 : -0.1
            for q in 0..<N {
                let v = BL[q] + FN[q] * 0.15
                let s = smoothstep(th, th + 0.12, v)
                let sand = FN[q] * 0.75 + W[q] * 0.4
                t.h[q] = (s * (lace ? 1.1 : 0.6) + sand * (0.12 + 0.1 * (1 - s)) + s * MD[q] * 0.08) * relief
                let m = 1 + s * 0.04 + sand * 0.03
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                rough[q] *= 1 - 0.12 * s
            }
        } else if f == "asphalt" {
            for q in 0..<N {
                let v = FN[q] * 0.7 + W[q] * 0.5
                t.h[q] = v * 0.35 * relief + MD[q] * 0.15
                let m = 1 + v * 0.06
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
            }
        } else if f == "paint" {
            let OP = field(ctx, 0.004, 2, 0.5)
            for q in 0..<N {
                t.h[q] = OP[q] * 0.02 * relief
                let m = 1 + OP[q] * 0.006 + W[q] * 0.004
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
            }
        }
        if let specks = SpeckSpec.list(p.mArr("specks")) {
            let ones = BBuf(N, 1)
            specksPass(ctx, t, ones, t.r, t.g, t.b, t.h, specks)
        }
        if p.mTruthy("stains") {
            let SN = field(ctx, 0.3, 4, 0.6, .fbm, "stains")
            let th = upperQuantile(p.mNum("stains", 0))
            for q in 0..<N {
                let s = smoothstep(th - 0.3, th + 0.8, SN[q] + FN[q] * 0.2) * 0.22
                if s <= 0 { continue }
                let m = 1 - s
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m * 1.01
            }
        }
        if let J = p.mObj("joints") {
            let cnt = max(1, jsRoundI(S / J.mNum("spacing", 1)))
            let sp = S / Double(cnt)
            let hw = J.mNum("width", 0.01) / 2
            let depth = J.mNum("depth", 3)
            let jc = J.mStr("color").map(hexToRgb)
            for j in 0..<n {
                let y = (Double(j) + 0.5) * px
                let dyl = abs(y - jsRound(y / sp) * sp)
                for i in 0..<n {
                    let x = (Double(i) + 0.5) * px
                    let dxl = abs(x - jsRound(x / sp) * sp)
                    let d = min(dxl, dyl)
                    if d > hw + 2 * px { continue }
                    let q = j * n + i
                    let e = clamp01(1 - d / max(hw, px * 0.7))
                    let groove = sin(e * 1.5708)
                    t.h[q] -= depth * groove
                    let m = 1 - 0.28 * groove
                    if let jc {
                        t.r[q] += (jc.r - t.r[q]) * groove
                        t.g[q] += (jc.g - t.g[q]) * groove
                        t.b[q] += (jc.b - t.b[q]) * groove
                    }
                    t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                    let band = clamp01(1 - (d - hw) / 0.03)
                    rough[q] *= 1 - 0.12 * band
                }
            }
        }
        let rf = p.mNum("rough", 1)
        for q in 0..<N { rough[q] = clamp01(rough[q] * rf) }
        return t
    }

    // MARK: metal

    static func genMetal(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let base = hexToRgb(p.mStr("base") ?? "#808080")
        let cols = (p.mStrs("colors") ?? []).map(hexToRgb)
        let rough = t.ensureRough(1)
        let LG = field(ctx, 0.25, 4, 0.55)
        let FN = field(ctx, 0.002, 2, 0.55)
        let W = whiteNoise(ctx)
        for q in 0..<N {
            let m = 1 + 0.03 * LG[q]
            t.r[q] = base.r * m; t.g[q] = base.g * m; t.b[q] = base.b * m
        }
        let f = p.mStr("finish") ?? "smooth"
        if f == "brushed" {
            let BR = field(ctx, 0.6, 0.0008, 2, 0.6)
            let BR2 = field(ctx, 0.15, 0.003, 2, 0.5)
            for q in 0..<N {
                let v = BR[q] * 0.7 + BR2[q] * 0.3 + W[q] * 0.15
                let m = 1 + v * 0.045
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                t.h[q] = v * 0.01
                rough[q] = 0.85 + 0.15 * clamp01(0.5 + v * 0.35)
            }
        } else if f == "powder" || f == "smooth" {
            let OP = field(ctx, 0.003, 2, 0.5)
            for q in 0..<N {
                let m = 1 + OP[q] * 0.008 + W[q] * 0.004
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                t.h[q] = OP[q] * (f == "powder" ? 0.025 : 0.004)
                rough[q] = 0.92 + 0.08 * clamp01(0.5 + OP[q] * 0.3)
            }
        } else if f == "hammered" {
            let c = cellsFor(S, 0.012, n)
            let seeds = voronoiSeeds(c, c, 0.9, ctx.seed("hammer"))
            let v = voronoiPass(n, seeds, nil, nil)
            let cellPx = S / Double(seeds.cx)
            for q in 0..<N {
                let d = (v.f1[q] * S) / cellPx
                t.h[q] = -(1 - d * d) * 0.25
                let m = 1 + (d - 0.5) * 0.06
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                rough[q] = 0.85 + 0.15 * d
            }
        } else if f == "galvanized" {
            let cells = cellsFor(S, 0.03, n)
            let seeds = voronoiSeeds(cells, cells, 0.9, ctx.seed("spangle"))
            let v = voronoiPass(n, seeds, nil, nil)
            var shade = [Double](repeating: 0, count: seeds.groups)
            let rng = ctx.rng("spangle")
            for c in shade.indices { shade[c] = Double(Float(rng.normal() * 0.07)) }
            let DN = field(ctx, 0.01, 0.003, 2, 0.5)
            for q in 0..<N {
                let s = shade[v.id[q]]
                let e = smoothstep(0, 0.004, v.edge[q] * S)
                let m = 1 + s + DN[q] * 0.025 * (1 + s * 4) - (1 - e) * 0.05
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                t.h[q] = s * 0.05 + DN[q] * 0.01
                rough[q] = 0.8 + s * 1.2 + 0.1 * (1 - e)
            }
        } else if f == "rust" || f == "patina" {
            let MD = field(ctx, 0.05, 4, 0.6)
            let DR = field(ctx, 0.02, 0.4, 3, 0.5)
            for q in 0..<N {
                var r = t.r[q], g = t.g[q], b = t.b[q]
                for c in cols.indices {
                    let vv = c == 0 ? MD[q] : (c == 1 ? -MD[q] + LG[q] * 0.5 : DR[q])
                    let sm = smoothstep(0.2, 1.4, vv + FN[q] * 0.3) * 0.75
                    r += (cols[c].r - r) * sm
                    g += (cols[c].g - g) * sm
                    b += (cols[c].b - b) * sm
                }
                let v = FN[q] * 0.6 + W[q] * 0.4
                let m = 1 + v * 0.07 + DR[q] * 0.04
                t.r[q] = r * m; t.g[q] = g * m; t.b[q] = b * m
                t.h[q] = v * 0.12 + MD[q] * 0.08
                rough[q] = 0.9 + 0.1 * clamp01(0.5 + v * 0.3)
            }
        }
        if let pat = p.mObj("patina") {
            let PT = field(ctx, 0.08, 4, 0.6, .fbm, "patina")
            let pc = hexToRgb(pat.mStr("color") ?? "#5a8a7a")
            let th = upperQuantile(pat.mNum("amount", 0.2))
            for q in 0..<N {
                let s = smoothstep(th - 0.3, th + 0.5, PT[q] + W[q] * 0.2) * 0.85
                if s <= 0 { continue }
                t.r[q] += (pc.r - t.r[q]) * s
                t.g[q] += (pc.g - t.g[q]) * s
                t.b[q] += (pc.b - t.b[q]) * s
                rough[q] += (1 - rough[q]) * s
            }
        }
        let rf = p.mNum("rough", 1)
        for q in 0..<N { rough[q] = clamp01(rough[q] * rf) }
        return t
    }

    // MARK: glass

    static func genGlass(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let base = hexToRgb(p.mStr("base") ?? "#dfe9e8")
        let LG = field(ctx, 0.4, 3, 0.5)
        let FN = p.mTruthy("frosted") ? field(ctx, 0.0015, 2, 0.6) : nil
        let W = whiteNoise(ctx)
        let rough = t.ensureRough(1)
        for q in 0..<N {
            var m = 1 + LG[q] * 0.012
            if let FN { m += FN[q] * 0.025 + W[q] * 0.015 }
            t.r[q] = base.r * m; t.g[q] = base.g * m; t.b[q] = base.b * m
            if let FN {
                t.h[q] = FN[q] * 0.03 + W[q] * 0.01
                rough[q] = 0.85 + 0.15 * clamp01(0.5 + FN[q] * 0.3)
            } else {
                t.h[q] = LG[q] * 0.01
                rough[q] = 1
            }
        }
        return t
    }
}
