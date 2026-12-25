// Copied from apps/mac/Sources/GroundworkApp/SceneSurroundings.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Surroundings beyond the lot: neighbor houses and trees, forest, meadow, distant mountains or
// desert buttes, or open water. Follows the web app's environment.ts layout (deterministic per
// surroundings type and lot size).

import UIKit
import GroundworkCore

extension SceneBuilder {
    func surroundings(_ p: Project, groundY: Double) -> Entity {
        let root = Entity()
        root.name = "surroundings"
        let kind = p.env.surroundings
        guard kind != "none" else { return root }
        let s = p.site
        let cx = s.x + s.width / 2, cy = s.y + s.depth / 2
        let R = max(s.width, s.depth) * 0.85 + 14
        var rng = SeededRandom(seed: "\(kind)\(Int(s.width * 100))")

        if kind == "suburban" || kind == "forest" || kind == "meadow" {
            let broadleaf = ["red-maple", "white-oak", "sugar-maple", "red-oak", "princeton-elm", "river-birch"].filter { Catalog.shared.plant($0) != nil }
            let conifers = ["eastern-white-pine", "douglas-fir", "ponderosa-pine", "loblolly-pine"].filter { Catalog.shared.plant($0) != nil }
            let count = kind == "forest" ? 220 : kind == "suburban" ? 80 : 30
            let saved = PlantModels.quality
            PlantModels.quality = .low
            for i in 0..<count {
                let a = rng.range(0, 2 * .pi)
                let r = R * rng.range(1.0, kind == "forest" ? 2.2 : 2.6)
                let x = cx + cos(a) * r, y = cy + sin(a) * r
                let pool = kind == "forest" && i % 3 == 0 && !conifers.isEmpty ? conifers : broadleaf
                guard let species = pool.isEmpty ? nil : pool[Int(rng.next() * Double(pool.count)) % pool.count] else { continue }
                let tree = PlantModels.entity(species: species, seed: i, scale: rng.range(0.7, 1.05), season: p.env.season, quality: .low, tint: nil)
                tree.position = SIMD3(Float(x), Float(groundY), Float(-y))
                tree.orientation = simd_quatf(angle: Float(rng.range(0, 2 * .pi)), axis: [0, 1, 0])
                root.addChild(tree)
            }
            PlantModels.quality = saved
        }
        if kind == "suburban" {
            let sidings = ["siding-lap-white", "siding-lap-gray", "siding-lap-tan", "siding-dutch-lap-clay", "siding-board-batten-white", "siding-lap-sage"]
            let roofs = ["roof-shingle-charcoal", "roof-shingle-brown", "roof-shingle-slate", "roof-shingle-black"]
            for i in 0..<10 {
                let a = Double(i) / 10 * 2 * .pi + rng.range(-0.15, 0.15)
                let r = R * rng.range(1.25, 1.6)
                let c = Vec2(cx + cos(a) * r, cy + sin(a) * r)
                let w = rng.range(10, 15), d = rng.range(9, 12)
                // Face the lot: the house's south wall (edge 0 of the rectangle) points back at the site.
                let face = a + .pi
                let rot = face + .pi / 2
                let corners = [Vec2(-w / 2, -d / 2), Vec2(w / 2, -d / 2), Vec2(w / 2, d / 2), Vec2(-w / 2, d / 2)].map {
                    PathPoint(x: c.x + $0.x * cos(rot) - $0.y * sin(rot), y: c.y + $0.x * sin(rot) + $0.y * cos(rot))
                }
                var h = Factory.house(corners)
                h.wallHeight = rng.range(2.7, 3.4) * (i % 3 == 0 ? 2 : 1)
                h.wall = MatRef(sidings[i % sidings.count])
                h.roofMat = MatRef(roofs[i % roofs.count])
                h.roof.style = i % 4 == 1 ? .gable : .hip
                h.roof.pitch = rng.range(0.35, 0.6)
                h.floorHeight = 0.3
                h.openings = [
                    Factory.opening(kind: "door", edge: 0, offset: w * 0.5),
                    Factory.opening(kind: "window", edge: 0, offset: w * 0.2),
                    Factory.opening(kind: "window", edge: 0, offset: w * 0.8),
                    Factory.opening(kind: i % 2 == 0 ? "garage" : "picture", edge: 1, offset: d * 0.5),
                ]
                h.openings[3].width = min(h.openings[3].width, d * 0.8)
                let e = house(h)
                e.position.y = Float(groundY)
                root.addChild(e)
            }
        }
        if kind == "mountains" || kind == "desert" {
            let mat = material(kind == "desert" ? "#b9936b" : "#6d7a86", roughness: 1)
            for i in 0..<14 {
                let a = Double(i) / 14 * 2 * .pi
                let r = rng.range(700, 1100)
                let h = rng.range(120, kind == "desert" ? 220 : 420)
                let cone = ModelEntity(mesh: .generateCone(height: Float(h), radius: Float(rng.range(250, 420))), materials: [mat])
                cone.position = SIMD3(Float(cx + cos(a) * r), Float(h / 2 - 10), Float(-(cy + sin(a) * r)))
                cone.orientation = simd_quatf(angle: Float(rng.range(0, 1)), axis: [0, 1, 0])
                root.addChild(cone)
            }
        }
        if kind == "ocean" {
            var water = PhysicallyBasedMaterial()
            water.baseColor = .init(tint: NSColor(hex: "#1f5f7a"))
            water.roughness = 0.08
            water.metallic = 0.5
            let w = ModelEntity(mesh: .generatePlane(width: 7000, depth: 3500), materials: [water])
            w.position = SIMD3(Float(cx), Float(groundY - 0.5), Float(-(cy + R * 1.3 + 1750)))
            root.addChild(w)
        }
        return root
    }

    func groundMaterial(_ project: Project, _ ref: MatRef) -> PhysicallyBasedMaterial {
        material(ref, varied: project.env.groundVariation == true,
                 snow: project.env.season == "winter" ? project.env.snowCover ?? 0 : 0)
    }

    /// Ground beyond the terrain mesh, colored for the surroundings.
    func apronMaterial(_ p: Project) -> PhysicallyBasedMaterial {
        switch p.env.surroundings {
        case "desert": material(MatRef("sand-coarse"))
        case "ocean": material(MatRef("sand"))
        default: material(p.terrain.material, snow: p.env.season == "winter" ? p.env.snowCover ?? 0 : 0)
        }
    }
}

/// Small deterministic random generator (FNV-1a seeded xorshift).
struct SeededRandom {
    private var state: UInt64
    init(seed: String) {
        var h: UInt64 = 0xcbf29ce484222325
        for b in seed.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        state = h == 0 ? 0x9e3779b97f4a7c15 : h
    }
    mutating func next() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}
