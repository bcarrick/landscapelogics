// Terrain heightfield. Ported from the web app's src/terrain/terrain.ts.
//
// Final height = datum + single-slope profile + GIS grid + constraint interpolation (elevation
// points and terrain lines, compact Wendland RBF) + sculpt deltas, then object grading
// (level patios and houses cut and fill, retaining wall backfill, sunken planters).

import Foundation

public struct TerrainGrid: Sendable {
    public var x0: Double, y0: Double
    public var nx: Int, ny: Int
    public var step: Double
}

public struct TerrainModifier: Sendable {
    public enum Mode: Sendable { case cut, cutfill, carve }
    public var outer: [Vec2]
    public var holes: [[Vec2]]
    public var level: Double
    public var mode: Mode
    public var grade: Double
}

public struct Backfill: Sendable {
    public var pts: [Vec2]
    public var top: Double
    public var leftSide: Bool
    public var distance: Double
}

public final class TerrainField: @unchecked Sendable {
    public let grid: TerrainGrid
    /// Existing grade (before object grading, includes sculpt).
    public internal(set) var base: [Float]
    /// Final heights.
    public internal(set) var h: [Float]
    public let site: Site
    public internal(set) var constraintCount = 0

    init(site: Site, step: Double) {
        self.site = site
        let margin = max(12, max(site.width, site.depth) * 0.35)
        let x0 = site.x - margin, y0 = site.y - margin
        let w = site.width + margin * 2, d = site.depth + margin * 2
        var s = max(0.15, step)
        while (w / s + 1) * (d / s + 1) > 200_000 { s *= 1.25 }
        let nx = Int(ceil(w / s)) + 1, ny = Int(ceil(d / s)) + 1
        grid = TerrainGrid(x0: x0, y0: y0, nx: nx, ny: ny, step: s)
        base = Array(repeating: 0, count: nx * ny)
        h = base
    }

    @inline(__always) public func idx(_ i: Int, _ j: Int) -> Int { j * grid.nx + i }
    @inline(__always) public func xAt(_ i: Int) -> Double { grid.x0 + Double(i) * grid.step }
    @inline(__always) public func yAt(_ j: Int) -> Double { grid.y0 + Double(j) * grid.step }

    private func sample(_ arr: [Float], _ x: Double, _ y: Double) -> Double {
        let g = grid
        let u = max(0, min(Double(g.nx - 1), (x - g.x0) / g.step))
        let v = max(0, min(Double(g.ny - 1), (y - g.y0) / g.step))
        let i0 = min(g.nx - 2, Int(u)), j0 = min(g.ny - 2, Int(v))
        let fx = u - Double(i0), fy = v - Double(j0)
        let k = j0 * g.nx + i0
        let a = Double(arr[k]), b = Double(arr[k + 1]), c = Double(arr[k + g.nx]), d = Double(arr[k + g.nx + 1])
        // Piecewise-linear barycentric interpolation matching Mesh.terrain's diagonal split (i,j) -> (i+1,j+1).
        return fx >= fy ? a + (b - a) * fx + (d - b) * fy : a + (d - c) * fx + (c - a) * fy
    }

    /// True when every terrain vertex covering the given plan bounds has the same height.
    public func isFlatInBounds(minX: Double, minY: Double, maxX: Double, maxY: Double) -> Bool {
        let g = grid
        let i0 = max(0, Int(floor((minX - g.x0) / g.step)))
        let i1 = min(g.nx - 1, Int(ceil((maxX - g.x0) / g.step)))
        let j0 = max(0, Int(floor((minY - g.y0) / g.step)))
        let j1 = min(g.ny - 1, Int(ceil((maxY - g.y0) / g.step)))
        guard i0 <= i1, j0 <= j1 else { return true }
        let ref = h[idx(i0, j0)]
        for j in j0...j1 {
            let row = j * g.nx
            for i in i0...i1 where abs(h[row + i] - ref) > 1e-5 { return false }
        }
        return true
    }

    /// Final terrain height at a plan point.
    public func heightAt(_ x: Double, _ y: Double) -> Double { sample(h, x, y) }
    /// Grade before object cut and fill.
    public func baseAt(_ x: Double, _ y: Double) -> Double { sample(base, x, y) }

