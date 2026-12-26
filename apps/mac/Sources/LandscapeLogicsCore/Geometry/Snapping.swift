// Drawing snaps, as the web app does them (snapPoint in src/app/hittest.ts there), in the same order:
//   1. corners (shape points, holes, and the shape being drawn)   2. edge midpoints and object centers
//   3. angle lock from the previous point (45°, or 15° steps with Shift)   4. edges   5. guides   6. the grid.
// Midpoints and centers count a little farther away (×1.1) and edges a little nearer (×0.8), as there.

import Foundation

public struct SnapResult: Equatable, Sendable {
    public enum Kind: String, Sendable { case endpoint, midpoint, center, edge, grid, angle, guide }
    public var p: Vec2
    public var kind: Kind?
    /// The previous point, for an angle lock (the marker draws the locked direction from it).
    public var ref: Vec2?
}

public struct Snapper: Sendable {
    struct Tagged: Sendable { let p: Vec2; let id: String }
    struct Seg: Sendable { let a: Vec2; let b: Vec2; let id: String }

    let verts: [Tagged]
    let mids: [Tagged]
    let centers: [Tagged]
    let segs: [Seg]
    let guides: [(a: Vec2, b: Vec2)]

    /// The snap targets of a design's visible objects.
    public init(_ objects: [DesignObject]) {
        var verts: [Tagged] = [], mids: [Tagged] = [], centers: [Tagged] = [], segs: [Seg] = []
        var guides: [(a: Vec2, b: Vec2)] = []
        for o in objects where !o.isHidden {
            if let g = Guides.line(o) {
                // Long enough to reach across any site, as the web app extends them 500 m each way.
                let len = hypot(g.b.x - g.a.x, g.b.y - g.a.y), dx = (g.b.x - g.a.x) / len, dy = (g.b.y - g.a.y) / len
                guides.append((Vec2(g.a.x - dx * 500, g.a.y - dy * 500), Vec2(g.a.x + dx * 500, g.a.y + dy * 500)))
                continue
            }
            if let pts = o.points, !pts.isEmpty {
                let closed = o.isClosed, n = pts.count
                for p in pts { verts.append(Tagged(p: p.vec, id: o.id)) }
                for i in 0..<(closed ? n : n - 1) where n > 1 {
                    mids.append(Tagged(p: PathMath.segPoint(pts[i].vec, pts[(i + 1) % n].vec, pts[i].b, 0.5), id: o.id))
                }
                let flat = PathMath.tessellate(pts, closed: closed)
                for i in 0..<(closed ? flat.count : max(0, flat.count - 1)) where flat.count > 1 {
                    segs.append(Seg(a: flat[i], b: flat[(i + 1) % flat.count], id: o.id))
                }
                for hole in Self.holes(o) {
                    for p in hole { verts.append(Tagged(p: p.vec, id: o.id)) }
                    let hp = PathMath.tessellate(hole, closed: true)
                    for i in 0..<hp.count where hp.count > 1 { segs.append(Seg(a: hp[i], b: hp[(i + 1) % hp.count], id: o.id)) }
                }
            } else if let c = Self.center(o) {
                centers.append(Tagged(p: c, id: o.id))
            }
        }
        (self.verts, self.mids, self.centers, self.segs, self.guides) = (verts, mids, centers, segs, guides)
    }

    static func holes(_ o: DesignObject) -> [[PathPoint]] {
        switch o {
        case .hardscape(let h): h.holes
        case .deck(let d): d.holes
        case .planter(let p): p.holes
        case .custom(let c): c.holes
        default: []
        }
    }

    static func center(_ o: DesignObject) -> Vec2? {
        switch o {
        case .plant(let p): Vec2(p.x, p.y)
        case .item(let i): Vec2(i.x, i.y)
        case .stairs(let s): Vec2(s.x, s.y)
        case .terrainPoint(let t): Vec2(t.x, t.y)
        case .label(let l): Vec2(l.x, l.y)
        default: nil
        }
    }

    static func closestOnSegment(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> (point: Vec2, d: Double) {
        let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
        let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
        let q = Vec2(a.x + t * dx, a.y + t * dy)
        return (q, hypot(p.x - q.x, p.y - q.y))
    }

    /// Where `raw` snaps within `tol` (plan units). `from`: the previous point (angle lock); `shift`: 15° steps
    /// always; `excludeId`: the object being moved; `extra`: the shape-in-progress's own points; `grid` 0 = none.
    public func snap(_ raw: Vec2, tol: Double, grid: Double, from: Vec2? = nil, shift: Bool = false,
                     excludeId: String? = nil, extra: [Vec2] = []) -> SnapResult {
        var best: SnapResult?
        var bestD = tol
        func consider(_ p: Vec2, _ kind: SnapResult.Kind, _ d: Double) {
            if d < bestD { bestD = d; best = SnapResult(p: p, kind: kind) }
        }
        for v in verts where v.id != excludeId { consider(v.p, .endpoint, hypot(v.p.x - raw.x, v.p.y - raw.y)) }
        for v in extra { consider(v, .endpoint, hypot(v.x - raw.x, v.y - raw.y)) }
        if let best { return best }
        for v in mids where v.id != excludeId { consider(v.p, .midpoint, hypot(v.p.x - raw.x, v.p.y - raw.y) * 1.1) }
        for v in centers where v.id != excludeId { consider(v.p, .center, hypot(v.p.x - raw.x, v.p.y - raw.y) * 1.1) }
        if let best { return best }
        // Angle lock relative to the previous point.
        if let from {
            let dx = raw.x - from.x, dy = raw.y - from.y, len = hypot(dx, dy)
            if len > 1e-6 {
                let a = atan2(dy, dx)
                let step = shift ? Double.pi / 12 : Double.pi / 4
                let sa = (a / step).rounded() * step
                if shift || abs(sa - a) < 4 * Double.pi / 180 {
                    var l = len
                    if grid > 0 { l = max(grid, (len / grid).rounded() * grid) }
                    return SnapResult(p: Vec2(from.x + cos(sa) * l, from.y + sin(sa) * l), kind: .angle, ref: from)
                }
            }
        }
        for s in segs where s.id != excludeId {
            let r = Self.closestOnSegment(raw, s.a, s.b)
            if r.d < bestD * 0.8 { bestD = r.d / 0.8; best = SnapResult(p: r.point, kind: .edge) }
        }
        for g in guides {
            let r = Self.closestOnSegment(raw, g.a, g.b)
            if r.d < bestD { bestD = r.d; best = SnapResult(p: r.point, kind: .guide) }
        }
        if let best { return best }
        if grid > 0 { return SnapResult(p: Vec2((raw.x / grid).rounded() * grid, (raw.y / grid).rounded() * grid), kind: .grid) }
        return SnapResult(p: raw, kind: nil)
    }
}
