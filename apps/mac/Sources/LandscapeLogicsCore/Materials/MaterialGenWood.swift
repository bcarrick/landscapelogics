// Wood grain: growth rings from a simple log model, fine fibers, knots and weathering checks. Grain
// runs along the unit's local x axis (texture U for boards and lumber). Port of src/materials/gen/wood.ts.

import Foundation

extension MaterialGen {
    struct WoodFields {
        var fiber: FBuf
        var warp: FBuf
        var checks: FBuf?
        var white: FBuf
    }

    static func woodFields(_ ctx: Ctx, _ w: JSONValue) -> WoodFields {
        WoodFields(
            fiber: field(ctx, 0.35, 0.0011, 2, 0.5),
            warp: field(ctx, 0.25, 0.04, 3, 0.5),
            checks: w.mTruthy("checks") ? field(ctx, 0.5, 0.004, 2, 0.4, .ridge) : nil,
            white: whiteNoise(ctx)
        )
    }

    struct Knot { var a: Double; var b: Double; var r: Double }

    struct WoodUnitExtra {
        var knots: [[Knot]]
        /// arch frequency along a (rad/m) per unit (stored as Float32 like the web app)
        var ka: [Double]
    }

    /// Per-board grain parameters (pith offset/depth, phases, ring scale, knots).
    static func prepareWoodUnits(_ units: inout [Unit], _ w: JSONValue, _ S: Double, _ rng: Rng) -> WoodUnitExtra {
        let figure = w.mNum("figure", 0.6)
        let knotDensity = w.mNum("knots", 0)
        var knots: [[Knot]] = []
        var ka = [Double](repeating: 0, count: units.count)
        for q in units.indices {
            var u = units[q]
            let len = u.cont ? S : max(0.05, u.hw * 2)
            let width = max(0.02, u.hh * 2)
            let pb1 = rng.range(-0.6, 0.6) * width
            u.pb = pb1 + rng.range(-0.05, 0.05)
            let pz1 = 0.012 + (1 - figure) * 0.25 + rng.float() * 0.06
            u.pz = pz1 * (0.6 + rng.float())
            u.ph1 = rng.float() * Double.pi * 2
            u.ph2 = rng.float() * Double.pi * 2
            u.ringMul = rng.range(0.75, 1.35)
            let arches = u.cont ? max(1, jsRoundI(S / rng.range(0.6, 1.1))) : 1
            ka[q] = Double(Float((Double.pi * 2 * Double(arches)) / len))
            var list: [Knot] = []
            let expected = knotDensity * len * width
            var count = floorI(expected) + (rng.chance(expected - expected.rounded(.down)) ? 1 : 0)
            count = min(count, 3)
            for _ in 0..<max(0, count) {
                let a = u.cont ? rng.float() * S : rng.range(-0.4, 0.4) * len
                let b = rng.range(-0.3, 0.3) * width
                let r = rng.range(0.006, 0.016)
                list.append(Knot(a: a, b: b, r: r))
            }
            knots.append(list)
            units[q] = u
        }
        return WoodUnitExtra(knots: knots, ka: ka)
    }

    struct WoodPassArgs {
        var n: Int
        var S: Double
        var ids: IBuf
        var mask: BBuf
        var la: FBuf
        var lb: FBuf
        var units: [Unit]
        var extra: WoodUnitExtra
        var ur: FBuf, ug: FBuf, ub: FBuf, fh: FBuf
        var rough: FBuf?
        var late: RGB
        var base: RGB
    }

    /// Apply grain to every masked unit pixel (multiplies unit colors, adds relief).
    static func woodPass(_ a: WoodPassArgs, _ w: JSONValue, _ F: WoodFields) {
        let n = a.n, S = a.S, ids = a.ids, mask = a.mask, la = a.la, lb = a.lb, units = a.units, extra = a.extra
        let ur = a.ur, ug = a.ug, ub = a.ub, fh = a.fh, rough = a.rough
        let k = Double(n) / S
        let ring = w.mNum("ring", 0.005)
        let contrast = w.mNum("contrast", 0.55)
        let fiberAmt = w.mNum("fiber", 0.08)
        let relief = w.mNum("relief", 0.15)
        let pores = w.mNum("pores", 0)
        let checks = w.mNum("checks", 0)
        let lr = a.late.r / max(0.02, a.base.r)
        let lg = a.late.g / max(0.02, a.base.g)
        let lbm = a.late.b / max(0.02, a.base.b)
        for j in 0..<n {
            for i in 0..<n {
                let p = j * n + i
                if !mask[p] { continue }
                let id = ids[p]
                let u = units[id]
                let A = la[p], B = lb[p]
                let kaU = extra.ka[id]
                var wv: Double, fv: Double
                if u.cont || u.ang == 0 {
                    wv = sampleOff(F.warp, n, i, j, u.ox, u.oy)
                    fv = sampleOff(F.fiber, n, i, j, u.oy, u.ox)
                } else {
                    wv = sampleBilinear(F.warp, n, A * k + Double(u.ox), B * k + Double(u.oy))
                    fv = sampleBilinear(F.fiber, n, A * k + Double(u.oy), B * k + Double(u.ox))
                }
                let pb = u.pb + 0.012 * sin(A * kaU + u.ph1)
                let pz = u.pz * (1 + 0.55 * sin(A * kaU + u.ph2))
                let db = B - pb
                var ph = (db * db + pz * pz).squareRoot() / (ring * u.ringMul) + wv * 0.35
                var dark = 0.0
                for kn in extra.knots[id] {
                    let da = u.cont ? wrapDelta(A - kn.a, S) : A - kn.a
                    let dbk = B - kn.b
                    let d2 = (da * da) / 2.2 + dbk * dbk
                    let r2 = kn.r * kn.r
                    ph += (r2 * 3) / (d2 + r2 * 0.25)
                    if d2 < r2 * 4 { dark = max(dark, 1 - (d2 / (r2 * 4)).squareRoot()) }
                }
                let f = fract(ph)
                let lw = smoothstep(0.5, 0.88, f) * (1 - smoothstep(0.9, 1.0, f))
                let m = lw * contrast
                var cr = 1 + m * (lr - 1)
                let cg = 1 + m * (lg - 1), cb = 1 + m * (lbm - 1)
                var mul = 1 + fv * fiberAmt
                if pores > 0 {
                    let wn = F.white[p]
                    if wn > 0.82 { mul *= 1 - pores * (wn - 0.82) * 4 }
                }
                var hh = lw * relief + fv * relief * 0.4
                if dark > 0 {
                    let kd = dark * dark
                    mul *= 1 - 0.55 * kd
                    cr *= 1 + 0.08 * kd
                    hh -= kd * 0.4
                }
                if let ch = F.checks, checks > 0 {
                    let cv = sampleOff(ch, n, i, j, u.ox, u.oy)
                    let c = smoothstep(2.2 - checks * 0.6, 3.0, cv)
                    if c > 0 {
                        mul *= 1 - 0.55 * c
                        hh -= 0.6 * c
                    }
                }
                ur[p] *= cr * mul
                ug[p] *= cg * mul
                ub[p] *= cb * mul
                fh[p] += hh
                if let rough { rough[p] *= 1 - 0.12 * lw }
            }
        }
    }