    public func slopeAt(_ x: Double, _ y: Double) -> Double {
        let e = grid.step
        let dx = (heightAt(x + e, y) - heightAt(x - e, y)) / (2 * e)
        let dy = (heightAt(x, y + e) - heightAt(x, y - e)) / (2 * e)
        return hypot(dx, dy)
    }

    /// Lowest and highest final heights inside the site.
    public func minMax() -> (Double, Double) {
        var mn = Double.infinity, mx = -Double.infinity
        for j in 0..<grid.ny {
            let y = yAt(j)
            guard y >= site.y, y <= site.y + site.depth else { continue }
            for i in 0..<grid.nx {
                let x = xAt(i)
                guard x >= site.x, x <= site.x + site.width else { continue }
                let v = Double(h[idx(i, j)])
                mn = min(mn, v); mx = max(mx, v)
            }
        }
        return mn.isFinite ? (mn, mx) : (0, 0)
    }

    /// Cut and fill volumes (m³) between existing and final grade.
    public func cutFill() -> (cut: Double, fill: Double) {
        let a = grid.step * grid.step
        var cut = 0.0, fill = 0.0
        for k in h.indices {
            let d = Double(h[k] - base[k])
            if d > 0 { fill += d * a } else { cut -= d * a }
        }
        return (cut, fill)
    }

    /// True when the terrain is perfectly flat (no slope, constraints, sculpt or grading).
    public var isFlat: Bool {
        guard let f = h.first else { return true }
        return h.allSatisfy { abs($0 - f) < 1e-5 }
    }
}

public enum TerrainBuilder {
    static func wendland(_ r: Double) -> Double {
        if r >= 1 { return 0 }
        let t = 1 - r
        return t * t * t * t * (4 * r + 1)
    }

    static func smoothstep(_ t: Double) -> Double {
        let t = max(0, min(1, t))
        return t * t * (3 - 2 * t)
    }

    static func decodeF32(_ b64: String) -> [Float] {
        guard let data = Data(base64Encoded: b64) else { return [] }
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// Height span of a GIS/3DEP elevation grid, in meters, or nil when the grid is missing.
    public static func gisReliefMeters(_ gis: GridData?) -> Double? {
        guard let gis, gis.nx >= 2, gis.ny >= 2 else { return nil }
        let data = decodeF32(gis.data)
        guard data.count >= gis.nx * gis.ny else { return nil }
        var lo = Float.infinity, hi = -Float.infinity
        for i in 0..<(gis.nx * gis.ny) {
            let v = data[i]
            guard v.isFinite else { continue }
            lo = min(lo, v); hi = max(hi, v)
        }
        guard lo.isFinite, hi.isFinite else { return nil }
        return Double(hi - lo)
    }

    /// Collapsed Terrain section label: manual slope, else GIS/3DEP relief, else Flat.
    public static func panelSummary(_ terrain: TerrainData, units: Units) -> String {
        if terrain.slope.enabled { return "Sloped" }
        if let relief = gisReliefMeters(terrain.gis), relief >= 0.1 {
            return "\(LengthFormat.format(relief, units: units)) relief"
        }
        return "Flat"
    }

    static func sampleSiteGrid(_ site: Site, _ g: GridData, _ data: [Float], _ x: Double, _ y: Double) -> Double {
        guard data.count >= g.nx * g.ny, g.nx > 1, g.ny > 1 else { return 0 }
        let u = (x - site.x) / site.width * Double(g.nx - 1)
        let v = (y - site.y) / site.depth * Double(g.ny - 1)
        let i = max(0, min(Double(g.nx) - 1.0001, u)), j = max(0, min(Double(g.ny) - 1.0001, v))
        let i0 = Int(i), j0 = Int(j)
        let fx = i - Double(i0), fy = j - Double(j0)
        let k = j0 * g.nx + i0
        let a = Double(data[k]), b = Double(data[k + 1]), c = Double(data[k + g.nx]), d = Double(data[k + g.nx + 1])
        return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy
    }

    public static func slopeProfile(_ t: TerrainData, _ site: Site, _ x: Double, _ y: Double) -> Double {
        guard t.slope.enabled, let first = t.slope.points.first else { return 0 }
        let ang = t.slope.angle * .pi / 180
        let cx = site.x + site.width / 2, cy = site.y + site.depth / 2
        let d = (x - cx) * cos(ang) + (y - cy) * sin(ang)
        let pts = t.slope.points
        if pts.count == 1 { return first.h }
        if d <= first.d { return first.h }
        if d >= pts[pts.count - 1].d { return pts[pts.count - 1].h }
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            if d >= a.d, d <= b.d {
                let f = (d - a.d) / ((b.d - a.d) == 0 ? 1 : (b.d - a.d))
                let s = t.detail > 0 ? f * (1 - t.detail) + smoothstep(f) * t.detail : f
                return a.h + (b.h - a.h) * s
            }
        }
        return 0
    }

