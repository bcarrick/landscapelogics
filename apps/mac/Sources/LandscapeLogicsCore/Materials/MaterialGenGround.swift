// Loose ground (soil, dirt, clay, sand, decomposed granite) and natural stone slabs (marble, granite,
// boulders). Port of src/materials/gen/ground.ts.

import Foundation

extension MaterialGen {
    static func genGround(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let baseHex = p.mStr("base") ?? "#806040"
        let base = hexToRgb(baseHex)
        let cols = (p.mStrs("colors") ?? []).map(hexToRgb)
        let LG = field(ctx, p.mNum("mottleSize", 0.3), 4, 0.55)
        let MD = field(ctx, 0.05, 3, 0.5)
        let FN = field(ctx, 0.0015, 2, 0.6)
        let W = whiteNoise(ctx)
        let mottle = p.mNum("mottle", 0.1)
        let grain = p.mNum("grain", 0.25)
        let gc = p.mNum("grainColor", 0.12)
        for q in 0..<N {
            var r = base.r, g = base.g, b = base.b
            for c in cols.indices {
                let v = c == 0 ? LG[q] : (c == 1 ? -LG[q] : MD[q])
                let sm = smoothstep(0.5, 1.8, v) * 0.45
                r += (cols[c].r - r) * sm
                g += (cols[c].g - g) * sm
                b += (cols[c].b - b) * sm
            }
            let v = FN[q] * 0.6 + W[q] * 0.5
            let m = (1 + mottle * (0.65 * LG[q] + 0.35 * MD[q])) * (1 + v * gc)
            t.r[q] = r * m; t.g[q] = g * m; t.b[q] = b * m
            t.h[q] = v * grain + MD[q] * grain * 0.8 + LG[q] * 0.6
        }
        if let cl = p.mObj("clods") {
            let size = cl.mNum("size", 0.03), height = cl.mNum("height", 1)
            let c = cellsFor(S, size, n)
            let seeds = voronoiSeeds(c, c, 0.95, ctx.seed("clods"))
            let v = voronoiPass(n, seeds, nil, nil)
            let cell = S / Double(c)
            let seed = Int(ctx.seed("clodtone"))
            for q in 0..<N {
                let e = clamp01((v.edge[q] * S) / (cell * 0.45))
                let dome = (e * (2 - e)).squareRoot()
                let tone = (Double(hashInt(v.id[q], seed, 3, 7) % 1000) / 1000 - 0.5) * 0.16
                t.h[q] += dome * height
                let m = 1 + tone + (dome - 0.6) * 0.14
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
            }
        }
        if let C = p.mObj("cracks") {
            let size = C.mNum("size", 0.2), width = C.mNum("width", 0.004), depth = C.mNum("depth", 2)
            let c = cellsFor(S, size, n)
            let seeds = voronoiSeeds(c, c, 0.9, ctx.seed("cracks"))
            let WX = field(ctx, size * 0.5, 3, 0.5, .fbm, "cwx")
            let WY = field(ctx, size * 0.5, 3, 0.5, .fbm, "cwy")
            let amp = (size * 0.12) / S
            let wx = FBuf(N), wy = FBuf(N)
            for q in 0..<N {
                wx[q] = WX[q] * amp
                wy[q] = WY[q] * amp
            }
            let v = voronoiPass(n, seeds, wx, wy)
            let cc = C.mStr("color").map(hexToRgb)
            for q in 0..<N {
                let d = v.edge[q] * S
                let w = width * (0.6 + 0.5 * (FN[q] * 0.5 + 0.5))
                let cr = 1 - smoothstep(w * 0.3, w, d)
                let curl = smoothstep(0, size * 0.25, d)
                t.h[q] += -depth * cr + (1 - curl) * 0.6 * (1 - cr)
                if cr > 0 {
                    let m = 1 - 0.55 * cr
                    if let cc {
                        t.r[q] += (cc.r - t.r[q]) * cr * 0.7
                        t.g[q] += (cc.g - t.g[q]) * cr * 0.7
                        t.b[q] += (cc.b - t.b[q]) * cr * 0.7
                    }
                    t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                } else {
                    let m = 1 + (1 - curl) * 0.05
                    t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                }
            }
        }
        if let R = p.mObj("ripples") {
            let dir = R.mNum("dir", 0.35)
            let spacing = R.mNum("spacing", 0.05), height = R.mNum("height", 1)
            let kx = jsRound((S * cos(dir)) / spacing)
            let ky = jsRound((S * sin(dir)) / spacing)
            let WP = field(ctx, spacing * 4, 3, 0.5, .fbm, "ripw")
            for j in 0..<n {
                for i in 0..<n {
                    let q = j * n + i
                    let ph = (kx * (Double(i) + 0.5) + ky * (Double(j) + 0.5)) / Double(n) + WP[q] * 0.6
                    let f = ph - ph.rounded(.down)
                    let hgt = f < 0.75 ? f / 0.75 : 1 - (f - 0.75) / 0.25
                    let s = smoothstep(0, 1, hgt)
                    t.h[q] += (s - 0.5) * height
                    let m = 1 + (s - 0.5) * 0.05
                    t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                }
            }
        }
        if let specks = SpeckSpec.list(p.mArr("specks")) { specksPass(ctx, t, nil, t.r, t.g, t.b, t.h, specks) }
        let stones = p.mObj("stones"), bits = p.mObj("bits")
        if stones != nil || bits != nil {
            let zb = FBuf(N)
            zb.copy(from: t.h)
            if let st = stones {
                var pp = PebbleParams(colors: st.mArr("colors") ?? [], size: st.mNums("size") ?? [0.004, 0.01])
                pp.coverage = st.mNum("coverage", 1.5)
                pp.shape = "round"
                pp.height = 0.45
                pp.sizeBias = 2.2
                pp.vary = 0.12
                drawStones(ctx, t, zb, pp, ctx.rng("gstones"), nil)
            }
            if let bits { drawStrokes(ctx, t, zb, StrokeLayer(bits), ctx.rng("gbits")) }
            t.h.copy(from: zb)
        }
        if let rf = p.mNum("rough") { t.ensureRough(rf) }
        return t
    }