    // MARK: lumber (no gaps)

    /// Continuous wood surface for posts, beams, rails and trim: grain along U, no board seams.
    static func genLumber(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let t = Tex(n, S)
        let pal = Palette(p.mArr("colors") ?? [])
        let base = pal.average()
        let wood = p.mObj("wood") ?? .object([:])
        let late = hexToRgb(wood.mStr("late") ?? "#000000")
        let ring = wood.mNum("ring", 0.004)
        let rings = Double(max(4, jsRoundI(S / ring)))
        let fiber = field(ctx, 0.4, 0.0012, 2, 0.5)
        let warp = field(ctx, 0.3, 0.05, 3, 0.5)
        let tone = field(ctx, 0.6, 0.08, 3, 0.5)
        let paintHex = p.mStr("paint")
        let brush = paintHex != nil ? field(ctx, 0.12, 0.002, 2, 0.5) : nil
        let rng = ctx.rng("lumber")
        let waves = Double(max(1, jsRoundI(S / 0.7)))
        let ph1 = rng.float() * 6.283, ph2 = rng.float() * 6.283
        let contrast = wood.mNum("contrast", 0.5)
        let fiberAmt = wood.mNum("fiber", 0.08)
        let relief = wood.mNum("relief", 0.12)
        let vary = p.mNum("vary", 0.05)
        let paint = paintHex.map(hexToRgb)
        let roughF = p.mNum("rough", 1)
        let rough = t.ensureRough(roughF)
        let knotsPerTile = min(4, jsRoundI(wood.mNum("knots", 0) * S * S))
        var knots: [Knot] = []
        for _ in 0..<max(0, knotsPerTile) {
            let a = rng.float() * S
            let b = rng.float() * S
            let r = rng.range(0.007, 0.016)
            knots.append(Knot(a: a, b: b, r: r))
        }
        let TAU = Double.pi * 2
        for j in 0..<n {
            let B = (Double(j) + 0.5) * t.px
            for i in 0..<n {
                let A = (Double(i) + 0.5) * t.px
                let q = j * n + i
                let wv = warp[q]
                var ph = (B / S) * rings + 0.9 * sin((A / S) * TAU * waves + ph1 + sin((B / S) * TAU * 2 + ph2) * 1.5) + wv * 0.6
                var dark = 0.0
                for kn in knots {
                    let da = wrapDelta(A - kn.a, S), db = wrapDelta(B - kn.b, S)
                    let d2 = (da * da) / 2.2 + db * db
                    let r2 = kn.r * kn.r
                    ph += (r2 * 3) / (d2 + r2 * 0.25)
                    if d2 < r2 * 4 { dark = max(dark, 1 - (d2 / (r2 * 4)).squareRoot()) }
                }
                let f = fract(ph)
                let lw = smoothstep(0.5, 0.88, f) * (1 - smoothstep(0.9, 1.0, f))
                let m = lw * contrast
                let tv = 1 + tone[q] * vary
                let fm = 1 + fiber[q] * fiberAmt
                var r = (base.r + (late.r - base.r) * m) * tv * fm
                var g = (base.g + (late.g - base.g) * m) * tv * fm
                var b = (base.b + (late.b - base.b) * m) * tv * fm
                var hh = lw * relief + fiber[q] * relief * 0.4
                if dark > 0 {
                    let kd = dark * dark
                    r *= 1 - 0.5 * kd
                    g *= 1 - 0.55 * kd
                    b *= 1 - 0.6 * kd
                    hh -= 0.3 * kd
                }
                if let paint, let brush {
                    let bv = brush[q]
                    let s = 1 - 0.035 * lw - 0.02 * dark + bv * 0.012 + fiber[q] * 0.008
                    r = paint.r * s
                    g = paint.g * s
                    b = paint.b * s
                    hh = hh * 0.6 + bv * 0.05
                    rough[q] = roughF * (0.92 + 0.08 * clamp01(0.5 + bv * 0.3))
                } else {
                    rough[q] = roughF * (1 - 0.1 * lw)
                }
                t.r[q] = r; t.g[q] = g; t.b[q] = b; t.h[q] = hh
            }
        }
        return t
    }
}
