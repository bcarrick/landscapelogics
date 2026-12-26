// Polygons with holes: grouping ring lists and triangulating by bridging holes into the outline.

import Foundation

public struct Shape2D: Sendable {
    public var outer: [Vec2]     // counter-clockwise
    public var holes: [[Vec2]]   // clockwise
    public init(outer: [Vec2], holes: [[Vec2]] = []) { self.outer = outer; self.holes = holes }
}

extension Polygon {
    /// Groups rings (outer rings counter-clockwise, holes clockwise, as Offset and PolygonBoolean
    /// return them) into shapes. Each hole goes to the smallest outer ring that contains it.
    public static func group(_ rings: [[Vec2]]) -> [Shape2D] {
        var shapes = rings.filter { $0.count >= 3 && signedArea($0) > 0 }.map { Shape2D(outer: $0) }
        let order = shapes.indices.sorted { area(shapes[$0].outer) < area(shapes[$1].outer) }
        for hole in rings where hole.count >= 3 && signedArea(hole) < 0 {
            let probe = hole[0]
            if let i = order.first(where: { contains(shapes[$0].outer, probe) }) { shapes[i].holes.append(hole) }
        }
        return shapes
    }

    /// Triangulates a shape with holes. Returns the vertex list (outer and hole vertices, with bridge
    /// vertices repeated) and counter-clockwise index triples into it.
    public static func triangulate(_ shape: Shape2D) -> (points: [Vec2], indices: [Int]) {
        var ring = signedArea(shape.outer) < 0 ? Array(shape.outer.reversed()) : shape.outer
        let holes = shape.holes.filter { $0.count >= 3 }.map { signedArea($0) > 0 ? Array($0.reversed()) : $0 }
        // Bridge holes from the rightmost one inward, like earcut.
        let sorted = holes.sorted { ($0.map(\.x).max() ?? 0) > ($1.map(\.x).max() ?? 0) }
        for hole in sorted {
            guard let mi = hole.indices.max(by: { hole[$0].x < hole[$1].x }) else { continue }
            let m = hole[mi]
            // Closest ring vertex whose bridge segment crosses no edge of the ring or any hole.
            let candidates = ring.indices.sorted {
                let a = ring[$0], b = ring[$1]
                return hypot(a.x - m.x, a.y - m.y) < hypot(b.x - m.x, b.y - m.y)
            }
            var chosen: Int?
            for vi in candidates {
                let v = ring[vi]
                if !crossesAny(m, v, ring) && !holes.contains(where: { crossesAny(m, v, $0) }) { chosen = vi; break }
            }
            guard let vi = chosen else { continue }
            var spliced = Array(ring[0...vi])
            spliced += hole[mi...] + hole[..<mi] + [m, ring[vi]]
            if vi + 1 < ring.count { spliced += ring[(vi + 1)...] }
            ring = spliced
        }
        return (ring, triangulate(ring))
    }

    /// True when segment p-q properly crosses an edge of the ring (shared endpoints don't count).
    static func crossesAny(_ p: Vec2, _ q: Vec2, _ ring: [Vec2]) -> Bool {
        func orient(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        func same(_ a: Vec2, _ b: Vec2) -> Bool { abs(a.x - b.x) < 1e-12 && abs(a.y - b.y) < 1e-12 }
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            if same(a, p) || same(a, q) || same(b, p) || same(b, q) { continue }
            let d1 = orient(p, q, a), d2 = orient(p, q, b), d3 = orient(a, b, p), d4 = orient(a, b, q)
            if (d1 > 0) != (d2 > 0) && (d3 > 0) != (d4 > 0) && abs(d1) > 1e-12 && abs(d2) > 1e-12 { return true }
        }
        return false
    }
}