    struct Constraint { var x, y, h, r: Double }

    static func constraints(_ objects: [DesignObject]) -> [Constraint] {
        var out: [Constraint] = []
        for o in objects where !o.isHidden {
            switch o {
            case .terrainPoint(let t):
                out.append(Constraint(x: t.x, y: t.y, h: t.elevation, r: max(0.5, t.radius)))
            case .terrainLine(let t):
                let pts = PathMath.tessellate(t.points, closed: t.closed)
                let r = max(0.5, t.radius)
                let step = max(0.6, min(2.0, r / 4))
                let n = pts.count
                let segs = t.closed ? n : n - 1
                for i in 0..<max(0, segs) {
                    let a = pts[i], b = pts[(i + 1) % n]
                    let k = max(1, Int(ceil(hypot(b.x - a.x, b.y - a.y) / step)))
                    for s in 0..<k {
                        out.append(Constraint(x: a.x + (b.x - a.x) * Double(s) / Double(k), y: a.y + (b.y - a.y) * Double(s) / Double(k), h: t.elevation, r: r))
                    }
                }
                if !t.closed, let last = pts.last { out.append(Constraint(x: last.x, y: last.y, h: t.elevation, r: r)) }
            default: break
            }
        }
        if out.count > 700 {
            let stride = Double(out.count) / 700
            return Swift.stride(from: 0.0, to: Double(out.count), by: stride).map { out[Int($0)] }
        }
        return out
    }

    /// Solves A x = b (dense, partial pivoting). A is n×n row-major.
    static func solveDense(_ A: inout [Double], _ b: inout [Double], _ n: Int) -> [Double] {
        for c in 0..<n {
            var piv = c, best = abs(A[c * n + c])
            for r in (c + 1)..<max(c + 1, n) where abs(A[r * n + c]) > best { best = abs(A[r * n + c]); piv = r }
            if best < 1e-12 { continue }
            if piv != c {
                for k in 0..<n { A.swapAt(c * n + k, piv * n + k) }
                b.swapAt(c, piv)
            }
            let d = A[c * n + c]
            for r in (c + 1)..<max(c + 1, n) {
                let f = A[r * n + c] / d
                if f == 0 { continue }
                for k in c..<n { A[r * n + k] -= f * A[c * n + k] }
                b[r] -= f * b[c]
            }
        }
        var x = Array(repeating: 0.0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            for k in (r + 1)..<max(r + 1, n) { s -= A[r * n + k] * x[k] }
            let d = A[r * n + r]
            x[r] = abs(d) > 1e-12 ? s / d : 0
        }
        return x
    }

