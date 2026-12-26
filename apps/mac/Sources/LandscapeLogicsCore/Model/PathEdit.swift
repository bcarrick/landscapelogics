// Editing an object's outline point by point: move, insert and delete points, and curve or
// straighten edges. Houses keep their doors, windows and roof edge settings on the right edges
// when points are added or removed.

import Foundation

extension DesignObject {
    /// The same object with a new path (for path-based types; others are returned unchanged).
    public func settingPoints(_ pts: [PathPoint]) -> DesignObject {
        switch self {
        case .house(var o): o.points = pts; return .house(o)
        case .wall(var o): o.points = pts; return .wall(o)
        case .hardscape(var o):
            if var road = o.road {
                road.centerline = pts
                guard let rebuilt = Factory.road(road) else { return self }
                o.road = road
                o.points = rebuilt.points
            } else { o.points = pts }
            return .hardscape(o)
        case .deck(var o): o.points = pts; return .deck(o)
        case .planter(var o): o.points = pts; return .planter(o)
        case .custom(var o): o.points = pts; return .custom(o)
        case .pergola(var o): o.points = pts; return .pergola(o)
        case .kitchen(var o): o.points = pts; return .kitchen(o)
        case .terrainLine(var o): o.points = pts; return .terrainLine(o)
        case .propertyLine(var o): o.points = pts; return .propertyLine(o)
        default: return self
        }
    }
}

public enum PathEdit {
    /// Fewest points a path can have: 3 for outlines, 2 for lines.
    public static func minimumPoints(_ o: DesignObject) -> Int { o.isClosed ? 3 : 2 }

    /// Number of edges (segments) in the path.
    public static func edgeCount(_ o: DesignObject) -> Int {
        guard let n = o.points?.count else { return 0 }
        return o.isClosed ? n : max(0, n - 1)
    }

    public static func movePoint(_ o: DesignObject, index: Int, to p: Vec2) -> DesignObject {
        guard var pts = o.points, pts.indices.contains(index) else { return o }
        pts[index].x = p.x
        pts[index].y = p.y
        return o.settingPoints(pts)
    }

    /// Curves edge `edge` (from point `edge` to the next) by a DXF bulge; 0 straightens it.
    public static func setBulge(_ o: DesignObject, edge: Int, _ b: Double) -> DesignObject {
        guard var pts = o.points, edge >= 0, edge < edgeCount(o) else { return o }
        pts[edge].b = abs(b) < 1e-4 ? nil : max(-1000, min(1000, b))
        return o.settingPoints(pts)
    }

    public static func tangentFromPrevious(_ o: DesignObject, edge: Int) -> DesignObject? {
        guard let points = o.points, points.count > 2, edge >= 0, edge < edgeCount(o),
              edge > 0 || o.isClosed else { return nil }
        let index = (edge - 1 + points.count) % points.count
        let previous = points[index], a = points[edge].vec, b = points[(edge + 1) % points.count].vec
        let tangent: Vec2
        if let arc = PathMath.arcInfo(previous.vec, a, previous.b) {
            let sign = arc.sweep > 0 ? 1.0 : -1.0
            tangent = Vec2(-(a.y - arc.center.y) * sign, (a.x - arc.center.x) * sign)
        } else {
            tangent = Vec2(a.x - previous.x, a.y - previous.y)
        }
        guard let bulge = PathMath.tangentBulge(from: a, to: b, tangent: tangent) else { return nil }
        return setBulge(o, edge: edge, bulge)
    }

    /// The bulge of an arc from `p0` to `p1` that passes through `m` (or as near as a circular
    /// arc can), using the same sign convention as `PathMath.arcInfo`.
    public static func bulge(from p0: Vec2, to p1: Vec2, through m: Vec2) -> Double {
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        let c = hypot(dx, dy)
        guard c > 1e-9 else { return 0 }
        // Signed height of m above the chord, on the chord's left.
        let h = ((m.x - p0.x) * -dy + (m.y - p0.y) * dx) / c
        // For an arc, bulge = 2 * sagitta / chord.
        let b = 2 * h / c
        return b * leftSign
    }

