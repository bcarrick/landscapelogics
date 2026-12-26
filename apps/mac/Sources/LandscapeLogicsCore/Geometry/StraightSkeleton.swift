// Straight skeleton of a simple polygon (no holes), optionally weighted per edge.
//
// The wavefront (the polygon shrinking at unit speed per edge, or `weights[i]` for edge i) is
// simulated event by event. After every event all candidate events are recomputed from the
// current wavefront, which is O(n^2) per event but simple and robust for house-sized inputs:
// - edge event: a wavefront edge shrinks to zero length and its two vertices merge;
// - split event: a reflex vertex runs into the interior of another wavefront edge and splits
//   its loop in two;
// - vertex event: a reflex vertex runs into another vertex (both loops are re-paired);
// - spike: a vertex whose two edges became antiparallel (a zero-width sliver, for example the
//   two long sides of a rectangle meeting at the ridge) collapses onto its nearer neighbor.
// Simultaneous events are processed one at a time with zero time between them, and nodes that
// end up at the same place are merged at the end.
//
// A weight of 0 keeps an edge in place: the neighboring faces slide along it and meet it at a
// ridge end, which is how gable ends are made.

import Foundation

public struct StraightSkeleton: Sendable {
    /// Skeleton nodes in plan coordinates. The first `n` are the polygon's own vertices.
    public var nodes: [Vec2]
    /// For each node, the offset distance (time) at which the wavefront reaches it. With unit
    /// weights this is the distance to the node's nearest supporting edge line, so roof height
    /// is `time * pitch`.
    public var times: [Double]
    /// One face per input edge: node indices, counter-clockwise, starting with the edge's start
    /// and end vertices. A face whose edge has weight 0 is degenerate (all its points lie on
    /// the edge line).
    public var faces: [[Int]]

    /// Computes the skeleton of a counter-clockwise simple polygon. Clockwise input is rejected
    /// (returns nil), as are fewer than 3 points or a run that does not terminate cleanly.
    public static func compute(_ polygon: [Vec2], weights: [Double]? = nil) -> StraightSkeleton? {
        var solver = Solver()
        return solver.run(polygon, weights: weights)
    }
}

private struct Solver {
    struct Vert {
        var p: Vec2       // position at time t0
        var t0: Double
        var vel: Vec2
        var eIn: Int      // original edge ending at this vertex
        var eOut: Int     // original edge starting at this vertex
        var node: Int     // node where this vertex was born
        var prev: Int
        var next: Int
        var alive = true
        var spike = false
    }

    struct Arc { var from: Int; var to: Int; var fIn: Int; var fOut: Int }

    enum Kind: Int { case spike = 0, edge = 1, vertex = 2, split = 3 }

    struct Event {
        var t: Double
        var kind: Kind
        var a: Int          // edge/spike: left vertex; split/vertex: the reflex vertex
        var b: Int          // edge/spike: right vertex; split: edge start vertex; vertex: hit vertex
        var at: Vec2? = nil // spike: where the node goes
    }

    var u: [Vec2] = []      // edge directions
    var nrm: [Vec2] = []    // inward (left) normals
    var base: [Vec2] = []   // edge start points
    var w: [Double] = []
    var verts: [Vert] = []
    var nodePos: [Vec2] = []
    var nodeTime: [Double] = []
    var arcs: [Arc] = []

    let epsLen = 1e-9
    let epsT = 1e-10

    func pos(_ i: Int, _ t: Double) -> Vec2 {
        let v = verts[i]
        return Vec2(v.p.x + v.vel.x * (t - v.t0), v.p.y + v.vel.y * (t - v.t0))
    }

    func velocity(_ a: Int, _ b: Int) -> (Vec2, Bool) {
        let na = nrm[a], nb = nrm[b]
        let det = na.x * nb.y - na.y * nb.x
        // Nearly parallel edges: the exact intersection of their offset lines races off at huge
        // speed, which amplifies rounding. A vertex on two almost coincident lines moves along
        // the shared normal instead (off-line error grows only with the angle squared).
        if abs(det) < 1e-6 {
            if na.x * nb.x + na.y * nb.y > 0 {
                let ww = (w[a] + w[b]) / 2
                return (Vec2(na.x * ww, na.y * ww), false)
            }
            return (Vec2(0, 0), true)
        }
        return (Vec2((w[a] * nb.y - w[b] * na.y) / det, (na.x * w[b] - nb.x * w[a]) / det), false)
    }

