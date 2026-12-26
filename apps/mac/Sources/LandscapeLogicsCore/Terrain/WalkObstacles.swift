// What a person walking through the design bumps into: house walls, and walls, fences, railings
// and hedges taller than a step. Gates are open. Used by the 3D view's walk mode.

import Foundation

public struct WalkObstacles: Sendable {
    struct Run: Sendable {
        var a: Vec2
        var b: Vec2
        var halfWidth: Double
        /// Distance along the whole wall where this run starts.
        var start: Double
        /// Open spans (gates) as distances along the whole wall.
        var openings: [ClosedRange<Double>]
    }

    var footprints: [[Vec2]] = []
    var runs: [Run] = []

    /// Walls lower than this can be stepped over (meters).
    public static let stepHeight = 0.6

    public init(_ project: Project) {
        for o in project.objects where !o.isHidden {
            switch o {
            case .house(let h) where !h.roofOnly:
                let pts = PathMath.tessellate(h.points, closed: true)
                if pts.count >= 3 { footprints.append(pts) }
            case .hardscape(let basin) where basin.water != nil:
                let outline = PathMath.tessellate(basin.points, closed: true)
                if outline.count >= 3 { footprints.append(outline) }
            case .wall(let w) where w.height > Self.stepHeight:
                let pts = PathMath.tessellate(w.points, closed: w.closed)
                guard pts.count >= 2 else { continue }
                let openings = w.gates.map { ($0.position - $0.width / 2)...($0.position + $0.width / 2) }
                let segs = w.closed ? pts.count : pts.count - 1
                var s = 0.0
                for i in 0..<segs {
                    let a = pts[i], b = pts[(i + 1) % pts.count]
                    runs.append(Run(a: a, b: b, halfWidth: w.thickness / 2, start: s, openings: openings))
                    s += hypot(b.x - a.x, b.y - a.y)
                }
            default:
                break
            }
        }
    }

    public var isEmpty: Bool { footprints.isEmpty && runs.isEmpty }

    /// True when a walker of `radius` standing at `pt` would overlap something solid.
    public func blocked(_ pt: Vec2, radius: Double = 0.25) -> Bool {
        for h in footprints where Polygon.contains(h, pt) || Polygon.distanceToPolyline(pt, h, closed: true) < radius { return true }
        for r in runs {
            guard Polygon.distanceToSegment(pt, r.a, r.b) < radius + r.halfWidth else { continue }
            let dx = r.b.x - r.a.x, dy = r.b.y - r.a.y
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((pt.x - r.a.x) * dx + (pt.y - r.a.y) * dy) / len2)) : 0
            let along = r.start + t * sqrt(len2)
            if r.openings.contains(where: { $0.contains(along) }) { continue }
            return true
        }
        return false
    }

    /// Where a walker moving from `from` toward `to` ends up: the full step if it's clear,
    /// otherwise a slide along one axis, otherwise no move. A walker who starts inside
    /// something (for example dropped into a house) can always move, so they can get out.
    public func resolve(from: Vec2, to: Vec2, radius: Double = 0.25) -> Vec2 {
        if !blocked(to, radius: radius) || blocked(from, radius: radius) { return to }
        let xOnly = Vec2(to.x, from.y)
        if !blocked(xOnly, radius: radius) { return xOnly }
        let yOnly = Vec2(from.x, to.y)
        if !blocked(yOnly, radius: radius) { return yOnly }
        return from
    }

    /// The closest clear spot to `pt`, searching rings out to `maxDistance` (or `pt` itself).
    public func nearestClear(_ pt: Vec2, radius: Double = 0.25, maxDistance: Double = 30) -> Vec2 {
        guard blocked(pt, radius: radius) else { return pt }
        var r = 0.5
        while r <= maxDistance {
            let n = max(8, Int(2 * Double.pi * r / 0.5))
            var best: Vec2?
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2 * .pi
                let q = Vec2(pt.x + cos(a) * r, pt.y + sin(a) * r)
                if !blocked(q, radius: radius) { best = q; break }
            }
            if let best { return best }
            r += 0.5
        }
        return pt
    }
}
