// "units" generator: anything made of discrete pieces with joints between them (pavers, brick, tile,
// cut and natural stone, wall stone, blocks, stamped concrete, deck boards, siding, shingles).
// Pipeline: layout -> CellMap -> joint pass -> unit base color/height -> face features -> bevel/AO/AA.
// Port of src/materials/gen/units.ts.

import Foundation

extension MaterialGen {
    private static let MID = 0.07
    private static let LARGE = 0.13
    private static let FINE = 0.002
    private static let SMALL = 0.02

    /// A small colored dot layer (aggregate, iron spots, mica...).
    struct SpeckSpec {
        var color: String
        var density: Double
        var size: [Double]
        var depth: Double
        var joints: Bool
        var alpha: Double

        init(_ j: JSONValue) {
            color = j.mStr("color") ?? "#808080"
            density = j.mNum("density", 0)
            size = j.mNums("size") ?? [0.001, 0.002]
            depth = j.mNum("depth", 0)
            joints = j.mTruthy("joints")
            alpha = j.mNum("alpha", 0.9)
        }
        static func list(_ a: [JSONValue]?) -> [SpeckSpec]? { a.map { $0.map(SpeckSpec.init) } }
    }

    private static func buildCells(_ ctx: Ctx, _ p: JSONValue) -> CellMap {
        let n = ctx.n, S = ctx.S
        let cm = CellMap(n, S)
        let L = p.mObj("layout") ?? .object([:])
        let rng = ctx.rng("layout")
        let joint = p.mNum("joint", 0.004)
        var rects: [Unit]? = nil
        switch L.mStr("type") ?? "" {
        case "running":
            rects = layoutRunning(S, L.mNum("w", 0.2), L.mNum("h", 0.1), joint, L.mNum("offset", 0.5), Int(L.mNum("period", 2)), L.mBool("vertical") ?? false)
        case "stack":
            rects = layoutRunning(S, L.mNum("w", 0.2), L.mNum("h", 0.1), joint, 0, 1)
        case "herringbone":
            rects = layoutHerringbone(S, L.mNum("w", 0.1), joint, Int(L.mNum("angle", 90)))
        case "basketweave":
            rects = layoutBasketweave(S, L.mNum("w", 0.1), joint, Int(L.mNum("per", 2)))
        case "random":
            let sizes = (L.mArr("sizes") ?? []).compactMap { e -> RectSize? in
                guard case .array(let a) = e, a.count >= 3 else { return nil }
                return RectSize(w: Int(a[0].doubleValue ?? 1), h: Int(a[1].doubleValue ?? 1), weight: a[2].doubleValue ?? 1)
            }
            rects = layoutRandomRect(S, L.mNum("grid", 0.1), sizes, joint, rng)
        case "courses":
            rects = layoutCourses(S, L, joint, rng)
        case "hex":
            layoutHex(cm, L.mNum("w", 0.2), joint)
        case "fan":
            layoutFan(cm, L.mNum("radius", 1), L.mNum("stone", 0.1), joint, rng)
        case "voronoi":
            layoutVoronoi(cm, ctx, L, joint)
        default:
            rects = layoutRunning(S, 0.2, 0.1, joint)
        }
        if let rects { cm.units = rects }
        cm.assignRandom(ctx.rng("unitrand"))
        if rects != nil {
            let chip = p.mNum("chip", 0)
            let chipField = chip > 0 ? field(ctx, p.mNum("chipSize", SMALL), 3, 0.5) : nil
            cm.rasterRects(p.mNum("round", 0.002), joint / 2 + 3 * cm.px + chip * 2, chipField, chip)
        }
        return cm
    }

    /// Working state shared by the passes.
    final class US {
        let ctx: Ctx
        let p: JSONValue
        let n: Int, S: Double, N: Int, px: Double
        let t: Tex
        var units: [Unit]
        let ID: IBuf
        let D: FBuf
        let mask: BBuf
        let UR: FBuf, UG: FBuf, UB: FBuf, UH: FBuf, FH: FBuf
        let LA: FBuf?, LB: FBuf?
        let ROUGH: FBuf
        let W: FBuf
        let palAvg: RGB

        init(ctx: Ctx, p: JSONValue, t: Tex, cm: CellMap, needLocal: Bool, palAvg: RGB) {
            self.ctx = ctx
            self.p = p
            n = ctx.n
            S = ctx.S
            N = n * n
            px = t.px
            self.t = t
            units = cm.units
            ID = cm.id
            D = cm.d
            mask = BBuf(N)
            UR = FBuf(N); UG = FBuf(N); UB = FBuf(N); UH = FBuf(N); FH = FBuf(N)
            LA = needLocal ? FBuf(N) : nil
            LB = needLocal ? FBuf(N) : nil
            ROUGH = t.ensureRough(1)
            W = MaterialGen.whiteNoise(ctx)
            self.palAvg = palAvg
        }
    }