    /// Computes the terrain for a project. `build` receives the field once the existing grade is
    /// known and returns the grading to apply.
    public static func compute(_ project: Project, build: ((TerrainField) -> ([TerrainModifier], [Backfill]))? = nil) -> TerrainField {
        let t = project.terrain, site = project.site
        let field = TerrainField(site: site, step: t.resolution > 0 ? t.resolution : 0.5)
        let g = field.grid
        let sculpt = t.sculpt.map { decodeF32($0.data) }
        let gis = t.gis.map { decodeF32($0.data) }
        func clampX(_ x: Double) -> Double { max(site.x, min(site.x + site.width, x)) }
        func clampY(_ y: Double) -> Double { max(site.y, min(site.y + site.depth, y)) }

        var pre = Array(repeating: Float(0), count: g.nx * g.ny)
        for j in 0..<g.ny {
            let cy = clampY(field.yAt(j))
            for i in 0..<g.nx {
                let cx = clampX(field.xAt(i))
                var hh = t.base + slopeProfile(t, site, cx, cy)
                if let gis, let gd = t.gis { hh += sampleSiteGrid(site, gd, gis, cx, cy) }
                pre[field.idx(i, j)] = Float(hh)
            }
        }

        let cons = constraints(project.objects)
        field.constraintCount = cons.count
        var resid = Array(repeating: Float(0), count: g.nx * g.ny)
        if !cons.isEmpty {
            let n = cons.count
            var A = Array(repeating: 0.0, count: n * n)
            var bvec = Array(repeating: 0.0, count: n)
            func preAt(_ x: Double, _ y: Double) -> Double {
                let u = max(0, min(Double(g.nx) - 1.0001, (x - g.x0) / g.step))
                let v = max(0, min(Double(g.ny) - 1.0001, (y - g.y0) / g.step))
                let i0 = Int(u), j0 = Int(v)
                let fx = u - Double(i0), fy = v - Double(j0)
                let k = j0 * g.nx + i0
                return Double(pre[k]) * (1 - fx) * (1 - fy) + Double(pre[k + 1]) * fx * (1 - fy) + Double(pre[k + g.nx]) * (1 - fx) * fy + Double(pre[k + g.nx + 1]) * fx * fy
            }
            for r in 0..<n {
                let cr = cons[r]
                bvec[r] = cr.h - preAt(cr.x, cr.y)
                for c in 0..<n {
                    let cc = cons[c]
                    A[r * n + c] = wendland(hypot(cr.x - cc.x, cr.y - cc.y) / cc.r)
                }
                A[r * n + r] += 1e-4
            }
            let w = solveDense(&A, &bvec, n)
            for c in 0..<n {
                let cc = cons[c]
                let i0 = max(0, Int(floor((cc.x - cc.r - g.x0) / g.step))), i1 = min(g.nx - 1, Int(ceil((cc.x + cc.r - g.x0) / g.step)))
                let j0 = max(0, Int(floor((cc.y - cc.r - g.y0) / g.step))), j1 = min(g.ny - 1, Int(ceil((cc.y + cc.r - g.y0) / g.step)))
                guard i0 <= i1, j0 <= j1 else { continue }
                for j in j0...j1 {
                    let y = field.yAt(j)
                    for i in i0...i1 {
                        let r = hypot(field.xAt(i) - cc.x, y - cc.y) / cc.r
                        if r < 1 { resid[field.idx(i, j)] += Float(w[c] * wendland(r)) }
                    }
                }
            }
        }

        for j in 0..<g.ny {
            let cy = clampY(field.yAt(j))
            for i in 0..<g.nx {
                let cx = clampX(field.xAt(i))
                let k = field.idx(i, j)
                var hh = Double(pre[k] + resid[k])
                if let sculpt, let sd = t.sculpt { hh += sampleSiteGrid(site, sd, sculpt, cx, cy) }
                field.base[k] = Float(hh)
            }
        }
        field.h = field.base
        if let build {
            let (mods, fills) = build(field)
            apply(field, mods, fills)
        }
        return field
    }

    static func distToRings(_ p: Vec2, _ rings: [[Vec2]]) -> Double {
        var best = Double.infinity
        for r in rings where r.count > 1 {
            for i in r.indices { best = min(best, Polygon.distanceToSegment(p, r[i], r[(i + 1) % r.count])) }
        }
        return best
    }

