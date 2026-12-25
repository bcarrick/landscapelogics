// Copied from apps/mac/Sources/GroundworkApp/Mesh.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Mesh construction for RealityKit: extruded outlines (prisms) and roofs.

import GroundworkCore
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

    /// Adds a slab to `m`: a top surface over shapes with holes (subdivided to `maxEdge` when the
    /// top isn't flat), side walls around every ring down to `bottom`, and optionally a bottom face.
    static func addSlab(_ m: inout MeshData, _ shapes: [Shape2D], top: HeightFn, bottom: HeightFn?, maxEdge: Double = 0, bottomFace: Bool = false) {
        for shape in shapes where shape.outer.count >= 3 {
            let (pts, idx) = Polygon.triangulate(shape)
            var tris: [(Vec2, Vec2, Vec2)] = stride(from: 0, to: idx.count, by: 3).map { (pts[idx[$0]], pts[idx[$0 + 1]], pts[idx[$0 + 2]]) }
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

    static func slab(_ shapes: [Shape2D], top: HeightFn, bottom: HeightFn?, maxEdge: Double = 0, bottomFace: Bool = false) -> MeshResource? {
        var m = MeshData()
        addSlab(&m, shapes, top: top, bottom: bottom, maxEdge: maxEdge, bottomFace: bottomFace)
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
