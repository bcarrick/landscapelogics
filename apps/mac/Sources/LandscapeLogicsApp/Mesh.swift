// Mesh construction for RealityKit: extruded outlines (prisms) and roofs.

import LandscapeLogicsCore
import RealityKit
import simd

struct MeshData {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    /// Texture coordinates in meters (materials scale them by their tile size). Optional.
    var uvs: [SIMD2<Float>] = []
    var indices: [UInt32] = []

    /// World-space planar UVs for any vertices added without them (top-down for flat faces,
    /// along the face for steep ones).
    mutating func fillUVs() {
        guard uvs.count < positions.count else { return }
        for i in uvs.count..<positions.count {
            let p = positions[i], n = normals[i]
            if abs(n.y) > 0.7 { uvs.append(SIMD2(p.x, -p.z)) }
            else if abs(n.x) > abs(n.z) { uvs.append(SIMD2(-p.z * (n.x > 0 ? 1 : -1), p.y)) }
            else { uvs.append(SIMD2(p.x * (n.z > 0 ? 1 : -1), p.y)) }
        }
    }

    /// Adds a convex planar polygon as a triangle fan, flat-shaded with the given normal.
    mutating func addFan(_ pts: [SIMD3<Float>], normal: SIMD3<Float>) {
        guard pts.count >= 3 else { return }
        let base = UInt32(positions.count)
        positions += pts
        normals += Array(repeating: normal, count: pts.count)
        for i in 1..<(pts.count - 1) { indices += [base, base + UInt32(i), base + UInt32(i + 1)] }
    }

    /// Adds a planar face, orienting it so its normal points up (or outward from `center` for
    /// vertical faces). With `doubleSided`, the back face is added too.
    mutating func addFace(_ pts: [SIMD3<Float>], center: SIMD3<Float>, doubleSided: Bool = false) {
        guard pts.count >= 3 else { return }
        var n = simd_normalize(simd_cross(pts[1] - pts[0], pts[2] - pts[0]))
        guard n.x.isFinite else { return }
        let faceCenter = pts.reduce(SIMD3<Float>(0, 0, 0), +) / Float(pts.count)
        let flip = abs(n.y) > 1e-3 ? n.y < 0 : simd_dot(n, faceCenter - center) < 0
        var face = pts
        if flip { face.reverse(); n = -n }
        addFan(face, normal: n)
        if doubleSided { addFan(face.reversed(), normal: -n) }
    }

    func resource() -> MeshResource? {
        guard !indices.isEmpty else { return nil }
        var m = self
        m.fillUVs()
        var d = MeshDescriptor()
        d.positions = MeshBuffers.Positions(m.positions)
        d.normals = MeshBuffers.Normals(m.normals)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(m.uvs)
        d.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [d])
    }
}

enum Mesh {
    private static var boxCache: [SIMD3<Float>: MeshResource] = [:]

    /// A centered box with texture coordinates in meters (so tiled materials keep real-world size).
    @MainActor
    static func box(_ size: SIMD3<Float>) -> MeshResource {
        if let m = boxCache[size] { return m }
        var d = MeshData()
        d.addBox(center: .zero, size: size)
        let m = d.resource() ?? .generateBox(size: size)
        boxCache[size] = m
        return m
    }

    static func p3(_ v: Vec2, _ y: Double) -> SIMD3<Float> { SIMD3(Float(v.x), Float(y), Float(-v.y)) }

    static func ccw(_ pts: [Vec2]) -> [Vec2] { Polygon.signedArea(pts) < 0 ? pts.reversed() : pts }

