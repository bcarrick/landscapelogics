// Unit layouts (pavers, bricks, stones, boards) rasterized into a CellMap: for every pixel the id of the
// unit it belongs to and the signed distance (m) to that unit's edge (positive inside, negative in the
// joint). Port of src/materials/gen/layouts.ts.

import Foundation

extension MaterialGen {
    struct Unit {
        /// center (m, may lie outside the tile; everything wraps)
        var cx: Double, cy: Double
        /// half size (m) along the unit's local axes
        var hw: Double, hh: Double
        /// angle of the local x axis (rad)
        var ang: Double
        /// continuous along x (boards / courses without butt joints)
        var cont: Bool
        var row: Int
        var r = 0.5, g = 0.5, b = 0.5
        var r2 = 0.5, g2 = 0.5, b2 = 0.5
        var h0 = 0.0, tx = 0.0, ty = 0.0
        var ox = 0, oy = 0
        var rnd = 0.0, rnd2 = 0.0
        var rough = 1.0
        var pb = 0.0, pz = 0.1, ph1 = 0.0, ph2 = 0.0, ringMul = 1.0

        init(_ cx: Double, _ cy: Double, _ hw: Double, _ hh: Double, _ ang: Double = 0, _ row: Int = -1, _ cont: Bool = false) {
            self.cx = cx; self.cy = cy; self.hw = hw; self.hh = hh; self.ang = ang; self.row = row; self.cont = cont
        }
    }

    final class CellMap {
        let n: Int
        let S: Double
        let k: Double
        let px: Double
        let id: IBuf
        /// signed distance to the unit edge (m)
        let d: FBuf
        var units: [Unit] = []

        init(_ n: Int, _ S: Double) {
            self.n = n
            self.S = S
            k = Double(n) / S
            px = S / Double(n)
            id = IBuf(n * n, -1)
            d = FBuf(n * n, -1)
        }

        /// Random field offsets (pixels) and random numbers per unit.
        func assignRandom(_ rng: Rng) {
            for q in units.indices {
                units[q].ox = MaterialGen.floorI(rng.float() * Double(n))
                units[q].oy = MaterialGen.floorI(rng.float() * Double(n))
                units[q].rnd = rng.float()
                units[q].rnd2 = rng.float()
            }
        }

        func rasterRects(_ round: Double, _ margin: Double, _ chip: FBuf?, _ chipAmp: Double) {
            for ui in units.indices { rasterRect(ui, round, margin, chip, chipAmp) }
        }

        private func rasterRect(_ ui: Int, _ round: Double, _ margin: Double, _ chip: FBuf?, _ chipAmp: Double) {
            let u = units[ui]
            let k = self.k
            let c = cos(u.ang), s = sin(u.ang)
            let hw = u.hw, hh = u.hh
            let r = max(0, min(round, hw, hh))
            let ihw = hw - r, ihh = hh - r
            let pcx = u.cx * k - 0.5, pcy = u.cy * k - 0.5
            let D = d, ID = id
            var i0: Int, i1: Int
            if u.cont {
                i0 = 0
                i1 = n - 1
            } else {
                let ex = (abs(c) * hw + abs(s) * hh + margin) * k
                i0 = MaterialGen.ceilI(pcx - ex)
                i1 = MaterialGen.floorI(pcx + ex)
                if i1 - i0 >= n { i1 = i0 + n - 1 }
            }
            let ey = (abs(s) * hw + abs(c) * hh + margin) * k
            let j0 = MaterialGen.ceilI(pcy - ey)
            var j1 = MaterialGen.floorI(pcy + ey)
            if j1 - j0 >= n { j1 = j0 + n - 1 }
            if j1 < j0 || i1 < i0 { return }
            let ox = u.ox, oy = u.oy
            for j in j0...j1 {
                let wj = MaterialGen.wrapI(j, n)
                let dy = (Double(j) - pcy) / k
                let row = wj * n
                var cj = wj + oy
                if cj >= n { cj -= n }
                let crow = cj * n
                for i in i0...i1 {
                    let wi = MaterialGen.wrapI(i, n)
                    var sd: Double
                    if u.cont {
                        sd = hh - abs(dy)
                    } else {
                        let dx = (Double(i) - pcx) / k
                        let lx = dx * c + dy * s
                        let ly = -dx * s + dy * c
                        let qx = (lx < 0 ? -lx : lx) - ihw
                        let qy = (ly < 0 ? -ly : ly) - ihh
                        let mx = qx > 0 ? qx : 0, my = qy > 0 ? qy : 0
                        let inner = qx > qy ? qx : qy
                        sd = r - sqrt(mx * mx + my * my) - (inner < 0 ? inner : 0)
                    }
                    if let chip {
                        var ci = wi + ox
                        if ci >= n { ci -= n }
                        sd += chip[crow + ci] * chipAmp
                    }
                    let idx = row + wi
                    if sd > D[idx] {
                        D[idx] = sd
                        ID[idx] = ui
                    }
                }
            }
        }
    }