    mutating func addNode(_ p: Vec2, _ t: Double) -> Int {
        nodePos.append(p)
        nodeTime.append(t)
        return nodePos.count - 1
    }

    mutating func addArc(_ from: Int, _ to: Int, _ fIn: Int, _ fOut: Int) {
        if fIn == fOut || from == to { return }
        arcs.append(Arc(from: from, to: to, fIn: fIn, fOut: fOut))
    }

    /// Ends vertex i at node `n`.
    mutating func end(_ i: Int, at n: Int) {
        addArc(verts[i].node, n, verts[i].eIn, verts[i].eOut)
        verts[i].alive = false
    }

    /// Creates a wavefront vertex between `prev` and `next`, or just links them when both
    /// sides belong to the same original edge.
    mutating func insert(eIn: Int, eOut: Int, prev: Int, next: Int, node: Int, t: Double) {
        if eIn == eOut {
            verts[prev].next = next
            verts[next].prev = prev
            return
        }
        let (vel, spike) = velocity(eIn, eOut)
        var v = Vert(p: nodePos[node], t0: t, vel: vel, eIn: eIn, eOut: eOut, node: node, prev: prev, next: next)
        v.spike = spike
        verts.append(v)
        let id = verts.count - 1
        verts[prev].next = id
        verts[next].prev = id
    }

    func isReflex(_ i: Int) -> Bool {
        let a = u[verts[i].eIn], b = u[verts[i].eOut]
        return a.x * b.y - a.y * b.x < -1e-9
    }

    mutating func run(_ input: [Vec2], weights: [Double]?) -> StraightSkeleton? {
        let n = input.count
        guard n >= 3, Polygon.signedArea(input) > 0, let box = Rect2(input) else { return nil }
        let c = box.center
        let s = max(box.width, box.height)
        guard s > 1e-12 else { return nil }
        let pts = input.map { Vec2(($0.x - c.x) / s, ($0.y - c.y) / s) }
        for i in 0..<n {
            let a = pts[i], b = pts[(i + 1) % n]
            let l = hypot(b.x - a.x, b.y - a.y)
            guard l > 1e-12 else { return nil }
            u.append(Vec2((b.x - a.x) / l, (b.y - a.y) / l))
            nrm.append(Vec2(-(b.y - a.y) / l, (b.x - a.x) / l))
            base.append(a)
            w.append(max(0, weights?[i] ?? 1))
        }
        guard w.contains(where: { $0 > 0 }) else { return nil }
        for i in 0..<n { _ = addNode(pts[i], 0) }
        for i in 0..<n {
            let eIn = (i + n - 1) % n
            let (vel, spike) = velocity(eIn, i)
            var v = Vert(p: pts[i], t0: 0, vel: vel, eIn: eIn, eOut: i, node: i, prev: (i + n - 1) % n, next: (i + 1) % n)
            v.spike = spike
            verts.append(v)
        }

        var T = 0.0
        var steps = 0
        let maxSteps = 20 * n + 200
        while true {
            steps += 1
            if steps > maxSteps { return nil }
            // Current loops.
            var seen = Set<Int>()
            var loops: [[Int]] = []
            for i in verts.indices where verts[i].alive && !seen.contains(i) {
                var loop: [Int] = []
                var j = i
                repeat {
                    loop.append(j)
                    seen.insert(j)
                    j = verts[j].next
                    if loop.count > verts.count { return nil }
                } while j != i
                loops.append(loop)
            }
            if loops.isEmpty { break }
            if let small = loops.first(where: { $0.count <= 2 }) {
                finalize(small, T)
                continue
            }
            guard let ev = nextEvent(loops, T) else { return nil }
            T = max(T, ev.t)
            process(ev, T)
        }

        // Faces: chain the directed arcs of each face from the edge end back to the edge start.
        var outgoing = [[Int: [Int]]](repeating: [:], count: n)
        for a in arcs {
            if a.fIn < n { outgoing[a.fIn][a.from, default: []].append(a.to) }
            if a.fOut < n { outgoing[a.fOut][a.to, default: []].append(a.from) }
        }
        var faces: [[Int]] = []
        for f in 0..<n {
            var poly = [f, (f + 1) % n]
            var cur = (f + 1) % n
            var guardCount = 0
            while cur != f {
                guardCount += 1
                guard guardCount <= arcs.count + 2, var outs = outgoing[f][cur], !outs.isEmpty else { return nil }
                let nx = outs.removeFirst()
                outgoing[f][cur] = outs
                if nx != f { poly.append(nx) }
                cur = nx
            }
            faces.append(poly)
        }

        // Merge nodes at the same place and time.
        var rep = Array(nodePos.indices)
        func find(_ i: Int) -> Int { var i = i; while rep[i] != i { i = rep[i] }; return i }
        for i in nodePos.indices {
            for j in 0..<i where find(j) == j {
                if hypot(nodePos[i].x - nodePos[j].x, nodePos[i].y - nodePos[j].y) < 1e-8, abs(nodeTime[i] - nodeTime[j]) < 1e-8 {
                    rep[i] = j
                    break
                }
            }
        }
        var outFaces: [[Int]] = []
        for f in faces {
            var q: [Int] = []
            for i in f.map(find) where q.last != i { q.append(i) }
            while q.count > 1, q.first == q.last { q.removeLast() }
            outFaces.append(q)
        }
        // Compact the node list.
        var remap = [Int: Int]()
        var nodes: [Vec2] = []
        var times: [Double] = []
        for i in 0..<n { remap[i] = i; nodes.append(input[i]); times.append(0) }
        for f in outFaces {
            for i in f where remap[i] == nil {
                remap[i] = nodes.count
                nodes.append(Vec2(nodePos[i].x * s + c.x, nodePos[i].y * s + c.y))
                times.append(nodeTime[i] * s)
            }
        }
        return StraightSkeleton(nodes: nodes, times: times, faces: outFaces.map { $0.map { remap[$0]! } })
    }

