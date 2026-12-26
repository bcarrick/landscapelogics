// Boolean operations on closed polygons (rings), built on a planar arrangement:
// 1. every ring edge is split at every intersection and touching point,
// 2. each resulting piece is classified by the winding numbers just left and right of it,
// 3. pieces that separate "inside" from "outside" are linked into output rings.
// O(n^2) in the number of edges, which is fine for building outlines (hundreds of points).
//
// Output rings keep the interior on their left: outer boundaries are counter-clockwise,
// holes are clockwise.

import Foundation

public enum PolygonBoolean {
    public enum FillRule: Sendable { case nonZero, positive, evenOdd }

    /// Union of all rings in `rings` under the given fill rule (resolves self-intersections and
    /// overlaps). With `.positive`, only regions wound counter-clockwise at least once survive.
    public static func resolve(_ rings: [[Vec2]], fill: FillRule = .nonZero) -> [[Vec2]] {
        compute(subject: rings, clip: []) { s, _ in inside(s, fill) }
    }

    public static func union(_ a: [[Vec2]], _ b: [[Vec2]]) -> [[Vec2]] {
        compute(subject: a, clip: b) { s, c in s != 0 || c != 0 }
    }

    public static func intersection(_ a: [[Vec2]], _ b: [[Vec2]]) -> [[Vec2]] {
        compute(subject: a, clip: b) { s, c in s != 0 && c != 0 }
    }

    /// `a` minus `b` (non-zero fill for both).
    public static func difference(_ a: [[Vec2]], _ b: [[Vec2]]) -> [[Vec2]] {
        compute(subject: a, clip: b) { s, c in s != 0 && c == 0 }
    }

    static func inside(_ w: Int, _ fill: FillRule) -> Bool {
        switch fill {
        case .nonZero: return w != 0
        case .positive: return w > 0
        case .evenOdd: return w % 2 != 0
        }
    }

    // MARK: - Engine

    private struct Seg {
        var a: Vec2
        var b: Vec2
        var clip: Bool
        var ts: [Double] = [0, 1]
    }

