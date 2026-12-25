// Copied from apps/mac/Sources/GroundworkApp/SceneModeling.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

import UIKit
import GroundworkCore

extension SceneBuilder {
    func projectedDecal(_ obj: CustomObj, decal: SurfaceDecal) -> Entity? {
        guard let image = NSImage(data: decal.image)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let texture = try? TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll)) else { return nil }
        let shape = PreparedShape(points: obj.points, holes: obj.holes)
        let cut = WaterCutouts(site.project).subtract(from: Mesh.shape(shape.outer, holes: shape.holes))
        guard obj.points.count >= 4 else { return nil }
        let corner = obj.points[0].vec, across = obj.points[1].vec, above = obj.points[3].vec
        let u = Vec2(across.x-corner.x, across.y-corner.y), v = Vec2(above.x-corner.x, above.y-corner.y)
        let determinant = u.x*v.y-u.y*v.x
        guard abs(determinant) > 0.00001 else { return nil }
        var mesh = MeshData()
        Mesh.addSlab(&mesh, cut, top: { x, y in self.site.surfaceAt(x, y, excluding: obj.id) + decal.lift }, bottom: nil, maxEdge: 0.18)
        mesh.uvs = mesh.positions.map { vertex in
            let x = Double(vertex.x)-corner.x, y = -Double(vertex.z)-corner.y
            return SIMD2(Float((x*v.y-y*v.x)/determinant), Float((u.x*y-u.y*x)/determinant))
        }
        guard let resource = mesh.resource() else { return nil }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(texture: .init(texture))
        material.roughness = .init(floatLiteral: 0.96)
        material.opacityThreshold = 0.015
        material.blending = .transparent(opacity: .init(scale: Float(max(0, min(1, decal.opacity)))))
        return model(resource, material, shadows: false)
    }

    func modeledSolid(_ c: CustomObj) -> Entity? {
        let shape = PreparedShape(points: c.points, holes: c.holes)
        guard c.height > 0, let bounds = Rect2(shape.outer), bounds.width > 0.01, bounds.height > 0.01 else { return nil }
        let surface = material(c.material)
        let primitive = c.primitive ?? .extrusion
        let height = Float(c.height)
        let center = bounds.center
        if primitive != .extrusion {
            let first = shape.outer[0], next = shape.outer[1]
            let angle = atan2(next.y - first.y, next.x - first.x)
            let cosine = cos(angle), sine = sin(angle)
            let local = shape.outer.map { point in
                Vec2(point.x * cosine + point.y * sine, point.y * cosine - point.x * sine)
            }
            guard let dimensions = Rect2(local) else { return nil }
            let width = Float(dimensions.width), depth = Float(dimensions.height)
            let mesh: MeshResource
            switch primitive {
            case .box: mesh = Mesh.box([width, height, depth])
            case .sphere: mesh = .generateSphere(radius: 0.5)
            case .cylinder: mesh = .generateCylinder(height: 1, radius: 0.5)
            case .cone: mesh = .generateCone(height: 1, radius: 0.5)
            case .extrusion: return nil
            }
            let solid = model(mesh, surface)
            let midpoint = dimensions.center
            solid.position = Mesh.p3(Vec2(midpoint.x * cosine - midpoint.y * sine, midpoint.x * sine + midpoint.y * cosine),
                                     c.elevation + c.height / 2)
            solid.orientation = simd_quatf(angle: Float(angle), axis: [0, 1, 0])
            if primitive != .box { solid.scale = [width, height, depth] }
            return solid
        }

        let taper = max(0.08, min(4, c.taper ?? 1))
        let outline = Mesh.shape(shape.outer, holes: shape.holes)
        if taper == 1 {
            guard let mesh = Mesh.slab([outline], top: { _, _ in c.elevation + c.height },
                                       bottom: { _, _ in c.elevation }, bottomFace: true) else { return nil }
            return model(mesh, surface)
        }
        func narrowed(_ p: Vec2) -> Vec2 {
            Vec2(center.x + (p.x-center.x)*taper, center.y + (p.y-center.y)*taper)
        }
        var mesh = MeshData()
        let upper = Mesh.shape(outline.outer.map(narrowed), holes: outline.holes.map { $0.map(narrowed) })
        Mesh.addSlab(&mesh, [upper], top: { _, _ in c.elevation + c.height }, bottom: nil)
        let (points, triangles) = Polygon.triangulate(outline)
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let base = [triangles[i], triangles[i + 2], triangles[i + 1]].map { Mesh.p3(points[$0], c.elevation) }
            mesh.addFan(base, normal: [0, -1, 0])
        }
        for ring in [outline.outer] + outline.holes {
            for index in ring.indices {
                let a = ring[index], b = ring[(index+1) % ring.count]
                let lowA = Mesh.p3(a, c.elevation), lowB = Mesh.p3(b, c.elevation)
                let highA = Mesh.p3(narrowed(a), c.elevation + c.height), highB = Mesh.p3(narrowed(b), c.elevation + c.height)
                let normal = simd_normalize(simd_cross(lowB-lowA, highA-lowA))
                if normal.x.isFinite { mesh.addFan([lowA, lowB, highB, highA], normal: normal) }
            }
        }
        guard let resource = mesh.resource() else { return nil }
        return model(resource, surface)
    }

    func surfaceDisplacement(_ reference: MatRef) -> ((Double, Double) -> Double)? {
        guard let asset = site.project.importedMaterials?[reference.id], let data = asset.displacement,
              let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let length = 96
        var pixels = [UInt8](repeating: 0, count: length * length)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: length, height: length, bitsPerComponent: 8, bytesPerRow: length,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: length, height: length))
            return true
        }
        guard drawn else { return nil }
        let tile = max(0.015, asset.tileSize * (reference.scale ?? 1))
        let amplitude = max(0, min(0.25, asset.displacementHeight ?? 0.03))
        let radians = (reference.rot ?? 0) * .pi / 180
        let cosA = cos(radians), sinA = sin(radians)
        return { x, y in
            let u = (x*cosA - y*sinA)/tile, v = (x*sinA + y*cosA)/tile
            let px = (u-floor(u))*Double(length), py = (v-floor(v))*Double(length)
            let i = Int(px) % length, j = Int(py) % length
            let fx = px-floor(px), fy = py-floor(py)
            let a = Double(pixels[j*length+i]) * (1-fx) + Double(pixels[j*length+(i+1)%length])*fx
            let b = Double(pixels[((j+1)%length)*length+i])*(1-fx) + Double(pixels[((j+1)%length)*length+(i+1)%length])*fx
            return (((1-fy)*a+fy*b)/255 - 0.5) * amplitude
        }
    }
}