    mutating func finalize(_ loop: [Int], _ t: Double) {
        if loop.count == 1 {
            let v = loop[0]
            let nd = addNode(pos(v, t), t)
            end(v, at: nd)
            return
        }
        let p = loop[0], q = loop[1]
        let np = verts[p].t0 == t ? verts[p].node : addNode(pos(p, t), t)
        let nq = verts[q].t0 == t ? verts[q].node : addNode(pos(q, t), t)
        if np != verts[p].node { end(p, at: np) } else { verts[p].alive = false }
        if nq != verts[q].node { end(q, at: nq) } else { verts[q].alive = false }
        addArc(np, nq, verts[p].eIn, verts[p].eOut)
    }

    func nextEvent(_ loops: [[Int]], _ T: Double) -> Event? {
        var best: Event?
        func consider(_ e: Event) {
            guard let b = best else { best = e; return }
            if e.t < b.t - epsT || (abs(e.t - b.t) <= epsT && e.kind.rawValue < b.kind.rawValue) { best = e }
        }
        for loop in loops {
            // Spikes collapse immediately.
            for v in loop where verts[v].spike {
                let pv = pos(v, T)
                let pp = pos(verts[v].prev, T), pn = pos(verts[v].next, T)
                let dp = hypot(pp.x - pv.x, pp.y - pv.y), dn = hypot(pn.x - pv.x, pn.y - pv.y)
                if dp <= dn { consider(Event(t: T, kind: .spike, a: verts[v].prev, b: v, at: pp)) }
                else { consider(Event(t: T, kind: .spike, a: v, b: verts[v].next, at: pn)) }
            }
            // Edge events.
            for a in loop {
                let b = verts[a].next
                let e = verts[a].eOut
                let pa = pos(a, T), pb = pos(b, T)
                let l0 = (pb.x - pa.x) * u[e].x + (pb.y - pa.y) * u[e].y
                let rate = (verts[b].vel.x - verts[a].vel.x) * u[e].x + (verts[b].vel.y - verts[a].vel.y) * u[e].y
                // Zero-length edges inside a loop only come from simultaneous events (splits and
                // vertex events never create them), so they collapse now even if their ends drift apart.
                if l0 <= epsLen { consider(Event(t: T, kind: .edge, a: a, b: b)); continue }
                if rate < -1e-12 { consider(Event(t: T + max(0, l0) / -rate, kind: .edge, a: a, b: b)) }
            }
        }
        // Split and vertex events.
        for loop in loops {
            for v in loop where !verts[v].spike && isReflex(v) {
                let vv = verts[v]
                let pv = pos(v, T)
                for x in loop {
                    let y = verts[x].next
                    if x == v || y == v { continue }
                    let e = verts[x].eOut
                    if e == vv.eIn || e == vv.eOut { continue }
                    let d0 = (pv.x - base[e].x) * nrm[e].x + (pv.y - base[e].y) * nrm[e].y - w[e] * T
                    let rate = vv.vel.x * nrm[e].x + vv.vel.y * nrm[e].y - w[e]
                    guard d0 > -epsLen, rate < -1e-12 else { continue }
                    let t = T + max(0, d0) / -rate
                    if let b = best, t > b.t + epsT { continue }
                    let X = pos(v, t), xs = pos(x, t), ys = pos(y, t)
                    let sx = xs.x * u[e].x + xs.y * u[e].y
                    let sy = ys.x * u[e].x + ys.y * u[e].y
                    let sX = X.x * u[e].x + X.y * u[e].y
                    guard sy - sx > -epsLen, sX >= sx - epsLen, sX <= sy + epsLen else { continue }
                    if sX - sx <= epsLen * 10 {
                        if x == vv.prev || x == vv.next { continue }
                        consider(Event(t: t, kind: .vertex, a: v, b: x))
                    } else if sy - sX <= epsLen * 10 {
                        if y == vv.prev || y == vv.next { continue }
                        consider(Event(t: t, kind: .vertex, a: v, b: y))
                    } else {
                        consider(Event(t: t, kind: .split, a: v, b: x))
                    }
                }
            }
        }
        return best
    }