    // MARK: rectangle layouts

    private static func fitCount(_ S: Double, _ module: Double, _ multiple: Int = 1) -> Int {
        max(multiple, jsRoundI(S / module / Double(multiple)) * multiple)
    }

    static func layoutRunning(_ S: Double, _ w: Double, _ h: Double, _ joint: Double, _ offset: Double = 0.5, _ period: Int = 2, _ vertical: Bool = false) -> [Unit] {
        let cols = fitCount(S, w)
        let rows = fitCount(S, h, period)
        let mw = S / Double(cols), mh = S / Double(rows)
        var out: [Unit] = []
        for r in 0..<rows {
            let off = jsMod(Double(r) * offset, 1) * mw
            for c in 0..<cols {
                let x = (Double(c) + 0.5) * mw + off
                let y = (Double(r) + 0.5) * mh
                out.append(vertical ? Unit(y, x, (mh - joint) / 2, (mw - joint) / 2, Double.pi / 2, c) : Unit(x, y, (mw - joint) / 2, (mh - joint) / 2, 0, r))
            }
        }
        return out
    }

    static func layoutHerringbone(_ S: Double, _ w: Double, _ joint: Double, _ angle: Int) -> [Unit] {
        var out: [Unit] = []
        if angle == 90 {
            let m = max(1, jsRoundI(S / (4 * w)))
            let W = S / Double(4 * m)
            let L = 2 * W
            for a in 0..<(4 * m) {
                for b in 0..<m {
                    let px = Double((a + 4 * b) % (4 * m)) * W
                    let py = Double(a) * W
                    out.append(Unit(px + W, py + W / 2, (L - joint) / 2, (W - joint) / 2, 0))
                    out.append(Unit(px + W / 2, py + 2 * W, (L - joint) / 2, (W - joint) / 2, Double.pi / 2))
                }
            }
            return out
        }
        let r2 = 2.0.squareRoot()
        let m = max(1, jsRoundI(S / (2 * r2 * w)))
        let W = S / (2 * r2 * Double(m))
        let L = 2 * W
        let T = S
        for b in 0..<m {
            for a in 0..<(2 * m) {
                var px = (r2 * Double(a) + 2 * r2 * Double(b)) * W
                var py = -2 * r2 * Double(b) * W
                px = jsMod(jsMod(px, T) + T, T)
                py = jsMod(jsMod(py, T) + T, T)
                out.append(Unit(px + (1.5 / r2) * W, py + (-0.5 / r2) * W, (L - joint) / 2, (W - joint) / 2, -Double.pi / 4))
                out.append(Unit(px + (2.5 / r2) * W, py + (1.5 / r2) * W, (L - joint) / 2, (W - joint) / 2, Double.pi / 4))
            }
        }
        return out
    }

    static func layoutBasketweave(_ S: Double, _ w: Double, _ joint: Double, _ per: Int = 2) -> [Unit] {
        let B = Double(per) * w
        let m = max(1, jsRoundI(S / (2 * B)))
        let bs = S / Double(2 * m)
        let W = bs / Double(per)
        var out: [Unit] = []
        for bj in 0..<(2 * m) {
            for bi in 0..<(2 * m) {
                let x0 = Double(bi) * bs, y0 = Double(bj) * bs
                let horiz = (bi + bj) % 2 == 0
                for q in 0..<per {
                    if horiz { out.append(Unit(x0 + bs / 2, y0 + (Double(q) + 0.5) * W, (bs - joint) / 2, (W - joint) / 2, 0)) }
                    else { out.append(Unit(x0 + (Double(q) + 0.5) * W, y0 + bs / 2, (bs - joint) / 2, (W - joint) / 2, Double.pi / 2)) }
                }
            }
        }
        return out
    }

