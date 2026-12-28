// Builds the RealityKit scene from the project. Plan (x, y) maps to 3D (x, height, -y).
// Phase 1 uses flat-colored physically based materials; procedural textures come in phase 2.

import AppKit
import LandscapeLogicsCore
import Metal
import RealityKit

@MainActor
final class SceneBuilder {
    private var materialCache: [String: PhysicallyBasedMaterial] = [:]
    /// Terrain and elevation resolver for the project being built.
    private(set) var site: SiteModel = SiteModel(.new())
    /// Time-of-day lighting for the project being built.
    private(set) var lighting = LightingState()
    var skyCache: [String: EnvironmentResource] = [:]
    private var environment: EnvironmentResource?
    private var materialAssets: [String: ImportedMaterial] = [:]
    private var modelAssets: [String: ImportedModel] = [:]
    private var modelTemplates: [String: Entity] = [:]

    // Incremental updates for the live view.
    private struct WorldKey: Equatable {
        var site: Site
        var terrain: TerrainData
        var background: BackgroundImage?
        var env: ProjectEnvironment
        var customMaterials: JSONValue
        var materials: [String: ImportedMaterial]?
        var models: [String: ImportedModel]?
        var objects: [DesignObject]
    }
    private struct Placed {
        var object: DesignObject
        var entity: Entity
        /// Height of the entity before it was lifted onto the surface under it.
        var baseY: Float
    }
    private struct SurroundingsKey: Equatable {
        var env: ProjectEnvironment
        var site: Site
        var material: MatRef
        var groundY: Double
    }
    private var surroundingsCache: (key: SurroundingsKey, entity: Entity)?
    private var liveRoot: Entity?
    private var liveWorld: WorldKey?
    private var liveWorldGroup = Entity()
    private var livePlaced: [String: Placed] = [:]
    private var livePlacedGroup = Entity()
    /// True when the last live update ran out of time before building every plant and item.
    /// Call `update` again (with the same project) on a later frame to continue.
    private(set) var hasPendingWork = false
    /// Time per live update for building new plants and items, so opening a large design
    /// doesn't freeze the window. Plants and items fill in over the next frames.
    var placedBudget: TimeInterval = 0.04
    /// Debug: time spent per object type in live updates (seconds).
    static var debugTimes: [String: Double] = [:]

    // MARK: - Materials

