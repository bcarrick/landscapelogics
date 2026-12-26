// Whole-tile noise fields and tileable Voronoi. Port of src/materials/gen/fields.ts.
// Every field tiles because each octave uses an integer number of lattice cells across the tile.

import Foundation

extension MaterialGen {
    /// fbm = plain fractal sum, turb = sum of |noise|, ridge = sum of (1-|noise|)^2.
    enum NoiseMode: String { case fbm, turb, ridge }

    @inline(__always) private static func fade(_ t: Double) -> Double { t * t * t * (t * (t * 6 - 15) + 10) }

    private static func addPerlinOctave(_ out: FBuf, _ n: Int, _ cx: Int, _ cy: Int, _ rnd: Rng, _ amp: Double, _ mode: Int) {
        let G = cx * cy
        var gx = [Float](repeating: 0, count: G)
        var gy = [Float](repeating: 0, count: G)
        for q in 0..<G {
            let a = rnd.float() * Double.pi * 2
            gx[q] = Float(cos(a))
            gy[q] = Float(sin(a))
        }
        var tx = [Float](repeating: 0, count: n)
        var wx = [Float](repeating: 0, count: n)
        var cellEnd = [Int](repeating: 0, count: cx)
        for i in 0..<n {
            let f = ((Double(i) + 0.5) * Double(cx)) / Double(n)
            let i0 = floorI(f)
            tx[i] = Float(f - Double(i0))
            wx[i] = Float(fade(f - Double(i0)))
            cellEnd[i0] = i + 1
        }
        if cx > 1 { for c in 1..<cx where cellEnd[c] < cellEnd[c - 1] { cellEnd[c] = cellEnd[c - 1] } }
        let A = amp * 1.41
        gx.withUnsafeBufferPointer { GX in
        gy.withUnsafeBufferPointer { GY in
        tx.withUnsafeBufferPointer { TX in
        wx.withUnsafeBufferPointer { WX in
            let o = out.p
            for j in 0..<n {
                let f = ((Double(j) + 0.5) * Double(cy)) / Double(n)
                let j0 = floorI(f)
                let r0 = (j0 % cy) * cx
                let r1 = ((j0 + 1) % cy) * cx
                let ty = f - Double(j0)
                let ty1 = ty - 1
                let wy = fade(ty)
                let row = j * n
                var i = 0
                for c in 0..<cx {
                    let end = cellEnd[c]
                    if end <= i { continue }
                    let c1 = c + 1 == cx ? 0 : c + 1
                    let a = r0 + c, b = r0 + c1, cc = r1 + c, d = r1 + c1
                    let gax = Double(GX[a]), gbx = Double(GX[b]), gcx = Double(GX[cc]), gdx = Double(GX[d])
                    let ka = Double(GY[a]) * ty, kb = Double(GY[b]) * ty, kc = Double(GY[cc]) * ty1, kd = Double(GY[d]) * ty1
                    if mode == 0 {
                        while i < end {
                            let t0 = Double(TX[i]), t1 = t0 - 1, w = Double(WX[i])
                            let v00 = gax * t0 + ka
                            let v0 = v00 + (gbx * t1 + kb - v00) * w
                            let v01 = gcx * t0 + kc
                            let v1 = v01 + (gdx * t1 + kd - v01) * w
                            o[row + i] = Float(Double(o[row + i]) + (v0 + (v1 - v0) * wy) * A)
                            i += 1
                        }
                    } else {
                        while i < end {
                            let t0 = Double(TX[i]), t1 = t0 - 1, w = Double(WX[i])
                            let v00 = gax * t0 + ka
                            let v0 = v00 + (gbx * t1 + kb - v00) * w
                            let v01 = gcx * t0 + kc
                            let v1 = v01 + (gdx * t1 + kd - v01) * w
                            var v = (v0 + (v1 - v0) * wy) * 1.41
                            if v < 0 { v = -v }
                            if mode == 2 {
                                v = 1 - v
                                v *= v
                            }
                            o[row + i] = Float(Double(o[row + i]) + v * amp)
                            i += 1
                        }
                    }
                }
            }
        }}}}
        withExtendedLifetime(out) {}
    }

