// Roof surfaces for houses, ported from the web app's src/three/builders/house.ts.
//
// Coordinates: x, y are plan meters; z is height above the eave line (the wall top). Sloped
// roofs start at z = -overhang * pitch on the outline grown by the overhang, exactly like the
// web version (eaveZ = wallTop - overhang * pitch), so the roof planes pass through z = 0 at
// the wall line.
//
// Styles:
// - hip: straight skeleton of the grown outline, every face at `pitch`.
// - gable: hip, but edges whose hip face is a triangle become vertical gable ends (all of them
//   by default, minus `hipEdges`, plus any listed `gableEdges` that have triangular faces). The
//   gable edges get weight 0 in a weighted skeleton so the ridge runs out to them and every
//   remaining face stays planar.
// - hip with `gableEdges`: only the listed edges (with triangular hip faces) become gables.
// - shed: one plane over the grown outline rising from `shedEdge` (z = 0 on the shed edge's wall line).
// - flat: one face at z = 0 over the grown outline (parapets are the caller's job).
// - none: nothing.

import Foundation

public struct RoofFace: Sendable {
    /// x, y = plan meters, z = height above the eave line (may be negative under an overhang drop).
    public var points: [Vec3]
    /// The outline edge this face rises from (index into the input outline or path), or -1.
    public var edge: Int = -1
    /// True for a vertical gable end. Give these the wall material.
    public var isGableEnd: Bool = false
}

extension RoofFace {
    /// Unit normal from the winding (Newell's method): up for sloped faces, outward for gable ends.
    public var normal: Vec3 {
        var x = 0.0, y = 0.0, z = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            x += (a.y - b.y) * (a.z + b.z)
            y += (a.z - b.z) * (a.x + b.x)
            z += (a.x - b.x) * (a.y + b.y)
        }
        let l = sqrt(x * x + y * y + z * z)
        return l > 0 ? Vec3(x: x / l, y: y / l, z: z / l) : Vec3(x: 0, y: 0, z: 1)
    }

    /// Triangle index triples into `points`, wound the same way as the face. Works for concave
    /// faces and for vertical gable ends (it triangulates in the face's own plane).
    public func triangles() -> [Int] {
        let n = normal
        // Basis (e1, e2) of the face plane with e1 x e2 = n, so the face stays counter-clockwise.
        var e1 = abs(n.z) < 0.9 ? Vec3(x: -n.y, y: n.x, z: 0) : Vec3(x: 1, y: 0, z: 0)
        let d = e1.x * n.x + e1.y * n.y + e1.z * n.z
        e1 = Vec3(x: e1.x - n.x * d, y: e1.y - n.y * d, z: e1.z - n.z * d)
        let l = sqrt(e1.x * e1.x + e1.y * e1.y + e1.z * e1.z)
        e1 = Vec3(x: e1.x / l, y: e1.y / l, z: e1.z / l)
        let e2 = Vec3(x: n.y * e1.z - n.z * e1.y, y: n.z * e1.x - n.x * e1.z, z: n.x * e1.y - n.y * e1.x)
        let flat = points.map { Vec2($0.x * e1.x + $0.y * e1.y + $0.z * e1.z, $0.x * e2.x + $0.y * e2.y + $0.z * e2.z) }
        return Polygon.triangulate(flat)
    }
}

public struct RoofResult: Sendable {
    /// Roof surfaces: sloped faces (counter-clockwise seen from above) or the flat slab. Their plan
    /// projections tile `eaveOutline` exactly.
    public var faces: [RoofFace] = []
    /// Vertical gable-end triangles on the eave outline (the plane of the rake), wound so their
    /// normal points outward.
    public var gableEnds: [RoofFace] = []
    /// The gable ends moved in by the overhang to the wall line and clipped at z >= 0, ready to
    /// use as the gable wall above the wall top (outward winding).
    public var gableWalls: [RoofFace] = []
    /// For each entry of `gableEnds`, the index of its edge in `eaveOutline`.
    public var gableOutlineEdges: [Int] = []
    /// The outline grown by the overhang (counter-clockwise).
    public var eaveOutline: [Vec2] = []
    /// Height of the eave outline relative to the wall top (-overhang * pitch for sloped roofs).
    public var eaveZ: Double = 0
    /// True when the skeleton failed and a flat slab was returned instead.
    public var usedFallback = false