    // MARK: slabs

    static func genSlab(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let base = hexToRgb(p.mStr("base") ?? "#808080")
        let pal = p.mArr("colors").map { Palette($0) }
        let CL = field(ctx, p.mNum("cloudSize", 0.2), 4, 0.55)
        let W = whiteNoise(ctx)
        let rough = t.ensureRough(1)
        let cloud = p.mNum("cloud", 0.06)
        let roughVary = p.mNum("roughVary", 0.08)
        for q in 0..<N {
            var r = base.r, g = base.g, b = base.b
            if let pal {
                let c = pal.colors[0]
                let sm = smoothstep(0.2, 1.5, CL[q]) * 0.6
                r += (c.r - r) * sm
                g += (c.g - g) * sm
                b += (c.b - b) * sm
                if pal.colors.count > 1 {
                    let c2 = pal.colors[1]
                    let s2 = smoothstep(0.2, 1.5, -CL[q]) * 0.6
                    r += (c2.r - r) * s2
                    g += (c2.g - g) * s2
                    b += (c2.b - b) * s2
                }
            }
            let m = 1 + cloud * CL[q] + W[q] * 0.012
            t.r[q] = r * m; t.g[q] = g * m; t.b[q] = b * m
            rough[q] = 1 - roughVary * (0.5 + 0.5 * CL[q])
        }
        if let cr = p.mObj("crystals") {
            let colors = cr.mStrs("colors") ?? []
            let coverage = cr.mNums("coverage") ?? []
            let size = cr.mNum("size", 0.003)
            for m in colors.indices {
                let X = field(ctx, size, 2, 0.5, .fbm, "scrys\(m)")
                let cc = hexToRgb(colors[m])
                let th = upperQuantile(m < coverage.count ? coverage[m] : 0.1)
                for q in 0..<N {
                    let v = X[q] + W[q] * 0.3
                    let s = smoothstep(th, th + 0.2, v)
                    if s <= 0 { continue }
                    t.r[q] += (cc.r - t.r[q]) * s
                    t.g[q] += (cc.g - t.g[q]) * s
                    t.b[q] += (cc.b - t.b[q]) * s
                    t.h[q] += s * 0.02
                }
            }
        }
        if let veins = p.mArr("veins") {
            for (vi, V) in veins.enumerated() {
                let dir = V.mNum("dir") ?? 0.6 + Double(vi) * 0.9
                let spacing = V.mNum("spacing", 0.2)
                let turb = V.mNum("turb", 1), width = V.mNum("width", 0.05), amount = V.mNum("amount", 0.5)
                let kx = jsRound((S * cos(dir)) / spacing)
                let ky = jsRound((S * sin(dir)) / spacing)
                let T1 = field(ctx, spacing * 1.2, 5, 0.55, .fbm, "vt\(vi)")
                let T2 = field(ctx, spacing * 0.3, 3, 0.5, .fbm, "vu\(vi)")
                let vc = hexToRgb(V.mStr("color") ?? "#808080")
                for j in 0..<n {
                    for i in 0..<n {
                        let q = j * n + i
                        let ph = ((kx * (Double(i) + 0.5) + ky * (Double(j) + 0.5)) / Double(n)) * Double.pi + turb * (T1[q] + 0.35 * T2[q])
                        let sv = abs(sin(ph))
                        let line = 1 - smoothstep(width * 0.25, width, sv)
                        if line <= 0 { continue }
                        let a = line * amount * (0.65 + 0.35 * smoothstep(-1, 1, T2[q]))
                        t.r[q] += (vc.r - t.r[q]) * a
                        t.g[q] += (vc.g - t.g[q]) * a
                        t.b[q] += (vc.b - t.b[q]) * a
                        t.h[q] -= a * 0.03
                    }
                }
            }
        }
        if let specks = SpeckSpec.list(p.mArr("specks")) { specksPass(ctx, t, nil, t.r, t.g, t.b, t.h, specks) }
        if p.mTruthy("relief") {
            let relief = p.mNum("relief", 0)
            let rs = p.mNum("reliefSize", 0.12)
            let RL = field(ctx, rs, 5, 0.55, .fbm, "relief")
            let RR = field(ctx, rs * 0.6, 4, 0.5, .ridge, "reliefr")
            let FN = field(ctx, 0.003, 2, 0.6)
            for q in 0..<N {
                let hh = relief * (RL[q] * 0.8 + RR[q] * 0.5) + FN[q] * 0.35 + W[q] * 0.1
                t.h[q] += hh
                let m = 1 + RL[q] * 0.06 + RR[q] * 0.05
                t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
            }
            if p.mTruthy("cracks") {
                let CR = field(ctx, rs * 1.5, 3, 0.5, .ridge, "cracks")
                let th = 2.4 - p.mNum("cracks", 0) * 0.8
                for q in 0..<N {
                    let c = smoothstep(th, th + 0.5, CR[q])
                    if c <= 0 { continue }
                    t.h[q] -= c * relief * 0.8
                    let m = 1 - 0.45 * c
                    t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                }
            }
        }
        if let li = p.mObj("lichen") {
            let LI = field(ctx, 0.06, 4, 0.6, .fbm, "slichen")
            let lc = hexToRgb(li.mStr("color") ?? "#a0a080")
            let th = upperQuantile(li.mNum("amount", 0.05))
            for q in 0..<N {
                let s = smoothstep(th, th + 0.3, LI[q] + W[q] * 0.35) * 0.85
                if s <= 0 { continue }
                t.r[q] += (lc.r - t.r[q]) * s
                t.g[q] += (lc.g - t.g[q]) * s
                t.b[q] += (lc.b - t.b[q]) * s
                t.h[q] += s * 0.3
                rough[q] = 1
            }
        }
        let rf = p.mNum("rough", 1)
        for q in 0..<N { rough[q] = clamp01(rough[q] * rf) }
        return t
    }
}
