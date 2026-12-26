// Polygon offsets and polyline strokes, matching the web app's clipper-lib usage (src/geom/clip.ts):
// a raw offset curve is built edge by edge (joins on the outer side of each corner, a detour
// through the original vertex on the inner side) and then cleaned by keeping the regions it
// winds around positively (Chen and McMains, "Polygon offsetting by computing winding numbers").
//
// Results are rings with the interior on the left: outer boundaries counter-clockwise, holes
// clockwise.

import Foundation

public enum Offset {
    public enum Join: Sendable { case miter, round, square }
    public enum StrokeAlign: Sendable { case center, left, right }

    /// Maximum distance between a round join and its true arc, in meters (clipper uses 0.002 m in
    /// the web app).
    public static let arcTolerance = 0.002

    /// Offsets closed polygons outward (positive) or inward (negative). May return several polygons or none.
    public static func polygon(_ poly: [Vec2], by d: Double, join: Join = .miter, miterLimit: Double = 4) -> [[Vec2]] {
        var p = clean(poly, closed: true)
        guard p.count >= 3 else { return [] }
        if Polygon.signedArea(p) < 0 { p.reverse() }
        if abs(d) < 1e-12 { return [p] }
        // A counter-clockwise ring's outside is on the right of travel.
        let raw = rawSide(p, closed: true, dist: d, join: join, miterLimit: miterLimit)
        return PolygonBoolean.resolve([snap(raw)], fill: .positive)
    }

    /// The outline of a thick open or closed polyline (walls, fences, coping), width centered or to one side.
    /// `left` and `right` are relative to the direction of travel. A closed stroke comes back as an
    /// outer ring plus a clockwise hole ring.
    public static func stroke(_ line: [Vec2], closed: Bool, width: Double, align: StrokeAlign = .center, join: Join = .miter) -> [[Vec2]] {
        let pts = clean(line, closed: closed)
        guard width > 1e-12 else { return [] }
        let (dl, dr): (Double, Double)
        switch align {
        case .center: (dl, dr) = (width / 2, width / 2)
        case .left: (dl, dr) = (width, 0)
        case .right: (dl, dr) = (0, width)
        }
        if closed {
            guard pts.count >= 3 else { return [] }
            let ccw = Polygon.signedArea(pts) > 0
            let base = ccw ? pts : pts.reversed()
            // For a counter-clockwise ring the right side is outside.
            let grow = ccw ? dr : dl, shrink = ccw ? dl : dr
            let outer = grow > 1e-12 ? polygon(base, by: grow, join: join) : [base]
            let inner = shrink > 1e-12 ? polygon(base, by: -shrink, join: join) : [base]
            return PolygonBoolean.difference(outer, inner)
        }
        guard pts.count >= 2 else { return [] }
        // Right side forward, butt cap, left side backward: a counter-clockwise raw outline.
        var raw = rawSide(pts, closed: false, dist: dr, join: join, miterLimit: 4)
        raw += rawSide(pts.reversed(), closed: false, dist: dl, join: join, miterLimit: 4)
        return PolygonBoolean.resolve([snap(raw)], fill: .positive)
    }

    // MARK: - Internals

    /// Makes nearly equal x (and y) coordinates of a raw offset curve exactly equal (within a
    /// millionth of its size), so offset lines that should coincide, like the two walls of a
    /// notch that just closes, leave no hairline slit. Clipper gets the same effect from its
    /// integer grid. Coordinates with no near twin are left untouched.
    static func snap(_ p: [Vec2]) -> [Vec2] {
        guard let box = Rect2(p) else { return p }
        let tol = max(box.width, box.height) * 1e-6
        var out = p
        func cluster(_ get: (Vec2) -> Double, _ set: (inout Vec2, Double) -> Void) {
            let order = out.indices.sorted { get(out[$0]) < get(out[$1]) }
            var i = 0
            while i < order.count {
                let v0 = get(out[order[i]])
                var j = i + 1
                while j < order.count, get(out[order[j]]) - get(out[order[j - 1]]) <= tol, get(out[order[j]]) - v0 <= tol * 4 { j += 1 }
                if j - i > 1 { for k in i..<j { set(&out[order[k]], v0) } }
                i = j
            }
        }
        cluster({ $0.x }, { $0.x = $1 })
        cluster({ $0.y }, { $0.y = $1 })
        return out
    }

    /// Removes repeated points and straight-through collinear points.
    static func clean(_ p: [Vec2], closed: Bool) -> [Vec2] {
        guard let box = Rect2(p) else { return [] }
        let eps = max(box.width, box.height, 1e-9) * 1e-10
        var out: [Vec2] = []
        for q in p where out.last.map({ hypot($0.x - q.x, $0.y - q.y) > eps }) ?? true { out.append(q) }
        if closed, out.count > 1, let f = out.first, let l = out.last, hypot(f.x - l.x, f.y - l.y) <= eps { out.removeLast() }
        if closed { return PolygonBoolean.removeCollinear(out, eps: eps) }
        // Open: drop interior collinear points only.
        var i = 1
        while i < out.count - 1 {
            let a = out[i - 1], b = out[i], c = out[i + 1]
            let cr = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            let dot = (b.x - a.x) * (c.x - b.x) + (b.y - a.y) * (c.y - b.y)
            if abs(cr) <= eps * max(hypot(b.x - a.x, b.y - a.y), hypot(c.x - b.x, c.y - b.y)), dot > 0 { out.remove(at: i) } else { i += 1 }
        }
        return out
    }