    static func genUnits(_ ctx: Ctx, _ p: JSONValue) -> Tex {
        let n = ctx.n, S = ctx.S
        let t = Tex(n, S)
        let cm = buildCells(ctx, p)
        let face = p.mObj("face") ?? .object([:])
        let pal = Palette(p.mArr("colors") ?? [])
        let needLocal = face.mTruthy("wood") || face.mTruthy("bands") || face.mTruthy("motif") || face.mTruthy("glaze") || p.mTruthy("tilt") || p.mTruthy("flash") || p.mTruthy("lap")
        let s = US(ctx: ctx, p: p, t: t, cm: cm, needLocal: needLocal, palAvg: pal.average())
        assignLooks(s, pal)
        jointPass(s)
        basePass(s)
        if face.mTruthy("grain") { grainPass(s, face.mNum("grain", 0), face.mNum("grainSize", FINE), face.mNum("grainColor", 0.05)) }
        if face.mTruthy("bumps") { bumpsPass(s, face.mNum("bumps", 0), face.mNum("bumpSize", MID)) }
        if face.mTruthy("cleft") { cleftPass(s, face.mNum("cleft", 0), face.mNum("cleftSize", LARGE)) }
        if face.mTruthy("split") { splitPass(s, face.mNum("split", 0), face.mNum("splitSize", 0.035)) }
        if let rust = face.mObj("rust") { rustPass(s, rust, face.mNum("cleftSize", LARGE)) }
        if let bands = face.mObj("bands") { bandsPass(s, bands) }
        if let cr = face.mObj("crystals") { crystalsPass(s, cr) }
        if face.mTruthy("striation") { striationPass(s, face.mNum("striation", 0)) }
        if face.mTruthy("grooves") { groovesPass(s, face.mNum("grooves", 0)) }
        if let wood = face.mObj("wood"), let LA = s.LA, let LB = s.LB {
            let wf = woodFields(ctx, wood)
            let extra = prepareWoodUnits(&s.units, wood, S, ctx.rng("woodunits"))
            woodPass(WoodPassArgs(n: n, S: S, ids: s.ID, mask: s.mask, la: LA, lb: LB, units: s.units, extra: extra, ur: s.UR, ug: s.UG, ub: s.UB, fh: s.FH, rough: s.ROUGH, late: hexToRgb(wood.mStr("late") ?? "#000000"), base: s.palAvg), wood, wf)
        }
        if let motif = face.mObj("motif") { motifPass(s, motif) }
        if face.mTruthy("glaze") { glazePass(s, face.mNum("glaze", 0)) }
        if let li = face.mObj("lichen") { lichenPass(s, li) }
        if p.mTruthy("flash") { flashPass(s, p.mNum("flash", 0)) }
        if let pits = face.mObj("pits") { pitsPass(s, pits) }
        if let specks = SpeckSpec.list(p.mArr("specks")) { specksPass(ctx, t, s.mask, s.UR, s.UG, s.UB, s.FH, specks) }
        if let wash = p.mObj("wash") { washPass(s, wash) }
        combinePass(s)
        return t
    }

    private static func assignLooks(_ s: US, _ pal: Palette) {
        let p = s.p
        let look = s.ctx.rng("look")
        let vary = p.mNum("vary", 0.06)
        let hue = p.mNum("hue", 0.02)
        let tilt = p.mNum("tilt", 0)
        let roughVary = p.mNum("roughVary", 0.1)
        for q in s.units.indices {
            var u = s.units[q]
            let c = jitterRgb(pal.pick(look), look, vary, hue)
            u.r = c.r; u.g = c.g; u.b = c.b
            let c2 = jitterRgb(pal.pick(look), look, vary, hue)
            u.r2 = c2.r; u.g2 = c2.g; u.b2 = c2.b
            u.h0 = look.normal() * tilt * 0.5
            let span = max(0.04, min(u.hw != 0 ? u.hw : 0.1, u.hh != 0 ? u.hh : 0.1) * 2)
            u.tx = (look.normal() * tilt * 0.5) / span
            u.ty = (look.normal() * tilt * 0.5) / span
            u.rough = 1 - look.float() * roughVary
            s.units[q] = u
        }
    }