    /// +1 if a positive bulge bows to the left of travel, -1 if to the right.
    static let leftSign: Double = {
        let pts = PathMath.tessellate([PathPoint(x: 0, y: 0, b: 0.5), PathPoint(x: 1, y: 0)], closed: false)
        let mid = pts[pts.count / 2]
        return mid.y > 0 ? 1 : -1
    }()

    /// Point on edge `edge` halfway along it (on the arc for curved edges).
    public static func edgeMidpoint(_ o: DesignObject, edge: Int) -> Vec2? {
        guard let pts = o.points, edge >= 0, edge < edgeCount(o) else { return nil }
        let a = pts[edge], b = pts[(edge + 1) % pts.count]
        let seg = PathMath.tessellate([a, PathPoint(x: b.x, y: b.y)], closed: false)
        guard seg.count >= 2 else { return nil }
        if seg.count == 2 { return Vec2((a.x + b.x) / 2, (a.y + b.y) / 2) }
        // Walk half the length along the tessellated arc.
        var lengths: [Double] = [0]
        for i in 1..<seg.count { lengths.append(lengths[i - 1] + hypot(seg[i].x - seg[i - 1].x, seg[i].y - seg[i - 1].y)) }
        let half = lengths.last! / 2
        for i in 1..<seg.count where lengths[i] >= half {
            let t = (half - lengths[i - 1]) / max(1e-12, lengths[i] - lengths[i - 1])
            return Vec2(seg[i - 1].x + (seg[i].x - seg[i - 1].x) * t, seg[i - 1].y + (seg[i].y - seg[i - 1].y) * t)
        }
        return seg.last
    }

