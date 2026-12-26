// Polygon helpers on tessellated outlines.

import Foundation

public struct Rect2: Equatable, Sendable {
    public var minX, minY, maxX, maxY: Double
    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
    public var center: Vec2 { Vec2((minX + maxX) / 2, (minY + maxY) / 2) }
    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) { self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY }
    public init?(_ pts: [Vec2]) {
        guard let f = pts.first else { return nil }
        var r = Rect2(minX: f.x, minY: f.y, maxX: f.x, maxY: f.y)
        for p in pts { r.minX = min(r.minX, p.x); r.minY = min(r.minY, p.y); r.maxX = max(r.maxX, p.x); r.maxY = max(r.maxY, p.y) }
        self = r
    }
    public func union(_ o: Rect2) -> Rect2 { Rect2(minX: min(minX, o.minX), minY: min(minY, o.minY), maxX: max(maxX, o.maxX), maxY: max(maxY, o.maxY)) }
}

public enum Polygon {
    /// Signed area (positive when counter-clockwise).
    public static func signedArea(_ p: [Vec2]) -> Double {
        guard p.count > 2 else { return 0 }
        var a = 0.0
        for i in p.indices { let q = p[(i + 1) % p.count]; a += p[i].x * q.y - q.x * p[i].y }
        return a / 2
    }

    public static func area(_ p: [Vec2]) -> Double { abs(signedArea(p)) }

    public static func centroid(_ p: [Vec2]) -> Vec2 {
        let a = signedArea(p)
        guard abs(a) > 1e-12 else {
            let n = Double(max(1, p.count))
            return Vec2(p.reduce(0) { $0 + $1.x } / n, p.reduce(0) { $0 + $1.y } / n)
        }
        var cx = 0.0, cy = 0.0
        for i in p.indices {
            let q = p[(i + 1) % p.count]
            let f = p[i].x * q.y - q.x * p[i].y
            cx += (p[i].x + q.x) * f
            cy += (p[i].y + q.y) * f
        }
        return Vec2(cx / (6 * a), cy / (6 * a))
    }

    public static func contains(_ p: [Vec2], _ pt: Vec2) -> Bool {
        var inside = false
        var j = p.count - 1
        for i in p.indices {
            let a = p[i], b = p[j]
            if (a.y > pt.y) != (b.y > pt.y), pt.x < (b.x - a.x) * (pt.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    public static func distanceToSegment(_ pt: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        let t = l2 > 0 ? max(0, min(1, ((pt.x - a.x) * dx + (pt.y - a.y) * dy) / l2)) : 0
        return hypot(pt.x - (a.x + dx * t), pt.y - (a.y + dy * t))
    }

    public static func distanceToPolyline(_ pt: Vec2, _ p: [Vec2], closed: Bool) -> Double {
        guard p.count > 1 else { return p.first.map { hypot(pt.x - $0.x, pt.y - $0.y) } ?? .infinity }
        let segs = closed ? p.count : p.count - 1
        return (0..<segs).map { distanceToSegment(pt, p[$0], p[($0 + 1) % p.count]) }.min() ?? .infinity
    }

    /// Ear-clipping triangulation of a simple polygon (no holes). Returns index triples into `p`,
    /// counter-clockwise.
    public static func triangulate(_ input: [Vec2]) -> [Int] {
        let n = input.count
        guard n >= 3 else { return [] }
        var idx = Array(0..<n)
        if signedArea(input) < 0 { idx.reverse() }
        var out: [Int] = []
        func cross(_ o: Vec2, _ a: Vec2, _ b: Vec2) -> Double { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        func inTri(_ p: Vec2, _ a: Vec2, _ b: Vec2, _ c: Vec2) -> Bool {
            cross(a, b, p) >= -1e-12 && cross(b, c, p) >= -1e-12 && cross(c, a, p) >= -1e-12
        }
        var guardCount = 0
        while idx.count > 3, guardCount < n * n {
            guardCount += 1
            var clipped = false
            for i in idx.indices {
                let ia = idx[(i + idx.count - 1) % idx.count], ib = idx[i], ic = idx[(i + 1) % idx.count]
                let a = input[ia], b = input[ib], c = input[ic]
                if cross(a, b, c) <= 1e-12 { continue }
                var ear = true
                for j in idx where j != ia && j != ib && j != ic {
                    let p = input[j]
                    if (abs(p.x - a.x) < 1e-12 && abs(p.y - a.y) < 1e-12) || (abs(p.x - b.x) < 1e-12 && abs(p.y - b.y) < 1e-12) || (abs(p.x - c.x) < 1e-12 && abs(p.y - c.y) < 1e-12) { continue }
                    if inTri(p, a, b, c) { ear = false; break }
                }
                if ear {
                    out += [ia, ib, ic]
                    idx.remove(at: i)
                    clipped = true
                    break
                }
            }
            if !clipped {
                // Degenerate input: fan the rest so something still renders.
                for i in 1..<(idx.count - 1) { out += [idx[0], idx[i], idx[i + 1]] }
                return out
            }
        }
        if idx.count == 3 { out += idx }
        return out
    }
}