    private static func jointPass(_ s: US) {
        let p = s.p, t = s.t, D = s.D, N = s.N, ctx = s.ctx
        let hj = max(p.mNum("joint", 0.004) / 2, s.px)
        let depth = p.mNum("jointDepth", 4)
        let kind = p.mStr("jointKind") ?? "sand"
        let jc = hexToRgb(p.mStr("jointColor") ?? "#808080")
        let JN = field(ctx, FINE, 2, 0.6)
        let JM = field(ctx, SMALL, 3, 0.5)
        let jcols = (p.mStrs("jointColors") ?? []).map(hexToRgb)
        let jc2 = jcols.count > 0 ? jcols[0] : mixRgb(jc, RGB(0.2, 0.3, 0.12), 0.5)
        let jc3 = jcols.count > 1 ? jcols[1] : mixRgb(jc, RGB(0, 0, 0), 0.4)
        let K: Int = kind == "sand" ? 0 : kind == "mortar" ? 1 : kind == "gap" ? 2 : kind == "groove" ? 3 : kind == "grass" ? 4 : 5
        let need = max(p.mNum("bevel", 0.003), s.px) + s.px
        var washJoints = false
        if let w = p.mObj("wash") { washJoints = w.mBool("joints") != false }
        for q in 0..<N {
            if D[q] > need && !washJoints { continue }
            let e = clamp01(-D[q] / hj)
            let jn = JN[q], jm = JM[q]
            var r = jc.r, g = jc.g, b = jc.b, h = -depth
            if K == 0 {
                let m = 1 + 0.16 * jn + 0.07 * jm
                r *= m; g *= m; b *= m
                h = -depth * smoothstep(0, 0.35, e) + 0.35 * jn
            } else if K == 1 {
                let m = 1 + 0.06 * jn + 0.05 * jm - 0.08 * (1 - e)
                r *= m; g *= m; b *= m
                h = -depth * (0.55 + 0.45 * sin(e * 1.5708)) + 0.12 * jn
            } else if K == 2 {
                let m = 1 + 0.12 * jn
                r *= m; g *= m; b *= m
                h = -depth * smoothstep(0, 0.5, e)
            } else if K == 3 {
                let m = 1 + 0.05 * jn + 0.05 * jm
                r *= m; g *= m; b *= m
                h = -depth * sin(e * 1.5708) + 0.1 * jn
            } else if K == 4 {
                let sm = smoothstep(-1, 1, jm + jn * 0.5)
                let m = 1 + 0.3 * jn
                r = (jc.r + (jc2.r - jc.r) * sm) * m
                g = (jc.g + (jc2.g - jc.g) * sm) * m
                b = (jc.b + (jc2.b - jc.b) * sm) * m
                if jn < -1.1 {
                    r *= 0.55; g *= 0.6; b *= 0.55
                }
                h = -depth * 0.6 * smoothstep(0, 0.4, e) + 0.9 * jn
            } else {
                let c = jn > 0.4 ? jc2 : (jn < -0.6 ? jc3 : jc)
                let m = 1 + 0.12 * jm
                r = c.r * m; g = c.g * m; b = c.b * m
                h = -depth * smoothstep(0, 0.4, e) + max(0, jn) * 1.6
            }
            t.r[q] = r; t.g[q] = g; t.b[q] = b; t.h[q] = h
        }
    }

