// Placing things on paths with a click, as the web app does (closestOnPath, distanceAlong in src/geom/path.ts and
// addGate / addDeckStair in src/app/tools.ts there): a gate goes into the nearest wall or fence at the clicked
// distance along it, and deck stairs onto the nearest deck edge.

import Foundation

extension PathMath {
    /// The closest point on a path (arcs included): its segment, how far along that segment (0…1), and the distance.
    public static func closest(_ p: Vec2, on points: [PathPoint], closed: Bool) -> (point: Vec2, seg: Int, t: Double, d: Double)? {
        let n = points.count
        guard n >= 2 else { return nil }
        var best: (point: Vec2, seg: Int, t: Double, d: Double)?
        func consider(_ a: Vec2, _ b: Vec2, seg: Int, map: (Double) -> Double) {
            let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
            let q = Vec2(a.x + t * dx, a.y + t * dy), d = hypot(p.x - q.x, p.y - q.y)
            if d < (best?.d ?? .infinity) { best = (q, seg, map(t), d) }
        }
        for i in 0..<(closed ? n : n - 1) {
            let p0 = points[i].vec, p1 = points[(i + 1) % n].vec, b = points[i].b
            if let arc = arcInfo(p0, p1, b) {
                let steps = max(8, Int(ceil(abs(arc.sweep) / (Double.pi / 64))))
                var prev = segPoint(p0, p1, b, 0)
                for k in 1...steps {
                    let cur = segPoint(p0, p1, b, Double(k) / Double(steps))
                    consider(prev, cur, seg: i) { (Double(k - 1) + $0) / Double(steps) }
                    prev = cur
                }
            } else {
                consider(p0, p1, seg: i) { $0 }
            }
        }
        return best
    }

    /// How far along the path (from its first point) the closest point to p is.
    public static func distanceAlong(_ p: Vec2, on points: [PathPoint], closed: Bool) -> Double? {
        guard let c = closest(p, on: points, closed: closed) else { return nil }
        let n = points.count
        var acc = 0.0
        for i in 0..<c.seg { acc += segLength(points[i].vec, points[(i + 1) % n].vec, points[i].b) }
        return acc + segLength(points[c.seg].vec, points[(c.seg + 1) % n].vec, points[c.seg].b) * c.t
    }
}

public enum PathPlacement {
    /// A new gate in the wall or fence nearest p (within `tol`, at least half a meter): the wall's id and the wall.
    public static func gate(at p: Vec2, in objects: [DesignObject], tol: Double, width: Double = 4 * FT, style: String = "single") -> (id: String, object: DesignObject)? {
        var best: (id: String, wall: WallObj, pos: Double, d: Double)?
        for case .wall(let w) in objects {
            guard let c = PathMath.closest(p, on: w.points, closed: w.closed), c.d < max(tol * 2, 0.5), c.d < (best?.d ?? .infinity),
                  let pos = PathMath.distanceAlong(p, on: w.points, closed: w.closed) else { continue }
            best = (w.id, w, pos, c.d)
        }
        guard var b = best else { return nil }
        b.wall.gates.append(Gate(id: uid("gt"), position: b.pos, width: width, style: style))
        return (b.id, .wall(b.wall))
    }

    /// New stairs on the deck edge nearest p (within `tol`, at least 0.6 m): the deck's id and the deck.
    public static func deckStair(at p: Vec2, in objects: [DesignObject], tol: Double) -> (id: String, object: DesignObject)? {
        var best: (deck: DeckObj, edge: Int, offset: Double, d: Double)?
        for case .deck(let deck) in objects {
            let n = deck.points.count
            for i in 0..<n {
                let a = deck.points[i].vec, b = deck.points[(i + 1) % n].vec
                let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
                let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
                let d = hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
                if d < max(tol * 2, 0.6), d < (best?.d ?? .infinity) { best = (deck, i, t * sqrt(len2), d) }
            }
        }
        guard var b = best else { return nil }
        b.deck.stairs.append(DeckStair(id: uid("ds"), edge: b.edge, offset: b.offset, width: 4 * FT, railing: true))
        return (b.deck.id, .deck(b.deck))
    }

    /// Free-standing stairs from a drag, as the web app makes them: from the top edge at the start, running the way
    /// you dragged (south for a click).
    public static func stairs(from a: Vec2, to b: Vec2) -> DesignObject {
        let dx = b.x - a.x, dy = b.y - a.y
        return .stairs(Factory.stairs(x: a.x, y: a.y, rotation: hypot(dx, dy) > 0.1 ? atan2(dy, dx) : -Double.pi / 2))
    }
}
