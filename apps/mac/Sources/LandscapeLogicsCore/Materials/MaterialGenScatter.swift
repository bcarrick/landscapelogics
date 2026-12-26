// Scatter generators: z-buffered stones (gravel, river rock, pebbles, exposed aggregate) and z-buffered
// strokes (grass blades, mulch shreds, pine needles, clover). Positions are in meters and wrap around
// the tile; counts depend on area, not resolution. Port of src/materials/gen/scatter.ts.

import Foundation

extension MaterialGen {
    struct PebbleParams {
        var colors: [JSONValue]
        var vary = 0.1
        var hue = 0.03
        var size: [Double]
        var coverage = 1.5
        var shape = "round"
        var aspect: [Double] = [1, 1.5]
        var height = 0.55
        var sizeBias = 1.6
        var speckle = 0.0
        var porous = 0.0
        var mottle = 0.08
        var gloss = 1.0
        var ao = 0.35

        init(colors: [JSONValue], size: [Double]) {
            self.colors = colors
            self.size = size
        }

        init(_ j: JSONValue) {
            colors = j.mArr("colors") ?? []
            size = j.mNums("size") ?? [0.01, 0.02]
            vary = j.mNum("vary", 0.1)
            hue = j.mNum("hue", 0.03)
            coverage = j.mNum("coverage", 1.5)
            shape = j.mStr("shape") ?? "round"
            aspect = j.mNums("aspect") ?? [1, 1.5]
            height = j.mNum("height", 0.55)
            sizeBias = j.mNum("sizeBias", 1.6)
            speckle = j.mNum("speckle", 0)
            porous = j.mNum("porous", 0)
            mottle = j.mNum("mottle", 0.08)
            gloss = j.mNum("gloss", 1)
            ao = j.mNum("ao", 0.35)
        }
    }