    private static func basePass(_ s: US) {
        let p = s.p, n = s.n, S = s.S, px = s.px
        let units = s.units, ID = s.ID, D = s.D, mask = s.mask
        let UR = s.UR, UG = s.UG, UB = s.UB, UH = s.UH, ROUGH = s.ROUGH
        let blend = p.mNum("blend", 0)
        let BL = blend > 0 ? field(s.ctx, p.mNum("blendSize", MID), 3, 0.55) : nil
        let mottle = p.mNum("mottle", 0.05)
        let MO = mottle > 0 ? field(s.ctx, p.mNum("mottleSize", MID), 3, 0.55) : nil
        let crown = p.mNum("crown", 0)
        let crownWidth = p.mNum("crownWidth")
        let tilt = p.mNum("tilt", 0)
        let lap = p.mObj("lap")
        let lapThick = lap?.mNum("thick", 0) ?? 0
        let lapCove = lap?.mNum("cove", 0) ?? 0
        let lapShadow = lap?.mNum("shadow", 0.3) ?? 0.3
        let faceRough = p.mNum("rough", 1)
        let jointRough = p.mNum("jointRough", 1)
        let n1 = n - 1
        var UC = [Double](repeating: 0, count: units.count), USn = [Double](repeating: 0, count: units.count)
        for q in units.indices {
            UC[q] = Double(Float(cos(units[q].ang)))
            USn[q] = Double(Float(sin(units[q].ang)))
        }
        for j in 0..<n {
            let y = (Double(j) + 0.5) * px
            for i in 0..<n {
                let q = j * n + i
                let id = ID[q]
                if id < 0 || D[q] <= -px {
                    ROUGH[q] = jointRough
                    continue
                }
                mask[q] = true
                let u = units[id]
                var r = u.r, g = u.g, b = u.b
                if let BL {
                    var x = i + u.ox
                    if x >= n { x -= n }
                    var yy = j + u.oy
                    if yy >= n { yy -= n }
                    let sm = smoothstep(-0.7, 0.7, BL[yy * n + x]) * blend
                    r += (u.r2 - r) * sm
                    g += (u.g2 - g) * sm
                    b += (u.b2 - b) * sm
                }
                if let MO {
                    var x = i + u.oy
                    if x >= n { x -= n }
                    var yy = j + n1 - u.ox
                    if yy >= n { yy -= n }
                    let m = 1 + mottle * MO[yy * n + x]
                    r *= m; g *= m; b *= m
                }
                UR[q] = r; UG[q] = g; UB[q] = b
                var h = u.h0
                if let LA = s.LA, let LB = s.LB {
                    let x = (Double(i) + 0.5) * px
                    var la: Double, lb: Double
                    if u.cont {
                        la = x
                        lb = wrapDelta(y - u.cy, S)
                    } else {
                        let c = UC[id], sn = USn[id]
                        let dx = wrapDelta(x - u.cx, S), dy = wrapDelta(y - u.cy, S)
                        la = dx * c + dy * sn
                        lb = -dx * sn + dy * c
                    }
                    LA[q] = la
                    LB[q] = lb
                    if tilt != 0 { h += u.cont ? u.ty * lb : u.tx * la + u.ty * lb }
                    if lap != nil {
                        let v01 = clamp01((lb + u.hh) / max(1e-4, 2 * u.hh))
                        h += lapThick * v01
                        if lapCove != 0 && v01 < 0.35 { h -= lapCove * sin((v01 / 0.35) * Double.pi) }
                        let sh = 1 - smoothstep(0, 0.3, v01)
                        let m = 1 - lapShadow * sh * sh
                        r *= m; g *= m; b *= m
                        UR[q] = r; UG[q] = g; UB[q] = b
                    }
                }
                if crown != 0 {
                    let cw = crownWidth ?? max(0.01, min(u.hw != 0 ? u.hw : 0.05, u.hh != 0 ? u.hh : 0.05))
                    let c = clamp01(D[q] / cw)
                    h += crown * sqrt(c * (2 - c))
                }
                UH[q] = h
                ROUGH[q] = faceRough * u.rough
            }
        }
    }

    private static func grainPass(_ s: US, _ amp: Double, _ size: Double, _ gc: Double) {
        let mask = s.mask, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH, ROUGH = s.ROUGH, W = s.W
        let G = field(s.ctx, size, 2, 0.6)
        for q in 0..<s.N where mask[q] {
            let v = G[q] * 0.8 + W[q] * 0.35
            FH[q] += v * amp
            let m = 1 + v * gc
            UR[q] *= m; UG[q] *= m; UB[q] *= m
            ROUGH[q] *= 1 - 0.04 * v
        }
    }

    /// Calls `body(q, unit, i, j)` for every masked pixel.
    @inline(__always) private static func forMasked(_ s: US, _ body: (Int, Unit, Int, Int) -> Void) {
        let n = s.n, mask = s.mask, units = s.units, ID = s.ID
        for j in 0..<n {
            for i in 0..<n {
                let q = j * n + i
                if !mask[q] { continue }
                body(q, units[ID[q]], i, j)
            }
        }
    }

    private static func bumpsPass(_ s: US, _ amp: Double, _ size: Double) {
        let n = s.n, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH
        let B = field(s.ctx, size, 3, 0.55)
        let n1 = n - 1
        forMasked(s) { q, u, i, j in
            var x = i + n1 - u.ox
            if x >= n { x -= n }
            var y = j + u.oy
            if y >= n { y -= n }
            let v = B[y * n + x]
            FH[q] += v * amp
            let m = 1 + v * 0.025
            UR[q] *= m; UG[q] *= m; UB[q] *= m
        }
    }

    private static func cleftPass(_ s: US, _ amp: Double, _ size: Double) {
        let n = s.n, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH, ROUGH = s.ROUGH
        let C = field(s.ctx, size, 4, 0.55)
        forMasked(s) { q, u, i, j in
            var x = i + u.ox
            if x >= n { x -= n }
            var y = j + u.oy
            if y >= n { y -= n }
            let v = C[y * n + x]
            let sv = v * 1.3
            let fl = sv.rounded(.down)
            let step = fl + smoothstep(0.7, 1, sv - fl)
            FH[q] += amp * (0.45 * v + 0.55 * step)
            let m = 1 + 0.045 * step + 0.02 * v
            UR[q] *= m; UG[q] *= m; UB[q] *= m
            ROUGH[q] *= 1 - 0.05 * clamp01(step * 0.5)
        }
    }

