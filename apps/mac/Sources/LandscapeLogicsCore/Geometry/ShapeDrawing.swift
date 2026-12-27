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

    // MARK: - Smooth Pen / Freehand fitting (matches packages/studio/src/geom/freehand.ts)

    /// Total Euclidean length of a polyline.
    public static func strokeLength(_ pts: [Vec2], closed: Bool = false) -> Double {
        guard pts.count >= 2 else { return 0 }
        let segs = closed ? pts.count : pts.count - 1
        var total = 0.0
        for i in 0..<segs {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            total += hypot(b.x - a.x, b.y - a.y)
        }
        return total
    }

    /// True when a dragged stroke loops back near its starting point (enough to be a closed perimeter).
    public static func isClosedFreehandLoop(_ raw: [Vec2], seamTol: Double) -> Bool {
        guard raw.count >= 4, let first = raw.first, let last = raw.last else { return false }
        let total = strokeLength(raw, closed: false)
        guard total >= seamTol * 2.2 else { return false }
        return hypot(last.x - first.x, last.y - first.y) <= seamTol
    }

    /// Fits a raw freehand brush drag into a smooth, prettified PathPoint array with circular-arc bulges.
    /// - Open paths (`closed: false`): pins endpoints A and B and fits minimal smooth arcs between them.
    /// - Closed shapes (`closed: true`):
    ///   - If start and end are within `seamTol`, smooths cyclically around the loop with no seam kink.
    ///   - If dragged openly from A to B (e.g. a curved mulch bed along a wall), smooths A -> B and closes
    ///     cleanly with a straight back edge B -> A.
    public static func fitFreehand(_ raw: [Vec2], closed: Bool, tol: Double = 0.14, seamTol: Double? = nil) -> [PathPoint] {
        let clean = dedupeNear(raw, eps: 0.015)
        guard clean.count >= 2 else { return [] }
        let totalLen = strokeLength(clean, closed: false)
        guard totalLen >= 0.12 else { return [] }

        let fitTol = max(0.06, tol)
        let loopTol = seamTol ?? max(0.65, fitTol * 4.5)
        let step = max(0.06, min(0.22, totalLen / 72.0))

        if closed && isClosedFreehandLoop(clean, seamTol: loopTol) {
            var loop = clean
            if loop.count > 3, let f = loop.first, let l = loop.last, hypot(l.x - f.x, l.y - f.y) < step * 0.75 {
                loop.removeLast()
            }
            let resampled = resampleStroke(loop, closed: true, step: step)
            let smoothed = smoothPolyline(resampled, closed: true, passes: 5)
            let fitted = fitClosedRing(smoothed, tol: fitTol, cornerAngleRad: 58.0 * .pi / 180.0)
            guard fitted.count >= 3, abs(PathOps.signedArea(fitted)) >= 0.05 else { return [] }
            return PathOps.signedArea(fitted) < 0 ? reversed(fitted) : fitted
        }

        let resampled = resampleStroke(clean, closed: false, step: step)
        let smoothed = smoothPolyline(resampled, closed: false, passes: 5)
        var openPts = fitOpenSpan(smoothed, a: 0, b: smoothed.count - 1, tol: fitTol)
        if let end = smoothed.last { openPts.append(PathPoint(x: end.x, y: end.y)) }

        if !closed { return openPts }

        let closedPts = ensureMinClosedVertices(openPts)
        guard closedPts.count >= 3, abs(PathOps.signedArea(closedPts)) >= 0.05 else { return [] }
        return PathOps.signedArea(closedPts) < 0 ? reversed(closedPts) : closedPts
    }

    /// Expands a smooth open centerline (e.g. a brushed sidewalk or stream) into a clean uniform-width
    /// closed polygon with smooth circular-arc edges and crisp square end caps.
    public static func ribbon(along centerline: [PathPoint], width: Double, fitTol: Double = 0.04) -> [PathPoint] {
        guard centerline.count >= 2, width > 0.05 else { return [] }
        let tess = tessellate(centerline, closed: false, maxAngle: .pi / 36)
        guard tess.count >= 2 else { return [] }
        let rings = Offset.stroke(tess, closed: false, width: width, align: .center, join: .round)
        guard let main = rings.max(by: { abs(Polygon.signedArea($0)) < abs(Polygon.signedArea($1)) }) else { return [] }
        var ring = dedupeNear(main, eps: 0.01)
        if ring.count > 2, let f = ring.first, let l = ring.last, hypot(l.x - f.x, l.y - f.y) < 0.01 {
            ring.removeLast()
        }
        guard ring.count >= 3 else { return [] }
        let fitted = fitClosedRing(ring, tol: max(0.02, fitTol), cornerAngleRad: 55.0 * .pi / 180.0)
        guard fitted.count >= 3, abs(PathOps.signedArea(fitted)) >= 0.02 else { return [] }
        return PathOps.signedArea(fitted) < 0 ? reversed(fitted) : fitted
    }

    private static func dedupeNear(_ pts: [Vec2], eps: Double) -> [Vec2] {
        var out: [Vec2] = []
        for p in pts {
            if let prev = out.last, hypot(p.x - prev.x, p.y - prev.y) <= eps { continue }
            out.append(p)
        }
        return out
    }

    private static func resampleStroke(_ pts: [Vec2], closed: Bool, step: Double) -> [Vec2] {
        let n = pts.count
        guard n >= 2 else { return pts }
        let total = strokeLength(pts, closed: closed)
        guard total >= 1e-6 else { return pts }
        let count = max(closed ? 8 : 2, min(480, Int((total / max(0.02, step)).rounded())))
        let spacing = total / Double(count)
        let segs = closed ? n : n - 1
        var out = [pts[0]]
        var segIdx = 0
        var segStart = 0.0
        var curLen = hypot(pts[1 % n].x - pts[0].x, pts[1 % n].y - pts[0].y)

        for k in 1..<count {
            let target = Double(k) * spacing
            while segIdx < segs - 1 && segStart + curLen < target {
                segStart += curLen
                segIdx += 1
                let a = pts[segIdx], b = pts[(segIdx + 1) % n]
                curLen = hypot(b.x - a.x, b.y - a.y)
            }
            let a = pts[segIdx], b = pts[(segIdx + 1) % n]
            let t = curLen > 1e-9 ? max(0, min(1, (target - segStart) / curLen)) : 0
            out.append(Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
        }
        if !closed, let last = pts.last { out.append(last) }
        return out
    }

    private static func smoothPolyline(_ pts: [Vec2], closed: Bool, passes: Int) -> [Vec2] {
        let n = pts.count
        guard n >= 3 else { return pts }
        var cur = pts
        for _ in 0..<passes {
            var next = cur
            for i in 0..<n {
                if !closed && (i == 0 || i == n - 1) { continue }
                let prev = cur[(i - 1 + n) % n]
                let mid = cur[i]
                let after = cur[(i + 1) % n]
                next[i] = Vec2(0.25 * prev.x + 0.5 * mid.x + 0.25 * after.x,
                               0.25 * prev.y + 0.5 * mid.y + 0.25 * after.y)
            }
            cur = next
        }
        return cur
    }

    private static func distToArc(_ q: Vec2, _ p0: Vec2, _ p1: Vec2, _ b: Double) -> Double {
        guard let arc = arcInfo(p0, p1, b) else { return distanceToSegment(q, p0, p1) }
        let twoPi = Double.pi * 2
        let ang = atan2(q.y - arc.center.y, q.x - arc.center.x)
        let delta = ang - arc.a0
        let tol = 0.04
        let inside: Bool
        if arc.sweep > 0 {
            let rel = (delta.truncatingRemainder(dividingBy: twoPi) + twoPi).truncatingRemainder(dividingBy: twoPi)
            inside = rel <= arc.sweep + tol || rel >= twoPi - tol
        } else {
            let rel = ((-delta).truncatingRemainder(dividingBy: twoPi) + twoPi).truncatingRemainder(dividingBy: twoPi)
            inside = rel <= abs(arc.sweep) + tol || rel >= twoPi - tol
        }
        if inside { return abs(hypot(q.x - arc.center.x, q.y - arc.center.y) - arc.r) }
        return min(hypot(q.x - p0.x, q.y - p0.y), hypot(q.x - p1.x, q.y - p1.y))
    }

    private static func halfArcIndex(_ pts: [Vec2], a: Int, b: Int) -> Int {
        var total = 0.0
        for i in a..<b { total += hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y) }
        let half = total / 2
        var acc = 0.0
        for i in a..<b {
            let seg = hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y)
            if acc + seg >= half {
                let pick = (acc + seg - half < half - acc) ? i + 1 : i
                return max(a + 1, min(b - 1, pick))
            }
            acc += seg
        }
        return (a + b) / 2
    }

    private static func fitOpenSpan(_ pts: [Vec2], a: Int, b: Int, tol: Double) -> [PathPoint] {
        guard b - a > 1 else { return [PathPoint(x: pts[a].x, y: pts[a].y)] }
        let p0 = pts[a], p1 = pts[b]
        var maxLineErr = 0.0
        var maxLineIdx = (a + b) / 2
        for i in (a + 1)..<b {
            let d = distanceToSegment(pts[i], p0, p1)
            if d > maxLineErr { maxLineErr = d; maxLineIdx = i }
        }
        if maxLineErr <= tol * 0.65 {
            return [PathPoint(x: p0.x, y: p0.y)]
        }

        let midIdx = halfArcIndex(pts, a: a, b: b)
        var splitIdx = maxLineIdx
        if let bulge = arcBulge(from: p0, through: pts[midIdx], to: p1),
           abs(bulge) >= 0.015, abs(bulge) <= 0.78 {
            var maxArcErr = 0.0
            var maxArcIdx = midIdx
            for i in (a + 1)..<b {
                let d = distToArc(pts[i], p0, p1, bulge)
                if d > maxArcErr { maxArcErr = d; maxArcIdx = i }
            }
            if maxArcErr <= tol {
                let rounded = (bulge * 10000).rounded() / 10000
                return [PathPoint(x: p0.x, y: p0.y, b: rounded)]
            }
            if maxArcErr < maxLineErr { splitIdx = maxArcIdx }
        }

        if splitIdx <= a || splitIdx >= b { splitIdx = midIdx }
        if splitIdx <= a || splitIdx >= b { return [PathPoint(x: p0.x, y: p0.y)] }
        return fitOpenSpan(pts, a: a, b: splitIdx, tol: tol) + fitOpenSpan(pts, a: splitIdx, b: b, tol: tol)
    }

    private static func ensureMinClosedVertices(_ pts: [PathPoint]) -> [PathPoint] {
        var out = pts
        var guardCount = 0
        while out.count == 2 && guardCount < 2 {
            guardCount += 1
            var expanded: [PathPoint] = []
            for i in 0..<out.count {
                let a = out[i], b = out[(i + 1) % out.count]
                if let bulge = a.b, abs(bulge) > 1e-4 {
                    let mid = segPoint(a.vec, b.vec, bulge, 0.5)
                    let hb = ((bulge / (1 + sqrt(1 + bulge * bulge))) * 10000).rounded() / 10000
                    expanded.append(PathPoint(x: a.x, y: a.y, b: hb))
                    expanded.append(PathPoint(x: mid.x, y: mid.y, b: hb))
                } else {
                    expanded.append(PathPoint(x: a.x, y: a.y))
                }
            }
            if expanded.count == out.count { break }
            out = expanded
        }
        return out
    }

    private static func sharpCornerIndices(_ pts: [Vec2], angleRad: Double) -> [Int] {
        let n = pts.count
        guard n >= 3 else { return [] }
        let cosThresh = cos(angleRad)
        var corners: [Int] = []
        for i in 0..<n {
            let prev = pts[(i - 1 + n) % n], cur = pts[i], next = pts[(i + 1) % n]
            let ax = cur.x - prev.x, ay = cur.y - prev.y
            let bx = next.x - cur.x, by = next.y - cur.y
            let la = hypot(ax, ay), lb = hypot(bx, by)
            guard la >= 1e-6, lb >= 1e-6 else { continue }
            if (ax * bx + ay * by) / (la * lb) < cosThresh { corners.append(i) }
        }
        return corners
    }

    private static func fitClosedRing(_ pts: [Vec2], tol: Double, cornerAngleRad: Double) -> [PathPoint] {
        let n = pts.count
        guard n >= 3 else { return pts.map { PathPoint(x: $0.x, y: $0.y) } }
        var knots = sharpCornerIndices(pts, angleRad: cornerAngleRad)
        if knots.count < 2 {
            let i0 = knots.first ?? 0
            var i1 = (i0 + n / 2) % n
            var bestD = -1.0
            for i in 0..<n {
                let d = hypot(pts[i].x - pts[i0].x, pts[i].y - pts[i0].y)
                if d > bestD { bestD = d; i1 = i }
            }
            knots = i0 < i1 ? [i0, i1] : [i1, i0]
        }

        var out: [PathPoint] = []
        for k in 0..<knots.count {
            let start = knots[k]
            let end = knots[(k + 1) % knots.count]
            var span: [Vec2] = []
            var idx = start
            while true {
                span.append(pts[idx])
                if idx == end { break }
                idx = (idx + 1) % n
                if span.count > n + 1 { break }
            }
            out += fitOpenSpan(span, a: 0, b: span.count - 1, tol: tol)
        }
        return ensureMinClosedVertices(out)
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