    /// Draws stones into `t` using `zb` as z-buffer (mm).
    static func drawStones(_ ctx: Ctx, _ t: Tex, _ zb: FBuf, _ p: PebbleParams, _ rng: Rng, _ roughOut: FBuf?) {
        let n = t.n, S = t.S, k = t.k
        let dn = Double(n)
        let pal = Palette(p.colors)
        let cov = p.coverage
        let dmin = p.size[0], dmax = p.size[1]
        let bias = p.sizeBias
        let meanD = dmin + (dmax - dmin) / (1 + bias)
        let count = jsRoundI((cov * S * S) / (Double.pi * (meanD / 2) * (meanD / 2)))
        let asp = p.aspect
        let hRel = p.height
        let shape = p.shape == "angular" ? 1 : (p.shape == "flat" ? 2 : 0)
        let tone = field(ctx, max(0.004, meanD * 0.6), 2, 0.5)
        let W = whiteNoise(ctx, "stones")
        let mottle = p.mottle, speck = p.speckle, porous = p.porous, ao = p.ao, gloss = p.gloss
        let vary = p.vary, hue = p.hue
        let NV = 7
        var nx = [Double](repeating: 0, count: NV), ny = nx, nr = nx
        for _ in 0..<max(0, count) {
            let cx = rng.float() * dn, cy = rng.float() * dn
            let d = dmin + (dmax - dmin) * pow(rng.float(), bias)
            let a = rng.range(asp[0], asp[1])
            let rx = max(0.6, (d / 2) * a.squareRoot() * k)
            let ry = max(0.6, (d / 2 / a.squareRoot()) * k)
            let ang = rng.float() * Double.pi
            let ca = cos(ang), sa = sin(ang)
            let col = jitterRgb(pal.pick(rng), rng, vary, hue)
            let hmax = (d / 2) * 1000 * hRel * rng.range(0.7, 1.15)
            let z0 = -rng.float() * hmax * 0.45
            let ox = floorI(rng.float() * dn), oy = floorI(rng.float() * dn)
            let tlx = rng.range(-0.25, 0.25), tly = rng.range(-0.25, 0.25)
            let rgh = gloss * rng.range(0.85, 1)
            var nv = 0
            if shape == 1 {
                nv = rng.int(5, NV)
                let base = rng.float() * Double.pi * 2
                for v in 0..<nv {
                    let th = base + ((Double(v) + rng.range(-0.3, 0.3)) / Double(nv)) * Double.pi * 2
                    nx[v] = Double(Float(cos(th)))
                    ny[v] = Double(Float(sin(th)))
                    nr[v] = Double(Float(rng.range(0.72, 1)))
                }
            }
            let ext = max(rx, ry) + 1
            let i0 = floorI(cx - ext), i1 = ceilI(cx + ext)
            let j0 = floorI(cy - ext), j1 = ceilI(cy + ext)
            for j in j0...j1 {
                let wj = j < 0 ? j + n : (j >= n ? j - n : j)
                // the web version silently skips pixels outside the tile when a stone is wider than it
                if wj < 0 || wj >= n { continue }
                let dy = Double(j) + 0.5 - cy
                for i in i0...i1 {
                    let dx = Double(i) + 0.5 - cx
                    let lx = (dx * ca + dy * sa) / rx
                    let ly = (-dx * sa + dy * ca) / ry
                    var qd: Double
                    if shape == 1 {
                        qd = 0
                        for v in 0..<nv {
                            let g = (lx * nx[v] + ly * ny[v]) / nr[v]
                            if g > qd { qd = g }
                        }
                    } else {
                        qd = (lx * lx + ly * ly).squareRoot()
                    }
                    if qd >= 1 { continue }
                    var prof: Double
                    if shape == 1 { prof = min(1, (1 - qd) * 3.2) * 0.85 + (1 - qd) * 0.15 }
                    else if shape == 2 { prof = max(0, 1 - qd * qd * qd * qd).squareRoot() }
                    else { prof = (1 - qd * qd).squareRoot() }
                    let z = z0 + hmax * (prof + (lx * tlx + ly * tly) * 0.3)
                    let wi = i < 0 ? i + n : (i >= n ? i - n : i)
                    if wi < 0 || wi >= n { continue }
                    let q = wj * n + wi
                    if z <= zb[q] { continue }
                    zb[q] = z
                    var tx = wi + ox
                    if tx >= n { tx -= n }
                    var ty = wj + oy
                    if ty >= n { ty -= n }
                    var m = (1 + tone[ty * n + tx] * mottle) * (1 - ao * qd * qd * qd)
                    if speck > 0 {
                        let wv = W[q]
                        if wv > 0.75 { m *= 1 + speck * 0.9 }
                        else if wv < -0.8 { m *= 1 - speck * 0.7 }
                    }
                    if porous > 0 && W[q] > 1 - porous * 0.5 {
                        m *= 0.45
                        zb[q] -= hmax * 0.25
                    }
                    t.r[q] = col.r * m; t.g[q] = col.g * m; t.b[q] = col.b * m
                    if let roughOut { roughOut[q] = rgh }
                }
            }
        }
    }

