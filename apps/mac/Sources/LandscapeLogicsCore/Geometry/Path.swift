// Arc-aware path math. Ported from the web app's src/geom/path.ts: `b` is the DXF bulge of the
// segment starting at a point; sweep = 4 * atan(b).

import Foundation

public struct ArcInfo: Sendable {
    public var center: Vec2
    public var r: Double
    public var a0: Double
    public var sweep: Double
}

public enum PathMath {
    /// Arc parameters for the segment p0 -> p1 with bulge b, or nil for a straight segment.
    public static func arcInfo(_ p0: Vec2, _ p1: Vec2, _ b: Double?) -> ArcInfo? {
        guard let b, abs(b) >= 1e-6 else { return nil }
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        let c = hypot(dx, dy)
        guard c > 1e-9 else { return nil }
        let ux = dx / c, uy = dy / c
        let nLx = -uy, nLy = ux
        let h = b * c / 2
        let mx = (p0.x + p1.x) / 2, my = (p0.y + p1.y) / 2
        let amx = mx - nLx * h, amy = my - nLy * h
        let r = c * (1 + b * b) / (4 * abs(b))
        let s: Double = b > 0 ? 1 : -1
        let center = Vec2(amx + nLx * s * r, amy + nLy * s * r)
        return ArcInfo(center: center, r: r, a0: atan2(p0.y - center.y, p0.x - center.x), sweep: 4 * atan(b))
    }

    /// DXF bulge of the exact circular arc through three ordered, non-collinear points.
    public static func arcBulge(from a: Vec2, through m: Vec2, to b: Vec2) -> Double? {
        let x = m.x - a.x, y = m.y - a.y, u = b.x - a.x, v = b.y - a.y
        let cross = x * v - y * u
        let scale = max(1, x * x + y * y, u * u + v * v)
        guard abs(cross) > 1e-10 * scale else { return nil }
        let d = 2 * cross
        let center = Vec2(a.x + ((x * x + y * y) * v - (u * u + v * v) * y) / d,
                          a.y + (x * (u * u + v * v) - u * (x * x + y * y)) / d)
        let start = atan2(a.y - center.y, a.x - center.x)
        let end = atan2(b.y - center.y, b.x - center.x)
        var angle = end - start
        if cross > 0 && angle < 0 { angle += 2 * .pi }
        if cross < 0 && angle > 0 { angle -= 2 * .pi }
        let bulge = tan(angle / 4)
        return bulge.isFinite && abs(angle) < 2 * .pi - 1e-5 ? bulge : nil
    }

    /// DXF bulge of the arc from a to b with the given forward tangent at a.
    public static func tangentBulge(from a: Vec2, to b: Vec2, tangent: Vec2) -> Double? {
        let length = hypot(tangent.x, tangent.y)
        let x = b.x - a.x, y = b.y - a.y
        guard length > 1e-9, hypot(x, y) > 1e-9 else { return nil }
        let turn = atan2((tangent.x * y - tangent.y * x) / length, (tangent.x * x + tangent.y * y) / length)
        guard abs(turn) < .pi - 1e-5 else { return nil }
        return tan(turn / 2)
    }

    /// Point at parameter t (0...1) along a segment.
    public static func segPoint(_ p0: Vec2, _ p1: Vec2, _ b: Double?, _ t: Double) -> Vec2 {
        guard let arc = arcInfo(p0, p1, b) else { return Vec2(p0.x + (p1.x - p0.x) * t, p0.y + (p1.y - p0.y) * t) }
        let a = arc.a0 + arc.sweep * t
        return Vec2(arc.center.x + arc.r * cos(a), arc.center.y + arc.r * sin(a))
    }

    public static func segLength(_ p0: Vec2, _ p1: Vec2, _ b: Double?) -> Double {
        guard let arc = arcInfo(p0, p1, b) else { return hypot(p1.x - p0.x, p1.y - p0.y) }
        return arc.r * abs(arc.sweep)
    }

    /// Converts a path to a polyline; arcs are split into steps of at most maxAngle radians.
    /// Closed paths don't repeat the first point.
    public static func tessellate(_ points: [PathPoint], closed: Bool, maxAngle: Double = .pi / 24) -> [Vec2] {
        guard let first = points.first else { return [] }
        var out = [first.vec]
        let n = points.count
        let segs = closed ? n : max(0, n - 1)
        for i in 0..<segs {
            let p0 = points[i], p1 = points[(i + 1) % n]
            if let arc = arcInfo(p0.vec, p1.vec, p0.b) {
                let steps = max(2, Int(ceil(abs(arc.sweep) / maxAngle)))
                for k in 1...steps {
                    let a = arc.a0 + arc.sweep * Double(k) / Double(steps)
                    out.append(Vec2(arc.center.x + arc.r * cos(a), arc.center.y + arc.r * sin(a)))
                }
            } else {
                out.append(p1.vec)
            }
        }
        if closed, out.count > 1, let l = out.last, hypot(l.x - first.x, l.y - first.y) < 1e-9 { out.removeLast() }
        return out
    }

    /// Total path length.
    public static func length(_ points: [PathPoint], closed: Bool) -> Double {
        let n = points.count
        guard n > 1 else { return 0 }
        let segs = closed ? n : n - 1
        return (0..<segs).reduce(0) { $0 + segLength(points[$1].vec, points[($1 + 1) % n].vec, points[$1].b) }
    }
}
