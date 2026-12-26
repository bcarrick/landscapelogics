// Shapes drawn with the plan's shape modes, as the web app draws them (src/geom/path.ts and src/app/tools.ts there):
// a circle is four quarter arcs, freehand strokes are thinned with Douglas–Peucker, and a curve is a Catmull-Rom
// spline through the clicked points, sampled 8 times per span and thinned.

import Foundation

extension PathMath {
    /// A circle as four points joined by quarter arcs (bulge tan(π/8)), counter-clockwise from the east.
    public static func circle(cx: Double, cy: Double, r: Double) -> [PathPoint] {
        let b = tan(Double.pi / 8)
        return [PathPoint(x: cx + r, y: cy, b: b), PathPoint(x: cx, y: cy + r, b: b),
                PathPoint(x: cx - r, y: cy, b: b), PathPoint(x: cx, y: cy - r, b: b)]
    }

    /// The same closed path traced the other way. A point's bulge belongs to the edge leaving it, so each bulge
    /// moves to the point that now starts its edge, with its sign flipped.
    public static func reversed(_ pts: [PathPoint]) -> [PathPoint] {
        let n = pts.count
        guard n > 1 else { return pts }
        return (0..<n).map { k in
            let i = (n - k) % n                  // the point now at position k
            let edgeStart = (i - 1 + n) % n      // its edge now runs to the point that used to precede it
            var p = pts[i]
            p.b = pts[edgeStart].b.map { -$0 }
            return p
        }
    }

    /// Douglas–Peucker: the points needed to stay within `tol` of the original line.
    public static func simplify(_ pts: [Vec2], tol: Double) -> [Vec2] {
        guard pts.count >= 3 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            var maxD = 0.0, idx = -1
            for i in stride(from: a + 1, to: b, by: 1) {
                let d = distanceToSegment(pts[i], pts[a], pts[b])
                if d > maxD { maxD = d; idx = i }
            }
            if maxD > tol && idx > 0 {
                keep[idx] = true
                stack.append((a, idx))
                stack.append((idx, b))
            }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    static func distanceToSegment(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// A Catmull-Rom spline through the control points, `samples` points per span.
    public static func catmullRom(_ ctrl: [Vec2], closed: Bool, samples: Int = 8) -> [Vec2] {
        let n = ctrl.count
        guard n >= 3 else { return ctrl }
        func get(_ i: Int) -> Vec2 { closed ? ctrl[((i % n) + n) % n] : ctrl[max(0, min(n - 1, i))] }
        var out: [Vec2] = []
        for i in 0..<(closed ? n : n - 1) {
            let p0 = get(i - 1), p1 = get(i), p2 = get(i + 1), p3 = get(i + 2)
            for k in 0..<samples {
                let t = Double(k) / Double(samples), t2 = t * t, t3 = t2 * t
                func f(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                    0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3)
                }
                out.append(Vec2(f(p0.x, p1.x, p2.x, p3.x), f(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        if !closed { out.append(ctrl[n - 1]) }
        return out
    }

    /// A closed curve through clicked points, as the web app's curve tool makes it: smoothed, then thinned.
    public static func curve(through pts: [Vec2]) -> [Vec2] {
        var out = simplify(catmullRom(pts, closed: true), tol: 0.01)
        if out.count > 2, let f = out.first, let l = out.last, hypot(f.x - l.x, f.y - l.y) < 1e-3 { out.removeLast() }
        return out
    }
}

extension DesignObject {
    /// The object with one more hole, for the shapes that take holes (as in the web app: hardscape, decks, planters
    /// and custom shapes); nil for anything else.
    public func withHole(_ hole: [PathPoint]) -> DesignObject? {
        switch self {
        case .hardscape(var h): h.holes.append(hole); return .hardscape(h)
        case .deck(var d): d.holes.append(hole); return .deck(d)
        case .planter(var p): p.holes.append(hole); return .planter(p)
        case .custom(var c): c.holes.append(hole); return .custom(c)
        default: return nil
        }
    }
}