    static func genPebbles(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let pp = PebbleParams(p)
        let bg = hexToRgb(p.mStr("bg") ?? "#808080")
        let F = field(ctx, 0.01, 3, 0.5)
        let zb = FBuf(N)
        let meanD = (pp.size[0] + pp.size[1]) / 2
        let height = p.mNum("height", 0.55)
        let bgH = -(meanD / 2) * 1000 * height * 0.5
        for q in 0..<N {
            let m = 1 + 0.18 * F[q]
            t.r[q] = bg.r * m; t.g[q] = bg.g * m; t.b[q] = bg.b * m
            zb[q] = bgH + F[q] * 0.3
        }
        let rough = t.ensureRough(1)
        drawStones(ctx, t, zb, pp, ctx.rng("stones"), rough)
        if let mx = p.mObj("matrix") {
            let mc = hexToRgb(mx.mStr("color") ?? "#a0a0a0")
            let level = bgH + (mx.mNum("level", 0.5) * (meanD / 2) * 1000 * height - bgH)
            let G = field(ctx, 0.0015, 2, 0.6)
            let W = whiteNoise(ctx, "matrix")
            for q in 0..<N {
                let lv = level + G[q] * 0.15
                if zb[q] < lv {
                    let m = 1 + 0.06 * G[q] + 0.05 * W[q]
                    t.r[q] = mc.r * m; t.g[q] = mc.g * m; t.b[q] = mc.b * m
                    zb[q] = lv
                    rough[q] = 1
                } else if zb[q] < lv + 0.6 {
                    let s = 1 - (zb[q] - lv) / 0.6
                    t.r[q] += (mc.r - t.r[q]) * s * 0.5
                    t.g[q] += (mc.g - t.g[q]) * s * 0.5
                    t.b[q] += (mc.b - t.b[q]) * s * 0.5
                }
            }
        }
        t.h.copy(from: zb)
        if let rf = p.mNum("rough") { for q in 0..<N { rough[q] *= rf } }
        return t
    }

    // MARK: strokes

    struct StrokeLayer {
        var density: Double
        var len: [Double]
        var width: [Double]
        var colors: [JSONValue]
        var vary: Double
        var hue: Double
        var angle: Double
        var spread: Double
        var bend: Double
        var taper: Double
        var z: [Double]
        var rise: Double
        var shade: Double
        var jag: Double
        var clover: Bool
        var patch: Double
        var patchColor: String?

        init(_ j: JSONValue) {
            density = j.mNum("density", 0)
            len = j.mNums("len") ?? [0.01, 0.02]
            width = j.mNums("width") ?? [0.001, 0.002]
            colors = j.mArr("colors") ?? []
            vary = j.mNum("vary", 0.1)
            hue = j.mNum("hue", 0.04)
            angle = j.mNum("angle", 0)
            spread = j.mNum("spread", Double.pi)
            bend = j.mNum("bend", 0)
            taper = j.mNum("taper", 0.7)
            z = j.mNums("z") ?? [0, 1]
            rise = j.mNum("rise", 0)
            shade = j.mNum("shade", 0.3)
            jag = j.mNum("jag", 0)
            clover = j.mTruthy("clover")
            patch = j.mNum("patch", 0)
            patchColor = j.mStr("patchColor")
        }
    }

