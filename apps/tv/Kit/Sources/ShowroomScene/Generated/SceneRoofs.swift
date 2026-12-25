// Copied from apps/mac/Sources/GroundworkApp/SceneRoofs.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// House roofs from the straight-skeleton roof geometry (GroundworkCore/Geometry/RoofGeometry).

import GroundworkCore
import simd

extension SceneBuilder {
    func addRoof(_ h: HouseObj, top: Double, to e: Entity) {
        guard h.roof.style != .none else { return }
        let res = RoofGeometry.build(path: h.points, roof: h.roof)
        func p3(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(top + v.z), Float(-v.y)) }
        func n3(_ n: Vec3) -> SIMD3<Float> { simd_normalize(SIMD3(Float(n.x), Float(n.z), Float(-n.y))) }
        func mesh(_ faces: [RoofFace], doubleSided: Bool) -> MeshResource? {
            var m = MeshData()
            for f in faces where f.points.count >= 3 {
                let n = n3(f.normal)
                guard n.x.isFinite else { continue }
                let tri = f.triangles()
                for i in stride(from: 0, to: tri.count, by: 3) {
                    let a = p3(f.points[tri[i]]), b = p3(f.points[tri[i + 1]]), c = p3(f.points[tri[i + 2]])
                    m.addFan([a, b, c], normal: n)
                    if doubleSided { m.addFan([a, c, b], normal: -n) }
                }
            }
            return m.resource()
        }
        if h.roof.style == .flat || res.usedFallback {
            let slab = Mesh.prism(res.eaveOutline.isEmpty ? PathMath.tessellate(h.points, closed: true) : res.eaveOutline, bottom: top, top: top + 0.18)
            if let slab { e.addChild(model(slab, material(h.roofMat, snow: site.project.env.season == "winter" ? site.project.env.snowCover ?? 0 : 0))) }
            return
        }
        // Sloped faces, seen from below too (overhang soffits).
        if let m = mesh(res.faces, doubleSided: true) { e.addChild(model(m, material(h.roofMat, snow: site.project.env.season == "winter" ? site.project.env.snowCover ?? 0 : 0))) }
        // Gable walls above the wall top use the siding.
        if !h.roofOnly, let m = mesh(res.gableWalls, doubleSided: false) { e.addChild(model(m, material(h.wall))) }
        // Fascia band + subtle half-round gutter channel along the level eaves only. Gable ends get
        // a sloped rake board instead, never a gutter.
        if h.roof.fascia > 0, res.eaveOutline.count >= 3 {
            var m = MeshData()
            var gutter = MeshData()
            let ring = res.eaveOutline // counter-clockwise; gutterEdges index into it
            let y1 = top + res.eaveZ, y0 = y1 - h.roof.fascia * 0.68
            for i in res.gutterEdges {
                let a = ring[i], b = ring[(i + 1) % ring.count]
                let len = hypot(b.x - a.x, b.y - a.y)
                guard len > 1e-6 else { continue }
                let dx = (b.x - a.x) / len, dy = (b.y - a.y) / len
                let out = Vec2(dy, -dx)
                let n = SIMD3<Float>(Float(out.x), 0, Float(-out.y))
                m.addFan([Mesh.p3(a, y0), Mesh.p3(b, y0), Mesh.p3(b, y1), Mesh.p3(a, y1)], normal: n)
                m.addFan([Mesh.p3(a, y1), Mesh.p3(b, y1), Mesh.p3(b, y0), Mesh.p3(a, y0)], normal: -n)
                // Protruding K-style gutter lip right along the eave edge.
                let aOut = Vec2(a.x + out.x * 0.075, a.y + out.y * 0.075)
                let bOut = Vec2(b.x + out.x * 0.075, b.y + out.y * 0.075)
                let gy1 = y1 - 0.015, gy0 = gy1 - 0.085
                gutter.addFan([Mesh.p3(aOut, gy0), Mesh.p3(bOut, gy0), Mesh.p3(bOut, gy1), Mesh.p3(aOut, gy1)], normal: n)
                gutter.addFan([Mesh.p3(a, gy0), Mesh.p3(b, gy0), Mesh.p3(bOut, gy0), Mesh.p3(aOut, gy0)], normal: [0, -1, 0])
            }
            // Rake boards along each gable's sloped edges, top flush with the roof edge.
            for rake in res.rakes {
                for i in 0..<(rake.count - 1) {
                    let a = rake[i], b = rake[i + 1]
                    let len = hypot(b.x - a.x, b.y - a.y)
                    guard len > 1e-6 else { continue }
                    let out = Vec2((b.y - a.y) / len, -(b.x - a.x) / len)
                    let n = SIMD3<Float>(Float(out.x), 0, Float(-out.y))
                    let pa = Vec2(a.x, a.y), pb = Vec2(b.x, b.y)
                    let ta = top + a.z + 0.01, tb = top + b.z + 0.01
                    let ba = top + a.z - h.roof.fascia * 0.68, bb = top + b.z - h.roof.fascia * 0.68
                    m.addFan([Mesh.p3(pa, ba), Mesh.p3(pb, bb), Mesh.p3(pb, tb), Mesh.p3(pa, ta)], normal: n)
                    m.addFan([Mesh.p3(pa, ta), Mesh.p3(pb, tb), Mesh.p3(pb, bb), Mesh.p3(pa, ba)], normal: -n)
                }
            }
            if let r = m.resource() { e.addChild(model(r, material(h.trim))) }
            if let gr = gutter.resource() {
                var gMat = material(h.trim)
                gMat.roughness = 0.38
                gMat.metallic = 0.25
                e.addChild(model(gr, gMat))
            }
        }
        // Raised ridge / hip cap strips along upper roof seams for crisp architectural silhouettes.
        var ridgeEdges: [(Vec3, Vec3)] = []
        for f in res.faces where f.points.count >= 3 {
            for i in f.points.indices {
                let a = f.points[i], b = f.points[(i + 1) % f.points.count]
                if a.z > res.eaveZ + 0.15 && b.z > res.eaveZ + 0.15 && hypot(b.x - a.x, b.y - a.y) > 0.25 {
                    ridgeEdges.append((a, b))
                }
            }
        }
        if !ridgeEdges.isEmpty {
            var cap = MeshData()
            let halfW: Float = 0.095, lift: Float = 0.045
            for (a0, b0) in ridgeEdges {
                let a = p3(a0), b = p3(b0)
                let seg = b - a
                let horiz = SIMD3<Float>(seg.x, 0, seg.z)
                let hLen = simd_length(horiz)
                guard hLen > 0.05 else { continue }
                let side = simd_normalize(SIMD3<Float>(-horiz.z, 0, horiz.x)) * halfW
                let up = SIMD3<Float>(0, lift, 0)
                let aL = a - side, aR = a + side, aT = a + up
                let bL = b - side, bR = b + side, bT = b + up
                let nL = simd_normalize(simd_cross(bT - aT, aL - aT))
                let nR = simd_normalize(simd_cross(aR - aT, bT - aT))
                if nL.x.isFinite { cap.addFan([aL, bL, bT, aT], normal: nL) }
                if nR.x.isFinite { cap.addFan([aT, bT, bR, aR], normal: nR) }
            }
            if let cm = cap.resource() {
                let roofMat = material(h.roofMat, snow: site.project.env.season == "winter" ? site.project.env.snowCover ?? 0 : 0)
                e.addChild(model(cm, roofMat))
            }
        }
    }
}