    /// Extrudes a closed outline between two heights.
    static func prism(_ outline: [Vec2], bottom: Double, top: Double) -> MeshResource? {
        guard outline.count >= 3, top > bottom else { return nil }
        let pts = ccw(outline)
        var m = MeshData()
        let tris = Polygon.triangulate(pts)
        // Top (+y) and bottom (-y).
        var base = UInt32(m.positions.count)
        m.positions += pts.map { p3($0, top) }
        m.normals += Array(repeating: SIMD3(0, 1, 0), count: pts.count)
        m.indices += tris.map { base + UInt32($0) }
        base = UInt32(m.positions.count)
        m.positions += pts.map { p3($0, bottom) }
        m.normals += Array(repeating: SIMD3(0, -1, 0), count: pts.count)
        for i in stride(from: 0, to: tris.count, by: 3) { m.indices += [base + UInt32(tris[i]), base + UInt32(tris[i + 2]), base + UInt32(tris[i + 1])] }
        // Sides, outward normals (to the right of travel on a counter-clockwise outline).
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 1e-9 else { continue }
            let n = SIMD3<Float>(Float((b.y - a.y) / len), 0, Float((b.x - a.x) / len))
            m.addFan([p3(a, bottom), p3(b, bottom), p3(b, top), p3(a, top)], normal: n)
        }
        return m.resource()
    }

    typealias HeightFn = (Double, Double) -> Double

    private static func clipHalfPlane(_ poly: [Vec2], _ dist: (Vec2) -> Double) -> [Vec2] {
        guard poly.count >= 3 else { return [] }
        var out: [Vec2] = []
        out.reserveCapacity(poly.count + 1)
        func push(_ p: Vec2) {
            if let last = out.last, abs(last.x - p.x) <= 1e-9, abs(last.y - p.y) <= 1e-9 { return }
            out.append(p)
        }
        var prev = poly[poly.count - 1]
        var dPrev = dist(prev)
        for cur in poly {
            let dCur = dist(cur)
            let prevIn = dPrev >= 0
            let curIn = dCur >= 0
            if prevIn != curIn {
                let denom = dPrev - dCur
                let t = abs(denom) > 1e-15 ? max(0, min(1, dPrev / denom)) : 0.5
                push(Vec2(prev.x + (cur.x - prev.x) * t, prev.y + (cur.y - prev.y) * t))
            }
            if curIn { push(cur) }
            prev = cur
            dPrev = dCur
        }
        if out.count > 1, let first = out.first, let last = out.last,
           abs(first.x - last.x) <= 1e-9, abs(first.y - last.y) <= 1e-9 {
            out.removeLast()
        }
        return out.count >= 3 ? out : []
    }

    /// Clips 2D triangles against every terrain cell and cell diagonal so each output triangle lies
    /// inside a single planar terrain triangle.
    private static func clipTrianglesToGrid(_ tris: [(Vec2, Vec2, Vec2)], grid g: TerrainGrid) -> [(Vec2, Vec2, Vec2)] {
        guard g.nx >= 2, g.ny >= 2, g.step > 0 else { return tris }
        let xMaxGrid = g.x0 + Double(g.nx - 1) * g.step
        let yMaxGrid = g.y0 + Double(g.ny - 1) * g.step
        var out: [(Vec2, Vec2, Vec2)] = []
        out.reserveCapacity(tris.count * 4)

        func emitConvex(_ poly: [Vec2]) {
            guard poly.count >= 3 else { return }
            let area = Polygon.signedArea(poly)
            guard abs(area) > 1e-10 else { return }
            let ring = area < 0 ? Array(poly.reversed()) : poly
            let p0 = ring[0]
            for k in 1..<(ring.count - 1) {
                let p1 = ring[k], p2 = ring[k + 1]
                let cr = (p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x)
                if cr > 1e-10 { out.append((p0, p1, p2)) }
                else if cr < -1e-10 { out.append((p0, p2, p1)) }
            }
        }

        for t in tris {
            let tx0 = min(t.0.x, min(t.1.x, t.2.x)), tx1 = max(t.0.x, max(t.1.x, t.2.x))
            let ty0 = min(t.0.y, min(t.1.y, t.2.y)), ty1 = max(t.0.y, max(t.1.y, t.2.y))
            guard tx1 - tx0 > 1e-9, ty1 - ty0 > 1e-9 else { continue }
            let base = [t.0, t.1, t.2]
            let cStart = tx0 < g.x0 ? -1 : min(g.nx - 1, Int(floor((tx0 - g.x0) / g.step)))
            let cEnd = tx1 > xMaxGrid ? g.nx - 1 : max(-1, Int(ceil((tx1 - g.x0) / g.step)) - 1)
            guard cStart <= cEnd else { continue }
            for i in cStart...cEnd {
                var col = base
                if i >= 0 { col = clipHalfPlane(col) { $0.x - (g.x0 + Double(i) * g.step) } }
                if col.count < 3 { continue }
                if i <= g.nx - 2 { col = clipHalfPlane(col) { g.x0 + Double(i + 1) * g.step - $0.x } }
                if col.count < 3 { continue }
                var cy0 = Double.infinity, cy1 = -Double.infinity
                for p in col { cy0 = min(cy0, p.y); cy1 = max(cy1, p.y) }
                let rStart = cy0 < g.y0 ? -1 : min(g.ny - 1, Int(floor((cy0 - g.y0) / g.step)))
                let rEnd = cy1 > yMaxGrid ? g.ny - 1 : max(-1, Int(ceil((cy1 - g.y0) / g.step)) - 1)
                guard rStart <= rEnd else { continue }
                for j in rStart...rEnd {
                    var cell = col
                    if j >= 0 { cell = clipHalfPlane(cell) { $0.y - (g.y0 + Double(j) * g.step) } }
                    if cell.count < 3 { continue }
                    if j <= g.ny - 2 { cell = clipHalfPlane(cell) { g.y0 + Double(j + 1) * g.step - $0.y } }
                    if cell.count < 3 { continue }
                    if i >= 0, i <= g.nx - 2, j >= 0, j <= g.ny - 2 {
                        let xLo = g.x0 + Double(i) * g.step, yLo = g.y0 + Double(j) * g.step
                        emitConvex(clipHalfPlane(cell) { ($0.x - xLo) - ($0.y - yLo) })
                        emitConvex(clipHalfPlane(cell) { ($0.y - yLo) - ($0.x - xLo) })
                    } else {
                        emitConvex(cell)
                    }
                }
            }
        }
        return out.isEmpty ? tris : out
    }

    private static func splitSegmentOnGrid(_ a: Vec2, _ b: Vec2, grid g: TerrainGrid) -> [Vec2] {
        guard g.nx >= 2, g.ny >= 2, g.step > 0 else { return [a, b] }
        let u0 = (a.x - g.x0) / g.step, u1 = (b.x - g.x0) / g.step
        let v0 = (a.y - g.y0) / g.step, v1 = (b.y - g.y0) / g.step
        var ts: [Double] = [0, 1]
        let du = u1 - u0
        if abs(du) > 1e-9 {
            let lo = max(0, Int(floor(min(u0, u1))) + 1), hi = min(g.nx - 1, Int(ceil(max(u0, u1))) - 1)
            if lo <= hi {
                for i in lo...hi {
                    let t = (Double(i) - u0) / du
                    if t > 1e-7, t < 1 - 1e-7 { ts.append(t) }
                }
            }
        }
        let dv = v1 - v0
        if abs(dv) > 1e-9 {
            let lo = max(0, Int(floor(min(v0, v1))) + 1), hi = min(g.ny - 1, Int(ceil(max(v0, v1))) - 1)
            if lo <= hi {
                for j in lo...hi {
                    let t = (Double(j) - v0) / dv
                    if t > 1e-7, t < 1 - 1e-7 { ts.append(t) }
                }
            }
        }
        let d0 = u0 - v0, d1 = u1 - v1, dd = d1 - d0
        if abs(dd) > 1e-9 {
            let lo = Int(floor(min(d0, d1))) + 1, hi = Int(ceil(max(d0, d1))) - 1
            if lo <= hi {
                for k in lo...hi {
                    let t = (Double(k) - d0) / dd
                    if t > 1e-7, t < 1 - 1e-7 {
                        let u = u0 + du * t, v = v0 + dv * t
                        if u >= -1e-6, u <= Double(g.nx - 1) + 1e-6, v >= -1e-6, v <= Double(g.ny - 1) + 1e-6 { ts.append(t) }
                    }
                }
            }
        }
        ts.sort()
        var out: [Vec2] = []
        var lastT = -1.0
        for t in ts where t - lastT > 1e-6 {
            lastT = t
            out.append(Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
        }
        if lastT < 1 - 1e-6 { out.append(b) }
        else if !out.isEmpty { out[out.count - 1] = b }
        return out
    }

    /// Adds a slab to `m`: a top surface over shapes with holes (clipped to `terrain` triangles
    /// when following ground, and optionally subdivided to `maxEdge`), side walls around every ring
    /// down to `bottom`, and optionally a bottom face.
    static func addSlab(_ m: inout MeshData, _ shapes: [Shape2D], top: HeightFn, bottom: HeightFn?, maxEdge: Double = 0, bottomFace: Bool = false, terrain: TerrainField? = nil) {
        for shape in shapes where shape.outer.count >= 3 {
            let (pts, idx) = Polygon.triangulate(shape)
            var tris: [(Vec2, Vec2, Vec2)] = stride(from: 0, to: idx.count, by: 3).map { (pts[idx[$0]], pts[idx[$0 + 1]], pts[idx[$0 + 2]]) }
            var useTerrain: TerrainField? = nil
            if let terrain, let box = Rect2(shape.outer),
               !terrain.isFlatInBounds(minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: box.maxY) {
                useTerrain = terrain
                tris = clipTrianglesToGrid(tris, grid: terrain.grid)
            }
            if maxEdge > 0 {
                var out: [(Vec2, Vec2, Vec2)] = []
                var guardCount = 0
                while let t = tris.popLast() {
                    guardCount += 1
                    let e = [hypot(t.1.x - t.0.x, t.1.y - t.0.y), hypot(t.2.x - t.1.x, t.2.y - t.1.y), hypot(t.0.x - t.2.x, t.0.y - t.2.y)]
                    let mx = e.max()!
                    if mx <= maxEdge || guardCount > 80_000 { out.append(t); continue }
                    func mid(_ a: Vec2, _ b: Vec2) -> Vec2 { Vec2((a.x + b.x) / 2, (a.y + b.y) / 2) }
                    if mx == e[0] { let c = mid(t.0, t.1); tris += [(t.0, c, t.2), (c, t.1, t.2)] }
                    else if mx == e[1] { let c = mid(t.1, t.2); tris += [(t.0, t.1, c), (t.0, c, t.2)] }
                    else { let c = mid(t.2, t.0); tris += [(t.0, t.1, c), (c, t.1, t.2)] }
                }
                tris = out
            }
            for t in tris {
                let a = p3(t.0, top(t.0.x, t.0.y)), b = p3(t.1, top(t.1.x, t.1.y)), c = p3(t.2, top(t.2.x, t.2.y))
                var n = simd_normalize(simd_cross(b - a, c - a))
                if !n.x.isFinite { n = SIMD3(0, 1, 0) }
                m.addFan([a, b, c], normal: n.y < 0 ? -n : n)
                if bottomFace, let bottom {
                    m.addFan([p3(t.0, bottom(t.0.x, t.0.y)), p3(t.2, bottom(t.2.x, t.2.y)), p3(t.1, bottom(t.1.x, t.1.y))], normal: [0, -1, 0])
                }
            }
            guard let bottom else { continue }
            // Outer ring is counter-clockwise and holes clockwise, so "right of travel" faces out of
            // the material in both cases.
            for ring in [shape.outer] + shape.holes {
                for i in ring.indices {
                    let a = ring[i], b = ring[(i + 1) % ring.count]
                    let len = hypot(b.x - a.x, b.y - a.y)
                    guard len > 1e-9 else { continue }
                    let n = SIMD3<Float>(Float((b.y - a.y) / len), 0, Float((b.x - a.x) / len))
                    if let useTerrain {
                        let segPts = splitSegmentOnGrid(a, b, grid: useTerrain.grid)
                        for s in 0..<(segPts.count - 1) {
                            let p = segPts[s], q = segPts[s + 1]
                            m.addFan([p3(p, bottom(p.x, p.y)), p3(q, bottom(q.x, q.y)), p3(q, top(q.x, q.y)), p3(p, top(p.x, p.y))], normal: n)
                        }
                    } else {
                        let k = maxEdge > 0 ? max(1, Int(ceil(len / maxEdge))) : 1
                        for s in 0..<k {
                            let p = Vec2(a.x + (b.x - a.x) * Double(s) / Double(k), a.y + (b.y - a.y) * Double(s) / Double(k))
                            let q = Vec2(a.x + (b.x - a.x) * Double(s + 1) / Double(k), a.y + (b.y - a.y) * Double(s + 1) / Double(k))
                            m.addFan([p3(p, bottom(p.x, p.y)), p3(q, bottom(q.x, q.y)), p3(q, top(q.x, q.y)), p3(p, top(p.x, p.y))], normal: n)
                        }
                    }
                }
            }
        }
    }

    static func slab(_ shapes: [Shape2D], top: HeightFn, bottom: HeightFn?, maxEdge: Double = 0, bottomFace: Bool = false, terrain: TerrainField? = nil) -> MeshResource? {
        var m = MeshData()
        addSlab(&m, shapes, top: top, bottom: bottom, maxEdge: maxEdge, bottomFace: bottomFace, terrain: terrain)
        return m.resource()
    }

    /// A shape from an outline and holes (orientations fixed up).
    static func shape(_ outer: [Vec2], holes: [[Vec2]] = []) -> Shape2D {
        Shape2D(outer: ccw(outer), holes: holes.map { Polygon.signedArea($0) > 0 ? Array($0.reversed()) : $0 })
    }

    /// outer minus an inward offset: a band of width d inside the outline (coping, planter walls).
    static func band(_ outer: [Vec2], inner d: Double, outer o: Double = 0) -> [Shape2D] {
        let out = o > 0 ? (Offset.polygon(ccw(outer), by: o).max { Polygon.area($0) < Polygon.area($1) } ?? ccw(outer)) : ccw(outer)
        let inner = Offset.polygon(ccw(outer), by: -d)
        return Polygon.group([out] + inner.map { Array($0.reversed()) })
    }

    /// Terrain surface mesh from the heightfield grid.
    static func terrain(_ field: TerrainField, cutouts: WaterCutouts, variedUV: Bool) -> MeshResource? {
        let g = field.grid
        guard g.nx > 1, g.ny > 1 else { return nil }
        var m = MeshData()
        m.positions.reserveCapacity(g.nx * g.ny)
        for j in 0..<g.ny {
            for i in 0..<g.nx {
                let x = field.xAt(i), y = field.yAt(j)
                let h = Double(field.h[field.idx(i, j)])
                m.positions.append(SIMD3(Float(x), Float(h), Float(-y)))
                let hl = Double(field.h[field.idx(max(0, i - 1), j)]), hr = Double(field.h[field.idx(min(g.nx - 1, i + 1), j)])
                let hd = Double(field.h[field.idx(i, max(0, j - 1))]), hu = Double(field.h[field.idx(i, min(g.ny - 1, j + 1))])
                // Plan +y is 3D -z.
                let n = simd_normalize(SIMD3<Float>(Float(-(hr - hl) / (2 * g.step)), 1, Float((hu - hd) / (2 * g.step))))
                m.normals.append(n)
                if variedUV {
                    let u = x + 1.17 * sin(0.24 * y + 0.19 * x) + 0.64 * sin(0.47 * y - 0.08 * x)
                    let v = y + 1.29 * sin(0.21 * x - 0.16 * y) + 0.55 * sin(0.31 * x + 0.27 * y)
                    m.uvs.append(SIMD2(Float(u), Float(v)))
                } else {
                    m.uvs.append(SIMD2(Float(x), Float(y)))
                }
            }
        }
        for j in 0..<(g.ny - 1) {
            for i in 0..<(g.nx - 1) {
                let a = UInt32(field.idx(i, j)), b = UInt32(field.idx(i + 1, j)), c = UInt32(field.idx(i + 1, j + 1)), d = UInt32(field.idx(i, j + 1))
                // Counter-clockwise seen from above (+y up, plan y = -z).
                let bounds = Rect2(minX: field.xAt(i), minY: field.yAt(j), maxX: field.xAt(i + 1), maxY: field.yAt(j + 1))
                let cuts = cutouts.rings(over: bounds)
                if cuts.isEmpty { m.indices += [a, b, c, a, c, d] }
                else {
                    cutouts.appendTriangle(a, b, c, cuts: cuts, to: &m)
                    cutouts.appendTriangle(a, c, d, cuts: cuts, to: &m)
                }
            }
        }
        return m.resource()
    }

}