    /// Rasterizes one line segment of a stroke with per-pixel z test.
    private static func strokeSegment(_ t: Tex, _ zb: FBuf, _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ t0: Double, _ t1: Double, _ w0: Double, _ taper: Double, _ zBase: Double, _ rise: Double, _ r: Double, _ g: Double, _ b: Double, _ shade: Double, _ jag: Double, _ jagPhase: Double) {
        let n = t.n
        let dx = bx - ax, dy = by - ay
        let L2 = dx * dx + dy * dy
        if L2 < 1e-6 { return }
        let invL2 = 1 / L2
        let wmax = w0 * 0.5 + 0.75
        let rj = w0 * 0.5 * (1 + jag * 0.3) + 0.5
        let rej = rj * rj
        let ymin = floorI(min(ay, by) - wmax), ymax = ceilI(max(ay, by) + wmax)
        if ymax < ymin { return }
        for j in ymin...ymax {
            let py = Double(j) + 0.5
            var xa: Double, xb: Double
            if abs(dy) < 1e-6 {
                xa = min(ax, bx)
                xb = max(ax, bx)
            } else {
                var ta = (py - wmax - ay) / dy, tb = (py + wmax - ay) / dy
                if ta > tb { swap(&ta, &tb) }
                ta = max(0, ta)
                tb = min(1, tb)
                if ta > tb { continue }
                xa = min(ax + dx * ta, ax + dx * tb)
                xb = max(ax + dx * ta, ax + dx * tb)
            }
            let i0 = floorI(xa - wmax), i1 = ceilI(xb + wmax)
            if i1 < i0 { continue }
            let wj = wrapI(j, n)
            for i in i0...i1 {
                let px = Double(i) + 0.5
                var s = ((px - ax) * dx + (py - ay) * dy) * invL2
                if s < 0 { s = 0 } else if s > 1 { s = 1 }
                let ex = ax + dx * s - px, ey = ay + dy * s - py
                let d2 = ex * ex + ey * ey
                if d2 >= rej { continue }
                let dist = d2.squareRoot()
                let tg = t0 + (t1 - t0) * s
                var hw = w0 * 0.5 * (1 - taper * tg * tg)
                if jag > 0 { hw *= 1 + jag * 0.3 * sin(tg * 19 + jagPhase) }
                let cov = clamp01(hw - dist + 0.5)
                if cov <= 0 { continue }
                let q = wj * n + wrapI(i, n)
                let z = zBase + rise * tg - (dist / max(0.5, hw)) * 0.15
                if z <= zb[q] { continue }
                let m = 1 - shade * (1 - tg)
                let a = cov
                t.r[q] += (r * m - t.r[q]) * a
                t.g[q] += (g * m - t.g[q]) * a
                t.b[q] += (b * m - t.b[q]) * a
                if cov > 0.5 { zb[q] = z }
            }
        }
    }

    private static func drawDisc(_ t: Tex, _ zb: FBuf, _ cx: Double, _ cy: Double, _ rad: Double, _ z: Double, _ r: Double, _ g: Double, _ b: Double) {
        let n = t.n
        let i0 = floorI(cx - rad - 1), i1 = ceilI(cx + rad + 1)
        let j0 = floorI(cy - rad - 1), j1 = ceilI(cy + rad + 1)
        for j in j0...j1 {
            let wj = wrapI(j, n)
            let dy = Double(j) + 0.5 - cy
            for i in i0...i1 {
                let dx = Double(i) + 0.5 - cx
                let dist = (dx * dx + dy * dy).squareRoot()
                let cov = clamp01(rad - dist + 0.5)
                if cov <= 0 { continue }
                let q = wj * n + wrapI(i, n)
                let zz = z + (1 - dist / (rad + 0.5)) * 0.4
                if zz <= zb[q] { continue }
                let m = 0.8 + 0.2 * (1 - dist / (rad + 0.5))
                t.r[q] += (r * m - t.r[q]) * cov
                t.g[q] += (g * m - t.g[q]) * cov
                t.b[q] += (b * m - t.b[q]) * cov
                if cov > 0.5 { zb[q] = zz }
            }
        }
    }