    private static func splitPass(_ s: US, _ amp: Double, _ size: Double) {
        let n = s.n, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH
        let SP = field(s.ctx, size, 4, 0.55, .ridge)
        let SF = field(s.ctx, size * 2.5, 3, 0.5)
        let n1 = n - 1
        forMasked(s) { q, u, i, j in
            var x = i + u.ox
            if x >= n { x -= n }
            var y = j + u.oy
            if y >= n { y -= n }
            var x2 = i + u.oy
            if x2 >= n { x2 -= n }
            var y2 = j + n1 - u.ox
            if y2 >= n { y2 -= n }
            let a = SP[y * n + x]
            let b = SF[y2 * n + x2]
            FH[q] += amp * (0.55 * a + 0.6 * b)
            let m = 1 + 0.05 * a + 0.03 * b
            UR[q] *= m; UG[q] *= m; UB[q] *= m
        }
    }

    private static func rustPass(_ s: US, _ rust: JSONValue, _ defSize: Double) {
        let n = s.n, UR = s.UR, UG = s.UG, UB = s.UB, W = s.W, palAvg = s.palAvg
        let R = field(s.ctx, rust.mNum("size", defSize), 4, 0.55)
        let rc = hexToRgb(rust.mStr("color") ?? "#8a4a20")
        let th = upperQuantile(rust.mNum("amount", 0.1))
        let st = rust.mNum("strength", 0.6)
        let n1 = n - 1
        let ar = rc.r / max(0.05, palAvg.r), ag = rc.g / max(0.05, palAvg.g), ab = rc.b / max(0.05, palAvg.b)
        forMasked(s) { q, u, i, j in
            var x = i + n1 - u.oy
            if x >= n { x -= n }
            var y = j + u.ox
            if y >= n { y -= n }
            let v = R[y * n + x] + W[q] * 0.15
            let sm = smoothstep(th - 0.4, th + 0.6, v) * st
            if sm <= 0 { return }
            UR[q] += (UR[q] * ar - UR[q]) * sm
            UG[q] += (UG[q] * ag - UG[q]) * sm
            UB[q] += (UB[q] * ab - UB[q]) * sm
        }
    }

    private static func bandsPass(_ s: US, _ bd: JSONValue) {
        guard let LB = s.LB else { return }
        let n = s.n, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH
        let bc = hexToRgb(bd.mStr("color") ?? "#808080")
        let WV = field(s.ctx, MID, 3, 0.55)
        let sharp = bd.mNum("sharp", 3)
        let freq = bd.mNum("freq", 10), amount = bd.mNum("amount", 0.3), warp = bd.mNum("warp", 1.2)
        let n1 = n - 1
        forMasked(s) { q, u, i, j in
            var x = i + u.ox
            if x >= n { x -= n }
            var y = j + n1 - u.oy
            if y >= n { y -= n }
            let wv = WV[y * n + x]
            let f = freq * (0.7 + u.rnd * 0.6)
            let ph = LB[q] * f * 6.2832 + wv * warp + u.rnd2 * 6.2832
            let sm = pow(0.5 + 0.5 * sin(ph), sharp) * amount * (0.6 + 0.4 * u.rnd)
            UR[q] += (bc.r - UR[q]) * sm
            UG[q] += (bc.g - UG[q]) * sm
            UB[q] += (bc.b - UB[q]) * sm
            FH[q] -= sm * 0.15
        }
    }

    private static func crystalsPass(_ s: US, _ cr: JSONValue) {
        let mask = s.mask, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH, W = s.W
        let colors = cr.mStrs("colors") ?? []
        let coverage = cr.mNums("coverage") ?? []
        let size = cr.mNum("size", 0.003)
        for m in colors.indices {
            let X = field(s.ctx, size, 2, 0.5, .fbm, "crys\(m)")
            let cc = hexToRgb(colors[m])
            let th = upperQuantile(m < coverage.count ? coverage[m] : 0.1)
            for q in 0..<s.N where mask[q] {
                let v = X[q] + W[q] * 0.25
                let sm = smoothstep(th, th + 0.25, v)
                if sm <= 0 { continue }
                UR[q] += (cc.r - UR[q]) * sm
                UG[q] += (cc.g - UG[q]) * sm
                UB[q] += (cc.b - UB[q]) * sm
                FH[q] += sm * 0.08
            }
        }
    }

    private static func striationPass(_ s: US, _ amp: Double) {
        let n = s.n, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH
        let ST = field(s.ctx, 0.25, 0.0016, 2, 0.5)
        forMasked(s) { q, u, i, j in
            var x = i + u.ox
            if x >= n { x -= n }
            var y = j + u.oy
            if y >= n { y -= n }
            let v = ST[y * n + x]
            FH[q] += v * amp
            let m = 1 + v * 0.018
            UR[q] *= m; UG[q] *= m; UB[q] *= m
        }
    }