    static func apply(_ field: TerrainField, _ modifiers: [TerrainModifier], _ backfills: [Backfill]) {
        let g = field.grid
        func range(_ b: Rect2, pad: Double) -> (Int, Int, Int, Int) {
            (max(0, Int(floor((b.minX - pad - g.x0) / g.step))), min(g.nx - 1, Int(ceil((b.maxX + pad - g.x0) / g.step))),
             max(0, Int(floor((b.minY - pad - g.y0) / g.step))), min(g.ny - 1, Int(ceil((b.maxY + pad - g.y0) / g.step))))
        }
        for bf in backfills where bf.pts.count >= 2 {
            guard let b = Rect2(bf.pts) else { continue }
            let (i0, i1, j0, j1) = range(b, pad: bf.distance + 0.5)
            guard i0 <= i1, j0 <= j1 else { continue }
            for j in j0...j1 {
                for i in i0...i1 {
                    let p = Vec2(field.xAt(i), field.yAt(j))
                    var best = Double.infinity, side = 0.0
                    for s in 0..<(bf.pts.count - 1) {
                        let a = bf.pts[s], c = bf.pts[s + 1]
                        let d = Polygon.distanceToSegment(p, a, c)
                        if d < best { best = d; side = (c.x - a.x) * (p.y - a.y) - (c.y - a.y) * (p.x - a.x) }
                    }
                    let onSide = bf.leftSide ? side > 0 : side < 0
                    guard onSide, best <= bf.distance else { continue }
                    let k = field.idx(i, j)
                    let w = 1 - smoothstep(best / bf.distance)
                    let cur = Double(field.h[k])
                    let target = cur + (bf.top - cur) * w
                    if target > cur { field.h[k] = Float(target) }
                }
            }
        }
        for m in modifiers where m.outer.count >= 3 {
            guard let b = Rect2(m.outer) else { continue }
            let (i0, i1, j0, j1) = range(b, pad: m.mode == .carve ? 0.2 : m.grade + 0.2)
            guard i0 <= i1, j0 <= j1 else { continue }
            let rings = [m.outer] + m.holes
            for j in j0...j1 {
                for i in i0...i1 {
                    let p = Vec2(field.xAt(i), field.yAt(j))
                    let k = field.idx(i, j)
                    let inside = Polygon.contains(m.outer, p) && !m.holes.contains { Polygon.contains($0, p) }
                    let cur = Double(field.h[k])
                    if inside {
                        switch m.mode {
                        case .cutfill: field.h[k] = Float(m.level)
                        case .cut, .carve: field.h[k] = Float(min(cur, m.level))
                        }
                        continue
                    }
                    if m.mode == .carve || m.grade <= 0 { continue }
                    let d = distToRings(p, rings)
                    if d > m.grade { continue }
                    let w = 1 - smoothstep(d / m.grade)
                    let target = cur + (m.level - cur) * w
                    field.h[k] = Float(m.mode == .cutfill ? target : min(cur, target))
                }
            }
        }
    }

    /// Marching-squares contours of the final terrain, clipped to the site.
    public static func contours(_ field: TerrainField, interval: Double) -> [(level: Double, segments: [(Vec2, Vec2)])] {
        let (mn, mx) = field.minMax()
        guard mx - mn > interval * 0.25, interval > 0 else { return [] }
        let g = field.grid, s = field.site
        var out: [(Double, [(Vec2, Vec2)])] = []
        var level = ceil(mn / interval) * interval
        var count = 0
        while level <= mx, count < 200 {
            var segs: [(Vec2, Vec2)] = []
            for j in 0..<(g.ny - 1) {
                let y0 = field.yAt(j), y1 = field.yAt(j + 1)
                if y1 < s.y || y0 > s.y + s.depth { continue }
                for i in 0..<(g.nx - 1) {
                    let x0 = field.xAt(i), x1 = field.xAt(i + 1)
                    if x1 < s.x || x0 > s.x + s.width { continue }
                    let a = Double(field.h[field.idx(i, j)]) - level, b = Double(field.h[field.idx(i + 1, j)]) - level
                    let c = Double(field.h[field.idx(i + 1, j + 1)]) - level, d = Double(field.h[field.idx(i, j + 1)]) - level
                    let code = (a > 0 ? 1 : 0) | (b > 0 ? 2 : 0) | (c > 0 ? 4 : 0) | (d > 0 ? 8 : 0)
                    if code == 0 || code == 15 { continue }
                    func e(_ p: Double, _ q: Double) -> Double { p / (p - q) }
                    let pAB = Vec2(x0 + (x1 - x0) * e(a, b), y0), pBC = Vec2(x1, y0 + (y1 - y0) * e(b, c))
                    let pCD = Vec2(x0 + (x1 - x0) * e(d, c), y1), pDA = Vec2(x0, y0 + (y1 - y0) * e(a, d))
                    switch code {
                    case 1, 14: segs.append((pDA, pAB))
                    case 2, 13: segs.append((pAB, pBC))
                    case 3, 12: segs.append((pDA, pBC))
                    case 4, 11: segs.append((pBC, pCD))
                    case 5: segs += [(pDA, pAB), (pBC, pCD)]
                    case 10: segs += [(pAB, pBC), (pCD, pDA)]
                    case 6, 9: segs.append((pAB, pCD))
                    case 7, 8: segs.append((pCD, pDA))
                    default: break
                    }
                }
            }
            out.append((level, segs))
            level += interval
            count += 1
        }
        return out
    }
}