    mutating func process(_ ev: Event, _ t: Double) {
        switch ev.kind {
        case .edge, .spike:
            let a = ev.a, b = ev.b
            let pa = pos(a, t), pb = pos(b, t)
            let at = ev.at ?? Vec2((pa.x + pb.x) / 2, (pa.y + pb.y) / 2)
            let nd = addNode(at, t)
            let prev = verts[a].prev, next = verts[b].next
            let eIn = verts[a].eIn, eOut = verts[b].eOut
            end(a, at: nd)
            end(b, at: nd)
            insert(eIn: eIn, eOut: eOut, prev: prev, next: next, node: nd, t: t)
        case .split:
            let v = ev.a, x = ev.b
            let y = verts[x].next
            let e = verts[x].eOut
            let nd = addNode(pos(v, t), t)
            let vp = verts[v].prev, vn = verts[v].next
            let eIn = verts[v].eIn, eOut = verts[v].eOut
            end(v, at: nd)
            insert(eIn: eIn, eOut: e, prev: vp, next: y, node: nd, t: t)
            insert(eIn: e, eOut: eOut, prev: x, next: vn, node: nd, t: t)
        case .vertex:
            let v = ev.a, sv = ev.b
            let pv = pos(v, t), ps = pos(sv, t)
            let nd = addNode(Vec2((pv.x + ps.x) / 2, (pv.y + ps.y) / 2), t)
            let vp = verts[v].prev, vn = verts[v].next
            let sp = verts[sv].prev, sn = verts[sv].next
            let vIn = verts[v].eIn, vOut = verts[v].eOut
            let sIn = verts[sv].eIn, sOut = verts[sv].eOut
            end(v, at: nd)
            end(sv, at: nd)
            insert(eIn: vIn, eOut: sOut, prev: vp, next: sn, node: nd, t: t)
            insert(eIn: sIn, eOut: vOut, prev: sp, next: vn, node: nd, t: t)
        }
    }
}