    func material(_ hex: String, roughness: Float = 0.85, metallic: Float = 0) -> PhysicallyBasedMaterial {
        let key = "\(hex)|\(roughness)|\(metallic)"
        if let m = materialCache[key] { return m }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: NSColor(hex: hex))
        m.roughness = .init(floatLiteral: roughness)
        m.metallic = .init(floatLiteral: metallic)
        materialCache[key] = m
        return m
    }

    /// Shared textures per material id (albedo, normal, roughness), reused across scenes and renders.
    private static var textures: [String: (TextureResource, TextureResource?, TextureResource?, Double, Double)] = [:]
    static let repeatSampler: MaterialParameters.Texture.Sampler = {
        let d = MTLSamplerDescriptor()
        d.sAddressMode = .repeat
        d.tAddressMode = .repeat
        d.minFilter = .linear
        d.magFilter = .linear
        d.mipFilter = .linear
        d.maxAnisotropy = 8
        return .init(d)
    }()

    private static func textureSet(_ id: String, varied: Bool = false, snow: Double = 0) -> (TextureResource, TextureResource?, TextureResource?, Double, Double)? {
        let key = varied || snow > 0 ? "\(id)|ground|\(varied)|\(snow)" : id
        if let t = textures[key] { return t }
        guard let maps = MaterialGenerator.groundMaps(for: id, varied: varied, snow: snow) else { return nil }
        func tex(_ img: CGImage?, _ semantic: TextureResource.Semantic) -> TextureResource? {
            guard let img else { return nil }
            return try? TextureResource.generate(from: img, options: .init(semantic: semantic, mipmapsMode: .allocateAndGenerateAll))
        }
        guard let albedo = tex(maps.albedo, .color) else { return nil }
        let set = (albedo, tex(maps.normal, .normal), tex(maps.roughness, .raw), maps.tileSize, maps.baseRoughness)
        textures[key] = set
        return set
    }

    private func setAssets(_ project: Project) {
        let mat = project.importedMaterials ?? [:]
        let models = project.importedModels ?? [:]
        if mat != materialAssets {
            materialAssets = mat
            materialCache.removeAll()
        }
        if models != modelAssets {
            modelAssets = models
            modelTemplates.removeAll()
        }
    }

    private func importedMaterial(_ asset: ImportedMaterial, ref: MatRef) -> PhysicallyBasedMaterial? {
        func texture(_ data: Data?, _ semantic: TextureResource.Semantic) -> MaterialParameters.Texture? {
            guard let data, let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let resource = try? TextureResource(image: image, options: .init(semantic: semantic, mipmapsMode: .allocateAndGenerateAll)) else { return nil }
            return .init(resource, sampler: Self.repeatSampler)
        }
        guard let albedo = texture(asset.albedo, .color) else { return nil }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: ref.tint.map { NSColor(hex: $0) } ?? .white, texture: albedo)
        m.roughness = .init(floatLiteral: 0.78)
        if let normal = texture(asset.normal, .normal) { m.normal = .init(texture: normal) }
        if let roughness = texture(asset.roughness, .raw) { m.roughness = .init(scale: 1, texture: roughness) }
        let tile = Float(max(0.01, asset.tileSize * (ref.scale ?? 1)))
        m.textureCoordinateTransform = .init(offset: .zero, scale: SIMD2(1 / tile, 1 / tile), rotation: Float((ref.rot ?? 0) * .pi / 180))
        return m
    }

    /// A catalog material with its procedural textures, tint, rotation and scale.
    func material(_ ref: MatRef, varied: Bool = false, snow: Double = 0) -> PhysicallyBasedMaterial {
        let key = "ref|\(ref.id)|\(ref.tint ?? "")|\(ref.rot ?? 0)|\(ref.scale ?? 1)|\(varied)|\(snow)"
        if let m = materialCache[key] { return m }
        if let asset = materialAssets[ref.id], let m = importedMaterial(asset, ref: ref) {
            materialCache[key] = m
            return m
        }
        let def = Catalog.shared.material(ref.id)
        guard let t = Self.textureSet(ref.id, varied: varied, snow: snow) else {
            return material(Catalog.shared.color(of: ref), roughness: Float(def?.roughness ?? 0.85))
        }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: ref.tint.map { NSColor(hex: $0) } ?? .white, texture: .init(t.0, sampler: Self.repeatSampler))
        if let n = t.1 { m.normal = .init(texture: .init(n, sampler: Self.repeatSampler)) }
        if let r = t.2 { m.roughness = .init(scale: Float(t.4), texture: .init(r, sampler: Self.repeatSampler)) }
        else { m.roughness = .init(floatLiteral: Float(t.4)) }
        let cat = def?.category ?? ""
        if cat.contains("metal") || ref.id.contains("metal") { m.metallic = 0.6 }
        if ref.id.hasPrefix("glass") {
            m.blending = .transparent(opacity: .init(floatLiteral: 0.35))
            m.metallic = 0.2
        }
        let tile = Float(max(0.01, t.3 * (ref.scale ?? 1)))
        m.textureCoordinateTransform = .init(offset: .zero, scale: SIMD2(1 / tile, 1 / tile), rotation: Float((ref.rot ?? 0) * .pi / 180))
        materialCache[key] = m
        return m
    }

    // MARK: - Scene

    /// Builds every object. Returns the root entity.
    func build(_ project: Project) -> Entity {
        let root = Entity()
        root.name = "design"
        setAssets(project)
        site = SiteModel(project)
        lighting = LightingState(project)
        PlantModels.season = project.env.season
        root.addChild(ground(project))
        root.addChild(lights(for: project))
        for o in project.objects where !o.isHidden {
            if let e = entity(for: o, project: project) {
                e.name = o.id
                e.position.y += Float(baseOffset(o))
                root.addChild(e)
            }
        }
        if let snow = fallingSnow(project) { root.addChild(snow) }
        if let wildlife = animatedWildlife(project) { root.addChild(wildlife) }
        return root
    }

    /// Plants and items: built on their own and lifted onto whatever surface is under them, so
    /// they don't depend on each other.
    private static func isPlaced(_ o: DesignObject) -> Bool {
        switch o {
        case .plant, .item: true
        default: false
        }
    }

    /// Areas whose surface height may have changed between two world states, or nil when
    /// anything could have (terrain, site, environment, background, or sculpting objects).
    private static func changedAreas(from old: WorldKey, to new: WorldKey) -> [Rect2]? {
        guard old.site == new.site, old.terrain == new.terrain, old.background == new.background,
              old.env == new.env, old.customMaterials == new.customMaterials else { return nil }
        var before: [String: DesignObject] = [:]
        for o in old.objects { before[o.id] = o }
        var areas: [Rect2] = []
        var after = Set<String>()
        func add(_ o: DesignObject) -> Bool {
            // Terrain points and lines reshape the ground well beyond their own bounds.
            if o.type == "terrainPoint" || o.type == "terrainLine" { return false }
            if let b = o.bounds { areas.append(Rect2(minX: b.minX - 3, minY: b.minY - 3, maxX: b.maxX + 3, maxY: b.maxY + 3)) }
            return true
        }
        for o in new.objects {
            after.insert(o.id)
            if let prev = before[o.id] {
                if prev != o { guard add(prev), add(o) else { return nil } }
            } else {
                guard add(o) else { return nil }
            }
        }
        for o in old.objects where !after.contains(o.id) { guard add(o) else { return nil } }
        return areas
    }

    private static func needsReseat(_ o: DesignObject, _ areas: [Rect2]?) -> Bool {
        guard let areas else { return true }
        let p: Vec2
        switch o {
        case .plant(let pl): p = Vec2(pl.x, pl.y)
        case .item(let i): guard i.autoElevate else { return false }; p = Vec2(i.x, i.y)
        default: return true
        }
        return areas.contains { p.x >= $0.minX && p.x <= $0.maxX && p.y >= $0.minY && p.y <= $0.maxY }
    }

    /// Objects with nothing to draw in 3D.
    private static func isDrawn(_ o: DesignObject) -> Bool {
        !["markup", "section", "label"].contains(o.type)
    }

    /// Updates the live scene for a changed project, rebuilding only what the change touches,
    /// and returns the root (the same entity every time).
    ///
    /// - Terrain, site, environment, background or any non-plant, non-item object changed:
    ///   the ground, lights and those objects are rebuilt (they depend on each other through
    ///   grading and surface heights). Plants and items keep their entities and are re-seated.
    /// - Otherwise only plants and items whose values changed are rebuilt.
    func update(_ project: Project) -> Entity {
        let root: Entity
        if let r = liveRoot {
            root = r
        } else {
            root = Entity()
            root.name = "design"
            liveRoot = root
            livePlacedGroup.name = "placed"
            root.addChild(livePlacedGroup)
        }
        let key = WorldKey(site: project.site, terrain: project.terrain, background: project.background, env: project.env.sceneKey,
                           customMaterials: project.customMaterials, materials: project.importedMaterials, models: project.importedModels,
                           objects: project.objects.filter { !Self.isPlaced($0) && Self.isDrawn($0) })
        let tk = Date()
        let worldChanged = key != liveWorld
        // Plants and items to re-seat on their surfaces: all of them, or only those near the
        // objects that changed (nil means all).
        let reseat: [Rect2]? = worldChanged ? liveWorld.flatMap { Self.changedAreas(from: $0, to: key) } : []
        Self.debugTimes["compare", default: 0] += Date().timeIntervalSince(tk)
        setAssets(project)
        site = SiteModel(project)
        lighting = LightingState(project)
        if worldChanged {
            // Plants follow the season; fixtures and fire follow the time and light settings.
            if liveWorld?.env != key.env || liveWorld?.customMaterials != key.customMaterials || liveWorld?.materials != key.materials || liveWorld?.models != key.models {
                livePlaced.removeAll()
                livePlacedGroup.children.removeAll()
            }
            PlantModels.season = project.env.season
            liveWorld = key
            liveWorldGroup.removeFromParent()
            let g = Entity()
            g.name = "world"
            var t0 = Date()
            g.addChild(ground(project))
            if let snow = fallingSnow(project) { g.addChild(snow) }
            if let wildlife = animatedWildlife(project) { g.addChild(wildlife) }
            Self.debugTimes["ground", default: 0] += Date().timeIntervalSince(t0)
            for o in key.objects where !o.isHidden {
                t0 = Date()
                defer { Self.debugTimes[o.type, default: 0] += Date().timeIntervalSince(t0) }
                if let e = entity(for: o, project: project) {
                    e.name = o.id
                    e.position.y += Float(baseOffset(o))
                    g.addChild(e)
                }
            }
            liveWorldGroup = g
            root.addChild(g)
        }
        let tl = Date()
        root.children.first { $0.name == "lights" }?.removeFromParent()
        root.addChild(lights(for: project))
        Self.debugTimes["lights", default: 0] += Date().timeIntervalSince(tl)
        // Plants and items.
        let tp = Date()
        defer { Self.debugTimes["placed", default: 0] += Date().timeIntervalSince(tp) }
        var seen = Set<String>()
        hasPendingWork = false
        for o in project.objects where Self.isPlaced(o) && !o.isHidden {
            seen.insert(o.id)
            if var cached = livePlaced[o.id], cached.object == o {
                if worldChanged, Self.needsReseat(o, reseat) {
                    cached.entity.position.y = cached.baseY + Float(baseOffset(o))
                    livePlaced[o.id] = cached
                }
                continue
            }
            if Date().timeIntervalSince(tp) > placedBudget {
                hasPendingWork = true
                continue
            }
            livePlaced[o.id]?.entity.removeFromParent()
            livePlaced[o.id] = nil
            guard let e = entity(for: o, project: project) else { continue }
            e.name = o.id
            let baseY = e.position.y
            e.position.y = baseY + Float(baseOffset(o))
            livePlacedGroup.addChild(e)
            livePlaced[o.id] = Placed(object: o, entity: e, baseY: baseY)
        }
        for id in livePlaced.keys where !seen.contains(id) {
            livePlaced[id]?.entity.removeFromParent()
            livePlaced[id] = nil
        }
        return root
    }

    /// The background image (aerial photo or plot plan) draped over the terrain.
    private func backgroundDrape(_ bg: BackgroundImage, terrain t: TerrainField, cutouts: WaterCutouts) -> Entity? {
        guard let data = bg.imageData, let img = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let tex = try? TextureResource.generate(from: img, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll)) else { return nil }
        let w = Double(img.width) * bg.scale, h = Double(img.height) * bg.scale
        let ang = bg.rotation * .pi / 180
        // Image coordinates (0...1) of a plan point, measured from the top-left corner.
        func uv(_ x: Double, _ y: Double) -> (Double, Double) {
            let dx = x - bg.x, dy = y - bg.y
            let lx = dx * cos(ang) + dy * sin(ang), ly = -dx * sin(ang) + dy * cos(ang)
            return (lx / w, -ly / h)
        }
        // Reuse the terrain grid's own vertices so the photo follows the ground exactly.
        let g = t.grid
        var m = MeshData()
        var index: [Int: UInt32] = [:]
        func vertex(_ i: Int, _ j: Int) -> UInt32 {
            let k = j * g.nx + i
            if let v = index[k] { return v }
            let x = t.xAt(i), y = t.yAt(j)
            let (u, v) = uv(x, y)
            m.positions.append(SIMD3(Float(x), Float(Double(t.h[t.idx(i, j)]) + 0.01), Float(-y)))
            m.normals.append([0, 1, 0])
            m.uvs.append(SIMD2(Float(u), Float(1 - v)))
            index[k] = UInt32(m.positions.count - 1)
            return UInt32(m.positions.count - 1)
        }
        for j in 0..<(g.ny - 1) {
            for i in 0..<(g.nx - 1) {
                let (u0, v0) = uv(t.xAt(i), t.yAt(j)), (u1, v1) = uv(t.xAt(i + 1), t.yAt(j + 1))
                guard min(u0, u1) >= 0, max(u0, u1) <= 1, min(v0, v1) >= 0, max(v0, v1) <= 1 else { continue }
                let a = vertex(i, j), b = vertex(i + 1, j), c = vertex(i + 1, j + 1), d = vertex(i, j + 1)
                let bounds = Rect2(minX: t.xAt(i), minY: t.yAt(j), maxX: t.xAt(i + 1), maxY: t.yAt(j + 1))
                let cuts = cutouts.rings(over: bounds)
                if cuts.isEmpty { m.indices += [a, b, c, a, c, d] }
                else {
                    cutouts.appendTriangle(a, b, c, cuts: cuts, to: &m)
                    cutouts.appendTriangle(a, c, d, cuts: cuts, to: &m)
                }
            }
        }
        guard let mesh = m.resource() else { return nil }
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: NSColor(white: 1, alpha: CGFloat(bg.opacity)), texture: .init(tex))
        mat.roughness = .init(floatLiteral: 1)
        if bg.opacity < 0.99 { mat.blending = .transparent(opacity: .init(floatLiteral: Float(bg.opacity))) }
        let e = ModelEntity(mesh: mesh, materials: [mat])
        e.components.set(GroundingShadowComponent(castsShadow: false, receivesShadow: true))
        return e
    }

    /// New lights for a different time of day (video keys with their own time), without rebuilding objects.
    func relight(_ p: Project) -> Entity {
        lighting = LightingState(p)
        return lights(for: p)
    }

    /// Height added to an object's entity so it sits on the terrain (builders work relative to
    /// the ground under the object).
    private func baseOffset(_ o: DesignObject) -> Double {
        switch o {
        case .house(let h): site.houseGround(h)
        case .hardscape, .deck, .planter: 0 // built at absolute heights
        case .custom(let c): c.decal == nil ? site.ref(c.id, c.points, holes: c.holes, mode: c.elevationMode) : 0
        case .pergola(let g): site.ref(g.id, g.points, mode: g.elevationMode)
        case .stairs(let s): site.stairsTop(s) - s.topElevation
        case .kitchen(let k): site.kitchenBase(k) - k.baseElevation
        case .plant(let p): site.surfaceAt(p.x, p.y, excluding: p.id)
        case .item(let i): i.autoElevate ? site.surfaceAt(i.x, i.y, excluding: i.id) : 0
        default: 0
        }
    }

    private func ground(_ p: Project) -> Entity {
        let root = Entity()
        var t0 = Date()
        func mark(_ k: String) { Self.debugTimes["ground." + k, default: 0] += Date().timeIntervalSince(t0); t0 = Date() }
        let mat = groundMaterial(p, p.terrain.material)
        let cutouts = WaterCutouts(p)
        let groundType = Catalog.shared.material(p.terrain.material.id)?.category ?? ""
        let variedUV = p.env.groundVariation == true && ["grass", "mulch", "gravel", "soil", "sand"].contains(groundType)
        if let mesh = Mesh.terrain(site.terrain, cutouts: cutouts, variedUV: variedUV) {
            let e = ModelEntity(mesh: mesh, materials: [mat])
            e.name = "Landscape Logics terrain"
            e.components.set(GroundingShadowComponent(castsShadow: false, receivesShadow: true))
            root.addChild(e)
        }
        mark("terrain mesh")
        let t = site.terrain
        if let bg = p.background, bg.visible, bg.show3d, let drape = backgroundDrape(bg, terrain: t, cutouts: cutouts) { root.addChild(drape) }
        // Painted ground cover, draped just above the terrain.
        for (i, region) in TerrainEdit.paintRegions(p).enumerated() {
            let lift = 0.008 + 0.002 * Double(i)
            if let m = Mesh.slab(Polygon.group(region.rings).flatMap(cutouts.subtract), top: { t.heightAt($0, $1) + lift }, bottom: nil, terrain: t) {
                let e = ModelEntity(mesh: m, materials: [groundMaterial(p, MatRef(region.material))])
                e.components.set(GroundingShadowComponent(castsShadow: false, receivesShadow: true))
                root.addChild(e)
            }
        }
        mark("paint")
        if let tufts = lawnGrassTufts(p, cutouts: cutouts) { root.addChild(tufts) }
        mark("grass")
        // A wide flat apron to the horizon, just under the terrain's lowest edge.
        let s = p.site
        let (mn, _) = site.terrain.minMax()
        let apron: ModelEntity
        if !cutouts.isEmpty {
            let perimeter = PathOps.rect(s.x - 300, s.y - 300, s.x + s.width + 300, s.y + s.depth + 300).map(\.vec)
            let siteRing = PathOps.rect(s.x, s.y, s.x + s.width, s.y + s.depth).map(\.vec)
            let ring = Mesh.shape(perimeter, holes: [siteRing])
            apron = ModelEntity(mesh: Mesh.slab([ring], top: { _, _ in mn - 0.07 }, bottom: nil) ?? .generatePlane(width: 1, depth: 1), materials: [apronMaterial(p)])
        } else {
            apron = ModelEntity(mesh: Mesh.box(SIMD3(Float(s.width + 600), 0.1, Float(s.depth + 600))), materials: [apronMaterial(p)])
            apron.position = SIMD3(Float(s.x + s.width / 2), Float(mn - 0.12), Float(-(s.y + s.depth / 2)))
        }
        apron.name = "apron"
        apron.components.set(GroundingShadowComponent(castsShadow: false, receivesShadow: true))
        root.addChild(apron)
        mark("apron")
        // The neighborhood depends only on these, so edits to the design reuse it.
        let key = SurroundingsKey(env: p.env.sceneKey, site: p.site, material: p.terrain.material, groundY: mn - 0.07)
        if let cached = surroundingsCache, cached.key == key {
            cached.entity.removeFromParent()
            root.addChild(cached.entity)
        } else {
            let e = surroundings(p, groundY: mn - 0.07)
            surroundingsCache = (key, e)
            root.addChild(e)
        }
        mark("surroundings")
        return root
    }

    private func entity(for o: DesignObject, project: Project) -> Entity? {
        switch o {
        case .house(let h): house(h)
        case .hardscape(let h): h.water.map { waterBasin(h, water: $0) } ?? h.road.map { roadSurface(h, $0) } ?? hardscapeSlab(h)
        case .deck(let d): deckFull(d, stairsAndRailing: deck(d))
        case .planter(let p): planterSlab(p)
        case .custom(let c): custom(c)
        case .pergola(let g): pergola(g)
        case .wall(let w): wall(w)
        case .stairs(let s): stairs(s)
        case .kitchen(let k): kitchen(k)
        case .plant(let p): plant(p, scale: project.plantScale(p))
        case .item(let i): item(i)
        case .other("stringLights", let raw): stringLights(raw)
        case .other("measure", _): Measurements.showsIn3D(o) ? Measurements.ends(o).map { measurement($0, units: project.units) } : nil
        default: nil
        }
    }

    func model(_ mesh: MeshResource, _ mat: PhysicallyBasedMaterial, shadows: Bool = true) -> ModelEntity {
        let e = ModelEntity(mesh: mesh, materials: [mat])
        if shadows { e.components.set(GroundingShadowComponent(castsShadow: true, receivesShadow: true)) }
        return e
    }

    // MARK: - Object builders

    func house(_ h: HouseObj) -> Entity {
        let e = Entity()
        let outline = PathMath.tessellate(h.points, closed: true)
        let top = h.floorHeight + h.wallHeight
        if h.roofOnly {
            for p in outline {
                let post = model(Mesh.box(SIMD3(Float(h.postSize), Float(top), Float(h.postSize))), material(h.trim))
                post.position = SIMD3(Float(p.x), Float(top / 2), Float(-p.y))
                e.addChild(post)
            }
        } else {
            let baseGround = site.houseGround(h)
            let minGround = outline.map { site.terrain.heightAt($0.x, $0.y) }.min() ?? baseGround
            let foundationBot = min(-0.6, minGround - baseGround - 0.35)
            if let m = Mesh.prism(outline, bottom: foundationBot, top: h.floorHeight) { e.addChild(model(m, material(h.foundation))) }
            if let m = facadeWalls(h, outline: outline, top: top) { e.addChild(model(m, material(h.wall))) }
        }
        addRoof(h, top: top, to: e)
        if !h.roofOnly {
            addFoundationAO(h, to: e)
            addFacadeTrim(h, to: e)
            addOpenings(h, to: e)
        }
        return e
    }

    private func deck(_ d: DeckObj) -> Entity {
        let e = Entity()
        let outline = PathMath.tessellate(d.points, closed: true)
        let surface = d.height
        e.addChild(deckStairs(d, outline: outline, groundRef: 0))
        if d.railing.enabled {
            let mat = material(d.railing.color, roughness: 0.6)
            let houses = site.project.objects.compactMap { o -> [Vec2]? in
                if case .house(let h) = o, h.hidden != true { return PathMath.tessellate(h.points, closed: true) }
                return nil
            }
            let raw = d.points.count == outline.count
            for (i, a) in outline.enumerated() {
                if d.railing.skipEdges.contains(i) { continue }
                let b = outline[(i + 1) % outline.count]
                // No railing along a house wall.
                let mid = Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)
                if houses.contains(where: { Polygon.distanceToPolyline(mid, $0, closed: true) < 0.35 }) { continue }
                // Open the railing where stairs meet this edge.
                let len = hypot(b.x - a.x, b.y - a.y)
                var gaps: [(Double, Double)] = raw ? d.stairs.filter { $0.edge == i }.map { ($0.offset - $0.width / 2, $0.offset + $0.width / 2) }.sorted { $0.0 < $1.0 } : []
                gaps = gaps.map { (max(0, $0.0), min(len, $0.1)) }
                var runs: [(Double, Double)] = []
                var t0 = 0.0
                for g in gaps { if g.0 > t0 { runs.append((t0, g.0)) }; t0 = max(t0, g.1) }
                if t0 < len { runs.append((t0, len)) }
                for r in runs where r.1 - r.0 > 0.05 {
                    let p = Vec2(a.x + (b.x - a.x) * r.0 / len, a.y + (b.y - a.y) * r.0 / len)
                    let q = Vec2(a.x + (b.x - a.x) * r.1 / len, a.y + (b.y - a.y) * r.1 / len)
                    e.addChild(beam(p, q, y: surface + d.railing.height, width: 0.09, height: 0.05, mat))
                    e.addChild(beam(p, q, y: surface + 0.1, width: 0.05, height: 0.05, mat))
                    for pp in posts(p, q, spacing: 1.8) {
                        let post = model(Mesh.box(SIMD3(0.09, Float(d.railing.height), 0.09)), mat)
                        post.position = SIMD3(Float(pp.x), Float(surface + d.railing.height / 2), Float(-pp.y))
                        e.addChild(post)
                    }
                }
            }
        }
        return e
    }

    private func custom(_ c: CustomObj) -> Entity? {
        if let decal = c.decal { return projectedDecal(c, decal: decal) }
        guard let model = modeledSolid(c) else { return nil }
        if c.fire == true {
            let root = Entity()
            root.addChild(model)
            root.addChild(fireGlow(at: PreparedShape(points: c.points).centroid, y: c.elevation + c.height, size: 0.4))
            return root
        }
        return model
    }

    private func pergola(_ g: PergolaObj) -> Entity {
        let e = Entity()
        let wood = material(g.material)
        let outline = PathMath.tessellate(g.points, closed: true)
        let base = g.baseElevation
        for p in outline {
            let post = model(Mesh.box(SIMD3(Float(g.posts.size), Float(g.height), Float(g.posts.size))), wood)
            post.position = SIMD3(Float(p.x), Float(base + g.height / 2), Float(-p.y))
            e.addChild(post)
        }
        let beamY = base + g.height + g.beams.depth / 2
        for (i, a) in outline.enumerated() {
            e.addChild(beam(a, outline[(i + 1) % outline.count], y: beamY, width: g.beams.width * (g.beams.double ? 3 : 1), height: g.beams.depth, wood))
        }
        // Rafters across the outline's bounding box in the rafter direction, clipped to the box.
        if let box = Rect2(outline) {
            let a = (g.angle + 90) * .pi / 180
            let d = Vec2(cos(a), sin(a)), n = Vec2(-d.y, d.x)
            let c = box.center
            let half = hypot(box.width, box.height) / 2
            var t = -half
            let y = base + g.height + g.beams.depth + g.rafters.depth / 2
            while t <= half {
                let o = Vec2(c.x + n.x * t, c.y + n.y * t)
                if let seg = clipToPolygon(Vec2(o.x - d.x * half, o.y - d.y * half), Vec2(o.x + d.x * half, o.y + d.y * half), outline, extend: g.rafters.overhang) {
                    e.addChild(beam(seg.0, seg.1, y: y, width: g.rafters.width, height: g.rafters.depth, wood))
                }
                t += max(0.15, g.rafters.spacing)
            }
        }
        return e
    }

    private func wall(_ w: WallObj) -> Entity {
        let e = Entity()
        let pts = PathMath.tessellate(w.points, closed: w.closed)
        let segs = w.closed ? pts.count : pts.count - 1
        guard segs > 0 else { return e }
        let mat: PhysicallyBasedMaterial = switch w.kind {
        case .fence, .railing: material(w.fence.color, roughness: 0.8)
        case .hedge: material("#2e5a28", roughness: 0.95)
        default: material(w.material)
        }
        if let body = mitredWall(w, pts: pts, mat: mat) {
            e.addChild(body)
            e.addChild(gates(w, pts: pts))
            e.addChild(pillars(w, pts: pts))
            return e
        }
        for i in 0..<segs {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            // Each run steps with the ground: its base is the lower end, and the body reaches down
            // to cover the slope under the higher end.
            let ba = site.wallBaseAt(w, a.x, a.y), bb = site.wallBaseAt(w, b.x, b.y)
            let base = w.follow == "level" ? ba : min(ba, bb)
            let drop = w.follow == "level" ? 0.3 : abs(ba - bb) + 0.3
            switch w.kind {
            case .fence, .railing:
                e.addChild(fenceRun(w, a, b, base: base, drop: drop))
            default:
                let len = hypot(b.x - a.x, b.y - a.y) + (w.kind == .hedge ? 0 : w.thickness)
                let bodyH = w.height + (w.kind == .hedge ? 0 : drop)
                let body = SIMD3(Float(len), Float(bodyH), Float(w.thickness))
                let box = model(w.kind == .hedge ? .generateBox(size: body, cornerRadius: Float(w.thickness / 3)) : Mesh.box(body), mat)
                place(box, a, b, y: base + w.height - bodyH / 2)
                e.addChild(box)
                if w.cap.enabled {
                    let capMesh = Mesh.box(SIMD3(Float(len + 2 * w.cap.overhang), Float(w.cap.height), Float(w.thickness + 2 * w.cap.overhang)))
                    let cap = model(capMesh, material(w.cap.material))
                    place(cap, a, b, y: base + w.height + w.cap.height / 2)
                    e.addChild(cap)
                }
            }
        }
        e.addChild(gates(w, pts: pts))
        e.addChild(pillars(w, pts: pts))
        return e
    }

    private func stairs(_ s: StairsObj) -> Entity {
        let e = Entity()
        let d = Vec2(cos(s.rotation), sin(s.rotation))
        let mat = material(s.material)
        for i in 0..<max(1, s.steps) {
            let top = s.topElevation - Double(i) * s.riser
            guard top > 0.005 else { break }
            let mid = Double(i) * s.tread + s.tread / 2
            let c = Vec2(s.x + d.x * mid, s.y + d.y * mid)
            let step = model(Mesh.box(SIMD3(Float(s.tread), Float(top), Float(s.width))), mat)
            step.position = SIMD3(Float(c.x), Float(top / 2), Float(-c.y))
            step.orientation = simd_quatf(angle: Float(s.rotation), axis: [0, 1, 0])
            e.addChild(step)
        }
        return e
    }

    private func kitchen(_ k: KitchenObj) -> Entity {
        let e = Entity()
        let line = PathMath.tessellate(k.points, closed: false)
        guard line.count > 1 else { return e }
        let sign: Double = k.side == "left" ? 1 : -1
        for i in 0..<(line.count - 1) {
            let a = line[i], b = line[i + 1]
            let l = max(1e-9, hypot(b.x - a.x, b.y - a.y))
            let n = Vec2(-(b.y - a.y) / l * sign, (b.x - a.x) / l * sign)
            let off = Vec2(n.x * k.depth / 2, n.y * k.depth / 2)
            let a2 = Vec2(a.x + off.x, a.y + off.y), b2 = Vec2(b.x + off.x, b.y + off.y)
            let base = model(Mesh.box(SIMD3(Float(l), Float(k.height - k.counterThickness), Float(k.depth))), material(k.base))
            place(base, a2, b2, y: k.baseElevation + (k.height - k.counterThickness) / 2)
            e.addChild(base)
            let top = model(Mesh.box(SIMD3(Float(l + 2 * k.overhang), Float(k.counterThickness), Float(k.depth + 2 * k.overhang))), material(k.counter))
            place(top, a2, b2, y: k.baseElevation + k.height - k.counterThickness / 2)
            e.addChild(top)
        }
        return e
    }

    private func plant(_ p: PlantObj, scale: Double) -> Entity {
        // Procedural model (Plants/PlantModels.swift), shared geometry per species and seed variant.
        let seed = p.seed.isFinite ? Int(truncatingIfNeeded: Int64(abs(p.seed).truncatingRemainder(dividingBy: 1e9))) : 0
        let e = PlantModels.entity(species: p.species, seed: seed, scale: scale, season: PlantModels.season,
                                   quality: PlantModels.quality, tint: p.tint)
        let crown = Float(max(0.1, min(4, p.crownScale ?? 1)))
        e.scale *= SIMD3(crown, 1, crown)
        if let def = Catalog.shared.plant(p.species) {
            let shadowR = max(0.28, min(3.8, def.spread * scale * Double(crown) * 0.42))
            if let disc = contactShadowDisc(radius: shadowR, opacity: 0.36) {
                // Counter-scale so the shadow stays cleanly circular and proportional in world space.
                disc.scale = SIMD3(Float(shadowR) / max(0.01, e.scale.x), 1 / max(0.01, e.scale.y), Float(shadowR) / max(0.01, e.scale.z))
                disc.position.y = 0.015 / max(0.01, e.scale.y)
                e.addChild(disc)
            }
        }
        e.position = SIMD3(Float(p.x), Float(p.elevation), Float(-p.y))
        e.orientation = simd_quatf(angle: Float(p.rotation), axis: [0, 1, 0])
        return e
    }

    private func item(_ i: ItemObj) -> Entity {
        // Procedural model (Items/ItemModels.swift), shared geometry per item and colors. Lamp
        // parts glow in the fixture's light color when lights are on.
        let def = Catalog.shared.item(i.item)
        let glow: String? = lighting.lightsOn && i.light?.on != false
            ? (i.light?.color ?? def?.light?.objectValue?["color"]?.stringValue ?? "#ffd8a8") : nil
        let e = Entity()
        if let id = i.modelAsset, let model = importedModel(id) {
            if i.animateModel == true {
                func play(_ node: Entity) {
                    if let animation = node.availableAnimations.first { node.playAnimation(animation.repeat()) }
                    else { node.children.forEach(play) }
                }
                play(model)
            }
            let bounds = model.visualBounds(relativeTo: nil)
            model.position -= [bounds.center.x, bounds.min.y, bounds.center.z]
            let group = Entity()
            group.scale = SIMD3(repeating: Float(max(0.01, i.scale)))
            group.addChild(model)
            e.addChild(group)
        } else {
            e.addChild(ItemModels.entity(item: i.item, colors: i.colors, scale: i.scale, glow: glow))
        }
        if let def = Catalog.shared.item(i.item), def.size.count >= 2 {
            let footprint = max(def.size[0], def.size[1]) * i.scale
            if footprint > 0.25, let disc = contactShadowDisc(radius: footprint * 0.52, opacity: 0.32, yOffset: 0.012) {
                e.addChild(disc)
            }
        }
        e.position = SIMD3(Float(i.x), Float(i.elevation), Float(-i.y))
        e.orientation = simd_quatf(angle: Float(i.rotation), axis: [0, 1, 0])
        if lighting.fireOn, let f = def?.fire?.objectValue {
            var p: [Double] = [0, 0.3, 0]
            if case .array(let a)? = f["pos"], a.count == 3 { p = a.map { ($0.doubleValue ?? 0) * i.scale } }
            let size = (f["radius"]?.doubleValue ?? 0.3) * 1.4 * i.scale
            let flame = fireGlow(at: Vec2(0, 0), y: p[1], size: size, local: true)
            flame.position.x = Float(p[0])
            flame.position.z = Float(p[2])
            e.addChild(flame)
        }
        return e
    }

    // MARK: - Helpers

    func fireGlow(at p: Vec2, y: Double, size: Double, local: Bool = false) -> Entity {
        var m = UnlitMaterial(color: NSColor(srgbRed: 1, green: 0.55, blue: 0.15, alpha: 1))
        m.blending = .transparent(opacity: 0.9)
        let e = ModelEntity(mesh: .generateCone(height: Float(size * 1.4), radius: Float(size / 2)), materials: [m])
        e.position = local ? SIMD3(0, Float(y + size * 0.7), 0) : SIMD3(Float(p.x), Float(y + size * 0.7), Float(-p.y))
        return e
    }

    /// A box from a to b (plan) centered at height y.
    func beam(_ a: Vec2, _ b: Vec2, y: Double, width: Double, height: Double, _ mat: PhysicallyBasedMaterial) -> ModelEntity {
        let len = hypot(b.x - a.x, b.y - a.y)
        let e = model(Mesh.box(SIMD3(Float(len), Float(height), Float(width))), mat)
        place(e, a, b, y: y)
        return e
    }

    /// Positions an entity whose local x axis should run from a to b (plan).
    private func importedModel(_ id: String) -> Entity? {
        if let cached = modelTemplates[id] { return cached.clone(recursive: true) }
        guard let data = modelAssets[id]?.usdz else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent("model.usdz")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file)
            let entity = try Entity.load(contentsOf: file)
            modelTemplates[id] = entity
            return entity.clone(recursive: true)
        } catch { return nil }
    }

    func place(_ e: Entity, _ a: Vec2, _ b: Vec2, y: Double) {
        e.position = SIMD3(Float((a.x + b.x) / 2), Float(y), Float(-(a.y + b.y) / 2))
        e.orientation = simd_quatf(angle: Float(atan2(b.y - a.y, b.x - a.x)), axis: [0, 1, 0])
    }

    private func posts(_ a: Vec2, _ b: Vec2, spacing: Double) -> [Vec2] {
        let len = hypot(b.x - a.x, b.y - a.y)
        let n = max(1, Int((len / max(0.3, spacing)).rounded(.up)))
        return (0...n).map { k in Vec2(a.x + (b.x - a.x) * Double(k) / Double(n), a.y + (b.y - a.y) * Double(k) / Double(n)) }
    }

    /// The part of segment a-b inside a polygon (first entry to last exit), extended by `extend` at both ends.
    func clipToPolygon(_ a: Vec2, _ b: Vec2, _ poly: [Vec2], extend: Double) -> (Vec2, Vec2)? {
        var ts: [Double] = []
        let dx = b.x - a.x, dy = b.y - a.y
        for i in poly.indices {
            let p = poly[i], q = poly[(i + 1) % poly.count]
            let ex = q.x - p.x, ey = q.y - p.y
            let den = dx * ey - dy * ex
            guard abs(den) > 1e-12 else { continue }
            let t = ((p.x - a.x) * ey - (p.y - a.y) * ex) / den
            let u = ((p.x - a.x) * dy - (p.y - a.y) * dx) / den
            if t >= 0, t <= 1, u >= 0, u <= 1 { ts.append(t) }
        }
        guard let t0 = ts.min(), let t1 = ts.max(), t1 - t0 > 1e-6 else { return nil }
        let len = hypot(dx, dy)
        let e = extend / len
        let s0 = t0 - e, s1 = t1 + e
        return (Vec2(a.x + dx * s0, a.y + dy * s0), Vec2(a.x + dx * s1, a.y + dy * s1))
    }
}

extension ProjectEnvironment {
    /// The settings that change what the scene builder makes. Fog is a post-process in the
    /// live view. Fog and exposure do not affect scene geometry.
    var sceneKey: ProjectEnvironment {
        var e = self
        e.fog = 0
        e.exposure = 1
        e.importedSky = nil
        return e
    }
}