    /// Length of edge `edge` (along the arc when curved).
    static func edgeLength(_ pts: [PathPoint], _ edge: Int) -> Double {
        let a = pts[edge], b = pts[(edge + 1) % pts.count]
        let seg = PathMath.tessellate([a, PathPoint(x: b.x, y: b.y)], closed: false)
        return zip(seg, seg.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Splits edge `edge` with a new point at `p` (placed on the arc for curved edges, which
    /// become two arcs). The new point gets index `edge + 1`.
    public static func insertPoint(_ o: DesignObject, onEdge edge: Int, at p: Vec2) -> DesignObject {
        guard var pts = o.points, edge >= 0, edge < edgeCount(o) else { return o }
        let a = pts[edge], b = pts[(edge + 1) % pts.count]
        var q = p
        var b0: Double?, b1: Double?
        if let arc = PathMath.arcInfo(a.vec, b.vec, a.b) {
            // Put the point on the arc, then split the sweep between the two new arcs.
            let ang = atan2(p.y - arc.center.y, p.x - arc.center.x)
            var t = ang - arc.a0
            if arc.sweep > 0 { while t < 0 { t += 2 * .pi }; while t > 2 * .pi { t -= 2 * .pi } }
            else { while t > 0 { t -= 2 * .pi }; while t < -2 * .pi { t += 2 * .pi } }
            t = abs(arc.sweep) > 1e-9 ? max(0.05, min(0.95, t / arc.sweep)) * arc.sweep : 0
            let at = arc.a0 + t
            q = Vec2(arc.center.x + arc.r * cos(at), arc.center.y + arc.r * sin(at))
            let s = (a.b ?? 0) >= 0 ? 1.0 : -1.0
            b0 = s * abs(tan(t / 4))
            b1 = s * abs(tan((arc.sweep - t) / 4))
        }
        let firstLength = hypot(q.x - a.x, q.y - a.y)
        pts[edge].b = b0
        pts.insert(PathPoint(x: q.x, y: q.y, b: b1), at: edge + 1)
        var out = o.settingPoints(pts)
        if case .house(var h) = out {
            h.openings = h.openings.map { op in
                var op = op
                if op.edge > edge { op.edge += 1 }
                else if op.edge == edge, op.offset > firstLength { op.edge += 1; op.offset -= firstLength }
                return op
            }
            func split(_ edges: [Int]) -> [Int] {
                edges.flatMap { $0 == edge ? [edge, edge + 1] : [$0 > edge ? $0 + 1 : $0] }
            }
            h.roof.gableEdges = split(h.roof.gableEdges)
            h.roof.hipEdges = split(h.roof.hipEdges)
            if h.roof.shedEdge > edge { h.roof.shedEdge += 1 }
            out = .house(h)
        }
        if case .hardscape(var basin) = out, var water = basin.water {
            func split(_ index: Int) -> Int { index > edge ? index + 1 : index }
            water.entryEdge = water.entryEdge.map(split)
            water.spilloverEdge = water.spilloverEdge.map(split)
            water.glassEdges = water.glassEdges?.flatMap { $0 == edge ? [edge, edge + 1] : [split($0)] }
            let fraction = firstLength / max(1e-8, firstLength + hypot(b.x - q.x, b.y - q.y))
            water.entries = water.entries?.map { original in
                var entry = original
                if entry.edge == edge && entry.offset > fraction {
                    entry.edge += 1
                    entry.offset = (entry.offset - fraction) / max(1e-8, 1 - fraction)
                } else if entry.edge == edge {
                    entry.offset /= max(1e-8, fraction)
                } else { entry.edge = split(entry.edge) }
                return entry
            }
            basin.water = water
            out = .hardscape(basin)
        }
        return out
    }

    /// Removes point `index`, joining its two edges into one straight edge. Returns nil when the
    /// path would have too few points.
    public static func deletePoint(_ o: DesignObject, index: Int) -> DesignObject? {
        guard var pts = o.points, pts.indices.contains(index), pts.count > minimumPoints(o) else { return nil }
        let n = pts.count
        let closed = o.isClosed
        // Length of the edge that ends at the removed point, for moving openings along.
        let prevEdge = index > 0 ? index - 1 : (closed ? n - 1 : -1)
        let prevLength = prevEdge >= 0 ? edgeLength(pts, prevEdge) : 0
        if prevEdge >= 0 { pts[prevEdge].b = nil }
        pts.remove(at: index)
        var out = o.settingPoints(pts)
        if case .house(var h) = out {
            // Where each old edge ends up; the two edges around the point merge.
            func map(_ e: Int) -> Int {
                if index == 0 { return (e == 0 || e == n - 1) ? n - 2 : e - 1 }
                if e < index - 1 { return e }
                if e == index - 1 || e == index { return index - 1 }
                return e - 1
            }
            h.openings = h.openings.map { op in
                var op = op
                if op.edge == index { op.offset += prevLength }
                op.edge = map(op.edge)
                return op
            }
            h.roof.gableEdges = Array(Set(h.roof.gableEdges.map(map))).sorted()
            h.roof.hipEdges = Array(Set(h.roof.hipEdges.map(map))).sorted()
            h.roof.shedEdge = map(h.roof.shedEdge)
            out = .house(h)
        }
        if case .hardscape(var basin) = out, var water = basin.water {
            func merge(_ edge: Int) -> Int {
                if index == 0 { return edge == 0 || edge == n - 1 ? n - 2 : edge - 1 }
                return edge >= index ? edge - 1 : edge
            }
            water.entryEdge = water.entryEdge.map(merge)
            water.spilloverEdge = water.spilloverEdge.map(merge)
            water.glassEdges = water.glassEdges.map { Array(Set($0.map(merge))).sorted() }
            water.entries = water.entries?.map { original in
                var entry = original
                entry.edge = merge(entry.edge)
                return entry
            }
            basin.water = water
            out = .hardscape(basin)
        }
        return out
    }
}