    private static func groovesPass(_ s: US, _ amp: Double) {
        let n = s.n, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH
        let GV = field(s.ctx, 0.004, 0.2, 3, 0.55)
        forMasked(s) { q, u, i, j in
            var x = i + u.ox
            if x >= n { x -= n }
            var y = j + u.oy
            if y >= n { y -= n }
            let v = GV[y * n + x]
            FH[q] += v * amp
            let m = 1 + v * 0.07
            UR[q] *= m; UG[q] *= m; UB[q] *= m
        }
    }

    private static func glazePass(_ s: US, _ glaze: Double) {
        guard let LA = s.LA, let LB = s.LB else { return }
        let n = s.n, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH
        let GZ = field(s.ctx, MID, 3, 0.55)
        forMasked(s) { q, u, i, j in
            let gx = (u.rnd - 0.5) * 2, gy = (u.rnd2 - 0.5) * 2
            let sx = LA[q] / max(0.01, u.hw), sy = LB[q] / max(0.01, u.hh)
            let m = 1 + (gx * sx + gy * sy) * 0.035 * glaze
            UR[q] *= m; UG[q] *= m; UB[q] *= m
            var x = i + u.oy
            if x >= n { x -= n }
            var y = j + u.oy
            if y >= n { y -= n }
            FH[q] += GZ[y * n + x] * 0.12 * glaze
        }
    }

    private static func lichenPass(_ s: US, _ li: JSONValue) {
        let mask = s.mask, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH, W = s.W
        let LI = field(s.ctx, li.mNum("size", MID), 4, 0.6, .fbm, "lichen")
        let lc = hexToRgb(li.mStr("color") ?? "#a0a080")
        let th = upperQuantile(li.mNum("amount", 0.05))
        for q in 0..<s.N where mask[q] {
            let v = LI[q] + W[q] * 0.35
            let sm = smoothstep(th, th + 0.35, v) * 0.85
            if sm <= 0 { continue }
            UR[q] += (lc.r - UR[q]) * sm
            UG[q] += (lc.g - UG[q]) * sm
            UB[q] += (lc.b - UB[q]) * sm
            FH[q] += sm * 0.2
        }
    }

    private static func flashPass(_ s: US, _ flash: Double) {
        guard let LA = s.LA else { return }
        let UR = s.UR, UG = s.UG, UB = s.UB
        forMasked(s) { q, u, _, _ in
            if u.rnd2 < 0.35 { return }
            let e = smoothstep(0.45, 1.05, abs(LA[q]) / max(0.01, u.hw))
            let f = 1 - e * flash * (u.rnd2 - 0.35) * 1.4
            UR[q] *= f
            UG[q] *= f * 0.97
            UB[q] *= f * 0.97
        }
    }

    private static func washPass(_ s: US, _ ws: JSONValue) {
        let mask = s.mask, UR = s.UR, UG = s.UG, UB = s.UB, t = s.t, W = s.W
        let WA = field(s.ctx, ws.mNum("size", LARGE), 4, 0.6, .fbm, "wash")
        let JN = field(s.ctx, FINE, 2, 0.6)
        let wc = hexToRgb(ws.mStr("color") ?? "#808080")
        let th = upperQuantile(ws.mNum("amount", 0.2))
        let st = ws.mNum("strength", 0.85)
        let joints = ws.mBool("joints") != false
        for q in 0..<s.N {
            let v = WA[q] + JN[q] * 0.35 + W[q] * 0.15
            let sm = smoothstep(th - 0.5, th + 0.5, v) * st
            if sm <= 0 { continue }
            if mask[q] {
                UR[q] += (wc.r - UR[q]) * sm
                UG[q] += (wc.g - UG[q]) * sm
                UB[q] += (wc.b - UB[q]) * sm
            }
            if joints {
                t.r[q] += (wc.r - t.r[q]) * sm
                t.g[q] += (wc.g - t.g[q]) * sm
                t.b[q] += (wc.b - t.b[q]) * sm
            }
        }
    }