    /// Tileable Perlin fBm normalized to mean 0 / sd 1. `cx`,`cy` = lattice cells of the first octave.
    static func perlin(_ n: Int, _ seed: UInt32, _ cx: Double, _ cy: Double, _ octaves: Int = 1, _ gain: Double = 0.5, _ mode: NoiseMode = .fbm) -> FBuf {
        let out = FBuf(n * n)
        let rnd = Rng(seed)
        let cap = max(2, n >> 1)
        var ax = max(1, jsRoundI(cx))
        var ay = max(1, jsRoundI(cy))
        let m = mode == .turb ? 1 : (mode == .ridge ? 2 : 0)
        var amp = 1.0
        for o in 0..<max(0, octaves) {
            if o > 0 && (ax > cap || ay > cap) { break }
            addPerlinOctave(out, n, min(ax, cap), min(ay, cap), rnd, amp, m)
            ax *= 2
            ay *= 2
            amp *= gain
        }
        return normalize(out)
    }

    /// In-place normalization to mean 0, sd 1 (statistics from a strided subsample).
    @discardableResult static func normalize(_ f: FBuf) -> FBuf {
        let N = f.count
        let stride = N > 4096 ? 7 : 1
        var s = 0.0, s2 = 0.0, c = 0.0
        var k = 0
        while k < N {
            let v = f[k]
            s += v
            s2 += v * v
            c += 1
            k += stride
        }
        let m = s / c
        let sd = sqrt(max(1e-12, s2 / c - m * m))
        let inv = 1 / sd
        for k in 0..<N { f[k] = (f[k] - m) * inv }
        return f
    }

    /// Lattice cells across a tile of size S (m) for features of size `feature` (m), capped by resolution.
    static func cellsFor(_ S: Double, _ feature: Double, _ n: Int) -> Int {
        max(1, min(jsRoundI(S / max(1e-6, feature)), n >> 1))
    }

    /// Cached tileable fBm with features of `sx` by `sy` meters, normalized to mean 0 / sd 1. Read-only.
    static func field(_ ctx: Ctx, _ sx: Double, _ sy: Double, _ octaves: Int = 3, _ gain: Double = 0.5, _ mode: NoiseMode = .fbm, _ tag: String = "") -> FBuf {
        let cx = cellsFor(ctx.S, sx, ctx.n)
        let cy = cellsFor(ctx.S, sy, ctx.n)
        let key = "\(cx):\(cy):\(octaves):\(jsNum(gain)):\(mode.rawValue):\(tag)"
        if let f = ctx.cache[key] { return f }
        let f = perlin(ctx.n, hashString(ctx.id + "|" + key), Double(cx), Double(cy), octaves, gain, mode)
        ctx.cache[key] = f
        return f
    }

    static func field(_ ctx: Ctx, _ size: Double, _ octaves: Int = 3, _ gain: Double = 0.5, _ mode: NoiseMode = .fbm, _ tag: String = "") -> FBuf {
        field(ctx, size, size, octaves, gain, mode, tag)
    }

    /// Per-pixel white noise in [-1,1] (deterministic, cached per material).
    static func whiteNoise(_ ctx: Ctx, _ tag: String = "") -> FBuf {
        let key = "white:" + tag
        if let f = ctx.cache[key] { return f }
        let n = ctx.n
        let f = FBuf(n * n)
        var h = hashString(ctx.id + key) | 1
        let p = f.p
        for k in 0..<(n * n) {
            h ^= h << 13
            h ^= h >> 17
            h ^= h << 5
            p[k] = Float(Double(h) * (2 / 4_294_967_296) - 1)
        }
        ctx.cache[key] = f
        return f
    }

    // MARK: Voronoi

