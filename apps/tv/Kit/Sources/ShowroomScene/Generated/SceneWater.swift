// Copied from apps/mac/Sources/GroundworkApp/SceneWater.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

import UIKit
import GroundworkCore

/// Clip intersecting grid triangles while preserving the original height and UVs at the cut.
struct WaterCutouts {
    private let features: [(ring: [Vec2], bounds: Rect2)]
    var isEmpty: Bool { features.isEmpty }

    init(_ project: Project) {
        features = project.objects.compactMap { object in
            guard !object.isHidden, case .hardscape(let basin) = object, basin.water != nil else { return nil }
            let ring = Mesh.ccw(PathMath.tessellate(basin.points, closed: true))
            guard ring.count >= 3, let bounds = Rect2(ring) else { return nil }
            return (ring, bounds)
        }
    }

    func rings(over bounds: Rect2) -> [[Vec2]] {
        features.filter {
            $0.bounds.minX <= bounds.maxX && $0.bounds.maxX >= bounds.minX &&
            $0.bounds.minY <= bounds.maxY && $0.bounds.maxY >= bounds.minY
        }.map(\.ring)
    }

    func subtract(from shape: Shape2D) -> [Shape2D] {
        guard let bounds = Rect2(shape.outer) else { return [] }
        let cuts = rings(over: bounds)
        return cuts.isEmpty ? [shape] : Polygon.group(PolygonBoolean.difference([shape.outer] + shape.holes, cuts))
    }

    func appendTriangle(_ a: UInt32, _ b: UInt32, _ c: UInt32, cuts: [[Vec2]], to mesh: inout MeshData) {
        let ids = [Int(a), Int(b), Int(c)]
        let positions = ids.map { mesh.positions[$0] }
        let plan = positions.map { Vec2(Double($0.x), Double(-$0.z)) }
        let shapes = Polygon.group(PolygonBoolean.difference([plan], cuts))
        let x = plan[0], y = plan[1], z = plan[2]
        let det = (y.x - x.x) * (z.y - x.y) - (z.x - x.x) * (y.y - x.y)
        guard abs(det) > 1e-10 else { return }
        let normals = ids.map { mesh.normals[$0] }
        let uvs = ids.map { mesh.uvs[$0] }
        for shape in shapes {
            let triangles = Polygon.triangulate(shape)
            let base = UInt32(mesh.positions.count)
            for p in triangles.points {
                let v = Float(((p.x - x.x) * (z.y - x.y) - (z.x - x.x) * (p.y - x.y)) / det)
                let w = Float(((y.x - x.x) * (p.y - x.y) - (p.x - x.x) * (y.y - x.y)) / det)
                let u = 1 - v - w
                mesh.positions.append(positions[0] * u + positions[1] * v + positions[2] * w)
                mesh.normals.append(simd_normalize(normals[0] * u + normals[1] * v + normals[2] * w))
                mesh.uvs.append(uvs[0] * u + uvs[1] * v + uvs[2] * w)
            }
            mesh.indices += triangles.indices.map { base + UInt32($0) }
        }
    }
}