    private static func combinePass(_ s: US) {
        let p = s.p, px = s.px, D = s.D, mask = s.mask
        let UR = s.UR, UG = s.UG, UB = s.UB, UH = s.UH, FH = s.FH, ROUGH = s.ROUGH, W = s.W, t = s.t
        let bevel = max(p.mNum("bevel", 0.003), px * 0.75)
        let chamfer = p.mStr("bevelShape") == "chamfer"
        let ao = p.mNum("ao", 0.25)
        let aoW = max(p.mNum("aoWidth") ?? bevel * 2, px * 2)
        let wear = p.mNum("edgeWear", 0)
        let wearW = max(bevel * 2.5, px * 3)
        let jointRough = p.mNum("jointRough", 1)
        let invBevel = 1 / bevel
        let deep = max(bevel, aoW * 1.2, wear > 0 ? wearW : 0, px)
        for q in 0..<s.N {
            if !mask[q] {
                ROUGH[q] = clamp01(ROUGH[q])
                continue
            }
            let d = D[q]
            if d > deep {
                t.h[q] = UH[q] + FH[q]
                t.r[q] = UR[q]; t.g[q] = UG[q]; t.b[q] = UB[q]
                ROUGH[q] = clamp01(ROUGH[q])
                continue
            }
            let tt = clamp01(d * invBevel)
            let prof = chamfer ? tt : sin(tt * 1.5708)
            let hf = UH[q] + FH[q] * min(1, tt * 1.5 + 0.25)
            let hjv = t.h[q]
            t.h[q] = hjv + prof * (hf - hjv)
            var r = UR[q], g = UG[q], b = UB[q]
            if wear > 0 {
                let w = (1 - smoothstep(0, wearW, d)) * wear * (0.6 + 0.4 * W[q])
                r += (min(1, r * 1.35 + 0.05) - r) * w
                g += (min(1, g * 1.35 + 0.05) - g) * w
                b += (min(1, b * 1.35 + 0.05) - b) * w
            }
            let m = 1 - ao * (1 - smoothstep(0, aoW, d))
            r *= m; g *= m; b *= m
            let cov = clamp01(d / px + 0.5)
            if cov < 1 {
                t.r[q] += (r - t.r[q]) * cov
                t.g[q] += (g - t.g[q]) * cov
                t.b[q] += (b - t.b[q]) * cov
                ROUGH[q] = clamp01(jointRough + (ROUGH[q] - jointRough) * cov)
            } else {
                t.r[q] = r; t.g[q] = g; t.b[q] = b
                ROUGH[q] = clamp01(ROUGH[q])
            }
        }
    }

    // MARK: helper passes

    private static func pitsPass(_ s: US, _ pits: JSONValue) {
        let t = s.t, mask = s.mask, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH
        let n = t.n, S = t.S, k = t.k
        let rng = s.ctx.rng("pits")
        let count = jsRoundI(pits.mNum("density", 0) * S * S)
        let pc = pits.mStr("color").map(hexToRgb)
        let stretch = pits.mNum("stretch", 1)
        let size = pits.mNums("size") ?? [0.002, 0.005]
        let pdepth = pits.mNum("depth", 0.5)
        for _ in 0..<max(0, count) {
            let cx = rng.float() * Double(n), cy = rng.float() * Double(n)
            let rr = rng.range(size[0], size[1]) * 0.5 * k
            let ry = max(0.5, rr / stretch.squareRoot())
            let rx = max(0.5, rr * stretch.squareRoot())
            let i0 = floorI(cx - rx), i1 = ceilI(cx + rx)
            let j0 = floorI(cy - ry), j1 = ceilI(cy + ry)
            let depth = pdepth * rng.range(0.5, 1.2)
            for j in j0...j1 {
                let wj = wrapI(j, n)
                let dy = (Double(j) + 0.5 - cy) / ry
                for i in i0...i1 {
                    let dx = (Double(i) + 0.5 - cx) / rx
                    let d2 = dx * dx + dy * dy
                    if d2 >= 1 { continue }
                    let q = wj * n + wrapI(i, n)
                    if !mask[q] { continue }
                    let sm = 1 - d2
                    FH[q] -= depth * sm.squareRoot()
                    if let pc {
                        let a = min(1, sm * 2.2) * 0.85
                        UR[q] += (pc.r - UR[q]) * a
                        UG[q] += (pc.g - UG[q]) * a
                        UB[q] += (pc.b - UB[q]) * a
                    } else {
                        let m = 1 - 0.4 * min(1, sm * 2)
                        UR[q] *= m; UG[q] *= m; UB[q] *= m
                    }
                }
            }
        }
    }

