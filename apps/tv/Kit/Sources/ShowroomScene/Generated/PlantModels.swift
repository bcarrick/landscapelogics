// Copied from apps/mac/Sources/GroundworkApp/Plants/PlantModels.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Procedural 3D plant models (port of the web app's src/plants/models.ts and gen/*).
// Each species has a parametric generator; geometry is built once per (species, seed variant,
// season, quality, tint) and shared by every instance through the same MeshResource.
//
// RealityKit has no vertex colors, so the generators' per-vertex colors are converted:
// - leaf and flower cards: hue goes to a few material tints, brightness picks one of 8 baked
//   brightness copies of the atlas (see PlantTextures)
// - bark and clipped shells: triangles are grouped into up to 3 color clusters, one tinted
//   material each (the texture keeps its tiling UVs)
// - solid parts (cacti, succulents, stems, fruit): UVs index a small color ramp texture, so
//   shading stays smooth with a single material

import UIKit
import GroundworkCore
import simd

@MainActor
enum PlantModels {
    enum Quality { case low, high }

    /// Season used by `SceneBuilder.plant(_:)` ("spring", "summer", "fall", "winter"). The scene
    /// builder should set this from `project.env.season` before building.
    static var season = "summer"
    /// Quality used by `SceneBuilder.plant(_:)`.
    static var quality: Quality = .high

    private struct Template {
        let mesh: MeshResource
        let materials: [any Material]
    }
    private static var templates: [String: Template] = [:]
    private static var failed: Set<String> = []

    /// A plant entity at the origin, base at y = 0, already sized to `scale` x mature size.
    /// The caller positions and rotates it.
    static func entity(species: String, seed: Int, scale: Double, season: String, quality: Quality, tint: String?) -> Entity {
        let variant = Int(seed.magnitude % 4)
        let key = "\(species)|\(variant)|\(season)|\(quality == .high ? "h" : "l")|\(tint ?? "")"
        var tpl = templates[key]
        if tpl == nil, !failed.contains(key), let def = Catalog.shared.plant(species) {
            tpl = build(def, seed: UInt32(variant * 7919 + 13), season: season, hi: quality == .high, tint: tint)
            if let tpl { templates[key] = tpl } else { failed.insert(key) }
        }
        let e: Entity
        if let tpl {
            let m = ModelEntity(mesh: tpl.mesh, materials: tpl.materials)
            m.components.set(GroundingShadowComponent(castsShadow: true, receivesShadow: true))
            e = m
        } else {
            e = placeholder(Catalog.shared.plant(species), tint: tint)
        }
        e.name = "plant:" + species
        e.scale = SIMD3(repeating: Float(max(0.01, scale)))
        return e
    }

    /// Drops cached geometry (for example after a memory warning).
    static func clearCache() { templates.removeAll(); failed.removeAll() }

    // MARK: - Build

    private static func build(_ def: PlantDef, seed: UInt32, season: String, hi: Bool, tint: String?) -> Template? {
        let ctx = PlantCtx(def: def, seed: seed, season: season, hi: hi)
        generator(def.form)(ctx)
        let tintLin = tint.map(rgb)
        var descriptors: [MeshDescriptor] = []
        var materials: [any Material] = []
        let order = ["trunk", "foliage", "foliage2", "flowers", "stems", "fruit"]
        let buckets = ctx.buckets.filter { $0.b.tris > 0 }.sorted { (order.firstIndex(of: $0.name) ?? 9) < (order.firstIndex(of: $1.name) ?? 9) }
        for bk in buckets {
            let parts = convert(bk, tint: bk.name == "foliage" ? tintLin : nil)
            for (d0, m) in parts {
                var d = d0
                d.materials = .allFaces(UInt32(materials.count))
                descriptors.append(d)
                materials.append(m)
            }
        }
        guard !descriptors.isEmpty, let mesh = try? MeshResource.generate(from: descriptors) else { return nil }
        return Template(mesh: mesh, materials: materials)
    }