    /// Edges of `eaveOutline` that run level along the bottom of a roof slope: the only ones that
    /// get fascia and gutters (never a gable end's sloped rake).
    public var gutterEdges: [Int] {
        let g = Set(gableOutlineEdges)
        return eaveOutline.indices.filter { !g.contains($0) }
    }

    /// Each gable end's top outline (the rake) on the eave outline, from one eave corner over the
    /// peak to the other, in outline order. Rake boards follow these.
    public var rakes: [[Vec3]] {
        zip(gableEnds, gableOutlineEdges).compactMap { face, k in
            guard eaveOutline.count >= 3, k >= 0, k < eaveOutline.count else { return nil }
            let p = eaveOutline[k], q = eaveOutline[(k + 1) % eaveOutline.count]
            let l = hypot(q.x - p.x, q.y - p.y)
            guard l > 0 else { return nil }
            let ux = (q.x - p.x) / l, uy = (q.y - p.y) / l
            let sorted = face.points.sorted { ($0.x - p.x) * ux + ($0.y - p.y) * uy < ($1.x - p.x) * ux + ($1.y - p.y) * uy }
            guard let minZ = sorted.map(\.z).min() else { return nil }
            let line = sorted.enumerated().filter { i, v in i == 0 || i == sorted.count - 1 || v.z > minZ + 1e-6 }.map(\.element)
            return line.count >= 2 ? line : nil
        }
    }
}

public enum RoofGeometry {
    /// All roof faces, including vertical gable ends (flagged with `isGableEnd`).
    public static func faces(outline: [Vec2], style: RoofStyle, pitch: Double, overhang: Double,
                             gableEdges: [Int], hipEdges: [Int], shedEdge: Int) -> [RoofFace] {
        let r = build(outline: outline, style: style, pitch: pitch, overhang: overhang,
                      gableEdges: gableEdges, hipEdges: hipEdges, shedEdge: shedEdge)
        return r.faces + r.gableEnds
    }

    /// Roof for a house footprint path with arc bulges. Edge indices in `roof` and in the
    /// returned faces refer to the path's segments, like the web app.
    public static func build(path: [PathPoint], roof: Roof) -> RoofResult {
        var pts: [Vec2] = []
        var src: [Int] = []
        let n = path.count
        for i in 0..<n {
            let p0 = path[i], p1 = path[(i + 1) % n]
            if let arc = PathMath.arcInfo(p0.vec, p1.vec, p0.b) {
                let steps = max(2, Int(ceil(abs(arc.sweep) / (.pi / 24))))
                for k in 0..<steps {
                    let a = arc.a0 + arc.sweep * Double(k) / Double(steps)
                    pts.append(k == 0 ? p0.vec : Vec2(arc.center.x + arc.r * cos(a), arc.center.y + arc.r * sin(a)))
                    src.append(i)
                }
            } else {
                pts.append(p0.vec)
                src.append(i)
            }
        }
        return build(outline: pts, edgeSource: src, style: roof.style, pitch: roof.pitch, overhang: roof.overhang,
                     gableEdges: roof.gableEdges, hipEdges: roof.hipEdges, shedEdge: roof.shedEdge)
    }