extension SceneBuilder {
    func waterBasin(_ basin: HardscapeObj, water: WaterFeature) -> Entity {
        let root = Entity()
        let ring = Mesh.ccw(PathMath.tessellate(basin.points, closed: true))
        guard ring.count > 2 else { return root }
        let rim = site.hardscapeTop(basin)
        let profile = BasinFloor(outline: ring, rim: rim, water: water)
        let surface = profile.waterline
        let terrain = site.terrain
        let width = basin.coping.enabled ? max(0.09, basin.coping.width) : 0.09
        let inside = Offset.polygon(ring, by: -width)
        let liner = material(basin.surface)
        let inner = inside.isEmpty ? ring : inside.max { Polygon.area($0) < Polygon.area($1) } ?? ring
        let insideShape = Mesh.shape(inner)
        if let mesh = Mesh.slab([insideShape], top: profile.elevation, bottom: nil, maxEdge: water.grades?.isEmpty == false ? 0.35 : 0) {
            root.addChild(model(mesh, liner))
        }
        // Sunlit underwater caustics shimmer projected just above the submerged floor.
        if lighting.night < 0.75, let causticMat = waterCausticsMaterial(),
           let causticMesh = Mesh.slab([insideShape], top: { x, y in profile.elevation(x, y) + 0.015 }, bottom: nil, maxEdge: 0.45) {
            let caustics = ModelEntity(mesh: causticMesh, materials: [causticMat])
            if water.motion == true { caustics.components.set(GroundworkMotion(.texture([-0.045, 0.038]), entity: caustics)) }
            root.addChild(caustics)
        }
        let band = Mesh.band(ring, inner: width)
        let windows = (water.glassEdges ?? []).compactMap { edge in
            basinEdgeStrip(basin, edge: edge, offset: 0.5, span: nil, start: -0.08, finish: width + 0.07)
        }
        let wall = windows.isEmpty ? band : Polygon.group(PolygonBoolean.difference(band.flatMap { [$0.outer] + $0.holes }, windows))
        if let mesh = Mesh.slab(wall, top: { _, _ in rim }, bottom: { x, y in min(profile.elevation(x, y), terrain.heightAt(x, y) - 0.08) }, maxEdge: 0.5) {
            root.addChild(model(mesh, liner))
        }
        if !windows.isEmpty {
            let shell = Polygon.group(PolygonBoolean.intersection(windows, band.flatMap { [$0.outer] + $0.holes }))
            if let glassMesh = Mesh.slab(shell, top: { _, _ in rim }, bottom: profile.elevation, maxEdge: 0.5) {
                var glass = material("#c3e8ee", roughness: 0.12, metallic: 0.05)
                glass.blending = .transparent(opacity: .init(floatLiteral: 0.34))
                root.addChild(model(glassMesh, glass, shadows: false))
            }
        }
        if basin.coping.enabled, let lip = Mesh.slab(wall, top: { _, _ in rim + 0.045 }, bottom: { _, _ in rim }) {
            root.addChild(model(lip, material(basin.coping.material)))
        }
        let waterMat = rippledWater(water.color)
        if let mesh = Mesh.slab([Mesh.shape(inner)], top: { _, _ in surface }, bottom: nil) {
            let sheet = model(mesh, waterMat, shadows: false)
            if water.motion == true { sheet.components.set(GroundworkMotion(.texture([0.08, 0.055]), entity: sheet)) }
            root.addChild(sheet)
        }
        if let edge = water.spilloverEdge, let span = straightWaterEdge(basin, edge) {
            let drop = min(0.75, max(0.25, rim - terrain.heightAt(span.center.x, span.center.y) + 0.15))
            let spill = ModelEntity(mesh: Mesh.box([Float(span.width), Float(drop), 0.025]), materials: [waterMat])
            place(spill, span.a, span.b, y: rim + 0.025 - drop / 2)
            if water.motion == true { spill.components.set(GroundworkMotion(.texture([0, 0.95]), entity: spill)) }
            root.addChild(spill)
        }
        var entries = water.entries ?? []
        if let edge = water.entryEdge {
            var traditional = BasinEntry(kind: .stairs, edge: edge)
            traditional.width = 1.8
            traditional.count = min(5, max(1, Int((water.depth / 0.22).rounded(.down))))
            traditional.rise = 0.22
            traditional.tread = 0.28
            entries.insert(traditional, at: 0)
        }
        for entry in entries {
            let count = entry.kind == .seat ? 1 : min(30, max(1, entry.count))
            for step in 0..<count {
                let distance = width - 0.02 + Double(step) * entry.tread
                guard let slab = basinEdgeStrip(basin, edge: entry.edge, offset: entry.offset, span: entry.width,
                                                start: distance, finish: distance + entry.tread + 0.01) else { continue }
                let top = rim - Double(step + 1) * max(0.02, entry.rise)
                let clip = Polygon.group(PolygonBoolean.intersection([insideShape.outer], [slab]))
                if let mesh = Mesh.slab(clip, top: { _, _ in top },
                                        bottom: { x, y in min(top - 0.005, profile.elevation(x,y)) }) {
                    root.addChild(model(mesh, liner))
                }
            }
        }
        let candidate = Polygon.centroid(inner)
        guard Polygon.contains(inner, candidate) else { return root }
        if water.light && lighting.night > 0.15 {
            let light = PointLight()
            light.light.color = NSColor(hex: "#73d8ff")
            light.light.intensity = 310
            light.light.attenuationRadius = 4
            light.position = Mesh.p3(candidate, surface + 0.10)
            root.addChild(light)
        }
        if water.fountain {
            var jets = MeshData()
            for i in 0..<8 {
                let angle = Double(i) * .pi / 4
                for j in 0..<15 {
                    let t = Double(j) / 15
                    let r = 0.50 * t
                    let point = Vec2(candidate.x + cos(angle) * r, candidate.y + sin(angle) * r)
                    guard Polygon.contains(inner, point) else { continue }
                    let position = Mesh.p3(point, surface + 0.07 + 1.7 * t * (1 - t))
                    if water.motion == true {
                        let droplet = model(Mesh.box([0.025, 0.045, 0.025]), waterMat, shadows: false)
                        droplet.position = position
                        droplet.components.set(GroundworkMotion(.jet(center: Mesh.p3(candidate, surface),
                                                                       direction: [Float(cos(angle) * 0.50), Float(-sin(angle) * 0.50)]),
                                                                     entity: droplet, phase: Float(t)))
                        root.addChild(droplet)
                    } else {
                        jets.addBox(center: position, size: [0.025, 0.035, 0.025])
                    }
                }
            }
            if let mesh = jets.resource() { root.addChild(model(mesh, waterMat, shadows: false)) }
        }
        if water.steam == true {
            var rng = SeededRandom(seed: basin.id + "steam")
            let puff = MeshResource.generateSphere(radius: 0.18)
            var gray = material("#f2f4f2")
            gray.blending = .transparent(opacity: .init(floatLiteral: 0.1))
            for _ in 0..<35 {
                let point = Vec2(candidate.x + rng.range(-1.4, 1.4), candidate.y + rng.range(-1.4, 1.4))
                guard Polygon.contains(inner, point) else { continue }
                let vapor = model(puff, gray, shadows: false)
                vapor.position = Mesh.p3(point, surface)
                vapor.components.set(GroundworkMotion(.steam, entity: vapor, phase: Float(rng.next())))
                root.addChild(vapor)
            }
        }
        return root
    }