    struct VoronoiSeeds {
        var cx: Int, cy: Int
        var ox: [Float], oy: [Float]
        var group: [Int]
        var groups: Int
    }

    /// Jittered-grid seeds. `merge` = probability to merge a cell into its right or lower neighbor.
    static func voronoiSeeds(_ cx: Int, _ cy: Int, _ jitter: Double, _ seed: UInt32, _ merge: Double = 0) -> VoronoiSeeds {
        let rnd = Rng(seed)
        let N = cx * cy
        var ox = [Float](repeating: 0, count: N), oy = [Float](repeating: 0, count: N)
        for q in 0..<N {
            ox[q] = Float(0.5 + (rnd.float() - 0.5) * jitter)
            oy[q] = Float(0.5 + (rnd.float() - 0.5) * jitter)
        }
        var parent = Array(0..<N)
        func find(_ x: Int) -> Int {
            var a = x
            while parent[a] != a {
                parent[a] = parent[parent[a]]
                a = parent[a]
            }
            return a
        }
        var size = [Int](repeating: 1, count: N)
        if merge > 0 {
            for j in 0..<cy {
                for i in 0..<cx {
                    if rnd.float() >= merge { continue }
                    let a = j * cx + i
                    let b = rnd.float() < 0.5 ? j * cx + ((i + 1) % cx) : ((j + 1) % cy) * cx + i
                    let ra = find(a), rb = find(b)
                    if ra == rb || size[ra] + size[rb] > 3 { continue }
                    parent[rb] = ra
                    size[ra] += size[rb]
                }
            }
        }
        var group = [Int](repeating: 0, count: N)
        var remap = [Int](repeating: -1, count: N)
        var groups = 0
        for q in 0..<N {
            let r = find(q)
            if remap[r] < 0 { remap[r] = groups; groups += 1 }
            group[q] = remap[r]
        }
        return VoronoiSeeds(cx: cx, cy: cy, ox: ox, oy: oy, group: group, groups: groups)
    }

    struct VoronoiOut {
        /// group id per pixel
        var id: IBuf
        /// distance to the nearest edge between different groups (tile units)
        var edge: FBuf
        /// distance to the nearest seed (tile units)
        var f1: FBuf
    }