    struct RectSize { var w: Int; var h: Int; var weight: Double }

    /// Random rectangular ("ashlar", "French pattern") layout on a toroidal grid of cells of size `grid`.
    static func layoutRandomRect(_ S: Double, _ grid: Double, _ sizes: [RectSize], _ joint: Double, _ rng: Rng) -> [Unit] {
        let n = max(2, jsRoundI(S / grid))
        let g = S / Double(n)
        var occ = [Int](repeating: -1, count: n * n)
        func wrap(_ v: Int) -> Int { MaterialGen.wrapI(v, n) }
        func free(_ x: Int, _ y: Int) -> Bool { occ[wrap(y) * n + wrap(x)] < 0 }
        func fits(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Bool {
            if w > n || h > n { return false }
            for b in 0..<max(0, h) { for a in 0..<max(0, w) where !free(x + a, y + b) { return false } }
            return true
        }
        var rects: [(Int, Int, Int, Int)] = []
        func place(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
            let idx = rects.count
            rects.append((x, y, w, h))
            for b in 0..<max(0, h) { for a in 0..<max(0, w) { occ[wrap(y + b) * n + wrap(x + a)] = idx } }
        }
        func pickSize(_ cands: [RectSize]) -> RectSize? {
            var tot = 0.0
            for c in cands { tot += c.weight }
            if tot <= 0 { return nil }
            var x = rng.float() * tot
            for c in cands {
                x -= c.weight
                if x < 0 { return c }
            }
            return cands[cands.count - 1]
        }
        let tall = sizes.filter { $0.h >= 2 }
        var x = 0
        while x < n {
            guard let s = pickSize(tall) else { break }
            if rng.chance(0.55) && fits(x, n - 1, s.w, s.h) {
                let up = rng.int(1, s.h - 1)
                if fits(x, n - up, s.w, s.h) { place(x, n - up, s.w, s.h) }
            }
            x += s.w + rng.int(0, 2)
        }
        func runRight(_ x: Int, _ y: Int) -> Int {
            var r = 0
            while r < n && free(x + r, y) { r += 1 }
            return r
        }
        func runDown(_ x: Int, _ y: Int) -> Int {
            var r = 0
            while r < n && free(x, y + r) { r += 1 }
            return r
        }
        for y in 0..<n {
            let s0 = rng.int(0, n - 1)
            for t in 0..<n {
                let x = (s0 + t) % n
                if !free(x, y) { continue }
                let run = runRight(x, y)
                var good: [RectSize] = []
                var ok: [RectSize] = []
                for c in sizes {
                    if c.w > run || !fits(x, y, c.w, c.h) { continue }
                    ok.append(c)
                    var bad = run - c.w == 1
                    var a = 0
                    while a < c.w && !bad {
                        if runDown(x + a, y) - c.h == 1 { bad = true }
                        a += 1
                    }
                    if !bad { good.append(c) }
                }
                if let s = pickSize(good.isEmpty ? ok : good) {
                    place(x, y, s.w, s.h)
                } else {
                    var placed = false
                    for (w, h) in [(2, 1), (1, 2), (1, 1)] where fits(x, y, w, h) {
                        place(x, y, w, h)
                        placed = true
                        break
                    }
                    if !placed { place(x, y, 1, 1) }
                }
            }
        }
        return rects.map { r in
            Unit((Double(r.0) + Double(r.2) / 2) * g, (Double(r.1) + Double(r.3) / 2) * g, (Double(r.2) * g - joint) / 2, (Double(r.3) * g - joint) / 2, 0)
        }
    }

    /// Courses of units with random lengths (decking, planks, ledgestone, shingles...).
    static func layoutCourses(_ S: Double, _ o: JSONValue, _ joint: Double, _ rng: Rng) -> [Unit] {
        var heights: [Double] = []
        let rowSet = o.mNums("rowSet")
        let rowRange = o.mNums("rowRange")
        if rowSet != nil || rowRange != nil {
            var sum = 0.0
            while sum < S - 1e-9 {
                let h = rowSet != nil ? rng.pick(rowSet!) : rng.range(rowRange![0], rowRange![1])
                heights.append(h)
                sum += h
            }
            if heights.count > 2 && sum - S > heights[heights.count - 1] / 2 {
                sum -= heights.removeLast()
            }
            let sc = S / sum
            for i in heights.indices { heights[i] *= sc }
        } else {
            let rows = max(1, jsRoundI(S / (o.mNum("rowH") ?? S / 8)))
            for _ in 0..<rows { heights.append(S / Double(rows)) }
        }
        var out: [Unit] = []
        var y = 0.0
        var prevJoints: [Double] = []
        var firstJoints: [Double] = []
        let len = o.mNums("len")
        let minLen = len?[0] ?? S
        let maxLen = len?[1] ?? S
        let continuous = o.mTruthy("continuous")
        let split = o.mNum("split") ?? 0
        let stagger = o.mNum("stagger") ?? 0
        for r in heights.indices {
            let h = heights[r]
            let cy = y + h / 2
            if continuous {
                out.append(Unit(S / 2, cy, S, (h - joint) / 2, 0, r, true))
                y += h
                continue
            }
            let avg = (minLen + maxLen) / 2
            let count = max(1, jsRoundI(S / avg))
            var lens: [Double] = []
            var tot = 0.0
            for _ in 0..<count {
                let l = rng.range(minLen, maxLen)
                lens.append(l)
                tot += l
            }
            for i in 0..<count { lens[i] *= S / tot }
            let isLast = r == heights.count - 1
            var bestPhase = rng.float() * S
            var bestScore = -1.0
            let tries = stagger != 0 ? 10 : 1
            for t in 0..<tries {
                let ph = t == 0 ? bestPhase : rng.float() * S
                var score = 1e9
                var x = ph
                for i in 0..<count {
                    for pj in prevJoints { score = min(score, circDist(x, pj, S)) }
                    if isLast { for fj in firstJoints { score = min(score, circDist(x, fj, S)) } }
                    x += lens[i]
                }
                if score > bestScore {
                    bestScore = score
                    bestPhase = ph
                }
                if stagger != 0 && score >= stagger { break }
            }
            var joints: [Double] = []
            var x = bestPhase
            for i in 0..<count {
                let L = lens[i]
                joints.append(jsMod(x, S))
                if split != 0 && rng.chance(split) && h > joint * 4 {
                    let f = rng.range(0.35, 0.65)
                    let h1 = h * f, h2 = h - h1
                    out.append(Unit(x + L / 2, y + h1 / 2, (L - joint) / 2, (h1 - joint) / 2, 0, r))
                    out.append(Unit(x + L / 2, y + h1 + h2 / 2, (L - joint) / 2, (h2 - joint) / 2, 0, r))
                } else {
                    out.append(Unit(x + L / 2, cy, (L - joint) / 2, (h - joint) / 2, 0, r))
                }
                x += L
            }
            if r == 0 { firstJoints.append(contentsOf: joints) }
            prevJoints = joints
            y += h
        }
        return out
    }

    private static func circDist(_ a: Double, _ b: Double, _ S: Double) -> Double {
        let d = jsMod(abs(a - b), S)
        return min(d, S - d)
    }

    // MARK: per-pixel layouts

    /// Irregular stones (flagstone, fieldstone, rubble) from a warped tileable Voronoi diagram.
    static func layoutVoronoi(_ cm: CellMap, _ ctx: Ctx, _ o: JSONValue, _ joint: Double) {
        let n = cm.n, S = cm.S
        let cellsX = o.mNum("cells", 6)
        let cx = max(1, jsRoundI(cellsX))
        let cy = max(1, jsRoundI(o.mNum("cellsY") ?? cellsX))
        let seeds = voronoiSeeds(cx, cy, o.mNum("jitter", 0.85), ctx.seed("vor"), o.mNum("merge", 0))
        var wx: FBuf? = nil, wy: FBuf? = nil
        let warp = o.mNum("warp", 0)
        if warp > 0 {
            let ws = o.mNum("warpSize") ?? S / 6
            let c = Double(cellsFor(S, ws, n))
            let fx = perlin(n, ctx.seed("vwx"), c, c, 3, 0.45)
            let fy = perlin(n, ctx.seed("vwy"), c, c, 3, 0.45)
            let a = (warp / S) * 0.5
            for q in 0..<fx.count {
                fx[q] = fx[q] * a
                fy[q] = fy[q] * a
            }
            wx = fx
            wy = fy
        }
        let res = voronoiPass(n, seeds, wx, wy)
        let hj = joint / 2
        for q in 0..<(n * n) {
            cm.id[q] = res.id[q]
            cm.d[q] = res.edge[q] * S - hj
        }
        var units = [Unit?](repeating: nil, count: seeds.groups)
        for j in 0..<cy {
            for i in 0..<cx {
                let q = j * cx + i
                let gidx = seeds.group[q]
                if units[gidx] == nil {
                    let sx = ((Double(i) + Double(seeds.ox[q])) / Double(cx)) * S
                    let sy = ((Double(j) + Double(seeds.oy[q])) / Double(cy)) * S
                    units[gidx] = Unit(sx, sy, S / Double(cx) / 2, S / Double(cy) / 2, 0)
                }
            }
        }
        cm.units = units.map { $0 ?? Unit(0, 0, 0.05, 0.05) }
    }

    /// Regular hexagons (pointy top) with module (flat-to-flat incl. joint) `w`.
    static func layoutHex(_ cm: CellMap, _ w: Double, _ joint: Double) {
        let n = cm.n, S = cm.S
        let cols = max(1, jsRoundI(S / w))
        let wx = S / Double(cols)
        let R = wx / 3.0.squareRoot()
        let rows = max(2, 2 * jsRoundI(S / (1.5 * R) / 2))
        let ry = S / Double(rows)
        let sy = (1.5 * R) / ry
        let rin = wx / 2
        let hj = joint / 2
        var units: [Unit] = []
        for r in 0..<rows {
            for c in 0..<cols { units.append(Unit((Double(c) + 0.5 + ((r & 1) != 0 ? 0.5 : 0)) * wx, (Double(r) + 0.5) * ry, rin, rin, 0, r)) }
        }
        cm.units = units
        let C30 = 3.0.squareRoot() / 2
        for j in 0..<n {
            let y = ((Double(j) + 0.5) / Double(n)) * S
            let yh = y * sy
            let rr0 = floorI(yh / (1.5 * R) - 0.5)
            for i in 0..<n {
                let x = ((Double(i) + 0.5) / Double(n)) * S
                var best = 1e9, bdx = 0.0, bdy = 0.0, bid = 0
                for rr in (rr0 - 1)...(rr0 + 2) {
                    let cyh = (Double(rr) + 0.5) * 1.5 * R
                    let xoff = (rr & 1) != 0 ? 0.5 : 0
                    let cc0 = floorI(x / wx - xoff - 0.5)
                    for cc in cc0...(cc0 + 1) {
                        let ccx = (Double(cc) + 0.5 + xoff) * wx
                        let dx = x - ccx, dy = yh - cyh
                        let dd = dx * dx + dy * dy
                        if dd < best {
                            best = dd
                            bdx = dx
                            bdy = dy
                            bid = wrapI(rr, rows) * cols + wrapI(cc, cols)
                        }
                    }
                }
                let ax = abs(bdx)
                let a1 = abs(bdx * 0.5 + bdy * C30)
                let a2 = abs(bdx * 0.5 - bdy * C30)
                let m = max(ax, a1, a2)
                let q = j * n + i
                cm.id[q] = bid
                cm.d[q] = rin - m - hj
            }
        }
    }

    /// atan2 approximation (max error ~0.0015 rad).
    private static func fastAtan2(_ y: Double, _ x: Double) -> Double {
        let ax = abs(x), ay = abs(y)
        let mx = max(ax, ay)
        if mx == 0 { return 0 }
        let a = min(ax, ay) / mx
        let s = a * a
        var r = ((-0.0464964749 * s + 0.15931422) * s - 0.327622764) * s * a + a
        if ay > ax { r = 1.57079637 - r }
        if x < 0 { r = 3.14159274 - r }
        return y < 0 ? -r : r
    }

    /// European fan: overlapping fans of concentric stone rings on the lattice (2a,0),(a,a).
    static func layoutFan(_ cm: CellMap, _ radius: Double, _ stone: Double, _ joint: Double, _ rng: Rng) {
        let n = cm.n, S = cm.S
        let ratio = 0.6
        let kf = max(1, jsRoundI(S / (2 * ratio * radius)))
        let a = S / Double(2 * kf)
        let R = a / ratio
        let rows = 2 * kf
        let rings = max(3, jsRoundI(R / stone))
        let ringW = R / Double(rings)
        let stoneLen = ringW * 1.15
        let POOL = 1024
        var units: [Unit] = []
        for _ in 0..<POOL {
            let ux = rng.float() * S
            let uy = rng.float() * S
            units.append(Unit(ux, uy, stone / 2, stone / 2, 0))
        }
        cm.units = units
        let hj = joint / 2
        let R2 = R * R
        let TAU = Double.pi * 2
        for j in 0..<n {
            let y = ((Double(j) + 0.5) / Double(n)) * S
            let rTop = floorI((y + R) / a)
            let rBot = ceilI((y - R) / a)
            for i in 0..<n {
                let x = ((Double(i) + 0.5) / Double(n)) * S
                let xa = x / a
                var fi = 0, fj = 0, found = false
                var rr = rTop
                while rr >= rBot {
                    let dy = y - Double(rr) * a
                    let h2 = R2 - dy * dy
                    if h2 > 0 {
                        let half = sqrt(h2) / a
                        let odd = rr & 1
                        let iiMax = floorI((xa + half - Double(odd)) / 2)
                        if Double(2 * iiMax + odd) * a > x - half * a {
                            fi = iiMax
                            fj = rr
                            found = true
                            break
                        }
                    }
                    rr -= 1
                }
                let q = j * n + i
                if !found {
                    cm.id[q] = -1
                    cm.d[q] = -hj
                    continue
                }
                let fdx = x - Double(2 * fi + (fj & 1)) * a
                let fdy = y - Double(fj) * a
                var c2: Double
                do {
                    let dx = x - Double(2 * (fi + 1) + (fj & 1)) * a
                    c2 = dx * dx + fdy * fdy
                }
                for r2 in (fj + 1)...(fj + 3) {
                    let odd = r2 & 1
                    let ii = jsRoundI((xa - Double(odd)) / 2)
                    let dy = y - Double(r2) * a
                    let dx = x - Double(2 * ii + odd) * a
                    let e2 = dx * dx + dy * dy
                    if e2 < c2 { c2 = e2 }
                }
                let cut = sqrt(c2) - R
                let rho = sqrt(fdx * fdx + fdy * fdy)
                let ring = min(rings - 1, floorI(rho / ringW))
                let dr = min(rho - Double(ring) * ringW, Double(ring + 1) * ringW - rho, R - rho)
                let rm = (Double(ring) + 0.5) * ringW
                let m = max(3, jsRoundI((TAU * rm) / stoneLen))
                let wfi = wrapI(fi, kf)
                let wfj = wrapI(fj, rows)
                let off = Double(hashInt(wfi, wfj, ring, 77) % 1000) / 1000
                let t = (fastAtan2(fdy, fdx) / TAU + 0.5) * Double(m) + off
                let seg = floorI(t)
                let fr = t - Double(seg)
                let darc = min(fr, 1 - fr) * ((TAU * rho) / Double(m))
                let segW = wrapI(seg, m)
                cm.id[q] = Int(hashInt(wfi, wfj, ring, segW) % UInt32(POOL))
                cm.d[q] = min(dr, darc, cut) - hj
            }
        }
    }
}