    private static func generator(_ form: String) -> (PlantCtx) -> Void {
        switch form {
        case "round-tree", "oval-tree", "columnar-tree", "weeping-tree", "vase-tree", "spreading-tree", "multi-stem-tree": buildBroadleaf
        case "pyramidal-conifer": buildPyramidal
        case "columnar-conifer": buildColumnar
        case "pine": buildPine
        case "fan-palm", "feather-palm": buildPalm
        case "mound-shrub", "upright-shrub": buildShrub
        case "boxwood", "hedge-block", "topiary-ball", "topiary-cone", "topiary-spiral": buildClipped
        case "grass-clump": { buildGrass($0) }
        case "spiky": buildSpiky
        case "rosette": buildRosette
        case "barrel-cactus": buildBarrel
        case "columnar-cactus": buildColumnarCactus
        case "paddle-cactus": buildPaddle
        case "groundcover-mat": buildGroundcover
        case "flower-mound": buildFlowerMound
        case "tall-flower": buildTallFlower
        case "fern": buildFern
        case "bamboo": buildBamboo
        case "vine": buildVine
        case "yucca": buildYucca
        case "banana": buildBanana
        default: buildShrub
        }
    }

    private static func placeholder(_ def: PlantDef?, tint: String?) -> Entity {
        let h = Float(def?.height ?? 1), s = Float(def?.spread ?? 1)
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: NSColor(hex: tint ?? def?.foliage ?? "#4c7535"))
        m.roughness = 0.9
        let e = ModelEntity(mesh: .generateSphere(radius: 0.5), materials: [m])
        e.scale = SIMD3(s, h, s)
        e.position.y = h / 2
        let root = Entity()
        root.addChild(e)
        return root
    }

    // MARK: - Vertex colors to materials

    private static func srgbColor(_ c: RGB) -> NSColor {
        func enc(_ v: Double) -> CGFloat {
            let x = max(0, min(1, v))
            return CGFloat(x < 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055)
        }
        return NSColor(srgbRed: enc(c.x), green: enc(c.y), blue: enc(c.z), alpha: 1)
    }

    private static func sampler(repeat rep: Bool) -> MaterialParameters.Texture.Sampler {
        let d = MTLSamplerDescriptor()
        d.minFilter = .linear
        d.magFilter = .linear
        d.mipFilter = .linear
        d.sAddressMode = rep ? .repeat : .clampToEdge
        d.tAddressMode = rep ? .repeat : .clampToEdge
        d.maxAnisotropy = 4
        return .init(d)
    }

    /// Clusters points (deterministically) into at most `maxK` groups; returns centers and labels.
    /// Starts from the mean and adds the farthest point while it is farther than `minDist`.
    private static func cluster(_ pts: [SIMD3<Double>], weights: [Double], maxK: Int, minDist: Double) -> ([SIMD3<Double>], [Int]) {
        guard !pts.isEmpty else { return ([], []) }
        var tw = 0.0
        var mean = SIMD3<Double>.zero
        for (p, w) in zip(pts, weights) { mean += p * w; tw += w }
        mean /= max(1e-12, tw)
        var centers = [mean]
        var labels = [Int](repeating: 0, count: pts.count)
        func assign() {
            for i in pts.indices {
                var best = 0, bd = Double.infinity
                for (j, c) in centers.enumerated() {
                    let d = simd_distance_squared(pts[i], c)
                    if d < bd { bd = d; best = j }
                }
                labels[i] = best
            }
        }
        func update() {
            var sums = [SIMD3<Double>](repeating: .zero, count: centers.count)
            var ws = [Double](repeating: 0, count: centers.count)
            for i in pts.indices { sums[labels[i]] += pts[i] * weights[i]; ws[labels[i]] += weights[i] }
            for j in centers.indices where ws[j] > 0 { centers[j] = sums[j] / ws[j] }
        }
        while centers.count < maxK {
            var far = -1.0, fi = 0
            for i in pts.indices {
                let d = centers.map { simd_distance(pts[i], $0) }.min()!
                if d > far { far = d; fi = i }
            }
            if far < minDist { break }
            centers.append(pts[fi])
            assign()
            update()
        }
        for _ in 0..<4 { assign(); update() }
        assign()
        // Drop empty clusters.
        var used: [Int: Int] = [:]
        var outCenters: [SIMD3<Double>] = []
        for i in labels.indices {
            let l = labels[i]
            if used[l] == nil { used[l] = outCenters.count; outCenters.append(centers[l]) }
            labels[i] = used[l]!
        }
        return (outCenters, labels)
    }

    private struct PartBuilder {
        var pos: [SIMD3<Float>] = []
        var nrm: [SIMD3<Float>] = []
        var uv: [SIMD2<Float>] = []
        var idx: [UInt32] = []
        var remap: [Int: UInt32] = [:]

        mutating func vertex(_ key: Int, _ p: SIMD3<Float>, _ n: SIMD3<Float>, _ t: SIMD2<Float>) -> UInt32 {
            if let i = remap[key] { return i }
            let i = UInt32(pos.count)
            pos.append(p); nrm.append(n); uv.append(t)
            remap[key] = i
            return i
        }

        func descriptor(doubleSided: Bool) -> MeshDescriptor? {
            guard !idx.isEmpty else { return nil }
            var d = MeshDescriptor()
            if doubleSided {
                // Back faces share the front's (canopy) normals, like the web app's foliage shader.
                let n = UInt32(pos.count)
                d.positions = MeshBuffers.Positions(pos + pos)
                d.normals = MeshBuffers.Normals(nrm + nrm)
                d.textureCoordinates = MeshBuffers.TextureCoordinates(uv + uv)
                var all = idx
                for k in stride(from: 0, to: idx.count, by: 3) { all += [idx[k] + n, idx[k + 2] + n, idx[k + 1] + n] }
                d.primitives = .triangles(all)
            } else {
                d.positions = MeshBuffers.Positions(pos)
                d.normals = MeshBuffers.Normals(nrm)
                d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
                d.primitives = .triangles(idx)
            }
            return d
        }
    }

    private static func convert(_ bk: Bucket, tint: RGB?) -> [(MeshDescriptor, any Material)] {
        let parts = bk.key.split(separator: ":").map(String.init)
        let type = parts[0], kind = parts.count > 1 ? parts[1] : ""
        switch type {
        case "leaf", "flower": return convertAtlas(bk, type: type, kind: kind, tint: tint)
        case "bark", "shell": return convertTiled(bk, type: type, kind: kind, tint: tint)
        default: return convertSolid(bk, doubleSided: bk.key == "solid-ds", tint: tint)
        }
    }

    /// Leaf and flower cards: hue clusters become material tints, brightness picks an atlas copy.
    private static func convertAtlas(_ bk: Bucket, type: String, kind: String, tint: RGB?) -> [(MeshDescriptor, any Material)] {
        let b = bk.b
        let tex: TextureResource? = type == "leaf" ? LeafKind(rawValue: kind).flatMap(PlantTextures.leaf) : FlowerKind(rawValue: kind).flatMap(PlantTextures.flower)
        // Average color per group.
        var groupIndex: [Int32: Int] = [:]
        var sums: [SIMD3<Double>] = [], counts: [Double] = []
        var triGroup = [Int](repeating: 0, count: b.tris)
        for t in 0..<b.tris {
            let g = b.groups[t]
            let gi: Int
            if let x = groupIndex[g] { gi = x } else { gi = sums.count; groupIndex[g] = gi; sums.append(.zero); counts.append(0) }
            triGroup[t] = gi
            for k in 0..<3 {
                let c = b.c[Int(b.idx[t * 3 + k])]
                sums[gi] += SIMD3<Double>(Double(c.x), Double(c.y), Double(c.z))
                counts[gi] += 1
            }
        }
        let colors = zip(sums, counts).map { $0 / max(1, $1) }
        let bright = colors.map { max(1e-4, $0.x + $0.y + $0.z) }
        let chroma = zip(colors, bright).map { $0 / $1 }
        let maxK = type == "flower" ? 6 : 3
        let (centers, labels) = cluster(chroma, weights: bright.map { _ in 1 }, maxK: maxK, minDist: type == "flower" ? 0.03 : 0.025)
        // Reference brightness per hue: the brightest group maps to the top atlas level.
        var sref = [Double](repeating: 1e-4, count: centers.count)
        for (i, l) in labels.enumerated() { sref[l] = max(sref[l], bright[i]) }
        let levelK = ATLAS_LEVELS.map { log($0 / ATLAS_BMAX) }
        var builders = [PartBuilder](repeating: PartBuilder(), count: centers.count)
        for t in 0..<b.tris {
            let gi = triGroup[t]
            let j = labels[gi]
            let m = log(max(1e-4, bright[gi] / sref[j] * (ATLAS_LEVELS.last! / ATLAS_BMAX)))
            var level = 0, bd = Double.infinity
            for (li, lk) in levelK.enumerated() where abs(lk - m) < bd { bd = abs(lk - m); level = li }
            let col = Float(level % ATLAS_GRID.cols), row = Float(level / ATLAS_GRID.cols)
            for k in 0..<3 {
                let vi = Int(b.idx[t * 3 + k])
                let uv = b.uv[vi]
                let t2 = SIMD2<Float>((col + uv.x) / Float(ATLAS_GRID.cols), 1 - (row + uv.y) / Float(ATLAS_GRID.rows))
                let ni = builders[j].vertex(vi * 8 + level, b.p[vi], b.n[vi], t2)
                builders[j].idx.append(ni)
            }
        }
        var out: [(MeshDescriptor, any Material)] = []
        for (j, pb) in builders.enumerated() {
            guard let d = pb.descriptor(doubleSided: true) else { continue }
            var c = centers[j] * sref[j] * (ATLAS_BMAX / ATLAS_LEVELS.last!)
            if let tint { c *= tint }
            var m = PhysicallyBasedMaterial()
            if let tex {
                m.baseColor = .init(tint: srgbColor(c), texture: .init(tex, sampler: sampler(repeat: false)))
                m.opacityThreshold = 0.5
            } else {
                m.baseColor = .init(tint: srgbColor(c))
            }
            m.roughness = .init(floatLiteral: type == "leaf" ? 0.56 : 0.62)
            m.metallic = 0.0
            if type == "leaf" {
                m.clearcoat = 0.14
                m.clearcoatRoughness = 0.45
                m.sheen = .init(tint: NSColor(srgbRed: 0.42, green: 0.58, blue: 0.28, alpha: 1))
            }
            m.faceCulling = .back
            out.append((d, m))
        }
        return out
    }

    /// Bark and clipped shells: up to 3 color clusters, each a tinted copy of the tiling texture.
    private static func convertTiled(_ bk: Bucket, type: String, kind: String, tint: RGB?) -> [(MeshDescriptor, any Material)] {
        let b = bk.b
        let tex: TextureResource? = type == "bark" ? BarkKind(rawValue: kind).flatMap(PlantTextures.bark) : ShellKind(rawValue: kind).flatMap(PlantTextures.shell)
        var cols: [SIMD3<Double>] = []
        cols.reserveCapacity(b.tris)
        for t in 0..<b.tris {
            var s = SIMD3<Float>.zero
            for k in 0..<3 { s += b.c[Int(b.idx[t * 3 + k])] }
            cols.append(SIMD3<Double>(Double(s.x), Double(s.y), Double(s.z)) / 3)
        }
        let (centers, labels) = cluster(cols, weights: cols.map { _ in 1 }, maxK: type == "shell" ? 4 : 3, minDist: 0.008)
        var builders = [PartBuilder](repeating: PartBuilder(), count: centers.count)
        for t in 0..<b.tris {
            let j = labels[t]
            for k in 0..<3 {
                let vi = Int(b.idx[t * 3 + k])
                let ni = builders[j].vertex(vi, b.p[vi], b.n[vi], b.uv[vi])
                builders[j].idx.append(ni)
            }
        }
        var out: [(MeshDescriptor, any Material)] = []
        for (j, pb) in builders.enumerated() {
            guard let d = pb.descriptor(doubleSided: false) else { continue }
            // Clipped shells come out much darker than the leaf cards around them under
            // RealityKit's lighting (the web scene has tone mapping), so they get a mild lift.
            var c = centers[j] * (type == "shell" ? 1.6 : 1)
            if let tint { c *= tint }
            var m = PhysicallyBasedMaterial()
            if let tex { m.baseColor = .init(tint: srgbColor(c), texture: .init(tex, sampler: sampler(repeat: true))) } else { m.baseColor = .init(tint: srgbColor(c)) }
            m.roughness = .init(floatLiteral: type == "bark" ? 0.95 : 0.9)
            m.metallic = 0.0
            out.append((d, m))
        }
        return out
    }

    /// Solid parts: UVs index a color ramp (rows = hues, columns = brightness).
    private static func convertSolid(_ bk: Bucket, doubleSided: Bool, tint: RGB?) -> [(MeshDescriptor, any Material)] {
        let b = bk.b
        let vb = b.c.map { max(1e-4, Double($0.x + $0.y + $0.z)) }
        var chroma: [SIMD3<Double>] = []
        var tb: [Double] = []
        for t in 0..<b.tris {
            var s = SIMD3<Double>.zero
            for k in 0..<3 {
                let c = b.c[Int(b.idx[t * 3 + k])]
                s += SIMD3<Double>(Double(c.x), Double(c.y), Double(c.z))
            }
            let br = max(1e-4, s.x + s.y + s.z)
            chroma.append(s / br)
            tb.append(br)
        }
        let (centers, labels) = cluster(chroma, weights: chroma.map { _ in 1 }, maxK: 8, minDist: 0.02)
        var smax = [Double](repeating: 1e-4, count: centers.count)
        for t in 0..<b.tris {
            for k in 0..<3 { smax[labels[t]] = max(smax[labels[t]], vb[Int(b.idx[t * 3 + k])]) }
        }
        let rows = centers.indices.map { j -> RGB in
            var c = centers[j] * smax[j]
            if let tint { c *= tint }
            return c
        }
        let W: Float = 64, H = Float(max(1, rows.count))
        var pb = PartBuilder()
        for t in 0..<b.tris {
            let j = labels[t]
            for k in 0..<3 {
                let vi = Int(b.idx[t * 3 + k])
                let u = Float(min(1, vb[vi] / smax[j]))
                let uv = SIMD2<Float>((0.5 + u * (W - 1)) / W, 1 - (Float(j) + 0.5) / H)
                let ni = pb.vertex(vi * 16 + j, b.p[vi], b.n[vi], uv)
                pb.idx.append(ni)
            }
        }
        guard let d = pb.descriptor(doubleSided: doubleSided) else { return [] }
        var m = PhysicallyBasedMaterial()
        if let tex = PlantTextures.ramp(rows) {
            let s = MTLSamplerDescriptor()
            s.minFilter = .linear
            s.magFilter = .linear
            s.mipFilter = .notMipmapped
            s.sAddressMode = .clampToEdge
            s.tAddressMode = .clampToEdge
            m.baseColor = .init(tint: .white, texture: .init(tex, sampler: .init(s)))
        } else {
            m.baseColor = .init(tint: srgbColor(rows.first ?? RGB(0.2, 0.3, 0.1)))
        }
        m.roughness = 0.6
        m.metallic = 0.0
        return [(d, m)]
    }
}