    /// `keep(windingSubject, windingClip)` says whether a point is in the result.
    static func compute(subject: [[Vec2]], clip: [[Vec2]], keep: (Int, Int) -> Bool) -> [[Vec2]] {
        var all: [Vec2] = []
        for r in subject { all += r }
        for r in clip { all += r }
        guard let box = Rect2(all) else { return [] }
        let scale = max(box.width, box.height, 1e-9)
        let eps = scale * 1e-10

        var segs: [Seg] = []
        func addRings(_ rings: [[Vec2]], isClip: Bool) {
            for r in rings where r.count >= 3 {
                for i in r.indices {
                    let a = r[i], b = r[(i + 1) % r.count]
                    if hypot(b.x - a.x, b.y - a.y) > eps { segs.append(Seg(a: a, b: b, clip: isClip)) }
                }
            }
        }
        addRings(subject, isClip: false)
        addRings(clip, isClip: true)
        if segs.isEmpty { return [] }

        // 1. Intersections and touching points.
        let n = segs.count
        let boxes = segs.map { Rect2(minX: min($0.a.x, $0.b.x) - eps, minY: min($0.a.y, $0.b.y) - eps,
                                     maxX: max($0.a.x, $0.b.x) + eps, maxY: max($0.a.y, $0.b.y) + eps) }
        func paramOn(_ s: Seg, _ p: Vec2) -> Double? {
            let dx = s.b.x - s.a.x, dy = s.b.y - s.a.y
            let l2 = dx * dx + dy * dy
            let t = ((p.x - s.a.x) * dx + (p.y - s.a.y) * dy) / l2
            if t < -1e-12 || t > 1 + 1e-12 { return nil }
            let qx = s.a.x + dx * t, qy = s.a.y + dy * t
            return hypot(p.x - qx, p.y - qy) <= eps ? min(1, max(0, t)) : nil
        }
        for i in 0..<n {
            for j in (i + 1)..<n {
                let bi = boxes[i], bj = boxes[j]
                if bi.maxX < bj.minX || bj.maxX < bi.minX || bi.maxY < bj.minY || bj.maxY < bi.minY { continue }
                let s = segs[i], o = segs[j]
                // Endpoints lying on the other segment (touching, T-junctions, overlaps).
                if let t = paramOn(s, o.a) { segs[i].ts.append(t) }
                if let t = paramOn(s, o.b) { segs[i].ts.append(t) }
                if let t = paramOn(o, s.a) { segs[j].ts.append(t) }
                if let t = paramOn(o, s.b) { segs[j].ts.append(t) }
                // Proper crossing.
                let rx = s.b.x - s.a.x, ry = s.b.y - s.a.y
                let qx = o.b.x - o.a.x, qy = o.b.y - o.a.y
                let den = rx * qy - ry * qx
                if den == 0 { continue }
                let wx = o.a.x - s.a.x, wy = o.a.y - s.a.y
                let t = (wx * qy - wy * qx) / den
                let u = (wx * ry - wy * rx) / den
                if t > 0, t < 1, u > 0, u < 1 {
                    segs[i].ts.append(t)
                    segs[j].ts.append(u)
                }
            }
        }

        // 2. Snap split points into a shared vertex pool.
        var pool: [Vec2] = []
        var grid: [Int64: [Int]] = [:]
        let cell = eps * 4
        func key(_ x: Int64, _ y: Int64) -> Int64 { x &* 73_856_093 ^ y &* 19_349_663 }
        func vid(_ p: Vec2) -> Int {
            let cx = Int64((p.x / cell).rounded(.down)), cy = Int64((p.y / cell).rounded(.down))
            for dx in -1...1 {
                for dy in -1...1 {
                    for id in grid[key(cx + Int64(dx), cy + Int64(dy))] ?? [] where hypot(pool[id].x - p.x, pool[id].y - p.y) <= eps * 2 {
                        return id
                    }
                }
            }
            pool.append(p)
            grid[key(cx, cy), default: []].append(pool.count - 1)
            return pool.count - 1
        }
        struct UKey: Hashable { var a: Int; var b: Int }
        var pieces = Set<UKey>()
        var pieceList: [UKey] = []
        for s in segs {
            let ts = s.ts.sorted()
            var prev = -1
            for t in ts {
                let id = vid(Vec2(s.a.x + (s.b.x - s.a.x) * t, s.a.y + (s.b.y - s.a.y) * t))
                if prev >= 0, id != prev {
                    let k = UKey(a: min(prev, id), b: max(prev, id))
                    if pieces.insert(k).inserted { pieceList.append(k) }
                }
                prev = id
            }
        }

        // 3. Classify pieces.
        func winding(_ p: Vec2, clip isClip: Bool) -> Int {
            var w = 0
            for s in segs where s.clip == isClip {
                let a = s.a, b = s.b
                if a.y <= p.y {
                    if b.y > p.y, (b.x - a.x) * (p.y - a.y) - (p.x - a.x) * (b.y - a.y) > 0 { w += 1 }
                } else if b.y <= p.y, (b.x - a.x) * (p.y - a.y) - (p.x - a.x) * (b.y - a.y) < 0 {
                    w -= 1
                }
            }
            return w
        }
        let hasClip = segs.contains { $0.clip }
        var out: [Int: [Int]] = [:]
        var directed: [(Int, Int)] = []
        for k in pieceList {
            let a = pool[k.a], b = pool[k.b]
            let len = hypot(b.x - a.x, b.y - a.y)
            let m0 = Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)
            // Test points must stay closer to this piece than to any other edge, or nearly
            // coincident edges get classified from the wrong side.
            var sep = Double.infinity
            for o in segs {
                let dd = Polygon.distanceToSegment(m0, o.a, o.b)
                if dd > eps { sep = min(sep, dd) }
            }
            let d = min(scale * 1e-7, len * 0.25, sep * 0.5)
            let nx = -(b.y - a.y) / len * d, ny = (b.x - a.x) / len * d
            let m = Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)
            let l = Vec2(m.x + nx, m.y + ny), r = Vec2(m.x - nx, m.y - ny)
            let inL = keep(winding(l, clip: false), hasClip ? winding(l, clip: true) : 0)
            let inR = keep(winding(r, clip: false), hasClip ? winding(r, clip: true) : 0)
            if inL == inR { continue }
            let e = inL ? (k.a, k.b) : (k.b, k.a)
            out[e.0, default: []].append(directed.count)
            directed.append(e)
        }

        // 4. Link into rings, turning as far left as possible at shared vertices so touching
        // regions come out as separate simple rings.
        var used = [Bool](repeating: false, count: directed.count)
        var rings: [[Vec2]] = []
        for start in directed.indices where !used[start] {
            var ring: [Int] = []
            var cur = start
            var guardCount = 0
            while guardCount <= directed.count {
                guardCount += 1
                used[cur] = true
                let (from, to) = directed[cur]
                ring.append(from)
                if to == directed[start].0 { break }
                let inDir = Vec2(pool[to].x - pool[from].x, pool[to].y - pool[from].y)
                var best = -1
                var bestAng = -Double.infinity
                for c in out[to] ?? [] where !used[c] {
                    let q = pool[directed[c].1]
                    let od = Vec2(q.x - pool[to].x, q.y - pool[to].y)
                    let ang = atan2(inDir.x * od.y - inDir.y * od.x, inDir.x * od.x + inDir.y * od.y)
                    if ang > bestAng { bestAng = ang; best = c }
                }
                if best < 0 { ring = []; break } // dangling chain: drop it rather than emit a broken ring
                cur = best
            }
            if ring.isEmpty || directed[cur].1 != directed[start].0 { continue }
            // Output cleanup is coarser than the snapping so near-closed notches don't leave
            // micro edges behind (clipper's integer grid does the same at 0.1 mm).
            let pts = removeCollinear(ring.map { pool[$0] }, eps: eps * 100)
            if pts.count >= 3, abs(Polygon.signedArea(pts)) > eps * scale { rings.append(pts) }
        }
        return rings
    }

    /// Drops repeated points and points on a straight line between their neighbors.
    static func removeCollinear(_ p: [Vec2], eps: Double) -> [Vec2] {
        var pts = p
        var changed = true
        while changed, pts.count >= 3 {
            changed = false
            var i = 0
            while i < pts.count, pts.count >= 3 {
                let a = pts[(i + pts.count - 1) % pts.count], b = pts[i], c = pts[(i + 1) % pts.count]
                let ab = hypot(b.x - a.x, b.y - a.y), bc = hypot(c.x - b.x, c.y - b.y)
                let cr = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
                let dot = (b.x - a.x) * (c.x - b.x) + (b.y - a.y) * (c.y - b.y)
                if ab <= eps || bc <= eps || (abs(cr) <= eps * max(ab, bc) && dot > 0) {
                    pts.remove(at: i)
                    changed = true
                } else {
                    i += 1
                }
            }
        }
        return pts
    }
}