    /// The raw offset of a chain to the right of travel by `dist` (negative = left).
    static func rawSide(_ p: [Vec2], closed: Bool, dist: Double, join: Join, miterLimit: Double) -> [Vec2] {
        let n = p.count
        guard n >= 2 else { return p }
        if abs(dist) < 1e-12 { return p }
        let segCount = closed ? n : n - 1
        var dirs: [Vec2] = []
        for i in 0..<segCount {
            let a = p[i], b = p[(i + 1) % n]
            let l = hypot(b.x - a.x, b.y - a.y)
            dirs.append(Vec2((b.x - a.x) / l, (b.y - a.y) / l))
        }
        // Right normal of a direction.
        func rn(_ u: Vec2) -> Vec2 { Vec2(u.y, -u.x) }
        var out: [Vec2] = []
        let ad = abs(dist)

        func corner(_ v: Vec2, _ u0: Vec2, _ u1: Vec2) {
            let n0 = rn(u0), n1 = rn(u1)
            let p0 = Vec2(v.x + n0.x * dist, v.y + n0.y * dist)
            let p1 = Vec2(v.x + n1.x * dist, v.y + n1.y * dist)
            let cr = u0.x * u1.y - u0.y * u1.x
            let dot = u0.x * u1.x + u0.y * u1.y
            if abs(cr) < 1e-12, dot > 0 { out.append(p0); return }
            // The offset side is on the outside of the corner when it turns away from it.
            let outer = (cr > 0) == (dist > 0) || (abs(cr) < 1e-12 && dot < 0)
            if !outer {
                out.append(p0); out.append(v); out.append(p1)
                return
            }
            switch join {
            case .round:
                let a0 = atan2(n0.y * dist, n0.x * dist)
                var sweep = atan2(n0.x * n1.y - n0.y * n1.x, n0.x * n1.x + n0.y * n1.y)
                if abs(cr) < 1e-12 { sweep = dist > 0 ? .pi : -.pi }
                let step = 2 * acos(max(-1, min(1, 1 - min(arcTolerance, ad * 0.25) / ad)))
                let k = max(1, min(256, Int(ceil(abs(sweep) / max(step, 1e-3)))))
                for s in 0...k {
                    let a = a0 + sweep * Double(s) / Double(k)
                    out.append(Vec2(v.x + cos(a) * ad, v.y + sin(a) * ad))
                }
            case .miter, .square:
                // cos of half the turn angle between the normals.
                let cosHalf = sqrt(max(0, (1 + (n0.x * n1.x + n0.y * n1.y)) / 2))
                if join == .miter, cosHalf > 1e-9, 1 / cosHalf <= miterLimit {
                    let bx = n0.x + n1.x, by = n0.y + n1.y
                    let bl = hypot(bx, by)
                    let m = ad / cosHalf * (dist > 0 ? 1 : -1)
                    out.append(Vec2(v.x + bx / bl * m, v.y + by / bl * m))
                } else {
                    // Square: cut the corner at distance |dist| from the vertex along the bisector.
                    var bx = n0.x + n1.x, by = n0.y + n1.y
                    var bl = hypot(bx, by)
                    if bl < 1e-9 { bx = u0.x; by = u0.y; bl = 1 } // full reversal: cut ahead of the vertex
                    else if dist < 0 { bx = -bx; by = -by }
                    let bxn = bx / bl, byn = by / bl
                    let c = Vec2(v.x + bxn * ad, v.y + byn * ad)
                    // Cut line through c perpendicular to the bisector, meeting each offset line.
                    let tx = -byn, ty = bxn
                    func meet(_ q: Vec2, _ u: Vec2) -> Vec2 {
                        let den = u.x * ty - u.y * tx
                        if abs(den) < 1e-12 { return c }
                        let s = ((c.x - q.x) * ty - (c.y - q.y) * tx) / den
                        return Vec2(q.x + u.x * s, q.y + u.y * s)
                    }
                    out.append(meet(p0, u0))
                    out.append(meet(p1, Vec2(-u1.x, -u1.y)))
                }
            }
        }

        if closed {
            for i in 0..<n {
                let u0 = dirs[(i + n - 1) % n], u1 = dirs[i]
                corner(p[i], u0, u1)
            }
        } else {
            let n0 = rn(dirs[0])
            out.append(Vec2(p[0].x + n0.x * dist, p[0].y + n0.y * dist))
            if n > 2 { for i in 1..<(n - 1) { corner(p[i], dirs[i - 1], dirs[i]) } }
            let nl = rn(dirs[segCount - 1])
            out.append(Vec2(p[n - 1].x + nl.x * dist, p[n - 1].y + nl.y * dist))
        }
        return out
    }
}