    /// Small colored dots drawn over units (and joints if requested). `mask` nil means everywhere.
    static func specksPass(_ ctx: Ctx, _ t: Tex, _ mask: BBuf?, _ UR: FBuf, _ UG: FBuf, _ UB: FBuf, _ FH: FBuf, _ specks: [SpeckSpec]) {
        let n = t.n, S = t.S, k = t.k
        let rng = ctx.rng("specks")
        for sp in specks {
            let col = hexToRgb(sp.color)
            let count = jsRoundI(sp.density * S * S)
            let alpha = sp.alpha
            for _ in 0..<max(0, count) {
                let cx = rng.float() * Double(n), cy = rng.float() * Double(n)
                let rad = max(0.35, rng.range(sp.size[0], sp.size[1]) * 0.5 * k)
                let cj = jitterRgb(col, rng, 0.08, 0.02)
                let i0 = floorI(cx - rad - 0.5), i1 = ceilI(cx + rad + 0.5)
                let j0 = floorI(cy - rad - 0.5), j1 = ceilI(cy + rad + 0.5)
                for j in j0...j1 {
                    let wj = wrapI(j, n)
                    let dy = Double(j) + 0.5 - cy
                    for i in i0...i1 {
                        let dx = Double(i) + 0.5 - cx
                        let dist = (dx * dx + dy * dy).squareRoot()
                        let cov = clamp01(rad + 0.5 - dist)
                        if cov <= 0 { continue }
                        let q = wj * n + wrapI(i, n)
                        let a = cov * alpha
                        if mask == nil || mask![q] {
                            UR[q] += (cj.r - UR[q]) * a
                            UG[q] += (cj.g - UG[q]) * a
                            UB[q] += (cj.b - UB[q]) * a
                            if sp.depth != 0 { FH[q] += sp.depth * cov * (1 - dist / (rad + 0.5)) }
                        } else if sp.joints {
                            t.r[q] += (cj.r - t.r[q]) * a
                            t.g[q] += (cj.g - t.g[q]) * a
                            t.b[q] += (cj.b - t.b[q]) * a
                            if sp.depth != 0 { t.h[q] += sp.depth * cov }
                        }
                    }
                }
            }
        }
    }

    /// Painted tile motifs in unit-local normalized coordinates.
    private static func motifPass(_ s: US, _ motif: JSONValue) {
        guard let LA = s.LA, let LB = s.LB else { return }
        let mask = s.mask, ID = s.ID, units = s.units, UR = s.UR, UG = s.UG, UB = s.UB, FH = s.FH
        let warp = field(s.ctx, SMALL, 3, 0.5)
        let cols = (motif.mStrs("colors") ?? []).map(hexToRgb)
        let c1 = cols.count > 0 ? cols[0] : RGB(0.1, 0.2, 0.5)
        let c2 = cols.count > 1 ? cols[1] : RGB(0.85, 0.65, 0.2)
        let c3 = cols.count > 2 ? cols[2] : RGB(0.2, 0.45, 0.3)
        let kindS = motif.mStr("kind") ?? "star"
        let kind = kindS == "talavera" ? 0 : (kindS == "encaustic" ? 1 : 2)
        var mCol: RGB? = nil
        var mA = 0.0
        func put(_ c: RGB, _ w: Double) {
            if w > 0 && w >= mA * 0.5 {
                mCol = c
                if w > mA { mA = w }
            }
        }
        func mEdge(_ x: Double) -> Double { clamp01(0.5 - x / 0.035) }
        for q in 0..<s.N where mask[q] {
            let un = units[ID[q]]
            let wv = warp[q] * 0.012
            var u = LA[q] / max(0.01, un.hw) + wv
            var v = LB[q] / max(0.01, un.hh) - wv
            let rot = floorI(un.rnd * 4)
            for _ in 0..<rot {
                let tmp = u
                u = -v
                v = tmp
            }
            let au = abs(u), av = abs(v)
            let r = (u * u + v * v).squareRoot()
            mCol = nil
            mA = 0
            if kind == 0 {
                let th = atan2(v, u)
                let dc = ((1 - au) * (1 - au) + (1 - av) * (1 - av)).squareRoot()
                let mx = max(au, av)
                put(c1, mEdge(mx - 0.93) * (1 - mEdge(mx - 0.965)))
                put(c2, mEdge(abs(dc - 0.42) - 0.055))
                put(c1, mEdge(dc - 0.26))
                put(c3, mEdge(abs(r - 0.6) - 0.035))
                put(c1, mEdge(r - (0.38 + 0.16 * cos(4 * th))))
                put(c2, mEdge(r - 0.15))
                if r > 0.66 && r < 0.9 { put(c3, mEdge(abs(au - av) - 0.09 * (1 - abs(r - 0.78) / 0.12))) }
            } else if kind == 1 {
                let dia = au + av
                put(c1, mEdge(abs(((au - 1) * (au - 1) + (av - 1) * (av - 1)).squareRoot() - 0.62) - 0.11))
                put(c1, mEdge(dia - 0.62))
                put(c2, mEdge(dia - 0.3))
            } else {
                let st = max(au, av) * 0.8 + (au + av) * 0.38
                put(c1, mEdge(st - 0.75))
                put(c2, mEdge(st - 0.45))
                put(c3, mEdge(((1 - au) * (1 - au) + (1 - av) * (1 - av)).squareRoot() - 0.3))
            }
            if let cc = mCol, mA > 0 {
                let aa = min(1, mA) * 0.92
                let tone = (UR[q] + UG[q] + UB[q]) / max(0.01, un.r + un.g + un.b)
                UR[q] += (cc.r * tone - UR[q]) * aa
                UG[q] += (cc.g * tone - UG[q]) * aa
                UB[q] += (cc.b * tone - UB[q]) * aa
                FH[q] += aa * 0.03
            }
        }
    }
}