    /// Draw one stroke layer into t / zb.
    static func drawStrokes(_ ctx: Ctx, _ t: Tex, _ zb: FBuf, _ L: StrokeLayer, _ rng: Rng) {
        let n = t.n, S = t.S, k = t.k
        let dn = Double(n)
        let pal = Palette(L.colors)
        let count = jsRoundI(L.density * S * S)
        let spread = L.spread
        let base = L.angle
        let patch = L.patch
        let P = patch > 0 ? field(ctx, 0.25, 3, 0.55) : nil
        let pc = L.patchColor.map(hexToRgb) ?? RGB(0.6, 0.58, 0.3)
        for _ in 0..<max(0, count) {
            let cx = rng.float() * dn, cy = rng.float() * dn
            let len = rng.range(L.len[0], L.len[1]) * k
            let w = max(0.6, rng.range(L.width[0], L.width[1]) * k)
            let ang = base + (rng.float() * 2 - 1) * spread
            var col = jitterRgb(pal.pick(rng), rng, L.vary, L.hue)
            if let P {
                let pv = P[(floorI(cy) % n) * n + (floorI(cx) % n)]
                let sm = smoothstep(0.3, 1.6, pv) * patch
                col = RGB(col.r + (pc.r - col.r) * sm, col.g + (pc.g - col.g) * sm, col.b + (pc.b - col.b) * sm)
            }
            let z = rng.range(L.z[0], L.z[1])
            let rise = L.rise
            if L.clover {
                let rad = w / 2
                for lf in 0..<3 {
                    let th = ang + (Double(lf) * Double.pi * 2) / 3
                    let m = 0.92 + rng.float() * 0.16
                    drawDisc(t, zb, cx + cos(th) * rad * 0.95, cy + sin(th) * rad * 0.95, rad, z + rise, col.r * m, col.g * m, col.b * m)
                }
                continue
            }
            let dxu = cos(ang), dyu = sin(ang)
            let bend = L.bend * len * (rng.float() * 2 - 1)
            let ex = cx + dxu * len, ey = cy + dyu * len
            let mx = cx + dxu * len * 0.5 - dyu * bend, my = cy + dyu * len * 0.5 + dxu * bend
            let jp = rng.float() * 6.28
            if abs(bend) < 0.6 {
                strokeSegment(t, zb, cx, cy, ex, ey, 0, 1, w, L.taper, z, rise, col.r, col.g, col.b, L.shade, L.jag, jp)
            } else {
                strokeSegment(t, zb, cx, cy, mx, my, 0, 0.5, w, L.taper, z, rise, col.r, col.g, col.b, L.shade, L.jag, jp)
                strokeSegment(t, zb, mx, my, ex, ey, 0.5, 1, w, L.taper, z, rise, col.r, col.g, col.b, L.shade, L.jag, jp)
            }
        }
    }

    static func genStrokes(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let N = n * n
        let t = Tex(n, S)
        let bg = hexToRgb(p.mStr("bg") ?? "#556b2f")
        let bgc = (p.mStrs("bgColors") ?? []).map(hexToRgb)
        let F = field(ctx, 0.02, 3, 0.5)
        let L = field(ctx, 0.15, 3, 0.5)
        let zb = FBuf(N)
        for q in 0..<N {
            var r = bg.r, g = bg.g, b = bg.b
            if !bgc.isEmpty {
                let c1 = bgc[0]
                let s1 = smoothstep(0.2, 1.2, F[q])
                r += (c1.r - r) * s1
                g += (c1.g - g) * s1
                b += (c1.b - b) * s1
                if bgc.count > 1 {
                    let c2 = bgc[1]
                    let s2 = smoothstep(0.2, 1.2, -F[q])
                    r += (c2.r - r) * s2
                    g += (c2.g - g) * s2
                    b += (c2.b - b) * s2
                }
            }
            let m = 1 + 0.2 * F[q] + 0.08 * L[q]
            t.r[q] = r * m; t.g[q] = g * m; t.b[q] = b * m
            zb[q] = F[q] * 0.4 - 1
        }
        let rng = ctx.rng("strokes")
        for layer in p.mArr("layers") ?? [] { drawStrokes(ctx, t, zb, StrokeLayer(layer), rng) }
        if let st = p.mObj("stripes") {
            let cnt = Double(max(1, jsRoundI(st.mNum("count", 1))))
            let amount = st.mNum("amount", 0)
            for j in 0..<n {
                let v = sin(((Double(j) + 0.5) / Double(n)) * Double.pi * 2 * cnt)
                let m = 1 + amount * smoothstep(-0.25, 0.25, v) - amount * 0.5
                for i in 0..<n {
                    let q = j * n + i
                    t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
                }
            }
        }
        for q in 0..<N {
            let m = 1 + 0.06 * L[q]
            t.r[q] *= m; t.g[q] *= m; t.b[q] *= m
        }
        t.h.copy(from: zb)
        if let rf = p.mNum("rough") { t.ensureRough(rf) }
        return t
    }
}