    /// Full roof result. `edgeSource[i]` (optional) maps outline edge i to the index used by
    /// `gableEdges`, `hipEdges`, `shedEdge` and `RoofFace.edge` (for outlines tessellated from arcs).
    public static func build(outline: [Vec2], edgeSource: [Int]? = nil, style: RoofStyle, pitch: Double, overhang: Double,
                             gableEdges: [Int], hipEdges: [Int], shedEdge: Int) -> RoofResult {
        var result = RoofResult()
        guard style != .none, let ring = cleanRing(outline, edgeSource: edgeSource) else { return result }
        let poly = ring.points
        let ov = max(0, overhang)

        // Grow by the overhang (miter joins, limit 4, like offsetShape in the web app).
        var grown = poly
        if ov > 1e-6, let g = Offset.polygon(poly, by: ov, join: .miter, miterLimit: 4).filter({ Polygon.signedArea($0) > 0 })
            .max(by: { Polygon.area($0) < Polygon.area($1) }) {
            // Drop points left on straight runs (where a notch closed), using the same angle
            // tolerance as the skeleton, so no gable edge sits next to a collinear sloped edge.
            grown = cleanRing(g, edgeSource: nil)?.points ?? g
        }
        result.eaveOutline = grown
        // Map each grown edge to a source edge: nearest wall edge midpoint pushed out by the overhang.
        let gSrc: [[Int]] = grown.indices.map { k in
            let p = grown[k], q = grown[(k + 1) % grown.count]
            let m = Vec2((p.x + q.x) / 2, (p.y + q.y) / 2)
            let gu = unit(p, q)
            var best = 0
            var bd = Double.infinity
            for i in poly.indices {
                let a = poly[i], b = poly[(i + 1) % poly.count]
                let wu = unit(a, b)
                let mx = (a.x + b.x) / 2 + wu.y * ov, my = (a.y + b.y) / 2 - wu.x * ov
                var d = hypot(m.x - mx, m.y - my)
                if gu.x * wu.x + gu.y * wu.y < 0.5 { d += 1e6 }
                if d < bd { bd = d; best = i }
            }
            return ring.sources[best]
        }

        switch style {
        case .none:
            return result
        case .flat:
            result.faces = [RoofFace(points: grown.map { Vec3(x: $0.x, y: $0.y, z: 0) }, edge: -1)]
            return result
        case .shed:
            // Plane rising inward from the shed edge's wall line.
            let k = ring.sources.firstIndex(where: { $0.contains(shedEdge) }) ?? 0
            let a = poly[k], b = poly[(k + 1) % poly.count]
            let du = unit(a, b)
            let nIn = Vec2(-du.y, du.x)
            result.eaveZ = -ov * pitch
            result.faces = [RoofFace(points: grown.map { Vec3(x: $0.x, y: $0.y, z: ((($0.x - a.x) * nIn.x + ($0.y - a.y) * nIn.y)) * pitch) },
                                     edge: ring.sources[k].first ?? -1)]
            return result
        case .hip, .gable:
            break
        }

        let z0 = -ov * pitch
        result.eaveZ = z0
        guard let hip = StraightSkeleton.compute(grown) else {
            result.usedFallback = true
            result.faces = [RoofFace(points: grown.map { Vec3(x: $0.x, y: $0.y, z: 0) }, edge: -1)]
            return result
        }
        let m = grown.count
        let tri = Set((0..<m).filter { k in
            let f = hip.faces[k]
            return f.count == 3 && f.filter { hip.times[$0] > 1e-9 }.count == 1
        })
        let hipSet = Set((0..<m).filter { k in gSrc[k].contains { hipEdges.contains($0) } })
        var gables = Set((0..<m).filter { k in tri.contains(k) && gSrc[k].contains { gableEdges.contains($0) } })
        if style == .gable {
            // Every triangular hip face becomes a gable unless forced to stay a hip. Skip edges next
            // to an existing gable so a square still gets a ridge (web: all triangles at once).
            for k in tri.sorted() where !hipSet.contains(k) && !gables.contains(k) {
                if gables.contains((k + 1) % m) || gables.contains((k + m - 1) % m) { continue }
                gables.insert(k)
            }
        }
        var skel = hip
        if !gables.isEmpty, let g = StraightSkeleton.compute(grown, weights: (0..<m).map { gables.contains($0) ? 0 : 1 }) {
            skel = g
        } else {
            gables = []
        }

        for k in 0..<m {
            var pts: [Vec3] = []
            for i in skel.faces[k] {
                let v = Vec3(x: skel.nodes[i].x, y: skel.nodes[i].y, z: z0 + skel.times[i] * pitch)
                if let l = pts.last, abs(l.x - v.x) + abs(l.y - v.y) + abs(l.z - v.z) < 1e-7 { continue }
                pts.append(v)
            }
            while pts.count > 1, let f = pts.first, let l = pts.last, abs(l.x - f.x) + abs(l.y - f.y) + abs(l.z - f.z) < 1e-7 { pts.removeLast() }
            guard pts.count >= 3 else { continue }
            let edge = gSrc[k].first ?? -1
            if gables.contains(k) {
                result.gableEnds.append(RoofFace(points: pts, edge: edge, isGableEnd: true))
                result.gableOutlineEdges.append(k)
                // Gable wall: move in to the wall line and keep the part above the wall top.
                let du = unit(grown[k], grown[(k + 1) % m])
                let moved = pts.map { Vec3(x: $0.x - du.y * ov, y: $0.y + du.x * ov, z: $0.z) }
                let wall = clipAboveZero(moved)
                if wall.count >= 3 { result.gableWalls.append(RoofFace(points: wall, edge: edge, isGableEnd: true)) }
            } else if Polygon.signedArea(pts.map { Vec2($0.x, $0.y) }) > 1e-10 {
                result.faces.append(RoofFace(points: pts, edge: edge))
            }
        }
        return result
    }