    /// Per-pixel tileable Voronoi with exact edge distances. `warpX/warpY` (tile units) displace the lookup.
    static func voronoiPass(_ n: Int, _ v: VoronoiSeeds, _ warpX: FBuf?, _ warpY: FBuf?) -> VoronoiOut {
        let N = n * n
        let id = IBuf(N), edge = FBuf(N), f1 = FBuf(N)
        let cx = v.cx, cy = v.cy
        let ox = v.ox, oy = v.oy, group = v.group
        let cw = 1 / Double(cx), ch = 1 / Double(cy)
        let diag = sqrt(cw * cw + ch * ch)
        let rx = max(1, jsRoundI(diag / cw))
        let ry = max(1, jsRoundI(diag / ch))
        let NB = (2 * rx + 1) * (2 * ry + 1)
        let SC = cx * cy
        var enx = [Float](repeating: 0, count: SC * NB)
        var eny = [Float](repeating: 0, count: SC * NB)
        var ec = [Float](repeating: 0, count: SC * NB)
        for j in 0..<cy {
            for i in 0..<cx {
                let q = j * cx + i
                let ax = (Double(i) + Double(ox[q])) * cw, ay = (Double(j) + Double(oy[q])) * ch
                var t = 0
                for dj in -ry...ry {
                    for di in -rx...rx {
                        let ii = i + di, jj = j + dj
                        let wi = wrapI(ii, cx), wj = wrapI(jj, cy)
                        let q2 = wj * cx + wi
                        let o = q * NB + t
                        let bx = (Double(ii) + Double(ox[q2])) * cw, by = (Double(jj) + Double(oy[q2])) * ch
                        let ex = bx - ax, ey = by - ay
                        let el = sqrt(ex * ex + ey * ey)
                        if group[q2] == group[q] || el < 1e-9 {
                            enx[o] = 0; eny[o] = 0; ec[o] = 1e9
                        } else {
                            enx[o] = Float(ex / el); eny[o] = Float(ey / el); ec[o] = Float(el * 0.5)
                        }
                        t += 1
                    }
                }
            }
        }
        var SX = [Float](repeating: 0, count: SC), SY = [Float](repeating: 0, count: SC)
        for j in 0..<cy {
            for i in 0..<cx {
                let q = j * cx + i
                SX[q] = Float((Double(i) + Double(ox[q])) * cw)
                SY[q] = Float((Double(j) + Double(oy[q])) * ch)
            }
        }
        func nearest(_ u: Double, _ w: Double) -> Int {
            let ci = floorI(u * Double(cx))
            let cj = floorI(w * Double(cy))
            var best = 1e9, bq = 0
            for dj in -ry...ry {
                var jj = cj + dj, shy = 0.0
                if jj < 0 { jj += cy; shy = -1 } else if jj >= cy { jj -= cy; shy = 1 }
                let rowq = jj * cx
                for di in -rx...rx {
                    var ii = ci + di, shx = 0.0
                    if ii < 0 { ii += cx; shx = -1 } else if ii >= cx { ii -= cx; shx = 1 }
                    let q = rowq + ii
                    let dx = Double(SX[q]) + shx - u, dy = Double(SY[q]) + shy - w
                    let dd = dx * dx + dy * dy
                    if dd < best { best = dd; bq = q }
                }
            }
            return bq
        }
        let dn = Double(n)
        @inline(__always) func coordU(_ i: Int, _ k: Int) -> Double { (Double(i) + 0.5) / dn + (warpX.map { $0[k] } ?? 0) }
        @inline(__always) func coordW(_ j: Int, _ k: Int) -> Double { (Double(j) + 0.5) / dn + (warpY.map { $0[k] } ?? 0) }
        let B = 4
        let gb = (n + B - 1) / B
        var grid = [Int](repeating: 0, count: (gb + 1) * (gb + 1))
        for bj in 0...gb {
            for bi in 0...gb {
                let i = (bi * B) % n, j = (bj * B) % n
                let k = j * n + i
                grid[bj * (gb + 1) + bi] = nearest(coordU(i, k) + (bi * B >= n ? 1 : 0), coordW(j, k) + (bj * B >= n ? 1 : 0))
            }
        }
        for bj in 0..<gb {
            for bi in 0..<gb {
                let g00 = grid[bj * (gb + 1) + bi]
                let uniform = g00 == grid[bj * (gb + 1) + bi + 1] && g00 == grid[(bj + 1) * (gb + 1) + bi] && g00 == grid[(bj + 1) * (gb + 1) + bi + 1] && (bi + 1) * B <= n && (bj + 1) * B <= n
                let j1 = min(n, (bj + 1) * B), i1 = min(n, (bi + 1) * B)
                for j in (bj * B)..<j1 {
                    for i in (bi * B)..<i1 {
                        let k = j * n + i
                        let u = coordU(i, k), w = coordW(j, k)
                        let bq = uniform ? g00 : nearest(u, w)
                        let sx = Double(SX[bq]), sy = Double(SY[bq])
                        let bx = sx + jsRound(u - sx)
                        let by = sy + jsRound(w - sy)
                        let pu = u - bx, pw = w - by
                        var md = 1e9
                        let base = bq * NB
                        for t in 0..<NB {
                            let o = base + t
                            let e = Double(ec[o]) - (pu * Double(enx[o]) + pw * Double(eny[o]))
                            if e < md { md = e }
                        }
                        id[k] = group[bq]
                        edge[k] = md
                        f1[k] = sqrt(pu * pu + pw * pw)
                    }
                }
            }
        }
        return VoronoiOut(id: id, edge: edge, f1: f1)
    }
}