    private func basinEdgeStrip(_ basin: HardscapeObj, edge: Int, offset: Double, span: Double?,
                                start: Double, finish: Double) -> [Vec2]? {
        guard basin.points.indices.contains(edge), abs(basin.points[edge].b ?? 0) < 0.001, start < finish else { return nil }
        let a = basin.points[edge].vec, b = basin.points[(edge + 1) % basin.points.count].vec
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 0.12 else { return nil }
        let u = Vec2((b.x - a.x) / length, (b.y - a.y) / length)
        let side = Polygon.signedArea(basin.points.map(\.vec)) > 0 ? 1.0 : -1.0
        let n = Vec2(-u.y * side, u.x * side)
        let half = min((length - 0.08) / 2, max(0.04, (span ?? length) / 2))
        let middle = min(length - half - 0.02, max(half + 0.02, length * offset))
        func point(_ along: Double, _ inward: Double) -> Vec2 {
            Vec2(a.x + u.x * along + n.x * inward, a.y + u.y * along + n.y * inward)
        }
        return Mesh.ccw([point(middle-half, start), point(middle+half, start),
                         point(middle+half, finish), point(middle-half, finish)])
    }

    private func straightWaterEdge(_ basin: HardscapeObj, _ i: Int) -> (a: Vec2, b: Vec2, center: Vec2, width: Double)? {
        guard basin.points.indices.contains(i), abs(basin.points[i].b ?? 0) < 0.001 else { return nil }
        let a = basin.points[i].vec, b = basin.points[(i + 1) % basin.points.count].vec
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 0.35 else { return nil }
        let fraction = min(0.40, 0.9 / len)
        let center = Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)
        let dx = (b.x - a.x) * fraction, dy = (b.y - a.y) * fraction
        return (Vec2(center.x - dx, center.y - dy), Vec2(center.x + dx, center.y + dy), center, len * 2 * fraction)
    }

    private static let waterNormals: TextureResource? = {
        let size = 256
        var bytes: [UInt8] = []
        bytes.reserveCapacity(size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let u = 2 * Double.pi * Double(x) / Double(size)
                let v = 2 * Double.pi * Double(y) / Double(size)
                let a = 0.082 * cos(3 * u + 2 * v + sin(v))
                      + 0.044 * cos(5 * u - 2 * v)
                      + 0.028 * sin(7 * v + 3 * u)
                      + 0.016 * cos(11 * u - 6 * v)
                let b = 0.064 * cos(2 * u + 3 * v + cos(u))
                      - 0.056 * cos(3 * u - 5 * v)
                      + 0.034 * sin(6 * u + 4 * v)
                      + 0.018 * sin(9 * v - 5 * u)
                let n = simd_normalize(SIMD3(a, b, 1))
                bytes += [UInt8((n.x * 0.5 + 0.5) * 255), UInt8((n.y * 0.5 + 0.5) * 255), UInt8((n.z * 0.5 + 0.5) * 255), 255]
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return try? TextureResource(image: image, options: .init(semantic: .normal, mipmapsMode: .allocateAndGenerateAll))
    }()

    private static let waterCaustics: TextureResource? = {
        let size = 256
        var bytes = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                let u = 2 * Double.pi * Double(x) / Double(size)
                let v = 2 * Double.pi * Double(y) / Double(size)
                // Interfering wave crests approximate bright refracted pool caustic webs.
                let w1 = abs(sin(2 * u + sin(3 * v + cos(u))))
                let w2 = abs(sin(3 * v - cos(2 * u + sin(2 * v))))
                let w3 = abs(sin(4 * u - 3 * v + 0.6 * sin(2 * u + 2 * v)))
                let ridge = pow(max(0, 1.0 - min(w1, min(w2, w3))), 3.4)
                bytes[y * size + x] = UInt8(max(0, min(255, ridge * 255)))
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return try? TextureResource(image: image, options: .init(semantic: .raw, mipmapsMode: .allocateAndGenerateAll))
    }()

    private func waterCausticsMaterial() -> UnlitMaterial? {
        guard let tex = Self.waterCaustics else { return nil }
        let strength = Float(max(0.0, 1.0 - lighting.night * 1.2)) * 0.42
        guard strength > 0.02 else { return nil }
        var m = UnlitMaterial(color: NSColor(srgbRed: 0.72, green: 0.96, blue: 1.0, alpha: 1))
        m.textureCoordinateTransform = .init(offset: .zero, scale: [0.42, 0.42], rotation: 0.15)
        m.blending = .transparent(opacity: .init(scale: strength, texture: .init(tex, sampler: Self.repeatSampler)))
        return m
    }

    private func rippledWater(_ color: String) -> PhysicallyBasedMaterial {
        var m = material(color, roughness: 0.05, metallic: 0.12)
        m.clearcoat = 1.0
        m.clearcoatRoughness = 0.03
        if let normal = Self.waterNormals { m.normal = .init(texture: .init(normal, sampler: Self.repeatSampler)) }
        m.textureCoordinateTransform = .init(offset: .zero, scale: [0.58, 0.58], rotation: 0.2)
        m.blending = .transparent(opacity: .init(floatLiteral: 0.72))
        return m
    }
}