    // MARK: - Helpers

    struct CleanRing { var points: [Vec2]; var sources: [[Int]] }

    /// Removes zero-length and collinear edges and makes the ring counter-clockwise, keeping the
    /// source edge indices that each remaining edge covers.
    static func cleanRing(_ outline: [Vec2], edgeSource: [Int]?) -> CleanRing? {
        let n = outline.count
        guard n >= 3, let box = Rect2(outline) else { return nil }
        let eps = max(box.width, box.height, 1e-9) * 1e-7
        var pts: [Vec2] = []
        var src: [[Int]] = []
        for i in 0..<n {
            let a = outline[i], b = outline[(i + 1) % n]
            if hypot(b.x - a.x, b.y - a.y) <= eps { continue }
            pts.append(a)
            src.append([edgeSource?[i] ?? i])
        }
        // Merge collinear edges (vertex k sits on a straight line between edges k-1 and k), remove
        // spikes (hairline slits left where a notch almost closed) and edges that became tiny.
        var changed = true
        while changed, pts.count >= 3 {
            changed = false
            for k in pts.indices {
                let c = pts.count
                let a = pts[(k + c - 1) % c], b = pts[k], d = pts[(k + 1) % c]
                let prev = (k + c - 1) % c
                if hypot(d.x - b.x, d.y - b.y) <= eps {
                    // Edge k is tiny: remove its start vertex and give its sources to edge k-1.
                    src[prev] += src[k]
                    pts.remove(at: k)
                    src.remove(at: k)
                    changed = true
                    break
                }
                let u0 = unit(a, b), u1 = unit(b, d)
                // 1e-6 matches the skeleton's parallel-edge tolerance.
                if abs(u0.x * u1.y - u0.y * u1.x) < 1e-6 {
                    src[prev] += src[k]
                    pts.remove(at: k)
                    src.remove(at: k)
                    changed = true
                    break
                }
            }
        }
        guard pts.count >= 3 else { return nil }
        let area = Polygon.signedArea(pts)
        guard abs(area) > eps * eps else { return nil }
        if area < 0 {
            let c = pts.count
            let rp = Array(pts.reversed())
            // New edge j runs from old vertex c-1-j to old vertex c-2-j, which is old edge c-2-j.
            let rs = (0..<c).map { j in src[((c - 2 - j) % c + c) % c] }
            return CleanRing(points: rp, sources: rs)
        }
        return CleanRing(points: pts, sources: src)
    }

    static func unit(_ a: Vec2, _ b: Vec2) -> Vec2 {
        let l = hypot(b.x - a.x, b.y - a.y)
        return l > 0 ? Vec2((b.x - a.x) / l, (b.y - a.y) / l) : Vec2(1, 0)
    }

    /// Keeps the part of a planar polygon with z >= 0.
    static func clipAboveZero(_ p: [Vec3]) -> [Vec3] {
        var out: [Vec3] = []
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            let ina = a.z >= -1e-12, inb = b.z >= -1e-12
            if ina { out.append(a) }
            if ina != inb {
                let t = a.z / (a.z - b.z)
                out.append(Vec3(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: 0))
            }
        }
        var q: [Vec3] = []
        for v in out where q.last.map({ abs($0.x - v.x) + abs($0.y - v.y) + abs($0.z - v.z) > 1e-9 }) ?? true { q.append(v) }
        if q.count > 1, let f = q.first, let l = q.last, abs(f.x - l.x) + abs(f.y - l.y) + abs(f.z - l.z) <= 1e-9 { q.removeLast() }
        return q
    }
}
