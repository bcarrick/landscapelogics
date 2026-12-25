// Copied from apps/mac/Sources/GroundworkApp/SceneRealism.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Visual realism additions for RealityKit 3D scenes:
// 1. Merged 3D grass tufts across exposed lawn surfaces (following terrain height, skipping structures/water).
// 2. Soft radial ambient-occlusion contact shadows under plants, outdoor furniture, and house foundations.

import UIKit
import GroundworkCore
import simd

extension SceneBuilder {
    // MARK: - Soft Radial Contact Shadow (Ambient Occlusion)

    private static let contactShadowTexture: TextureResource? = {
        let size = 128
        var bytes = [UInt8](repeating: 0, count: size * size)
        let half = Double(size - 1) / 2.0
        for y in 0..<size {
            for x in 0..<size {
                let dx = (Double(x) - half) / half
                let dy = (Double(y) - half) / half
                let r = min(1.0, hypot(dx, dy))
                let edge = max(0.0, 1.0 - r * r)
                let falloff = pow(edge, 2.8) * exp(-r * r * 1.8)
                bytes[y * size + x] = UInt8(max(0, min(255, falloff * 255)))
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
                               space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return try? TextureResource(image: cg, options: .init(semantic: .raw))
    }()

    /// Circular 24-sided radial disc with UVs in 0...1 (zero square corners).
    private static let contactShadowMesh: MeshResource? = {
        let segs = 24
        var m = MeshData()
        m.positions.append([0, 0, 0])
        m.normals.append([0, 1, 0])
        m.uvs.append([0.5, 0.5])
        for i in 0...segs {
            let a = Float(i) * 2 * .pi / Float(segs)
            let x = cos(a), z = sin(a)
            m.positions.append([x, 0, z])
            m.normals.append([0, 1, 0])
            m.uvs.append([x * 0.5 + 0.5, z * 0.5 + 0.5])
        }
        for i in 0..<segs {
            m.indices += [0, UInt32(i + 2), UInt32(i + 1)]
        }
        return m.resource()
    }()

    /// Soft radial ground contact shadow disc using UnlitMaterial (no Fresnel sky glare).
    func contactShadowDisc(radius: Double, opacity: Float = 0.34, yOffset: Float = 0.014) -> Entity? {
        guard radius > 0.08, let mesh = Self.contactShadowMesh, let tex = Self.contactShadowTexture else { return nil }
        var mat = UnlitMaterial(color: NSColor(srgbRed: 0.03, green: 0.05, blue: 0.03, alpha: 1))
        mat.blending = .transparent(opacity: .init(scale: opacity, texture: .init(tex)))
        let disc = ModelEntity(mesh: mesh, materials: [mat])
        disc.scale = SIMD3(Float(radius), 1, Float(radius))
        disc.position.y = yOffset
        return disc
    }

    /// Soft dark ambient-occlusion skirt around a house's exterior base where walls meet the earth.
    func addFoundationAO(_ house: HouseObj, to root: Entity) {
        guard !house.roofOnly else { return }
        let ring = Mesh.ccw(PathMath.tessellate(house.points, closed: true))
        guard ring.count >= 3 else { return }
        let outer = Offset.polygon(ring, by: 0.36)
        guard !outer.isEmpty else { return }
        let shapes = Polygon.group(PolygonBoolean.difference(outer, [ring]))
        let baseGround = site.houseGround(house)
        guard let mesh = Mesh.slab(shapes, top: { x, y in
            self.site.terrain.heightAt(x, y) - baseGround + 0.016
        }, bottom: nil, maxEdge: 0.8) else { return }
        var mat = UnlitMaterial(color: NSColor(srgbRed: 0.04, green: 0.06, blue: 0.04, alpha: 1))
        mat.blending = .transparent(opacity: .init(floatLiteral: 0.22))
        root.addChild(ModelEntity(mesh: mesh, materials: [mat]))
    }

    // MARK: - Lush 3D Grass Tufts on Exposed Lawn Areas

    /// Builds a fast merged multi-blade 3D grass layer over exposed lawn surfaces so close-up and
    /// approach cameras see real lush grass texture instead of a flat green plane.
    func lawnGrassTufts(_ p: Project, cutouts: WaterCutouts) -> Entity? {
        let snow = p.env.season == "winter" ? (p.env.snowCover ?? 0) : 0
        guard snow < 0.45 else { return nil }
        // Only scatter on grass base terrain or explicit lawn hardscapes.
        let baseCat = Catalog.shared.material(p.terrain.material.id)?.category ?? ""
        let lawnShapes: [[Vec2]] = p.objects.compactMap { obj in
            guard !obj.isHidden, case .hardscape(let h) = obj, h.kind == .lawn else { return nil }
            let ring = PathMath.tessellate(h.points, closed: true)
            return ring.count >= 3 ? ring : nil
        }
        let baseIsGrass = baseCat == "grass"
        guard baseIsGrass || !lawnShapes.isEmpty else { return nil }

        // Collect exclusion polygons (houses, non-lawn hardscapes, decks, planters, water basins)
        // so grass never pokes through patios, pools, driveways, or mulch beds.
        struct Exclusion { let ring: [Vec2]; let box: Rect2 }
        var exclusions: [Exclusion] = []
        for obj in p.objects where !obj.isHidden {
            let pts: [Vec2]?
            switch obj {
            case .house(let h) where !h.roofOnly:
                pts = PathMath.tessellate(h.points, closed: true)
            case .hardscape(let h) where h.kind != .lawn:
                if let road = h.road {
                    for s in road.outline(extra: road.sidewalk) {
                        if let b = Rect2(s.outer) { exclusions.append(Exclusion(ring: s.outer, box: b)) }
                    }
                    pts = nil
                } else {
                    pts = PathMath.tessellate(h.points, closed: true)
                }
            case .deck(let d):
                pts = PathMath.tessellate(d.points, closed: true)
            case .planter(let pl):
                pts = PathMath.tessellate(pl.points, closed: true)
            default:
                pts = nil
            }
            if let ring = pts, ring.count >= 3, let b = Rect2(ring) {
                exclusions.append(Exclusion(ring: ring, box: b))
            }
        }
        // Also exclude painted non-grass ground cover regions (mulch/gravel/stone).
        for region in TerrainEdit.paintRegions(p) {
            let cat = Catalog.shared.material(region.material)?.category ?? ""
            if cat != "grass" {
                for ring in region.rings where ring.count >= 3 {
                    if let b = Rect2(ring) { exclusions.append(Exclusion(ring: ring, box: b)) }
                }
            }
        }

        let s = p.site
        let area = max(1, s.width * s.depth)
        // Adaptive spacing: ~0.48 m on typical residential lots, scaling cleanly on giant estates
        // so total tuft count stays around ~3,200–4,200 (10k–12k blades, instant 60 FPS).
        let targetTufts = 3600.0
        let step = max(0.42, min(1.15, sqrt(area / targetTufts)))
        let nx = max(4, Int((s.width / step).rounded()))
        let ny = max(4, Int((s.depth / step).rounded()))
        let dx = s.width / Double(nx)
        let dy = s.depth / Double(ny)

        var rng = SeededRandom(seed: p.id + "|lawn-grass")
        var meshLight = MeshData()
        var meshDeep = MeshData()
        let terrain = site.terrain

        func isExcluded(_ x: Double, _ y: Double) -> Bool {
            let pt = Vec2(x, y)
            for ex in exclusions {
                if x >= ex.box.minX && x <= ex.box.maxX && y >= ex.box.minY && y <= ex.box.maxY {
                    if Polygon.contains(ex.ring, pt) { return true }
                }
            }
            return false
        }

        for iy in 0..<ny {
            for ix in 0..<nx {
                let x = s.x + (Double(ix) + rng.range(0.15, 0.85)) * dx
                let y = s.y + (Double(iy) + rng.range(0.15, 0.85)) * dy
                let pt = Vec2(x, y)
                if !baseIsGrass {
                    guard lawnShapes.contains(where: { Polygon.contains($0, pt) }) else { continue }
                }
                if isExcluded(x, y) { continue }
                let h0 = terrain.heightAt(x, y)
                let bladeCount = 3
                let baseH = rng.range(0.065, 0.135)
                let useLight = rng.next() > 0.45

                for bIdx in 0..<bladeCount {
                    let ang = rng.range(0, .pi * 2) + Double(bIdx) * (.pi * 2 / 3)
                    let ca = Float(cos(ang)), sa = Float(sin(ang))
                    let ox = Float(x + rng.range(-0.08, 0.08))
                    let oz = Float(-(y + rng.range(-0.08, 0.08)))
                    let oy = Float(h0) - 0.008
                    let hw = Float(rng.range(0.014, 0.024))
                    let bh = Float(baseH * rng.range(0.75, 1.2))
                    let lean = Float(rng.range(0.025, 0.065))

                    let p0 = SIMD3<Float>(ox - ca * hw, oy, oz - sa * hw)
                    let p1 = SIMD3<Float>(ox + ca * hw, oy, oz + sa * hw)
                    let tip = SIMD3<Float>(ox - sa * lean, oy + bh, oz + ca * lean)
                    // Upward-biased normal catches warm sunlight cleanly without dark underside banding.
                    let nrm = simd_normalize(SIMD3<Float>(-sa * 0.25, 0.96, ca * 0.25))
                    if useLight {
                        meshLight.addFan([p0, p1, tip], normal: nrm)
                        meshLight.addFan([p1, p0, tip], normal: nrm)
                    } else {
                        meshDeep.addFan([p0, p1, tip], normal: nrm)
                        meshDeep.addFan([p1, p0, tip], normal: nrm)
                    }
                }
            }
        }

        let baseHex = p.terrain.material.tint ?? Catalog.shared.material(p.terrain.material.id)?.color ?? "#4f7a38"
        var baseColor = NSColor(hex: baseHex)
        switch p.env.season {
        case "spring": baseColor = baseColor.mixed(with: NSColor(srgbRed: 0.45, green: 0.72, blue: 0.25, alpha: 1), 0.25)
        case "fall": baseColor = baseColor.mixed(with: NSColor(srgbRed: 0.62, green: 0.56, blue: 0.26, alpha: 1), 0.30)
        case "winter": baseColor = baseColor.mixed(with: NSColor(srgbRed: 0.55, green: 0.52, blue: 0.38, alpha: 1), 0.50)
        default: break
        }
        let lightColor = baseColor.mixed(with: NSColor(srgbRed: 0.65, green: 0.80, blue: 0.34, alpha: 1), 0.26)
        let deepColor = baseColor.mixed(with: NSColor(srgbRed: 0.16, green: 0.30, blue: 0.12, alpha: 1), 0.28)

        func grassMat(_ col: NSColor) -> PhysicallyBasedMaterial {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: col)
            m.roughness = 0.76
            m.metallic = 0.0
            m.faceCulling = .none
            return m
        }

        let root = Entity()
        root.name = "lawn-grass-tufts"
        if let r1 = meshLight.resource() {
            let e = ModelEntity(mesh: r1, materials: [grassMat(lightColor)])
            e.components.set(GroundingShadowComponent(castsShadow: false, receivesShadow: true))
            root.addChild(e)
        }
        if let r2 = meshDeep.resource() {
            let e = ModelEntity(mesh: r2, materials: [grassMat(deepColor)])
            e.components.set(GroundingShadowComponent(castsShadow: false, receivesShadow: true))
            root.addChild(e)
        }
        return root.children.isEmpty ? nil : root
    }
}
