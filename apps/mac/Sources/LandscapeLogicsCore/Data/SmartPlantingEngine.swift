// Smart Auto-Populate Planting Bed & Space-Along-Path Engine.
// Generates horticulturally sound, 3-tier layered, drift-grouped, collision-free planting designs
// across 8 curated styles, 5 layout patterns, USDA hardiness zones, live Sun-Hours Shade Map
// microclimate matching, budget caps, 4-season color balancing, and custom species pinning.
// Also provides precision Space-Along-Path placement for lights, hedges, borders, and items.

import Foundation

// MARK: - Smart Planting Options

public enum PlantingStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case pollinatorNative
    case modernMinimalist
    case fourSeasonCottage
    case evergreenFoundation
    case shadeWoodland
    case droughtXeriscape
    case poolsideResort
    case privacyBuffer

    public var id: Self { self }

    public var label: String {
        switch self {
        case .pollinatorNative: "Pollinator & Native Meadow"
        case .modernMinimalist: "Modern Architectural"
        case .fourSeasonCottage: "Four-Season Cottage & Hydrangea"
        case .evergreenFoundation: "Low-Maintenance Evergreen"
        case .shadeWoodland: "Shade Woodland Sanctuary"
        case .droughtXeriscape: "Drought-Tolerant / Xeriscape"
        case .poolsideResort: "Poolside & Resort Clean-Drop"
        case .privacyBuffer: "Privacy Screen & Buffer"
        }
    }

    public var subtitle: String {
        switch self {
        case .pollinatorNative: "Native perennials, ornamental grasses & bee/butterfly bloomers in sweeping drifts"
        case .modernMinimalist: "Clean evergreen structure, rhythmic grasses & sculpted focal accents"
        case .fourSeasonCottage: "Hydrangeas, roses, lavender & continuous multi-season floral color"
        case .evergreenFoundation: "Year-round curated greenery with minimal pruning and crisp edging"
        case .shadeWoodland: "Hostas, ferns, azaleas & dappled-shade understory layers"
        case .droughtXeriscape: "Low-water heat-hardy grasses, lavender, succulents & resilient natives"
        case .poolsideResort: "Clean-foliage evergreens, grasses & bold accents with no messy fruit or thorns"
        case .privacyBuffer: "Staggered evergreen backdrop screen softened with layered foreground shrubs"
        }
    }

    public var defaultPattern: PlantingPattern {
        switch self {
        case .pollinatorNative, .fourSeasonCottage, .shadeWoodland, .droughtXeriscape: .naturalDrifts
        case .modernMinimalist: .formalGrid
        case .evergreenFoundation, .privacyBuffer: .tieredStaggered
        case .poolsideResort: .specimenGroundcover
        }
    }

    public var defaultEvergreenRatio: Double {
        switch self {
        case .pollinatorNative: 0.25
        case .modernMinimalist: 0.65
        case .fourSeasonCottage: 0.35
        case .evergreenFoundation: 0.80
        case .shadeWoodland: 0.40
        case .droughtXeriscape: 0.45
        case .poolsideResort: 0.65
        case .privacyBuffer: 0.75
        }
    }
}

public enum PlantingPattern: String, CaseIterable, Identifiable, Codable, Sendable {
    case naturalDrifts
    case tieredStaggered
    case formalGrid
    case borderRibbon
    case specimenGroundcover

    public var id: Self { self }

    public var label: String {
        switch self {
        case .naturalDrifts: "Natural Drifts (Clumps of 3–5)"
        case .tieredStaggered: "Triangular / Staggered Tiers"
        case .formalGrid: "Formal Architectural Grid"
        case .borderRibbon: "Layered Ribbon Border"
        case .specimenGroundcover: "Focal Specimens + Groundcover"
        }
    }
}

public enum TierOrientation: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoFromStructures
    case centerOutIsland
    case northToSouth
    case southToNorth
    case eastToWest
    case westToEast
    case uniform

    public var id: Self { self }

    public var label: String {
        switch self {
        case .autoFromStructures: "Auto (Tall by House / Fence)"
        case .centerOutIsland: "Island Bed (Tall Center → Low Edge)"
        case .northToSouth: "Tall North → Low South"
        case .southToNorth: "Tall South → Low North"
        case .eastToWest: "Tall East → Low West"
        case .westToEast: "Tall West → Low East"
        case .uniform: "Uniform Mixed Height"
        }
    }
}

public enum PlantingSunMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoFromSunMap
    case fullSun
    case partSun
    case partShade
    case deepShade
    case any

    public var id: Self { self }

    public var label: String {
        switch self {
        case .autoFromSunMap: "Auto from Sun-Hours Shade Map"
        case .fullSun: "Full Sun (6+ hrs)"
        case .partSun: "Part Sun (4–6 hrs)"
        case .partShade: "Part Shade (2–4 hrs)"
        case .deepShade: "Deep Shade (< 2 hrs)"
        case .any: "Any Exposure"
        }
    }
}

public enum ContainerTier: String, CaseIterable, Identifiable, Codable, Sendable {
    case budget
    case standard
    case instantImpact

    public var id: Self { self }

    public var label: String {
        switch self {
        case .budget: "Starter / Budget (#1–#3 Gal)"
        case .standard: "Standard Nursery (#3–#5 Gal)"
        case .instantImpact: "Instant Impact (#7 Gal / 24\" Box)"
        }
    }
}

public struct AutoPopulateOptions: Equatable, Sendable {
    public var style: PlantingStyle = .fourSeasonCottage
    public var pattern: PlantingPattern = .naturalDrifts
    public var tierOrientation: TierOrientation = .autoFromStructures
    public var sunMode: PlantingSunMode = .autoFromSunMap
    public var containerTier: ContainerTier = .standard
    public var respectHardinessZone: Bool = true
    public var overrideZone: Int? = nil
    public var deerResistantOnly: Bool = false
    public var pollinatorFocus: Bool = false
    public var lowWaterOnly: Bool = false
    public var nativePreferred: Bool = false
    public var fourSeasonInterest: Bool = true
    public var includeAccentTrees: Bool = true
    /// Target evergreen backbone ratio (0...1).
    public var evergreenRatio: Double = 0.40
    /// Multiplier on mature spread: 0.7 = lush instant fill, 1.0 = mature spread, 1.25 = sparse.
    public var spacingFactor: Double = 0.90
    /// Inset from bed border in meters.
    public var edgeBufferM: Double = 0.35
    /// Max distinct species to keep palette cohesive (3...10).
    public var maxSpeciesCount: Int = 6
    /// Optional budget ceiling in USD.
    public var maxBudgetUSD: Double? = nil
    /// Hand-picked species that MUST be included in the bed.
    public var pinnedSpeciesIDs: [String] = []
    /// Species explicitly excluded from generation.
    public var excludedSpeciesIDs: [String] = []
    /// Whether existing plants inside the bed should be replaced.
    public var replaceExistingInBed: Bool = true
    /// Deterministic layout seed (bump to re-roll).
    public var seed: Int = 42

    public init() {}
}

public enum PlantingTierRole: String, Sendable {
    case backFocal = "Back / Focal"
    case midground = "Midground"
    case frontBorder = "Front Border"
}

public struct PaletteSpeciesSummary: Identifiable, Equatable, Sendable {
    public var id: String { speciesID }
    public var speciesID: String
    public var common: String
    public var botanical: String
    public var foliageHex: String
    public var flowerHex: String?
    public var container: String
    public var role: PlantingTierRole
    public var count: Int
    public var evergreen: Bool
    public var bloomMonths: [Int]
}

public struct AutoPopulateResult: Equatable, Sendable {
    public var plants: [PlantObj]
    public var palette: [PaletteSpeciesSummary]
    public var bedAreaM2: Double
    public var estimatedCostUSD: Double
    public var evergreenPercent: Double
    public var seasonCounts: (spring: Int, summer: Int, fall: Int, winter: Int)
    public var sunSummary: String
    public var removedExistingIDs: [String]

    public static func == (lhs: AutoPopulateResult, rhs: AutoPopulateResult) -> Bool {
        lhs.plants == rhs.plants
            && lhs.palette == rhs.palette
            && lhs.bedAreaM2 == rhs.bedAreaM2
            && lhs.estimatedCostUSD == rhs.estimatedCostUSD
            && lhs.sunSummary == rhs.sunSummary
            && lhs.removedExistingIDs == rhs.removedExistingIDs
    }
}

// MARK: - Deterministic Fast RNG

private final class SplitMix64 {
    private var state: UInt64
    init(seed: Int) {
        self.state = UInt64(bitPattern: Int64(seed)) ^ 0x9E3779B97F4A7C15
        if self.state == 0 { self.state = 0xDEADBEEF12345678 }
    }
    func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    func nextDouble() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
    func nextInt(_ upperBound: Int) -> Int {
        guard upperBound > 1 else { return 0 }
        return Int(next() % UInt64(upperBound))
    }
}

// MARK: - Smart Auto-Populate Engine

public enum SmartPlantingEngine {

    /// Returns all design objects eligible for Smart Auto-Populate (planting beds, planters, lawns, or custom closed shapes).
    public static func eligibleBeds(in project: Project) -> [(id: String, name: String, areaM2: Double, points: [PathPoint], holes: [[PathPoint]])] {
        var out: [(String, String, Double, [PathPoint], [[PathPoint]])] = []
        for obj in project.objects where !obj.isHidden {
            switch obj {
            case .hardscape(let h) where h.water == nil && (h.kind == .bed || h.kind == .lawn || h.kind == .gravel):
                let a = PathOps.area(h.points, holes: h.holes)
                if a > 0.5 {
                    let label = (h.name?.isEmpty == false ? h.name! : (h.kind == .bed ? "Planting Bed" : h.kind.rawValue.capitalized))
                    out.append((h.id, label, a, h.points, h.holes))
                }
            case .planter(let p):
                let a = PathOps.area(p.points, holes: p.holes)
                if a > 0.3 {
                    out.append((p.id, p.name?.isEmpty == false ? p.name! : "Raised Planter", a, p.points, p.holes))
                }
            default:
                break
            }
        }
        return out
    }

    /// Generates a rich, horticulturally structured planting layout inside the given bed polygon.
    public static func populateBed(
        bedID: String?,
        points: [PathPoint],
        holes: [[PathPoint]] = [],
        in project: Project,
        site: SiteModel,
        sunMap: SunHoursMap? = nil,
        options: AutoPopulateOptions = AutoPopulateOptions()
    ) -> AutoPopulateResult {
        let shape = PreparedShape(points: points, holes: holes)
        let areaM2 = PathOps.area(points, holes: holes)
        guard areaM2 > 0.25, shape.outer.count >= 3 else {
            return AutoPopulateResult(plants: [], palette: [], bedAreaM2: 0, estimatedCostUSD: 0, evergreenPercent: 0, seasonCounts: (0, 0, 0, 0), sunSummary: "Bed too small", removedExistingIDs: [])
        }

        let rng = SplitMix64(seed: options.seed)
        let activeSunMap: SunHoursMap? = options.sunMode == .autoFromSunMap
            ? (sunMap ?? SiteAnalysis.computeSunHours(project, site: site, season: .summer, resolution: 32))
            : nil

        // Identify existing plants inside this bed (either to replace or avoid colliding with)
        var existingInsideIDs: [String] = []
        var obstacleCircles: [(p: Vec2, r: Double)] = []
        let cat = Catalog.shared
        for case .plant(let p) in project.objects where p.hidden != true {
            let pt = Vec2(p.x, p.y)
            if shape.contains(pt) {
                existingInsideIDs.append(p.id)
                if !options.replaceExistingInBed {
                    let spread = cat.plant(p.species)?.spread ?? 1.0
                    obstacleCircles.append((pt, max(0.35, spread * 0.45)))
                }
            }
        }

        // Compute bed sun breakdown if using sun map
        let (dominantSun, sunSummary) = analyzeBedSun(shape: shape, sunMode: options.sunMode, sunMap: activeSunMap)

        // Compute back-edge reference vector for 3-tier layering (0 = Front border, 1 = Back / Focal)
        let tierEvaluator = makeTierEvaluator(shape: shape, orientation: options.tierOrientation, in: project)

        // Filter and score the 403-species catalog into Back / Midground / Front palettes
        let zone = options.overrideZone ?? (options.respectHardinessZone ? project.site.zone.map { Int($0.rounded()) } : nil)
        let allowTrees = options.includeAccentTrees && areaM2 >= 12.0 && min(shape.bounds.width, shape.bounds.height) >= 2.2
        let (backPool, midPool, frontPool) = buildTieredPools(
            options: options,
            zone: zone,
            dominantSun: dominantSun,
            allowTrees: allowTrees,
            rng: rng
        )

        guard !backPool.isEmpty || !midPool.isEmpty || !frontPool.isEmpty else {
            return AutoPopulateResult(plants: [], palette: [], bedAreaM2: areaM2, estimatedCostUSD: 0, evergreenPercent: 0, seasonCounts: (0, 0, 0, 0), sunSummary: sunSummary, removedExistingIDs: [])
        }

        // Select cohesive palettes per tier respecting maxSpeciesCount, evergreen ratio, 4-season coverage, and pinned species
        let selectedPalette = selectCohesivePalette(
            backPool: backPool,
            midPool: midPool,
            frontPool: frontPool,
            options: options,
            bedAreaM2: areaM2,
            rng: rng
        )

        // Place plants in order: Back / Focal first → Midground → Front Border, with collision checking
        let buffer = max(0.18, min(options.edgeBufferM, min(shape.bounds.width, shape.bounds.height) * 0.22))
        var placed: [(plant: PlantObj, def: PlantDef, role: PlantingTierRole, radius: Double)] = []
        var occupied = obstacleCircles

        func isInsideSafe(_ pt: Vec2, inset: Double) -> Bool {
            guard shape.contains(pt) else { return false }
            let d = distanceToBoundary(pt, poly: shape.outer, holes: shape.holes)
            return d >= inset
        }

        func canPlace(_ pt: Vec2, radius: Double, edgeInset: Double) -> Bool {
            guard isInsideSafe(pt, inset: edgeInset) else { return false }
            for occ in occupied {
                let minDist = (radius + occ.r) * 0.88
                if hypot(pt.x - occ.p.x, pt.y - occ.p.y) < minDist { return false }
            }
            return true
        }

        // Helper to pick best species from a tier matching the local sun exposure at point `pt`
        func pickSpeciesForPoint(_ pt: Vec2, candidates: [PlantDef], driftHint: PlantDef?, role: PlantingTierRole) -> PlantDef {
            guard !candidates.isEmpty else {
                return selectedPalette.mid.first ?? selectedPalette.front.first ?? selectedPalette.back.first!
            }
            if let activeSunMap {
                let localHours = activeSunMap.hoursAt(pt)
                let localBand = SunExposureBand.from(hours: localHours)
                // If driftHint matches local sun nicely, keep the drift intact!
                if let hint = driftHint, candidates.contains(where: { $0.id == hint.id }), sunCompatibility(hint, with: localBand) >= 0.7 {
                    return hint
                }
                let sunMatched = candidates.filter { sunCompatibility($0, with: localBand) >= 0.7 }
                if !sunMatched.isEmpty {
                    return sunMatched[rng.nextInt(sunMatched.count)]
                }
            }
            if let hint = driftHint, candidates.contains(where: { $0.id == hint.id }) {
                return hint
            }
            return candidates[rng.nextInt(candidates.count)]
        }

        func placeOne(species def: PlantDef, at pt: Vec2, role: PlantingTierRole) {
            let container = pickContainer(for: def, tier: options.containerTier)
            let rad = max(0.22, (def.spread * 0.5) * options.spacingFactor)
            var p = Factory.plant(def.id, x: pt.x, y: pt.y)
            p.container = container
            p.seed = Double(rng.nextInt(999_999) + 1)
            p.rotation = rng.nextDouble() * 360.0
            placed.append((p, def, role, rad))
            occupied.append((pt, rad))
        }

        let b = shape.bounds
        let maxPlantsHardCap = min(220, max(18, Int((areaM2 * 4.2).rounded())))

        switch options.pattern {
        case .specimenGroundcover:
            // 1. Place 1–4 focal back/specimen anchors spaced generously
            let focalTarget = max(1, min(5, Int((areaM2 / 11.0).rounded(.up))))
            let backSpecies = selectedPalette.back.isEmpty ? selectedPalette.mid : selectedPalette.back
            for attempt in 0..<(focalTarget * 35) {
                guard placed.count < focalTarget else { break }
                let px = b.minX + rng.nextDouble() * b.width
                let py = b.minY + rng.nextDouble() * b.height
                let pt = Vec2(px, py)
                let tierVal = tierEvaluator(pt)
                if attempt < focalTarget * 20 && tierVal < 0.48 { continue }
                let def = pickSpeciesForPoint(pt, candidates: backSpecies, driftHint: nil, role: .backFocal)
                let rad = max(0.55, (def.spread * 0.5) * options.spacingFactor * 1.15)
                if canPlace(pt, radius: rad, edgeInset: max(buffer, min(rad * 0.55, 0.8))) {
                    placeOne(species: def, at: pt, role: .backFocal)
                }
            }
            // 2. Fill remaining bed with sweeping groundcover / front matrix in staggered grid
            let matrixSpecies = selectedPalette.front.isEmpty ? selectedPalette.mid : selectedPalette.front
            let avgSpread = max(0.45, (matrixSpecies.map(\.spread).reduce(0, +) / Double(max(1, matrixSpecies.count))) * options.spacingFactor)
            populateGridWithDrifts(
                bounds: b,
                step: avgSpread * 0.88,
                staggered: true,
                jitter: 0.16,
                driftRadius: max(1.6, avgSpread * 2.4),
                tierRange: 0.0...1.0,
                role: .frontBorder,
                candidates: matrixSpecies,
                maxCount: maxPlantsHardCap,
                tierEvaluator: tierEvaluator,
                edgeBuffer: buffer,
                spacingFactor: options.spacingFactor,
                canPlace: canPlace,
                pickSpecies: pickSpeciesForPoint,
                placeOne: placeOne,
                rng: rng
            )

        case .formalGrid:
            let tiers: [(ClosedRange<Double>, PlantingTierRole, [PlantDef])] = [
                (0.66...1.0, .backFocal, selectedPalette.back.isEmpty ? selectedPalette.mid : selectedPalette.back),
                (0.32...0.66, .midground, selectedPalette.mid.isEmpty ? selectedPalette.front : selectedPalette.mid),
                (0.0...0.32, .frontBorder, selectedPalette.front.isEmpty ? selectedPalette.mid : selectedPalette.front),
            ]
            for (range, role, candidates) in tiers where !candidates.isEmpty {
                let avgSpread = max(0.45, (candidates.map(\.spread).reduce(0, +) / Double(candidates.count)) * options.spacingFactor)
                var rowIdx = 0
                var y = b.minY + buffer + avgSpread * 0.45
                while y <= b.maxY - buffer && placed.count < maxPlantsHardCap {
                    var colIdx = 0
                    var x = b.minX + buffer + avgSpread * 0.45
                    while x <= b.maxX - buffer && placed.count < maxPlantsHardCap {
                        let pt = Vec2(x, y)
                        let tv = tierEvaluator(pt)
                        if range.contains(tv) {
                            let hint = candidates[(rowIdx + colIdx) % candidates.count]
                            let def = pickSpeciesForPoint(pt, candidates: candidates, driftHint: hint, role: role)
                            let rad = max(0.24, (def.spread * 0.5) * options.spacingFactor)
                            if canPlace(pt, radius: rad, edgeInset: min(buffer, rad * 0.65)) {
                                placeOne(species: def, at: pt, role: role)
                            }
                        }
                        x += avgSpread
                        colIdx += 1
                    }
                    y += avgSpread
                    rowIdx += 1
                }
            }

        case .borderRibbon:
            let tiers: [(ClosedRange<Double>, PlantingTierRole, [PlantDef])] = [
                (0.65...1.0, .backFocal, selectedPalette.back.isEmpty ? selectedPalette.mid : selectedPalette.back),
                (0.30...0.65, .midground, selectedPalette.mid.isEmpty ? selectedPalette.front : selectedPalette.mid),
                (0.0...0.30, .frontBorder, selectedPalette.front.isEmpty ? selectedPalette.mid : selectedPalette.front),
            ]
            for (range, role, candidates) in tiers where !candidates.isEmpty {
                let avgSpread = max(0.42, (candidates.map(\.spread).reduce(0, +) / Double(candidates.count)) * options.spacingFactor)
                // Flowing ribbon switches species every ~2.5m along the bed's long axis
                let horiz = b.width >= b.height
                populateGridWithDrifts(
                    bounds: b,
                    step: avgSpread * 0.90,
                    staggered: true,
                    jitter: 0.08,
                    driftRadius: max(2.2, (horiz ? b.width : b.height) / Double(max(2, candidates.count + 1))),
                    tierRange: range,
                    role: role,
                    candidates: candidates,
                    maxCount: maxPlantsHardCap,
                    tierEvaluator: tierEvaluator,
                    edgeBuffer: buffer,
                    spacingFactor: options.spacingFactor,
                    canPlace: canPlace,
                    pickSpecies: pickSpeciesForPoint,
                    placeOne: placeOne,
                    rng: rng
                )
            }

        case .tieredStaggered:
            let tiers: [(ClosedRange<Double>, PlantingTierRole, [PlantDef])] = [
                (0.64...1.0, .backFocal, selectedPalette.back.isEmpty ? selectedPalette.mid : selectedPalette.back),
                (0.30...0.64, .midground, selectedPalette.mid.isEmpty ? selectedPalette.front : selectedPalette.mid),
                (0.0...0.30, .frontBorder, selectedPalette.front.isEmpty ? selectedPalette.mid : selectedPalette.front),
            ]
            for (range, role, candidates) in tiers where !candidates.isEmpty {
                let avgSpread = max(0.45, (candidates.map(\.spread).reduce(0, +) / Double(candidates.count)) * options.spacingFactor)
                populateGridWithDrifts(
                    bounds: b,
                    step: avgSpread * 0.92,
                    staggered: true,
                    jitter: 0.14,
                    driftRadius: max(1.8, avgSpread * 2.2),
                    tierRange: range,
                    role: role,
                    candidates: candidates,
                    maxCount: maxPlantsHardCap,
                    tierEvaluator: tierEvaluator,
                    edgeBuffer: buffer,
                    spacingFactor: options.spacingFactor,
                    canPlace: canPlace,
                    pickSpecies: pickSpeciesForPoint,
                    placeOne: placeOne,
                    rng: rng
                )
            }

        case .naturalDrifts:
            let tiers: [(ClosedRange<Double>, PlantingTierRole, [PlantDef])] = [
                (0.64...1.0, .backFocal, selectedPalette.back.isEmpty ? selectedPalette.mid : selectedPalette.back),
                (0.28...0.64, .midground, selectedPalette.mid.isEmpty ? selectedPalette.front : selectedPalette.mid),
                (0.0...0.28, .frontBorder, selectedPalette.front.isEmpty ? selectedPalette.mid : selectedPalette.front),
            ]
            for (range, role, candidates) in tiers where !candidates.isEmpty {
                let avgSpread = max(0.42, (candidates.map(\.spread).reduce(0, +) / Double(candidates.count)) * options.spacingFactor)
                let driftR = role == .backFocal ? max(2.2, avgSpread * 1.8) : max(1.6, avgSpread * 2.8)
                populateGridWithDrifts(
                    bounds: b,
                    step: avgSpread * 0.88,
                    staggered: true,
                    jitter: 0.24,
                    driftRadius: driftR,
                    tierRange: range,
                    role: role,
                    candidates: candidates,
                    maxCount: maxPlantsHardCap,
                    tierEvaluator: tierEvaluator,
                    edgeBuffer: buffer,
                    spacingFactor: options.spacingFactor,
                    canPlace: canPlace,
                    pickSpecies: pickSpeciesForPoint,
                    placeOne: placeOne,
                    rng: rng
                )
            }
        }

        // Enforce optional budget cap by trimming highest-density repeats (keeping focal anchors intact)
        if let cap = options.maxBudgetUSD, cap > 0 {
            var currentCost = placed.reduce(0.0) { $0 + unitPrice(for: $1.plant, def: $1.def, project: project) }
            if currentCost > cap {
                // First try stepping down containers to budget tier before removing plants
                for i in placed.indices where currentCost > cap {
                    let smaller = pickContainer(for: placed[i].def, tier: .budget)
                    if smaller != placed[i].plant.container {
                        let oldCost = unitPrice(for: placed[i].plant, def: placed[i].def, project: project)
                        placed[i].plant.container = smaller
                        let newCost = unitPrice(for: placed[i].plant, def: placed[i].def, project: project)
                        currentCost -= (oldCost - newCost)
                    }
                }
                // Then thin non-focal plants evenly until under budget cap
                var idx = placed.count - 1
                while currentCost > cap && placed.count > 1 && idx >= 0 {
                    if placed[idx].role != .backFocal || placed.count <= 3 {
                        currentCost -= unitPrice(for: placed[idx].plant, def: placed[idx].def, project: project)
                        placed.remove(at: idx)
                    }
                    idx -= 2
                    if idx < 0 && currentCost > cap { idx = placed.count - 1 }
                }
            }
        }

        // Compute summaries, 4-season counts, evergreen %, and estimated cost
        var bySpecies: [String: (def: PlantDef, container: String, role: PlantingTierRole, count: Int)] = [:]
        var totalCost = 0.0
        var evergreenCount = 0
        var spring = 0, summer = 0, fall = 0, winter = 0

        for item in placed {
            totalCost += unitPrice(for: item.plant, def: item.def, project: project)
            if item.def.evergreen { evergreenCount += 1; winter += 1 }
            let months = Set(item.def.bloom ?? [])
            if !months.isDisjoint(with: [3, 4, 5]) { spring += 1 }
            if !months.isDisjoint(with: [6, 7, 8]) { summer += 1 }
            if !months.isDisjoint(with: [9, 10, 11]) || item.def.fall != nil { fall += 1 }
            if !months.isDisjoint(with: [12, 1, 2]) { winter += 1 }

            if var ex = bySpecies[item.def.id] {
                ex.count += 1
                bySpecies[item.def.id] = ex
            } else {
                bySpecies[item.def.id] = (item.def, item.plant.container, item.role, 1)
            }
        }

        let paletteSummary = bySpecies.values.map { entry in
            PaletteSpeciesSummary(
                speciesID: entry.def.id,
                common: entry.def.common,
                botanical: entry.def.botanical,
                foliageHex: entry.def.foliage,
                flowerHex: entry.def.flower,
                container: entry.container,
                role: entry.role,
                count: entry.count,
                evergreen: entry.def.evergreen,
                bloomMonths: entry.def.bloom ?? []
            )
        }.sorted { lhs, rhs in
            if lhs.role != rhs.role {
                let order: [PlantingTierRole: Int] = [.backFocal: 0, .midground: 1, .frontBorder: 2]
                return (order[lhs.role] ?? 1) < (order[rhs.role] ?? 1)
            }
            return lhs.count > rhs.count
        }

        let evPct = placed.isEmpty ? 0 : Double(evergreenCount) / Double(placed.count) * 100.0
        return AutoPopulateResult(
            plants: placed.map(\.plant),
            palette: paletteSummary,
            bedAreaM2: areaM2,
            estimatedCostUSD: totalCost,
            evergreenPercent: evPct,
            seasonCounts: (spring, summer, fall, winter),
            sunSummary: sunSummary,
            removedExistingIDs: options.replaceExistingInBed ? existingInsideIDs : []
        )
    }

    // MARK: - Drift Grid Placer

    private static func populateGridWithDrifts(
        bounds b: Rect2,
        step: Double,
        staggered: Bool,
        jitter: Double,
        driftRadius: Double,
        tierRange: ClosedRange<Double>,
        role: PlantingTierRole,
        candidates: [PlantDef],
        maxCount: Int,
        tierEvaluator: (Vec2) -> Double,
        edgeBuffer: Double,
        spacingFactor: Double,
        canPlace: (Vec2, Double, Double) -> Bool,
        pickSpecies: (Vec2, [PlantDef], PlantDef?, PlantingTierRole) -> PlantDef,
        placeOne: (PlantDef, Vec2, PlantingTierRole) -> Void,
        rng: SplitMix64
    ) {
        // Generate Voronoi-style organic drift centers so neighboring plants naturally clump in 3–5s!
        let driftCount = max(candidates.count, Int(((b.width * b.height) / max(1.0, driftRadius * driftRadius)).rounded(.up)))
        var driftCenters: [(pt: Vec2, species: PlantDef)] = []
        for i in 0..<min(40, driftCount) {
            let dp = Vec2(b.minX + rng.nextDouble() * b.width, b.minY + rng.nextDouble() * b.height)
            driftCenters.append((dp, candidates[i % candidates.count]))
        }

        let rowStep = staggered ? step * 0.866 : step
        var row = 0
        var placedHere = 0
        var y = b.minY + edgeBuffer * 0.7
        while y <= b.maxY - edgeBuffer * 0.5 && placedHere < maxCount {
            let xOff = (staggered && row % 2 == 1) ? step * 0.5 : 0
            var x = b.minX + edgeBuffer * 0.7 + xOff
            while x <= b.maxX - edgeBuffer * 0.5 && placedHere < maxCount {
                let jx = (rng.nextDouble() - 0.5) * step * jitter
                let jy = (rng.nextDouble() - 0.5) * rowStep * jitter
                let pt = Vec2(x + jx, y + jy)
                let tv = tierEvaluator(pt)
                if tierRange.contains(tv) {
                    // Nearest drift center chooses the preferred species for cohesive massing
                    let nearest = driftCenters.min { hypot($0.pt.x - pt.x, $0.pt.y - pt.y) < hypot($1.pt.x - pt.x, $1.pt.y - pt.y) }
                    let def = pickSpecies(pt, candidates, nearest?.species, role)
                    let rad = max(0.22, (def.spread * 0.5) * spacingFactor)
                    let inset = min(edgeBuffer, max(0.20, rad * 0.58))
                    if canPlace(pt, rad, inset) {
                        placeOne(def, pt, role)
                        placedHere += 1
                    }
                }
                x += step
            }
            y += rowStep
            row += 1
        }
    }

    // MARK: - Horticultural Scoring & Palette Selection

    private static func buildTieredPools(
        options: AutoPopulateOptions,
        zone: Int?,
        dominantSun: SunExposureBand?,
        allowTrees: Bool,
        rng: SplitMix64
    ) -> (back: [PlantDef], mid: [PlantDef], front: [PlantDef]) {
        let excluded = Set(options.excludedSpeciesIDs)
        let pinned = Set(options.pinnedSpeciesIDs)

        let baseCandidates = Catalog.shared.plants.filter { def in
            if excluded.contains(def.id) { return false }
            if pinned.contains(def.id) { return true }
            if def.category == "vine" || def.category == "annual" { return false }
            if !allowTrees && (def.category.contains("tree") || def.category == "palm" || def.category == "bamboo") {
                return false
            }
            if let zone, !def.zones.isEmpty, !def.zones.contains(zone) { return false }
            let tags = Set(def.tags ?? [])
            if tags.contains("invasive-risk") { return false }
            if options.deerResistantOnly && !tags.contains("deer-resistant") { return false }
            if options.lowWaterOnly && def.water != "low" && !tags.contains("drought-tolerant") { return false }
            if options.style == .poolsideResort && (def.category == "fruit-tree" || def.category == "rose" || def.category == "cactus") {
                return false
            }
            return true
        }

        // If strict filters leave too few species, gently relax deer/water constraints while keeping zone
        let working = baseCandidates.count >= 6 ? baseCandidates : Catalog.shared.plants.filter { def in
            if excluded.contains(def.id) { return false }
            if def.category == "vine" { return false }
            if let zone, !def.zones.isEmpty, !def.zones.contains(zone) { return false }
            return true
        }

        let scored: [(def: PlantDef, score: Double)] = working.map { def in
            var s = styleScore(def, style: options.style)
            let tags = Set(def.tags ?? [])
            if pinned.contains(def.id) { s += 200 }
            if options.pollinatorFocus && (tags.contains("pollinator") || tags.contains("hummingbird") || def.flower != nil) { s += 18 }
            if options.nativePreferred && tags.contains("native") { s += 16 }
            if options.deerResistantOnly && tags.contains("deer-resistant") { s += 12 }
            if options.lowWaterOnly && (def.water == "low" || tags.contains("drought-tolerant")) { s += 12 }
            if let dom = dominantSun {
                s += sunCompatibility(def, with: dom) * 20.0
            }
            if options.fourSeasonInterest {
                if def.evergreen { s += 5 }
                if let b = def.bloom, !b.isEmpty { s += 6 }
                if def.fall != nil { s += 5 }
            }
            // Mild jitter so re-rolling seed explores fresh high-scoring species!
            s += rng.nextDouble() * 8.5
            return (def, s)
        }.sorted { $0.score > $1.score }

        var back: [PlantDef] = []
        var mid: [PlantDef] = []
        var front: [PlantDef] = []

        for (def, _) in scored {
            if def.height >= 1.65 || def.category.contains("tree") || def.category == "conifer" || def.category == "hedge" {
                back.append(def)
            } else if def.height >= 0.72 {
                mid.append(def)
            } else {
                front.append(def)
            }
        }
        return (back, mid, front)
    }

    private static func selectCohesivePalette(
        backPool: [PlantDef],
        midPool: [PlantDef],
        frontPool: [PlantDef],
        options: AutoPopulateOptions,
        bedAreaM2: Double,
        rng: SplitMix64
    ) -> (back: [PlantDef], mid: [PlantDef], front: [PlantDef]) {
        let totalSlots = max(3, min(10, options.maxSpeciesCount))
        let backTarget = bedAreaM2 < 5 ? 1 : max(1, totalSlots / 3)
        let frontTarget = max(1, totalSlots / 3)
        let midTarget = max(1, totalSlots - backTarget - frontTarget)

        let pinned = Set(options.pinnedSpeciesIDs)

        func pickTier(_ pool: [PlantDef], count: Int, evergreenQuota: Int, alreadyUsed: inout Set<String>) -> [PlantDef] {
            var chosen: [PlantDef] = []
            // 1. Pinned species first
            for d in pool where pinned.contains(d.id) && !alreadyUsed.contains(d.id) && chosen.count < count {
                chosen.append(d); alreadyUsed.insert(d.id)
            }
            // 2. Fill evergreen quota for structure
            var evCount = chosen.filter(\.evergreen).count
            for d in pool where d.evergreen && !alreadyUsed.contains(d.id) && evCount < evergreenQuota && chosen.count < count {
                chosen.append(d); alreadyUsed.insert(d.id); evCount += 1
            }
            // 3. Fill remaining with complementary bloom seasons & distinct forms
            var coveredSeasons: Set<Int> = []
            for c in chosen {
                for m in (c.bloom ?? []) { coveredSeasons.insert((m % 12) / 3) }
            }
            let topWindow = Array(pool.prefix(max(count * 5, 16)))
            while chosen.count < count {
                let remaining = topWindow.filter { !alreadyUsed.contains($0.id) }
                guard !remaining.isEmpty else { break }
                if options.fourSeasonInterest, let gapFiller = remaining.first(where: { d in
                    let seasons = Set((d.bloom ?? []).map { ($0 % 12) / 3 })
                    return !seasons.isSubset(of: coveredSeasons) || (d.fall != nil && !coveredSeasons.contains(3))
                }) {
                    chosen.append(gapFiller); alreadyUsed.insert(gapFiller.id)
                    for m in (gapFiller.bloom ?? []) { coveredSeasons.insert((m % 12) / 3) }
                    if gapFiller.fall != nil { coveredSeasons.insert(3) }
                } else {
                    let pick = remaining[min(remaining.count - 1, rng.nextInt(min(3, remaining.count)))]
                    chosen.append(pick); alreadyUsed.insert(pick.id)
                }
            }
            return chosen
        }

        var used: Set<String> = []
        let totalEv = Int((Double(totalSlots) * options.evergreenRatio).rounded())
        let backEv = min(backTarget, max(1, Int((Double(totalEv) * 0.55).rounded())))
        let midEv = min(midTarget, max(0, totalEv - backEv))
        let frontEv = max(0, totalEv - backEv - midEv)

        let b = pickTier(backPool, count: backTarget, evergreenQuota: backEv, alreadyUsed: &used)
        let m = pickTier(midPool, count: midTarget, evergreenQuota: midEv, alreadyUsed: &used)
        let f = pickTier(frontPool, count: frontTarget, evergreenQuota: frontEv, alreadyUsed: &used)
        return (b, m, f)
    }

    private static func styleScore(_ def: PlantDef, style: PlantingStyle) -> Double {
        let tags = Set(def.tags ?? [])
        var s = 10.0
        switch style {
        case .pollinatorNative:
            if tags.contains("native") { s += 26 }
            if tags.contains("pollinator") { s += 24 }
            if tags.contains("hummingbird") { s += 12 }
            if def.category == "perennial" || def.category == "grass" || def.category == "flowering-shrub" { s += 14 }
        case .modernMinimalist:
            if def.category == "grass" || def.category == "boxwood" || def.category == "conifer" || def.category == "topiary" { s += 24 }
            if def.form == "boxwood" || def.form == "grass-clump" || def.form == "columnar-conifer" || def.form == "spiky" { s += 18 }
            if tags.contains("formal") || tags.contains("japanese-garden") || tags.contains("accent") { s += 16 }
            if def.evergreen { s += 12 }
        case .fourSeasonCottage:
            if def.category == "flowering-shrub" || def.category == "perennial" || def.category == "rose" { s += 22 }
            if def.flower != nil { s += 15 }
            if tags.contains("fragrant") || tags.contains("cut-flower") { s += 12 }
            if def.fall != nil { s += 8 }
        case .evergreenFoundation:
            if def.evergreen { s += 30 }
            if def.category == "shrub" || def.category == "conifer" || def.category == "hedge" || def.category == "groundcover" { s += 18 }
            if tags.contains("formal") || tags.contains("edging") || tags.contains("disease-resistant") { s += 12 }
        case .shadeWoodland:
            if def.sun == "shade" || def.sun == "part-shade" || def.sun == "part" { s += 32 }
            if def.category == "fern" || def.category == "groundcover" || def.category == "flowering-shrub" { s += 16 }
            if tags.contains("foliage") || tags.contains("japanese-garden") { s += 14 }
        case .droughtXeriscape:
            if def.water == "low" { s += 30 }
            if tags.contains("drought-tolerant") || tags.contains("heat-tolerant") || tags.contains("mediterranean") { s += 22 }
            if def.category == "grass" || def.category == "succulent" || def.category == "cactus" || def.category == "perennial" { s += 14 }
        case .poolsideResort:
            if def.evergreen { s += 18 }
            if def.category == "grass" || def.category == "palm" || def.category == "tropical" || def.category == "succulent" || def.category == "shrub" { s += 20 }
            if tags.contains("accent") || tags.contains("coastal") || tags.contains("container") { s += 14 }
        case .privacyBuffer:
            if def.category == "hedge" || def.category == "conifer" || def.category == "evergreen-tree" { s += 28 }
            if def.evergreen { s += 22 }
            if tags.contains("hedge") || tags.contains("fast-growing") { s += 16 }
        }
        return s
    }

    private static func sunCompatibility(_ def: PlantDef, with band: SunExposureBand) -> Double {
        let s = (def.sun ?? "full-part").lowercased()
        switch band {
        case .fullSun:
            if s == "full" || s == "full-part" { return 1.0 }
            if s == "part" { return 0.5 }
            return 0.1
        case .partSun:
            if s == "full-part" || s == "part" { return 1.0 }
            if s == "full" || s == "part-shade" { return 0.7 }
            return 0.25
        case .partShade:
            if s == "part-shade" || s == "part" { return 1.0 }
            if s == "shade" || s == "full-part" { return 0.7 }
            return 0.15
        case .deepShade:
            if s == "shade" { return 1.0 }
            if s == "part-shade" { return 0.75 }
            return 0.05
        }
    }

    private static func analyzeBedSun(shape: PreparedShape, sunMode: PlantingSunMode, sunMap: SunHoursMap?) -> (SunExposureBand?, String) {
        switch sunMode {
        case .fullSun: return (.fullSun, "Manual: Full Sun (6+ hrs)")
        case .partSun: return (.partSun, "Manual: Part Sun (4–6 hrs)")
        case .partShade: return (.partShade, "Manual: Part Shade (2–4 hrs)")
        case .deepShade: return (.deepShade, "Manual: Deep Shade (< 2 hrs)")
        case .any: return (nil, "Any sun exposure")
        case .autoFromSunMap:
            guard let sunMap else { return (.fullSun, "Sun map unavailable — defaulting to Full Sun") }
            let b = shape.bounds
            var counts: [SunExposureBand: Int] = [:]
            var total = 0
            for iy in 0..<7 {
                let y = b.minY + (Double(iy) + 0.5) / 7.0 * b.height
                for ix in 0..<7 {
                    let x = b.minX + (Double(ix) + 0.5) / 7.0 * b.width
                    let pt = Vec2(x, y)
                    guard shape.contains(pt) else { continue }
                    let band = sunMap.exposureAt(pt)
                    counts[band, default: 0] += 1
                    total += 1
                }
            }
            guard total > 0 else {
                let c = sunMap.exposureAt(shape.centroid)
                return (c, "Sun Map: \(c.shortLabel)")
            }
            let sorted = counts.sorted { $0.value > $1.value }
            let dominant = sorted.first?.key ?? .fullSun
            let parts = sorted.prefix(2).map { "\($0.key.shortLabel) \(Int((Double($0.value) / Double(total) * 100).rounded()))%" }
            return (dominant, "Sun Map: " + parts.joined(separator: " · "))
        }
    }

    /// Returns a closure mapping any point in the bed to [0, 1] where 0 = Front Border and 1 = Back / Focal.
    private static func makeTierEvaluator(shape: PreparedShape, orientation: TierOrientation, in project: Project) -> (Vec2) -> Double {
        let b = shape.bounds
        let c = shape.centroid

        switch orientation {
        case .uniform:
            return { _ in 0.5 }
        case .northToSouth:
            return { pt in max(0, min(1, (pt.y - b.minY) / max(0.1, b.height))) }
        case .southToNorth:
            return { pt in max(0, min(1, (b.maxY - pt.y) / max(0.1, b.height))) }
        case .eastToWest:
            return { pt in max(0, min(1, (pt.x - b.minX) / max(0.1, b.width))) }
        case .westToEast:
            return { pt in max(0, min(1, (b.maxX - pt.x) / max(0.1, b.width))) }
        case .centerOutIsland:
            return { pt in
                let dEdge = distanceToBoundary(pt, poly: shape.outer, holes: shape.holes)
                return max(0, min(1, dEdge / max(0.4, min(b.width, b.height) * 0.45)))
            }
        case .autoFromStructures:
            // Find nearest house or wall/fence point to the bed centroid to orient the tall backdrop toward it!
            var anchorPt: Vec2?
            var bestDist = Double.infinity
            for obj in project.objects where !obj.isHidden {
                let pts: [Vec2]
                switch obj {
                case .house(let h): pts = PathMath.tessellate(h.points, closed: true)
                case .wall(let w): pts = PathMath.tessellate(w.points, closed: w.closed)
                default: continue
                }
                for p in pts {
                    let d = hypot(p.x - c.x, p.y - c.y)
                    if d < bestDist { bestDist = d; anchorPt = p }
                }
            }
            guard let anchor = anchorPt, bestDist < 12.0 else {
                // Freestanding bed far from house/fence -> Island Bed (tall center -> low edge)
                return { pt in
                    let dEdge = distanceToBoundary(pt, poly: shape.outer, holes: shape.holes)
                    return max(0, min(1, dEdge / max(0.4, min(b.width, b.height) * 0.45)))
                }
            }
            let dirX = anchor.x - c.x, dirY = anchor.y - c.y
            let len = max(1e-5, hypot(dirX, dirY))
            let ux = dirX / len, uy = dirY / len
            // Project bed vertices onto axis pointing toward the house/fence
            let projs = shape.outer.map { ($0.x - c.x) * ux + ($0.y - c.y) * uy }
            let minP = projs.min() ?? -1
            let maxP = projs.max() ?? 1
            let span = max(0.2, maxP - minP)
            return { pt in
                let p = (pt.x - c.x) * ux + (pt.y - c.y) * uy
                return max(0, min(1, (p - minP) / span))
            }
        }
    }

    private static func pickContainer(for def: PlantDef, tier: ContainerTier) -> String {
        let avail = def.containers
        let isTree = def.category.contains("tree") || def.category == "palm"
        let preferred: [String]
        switch (tier, isTree) {
        case (.budget, true): preferred = ["7gal", "15gal", "5gal", "24box"]
        case (.standard, true): preferred = ["15gal", "24box", "7gal", "bb"]
        case (.instantImpact, true): preferred = ["24box", "36box", "bb", "15gal"]
        case (.budget, false): preferred = ["1gal", "2gal", "3gal", "4in"]
        case (.standard, false): preferred = ["3gal", "5gal", "2gal", "1gal"]
        case (.instantImpact, false): preferred = ["7gal", "5gal", "15gal", "3gal"]
        }
        for c in preferred where avail.contains(c) { return c }
        return avail.first ?? (isTree ? "15gal" : "3gal")
    }

    private static func unitPrice(for plant: PlantObj, def: PlantDef, project: Project) -> Double {
        let key: String
        switch plant.container {
        case "plug", "flat", "4in", "1gal": key = "plant:small"
        case "2gal", "3gal": key = "plant:medium"
        case "5gal", "7gal": key = "plant:large"
        case "15gal": key = "plant:specimen"
        default: key = "plant:tree"
        }
        if let custom = project.prices[key] { return custom }
        if let defPrice = SmartData.defaultPrices.first(where: { $0.key == key })?.price { return defPrice }
        return def.category.contains("tree") ? 450 : 55
    }

    private static func distanceToBoundary(_ p: Vec2, poly: [Vec2], holes: [[Vec2]]) -> Double {
        var best = Double.infinity
        func checkRing(_ ring: [Vec2]) {
            guard ring.count >= 2 else { return }
            for i in ring.indices {
                let a = ring[i], b = ring[(i + 1) % ring.count]
                let vx = b.x - a.x, vy = b.y - a.y
                let l2 = vx * vx + vy * vy
                let t = l2 > 1e-12 ? max(0, min(1, ((p.x - a.x) * vx + (p.y - a.y) * vy) / l2)) : 0
                let qx = a.x + vx * t, qy = a.y + vy * t
                best = min(best, hypot(p.x - qx, p.y - qy))
            }
        }
        checkRing(poly)
        for h in holes { checkRing(h) }
        return best
    }
}

// MARK: - Space-Along-Path Tool Engine

public enum PathPlacementContent: Equatable, Sendable {
    case plant(speciesID: String, container: String)
    case alternatingPlants(speciesA: String, speciesB: String, container: String)
    case item(itemID: String)
}

public enum PathSpacingMode: Equatable, Sendable {
    case fixedSpacing(meters: Double)
    case exactCount(Int)
}

public enum PathPlacementSide: String, CaseIterable, Identifiable, Sendable {
    case onPath = "Along Centerline"
    case left = "Left Side"
    case right = "Right Side"
    case bothSides = "Both Sides (Paired)"
    case alternatingSides = "Both Sides (Staggered Zig-Zag)"
    public var id: Self { self }
}

public struct PathSpacingOptions: Equatable, Sendable {
    public var content: PathPlacementContent
    public var mode: PathSpacingMode = .fixedSpacing(meters: 8 * FT)
    public var side: PathPlacementSide = .right
    public var offsetM: Double = 2 * FT
    public var startInsetM: Double = 2 * FT
    public var endInsetM: Double = 2 * FT
    public var alignRotation: Bool = true
    /// Optional single edge index for closed polygons (nil = entire perimeter/path).
    public var edgeIndex: Int? = nil

    public init(content: PathPlacementContent) {
        self.content = content
    }
}

public enum PathSpacingEngine {

    /// Extracts a drawable path polyline from any selected object (walkway, driveway, wall, fence, patio, deck, property line, etc.).
    public static func pathGeometry(for obj: DesignObject) -> (points: [Vec2], closed: Bool, label: String)? {
        let name = (obj.name?.isEmpty == false ? obj.name! : obj.typeLabel)
        switch obj {
        case .wall(let w):
            let pts = PathMath.tessellate(w.points, closed: w.closed)
            return pts.count >= 2 ? (pts, w.closed, name) : nil
        case .propertyLine(let pl):
            let pts = PathMath.tessellate(pl.points, closed: pl.closed)
            return pts.count >= 2 ? (pts, pl.closed, name) : nil
        case .hardscape(let h):
            let pts = PathMath.tessellate(h.points, closed: true)
            return pts.count >= 3 ? (pts, true, name) : nil
        case .deck(let d):
            let pts = PathMath.tessellate(d.points, closed: true)
            return pts.count >= 3 ? (pts, true, name) : nil
        case .planter(let p):
            let pts = PathMath.tessellate(p.points, closed: true)
            return pts.count >= 3 ? (pts, true, name) : nil
        case .house(let h):
            let pts = PathMath.tessellate(h.points, closed: true)
            return pts.count >= 3 ? (pts, true, name) : nil
        case .kitchen(let k):
            let pts = PathMath.tessellate(k.points, closed: false)
            return pts.count >= 2 ? (pts, false, name) : nil
        default:
            return nil
        }
    }

    /// Generates evenly spaced plants or items along a path polyline with offset, side, and tangent rotation.
    public static func generate(
        along points: [Vec2],
        closed: Bool,
        options: PathSpacingOptions
    ) -> [DesignObject] {
        guard points.count >= 2 else { return [] }

        // Build ordered polyline segments (either one edge or whole path)
        var poly: [Vec2]
        if let ei = options.edgeIndex, ei >= 0 {
            let segCount = closed ? points.count : points.count - 1
            guard ei < segCount else { return [] }
            poly = [points[ei], points[(ei + 1) % points.count]]
        } else {
            poly = points
            if closed, let first = points.first { poly.append(first) }
        }

        // Cumulative arc lengths
        var cumLen: [Double] = [0]
        for i in 1..<poly.count {
            cumLen.append(cumLen[i - 1] + hypot(poly[i].x - poly[i - 1].x, poly[i].y - poly[i - 1].y))
        }
        let totalLen = cumLen.last ?? 0
        guard totalLen > 0.2 else { return [] }

        let usableStart = min(totalLen * 0.45, max(0, options.startInsetM))
        let usableEnd = max(usableStart, totalLen - max(0, options.endInsetM))
        let span = usableEnd - usableStart
        guard span >= 0.05 else { return [] }

        var distances: [Double] = []
        switch options.mode {
        case .fixedSpacing(let meters):
            let step = max(0.3, meters)
            let n = Int(floor(span / step)) + 1
            if n == 1 {
                distances = [(usableStart + usableEnd) * 0.5]
            } else {
                let actualStep = span / Double(n - 1)
                for i in 0..<n { distances.append(usableStart + Double(i) * actualStep) }
            }
        case .exactCount(let count):
            let n = max(1, min(200, count))
            if n == 1 {
                distances = [(usableStart + usableEnd) * 0.5]
            } else {
                let step = span / Double(n - 1)
                for i in 0..<n { distances.append(usableStart + Double(i) * step) }
            }
        }

        func sample(at d: Double) -> (pos: Vec2, tangent: Vec2, normal: Vec2) {
            var seg = 0
            while seg < cumLen.count - 2 && cumLen[seg + 1] < d { seg += 1 }
            let segStart = cumLen[seg]
            let segLen = max(1e-9, cumLen[seg + 1] - segStart)
            let t = max(0, min(1, (d - segStart) / segLen))
            let a = poly[seg], b = poly[seg + 1]
            let pos = Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
            let tx = (b.x - a.x) / segLen, ty = (b.y - a.y) / segLen
            let leftNormal = Vec2(-ty, tx)
            return (pos, Vec2(tx, ty), leftNormal)
        }

        var out: [DesignObject] = []
        var placementIndex = 0
        let rng = SplitMix64(seed: 1337)

        func makeObject(at pos: Vec2, tangent: Vec2, sideSign: Double, index: Int) -> DesignObject {
            let rotDeg = options.alignRotation ? atan2(tangent.y, tangent.x) * 180.0 / .pi : 0
            switch options.content {
            case .plant(let sp, let cont):
                var p = Factory.plant(sp, x: pos.x, y: pos.y)
                p.container = cont
                p.seed = Double(rng.nextInt(999_999) + 1)
                p.rotation = options.alignRotation ? rotDeg : rng.nextDouble() * 360.0
                return .plant(p)
            case .alternatingPlants(let spA, let spB, let cont):
                let sp = (index % 2 == 0) ? spA : spB
                var p = Factory.plant(sp, x: pos.x, y: pos.y)
                p.container = cont
                p.seed = Double(rng.nextInt(999_999) + 1)
                p.rotation = options.alignRotation ? rotDeg : rng.nextDouble() * 360.0
                return .plant(p)
            case .item(let itemID):
                var it = Factory.item(itemID, x: pos.x, y: pos.y, rotation: rotDeg)
                if sideSign != 0 && options.alignRotation {
                    // Orient facing inward toward path
                    it.rotation = rotDeg + (sideSign > 0 ? -90 : 90)
                }
                return .item(it)
            }
        }

        for (i, d) in distances.enumerated() {
            let s = sample(at: d)
            switch options.side {
            case .onPath:
                out.append(makeObject(at: s.pos, tangent: s.tangent, sideSign: 0, index: placementIndex))
                placementIndex += 1
            case .left:
                let pt = Vec2(s.pos.x + s.normal.x * options.offsetM, s.pos.y + s.normal.y * options.offsetM)
                out.append(makeObject(at: pt, tangent: s.tangent, sideSign: 1, index: placementIndex))
                placementIndex += 1
            case .right:
                let pt = Vec2(s.pos.x - s.normal.x * options.offsetM, s.pos.y - s.normal.y * options.offsetM)
                out.append(makeObject(at: pt, tangent: s.tangent, sideSign: -1, index: placementIndex))
                placementIndex += 1
            case .bothSides:
                let ptL = Vec2(s.pos.x + s.normal.x * options.offsetM, s.pos.y + s.normal.y * options.offsetM)
                let ptR = Vec2(s.pos.x - s.normal.x * options.offsetM, s.pos.y - s.normal.y * options.offsetM)
                out.append(makeObject(at: ptL, tangent: s.tangent, sideSign: 1, index: placementIndex))
                placementIndex += 1
                out.append(makeObject(at: ptR, tangent: s.tangent, sideSign: -1, index: placementIndex))
                placementIndex += 1
            case .alternatingSides:
                let sign: Double = (i % 2 == 0) ? 1 : -1
                let pt = Vec2(s.pos.x + s.normal.x * options.offsetM * sign, s.pos.y + s.normal.y * options.offsetM * sign)
                out.append(makeObject(at: pt, tangent: s.tangent, sideSign: sign, index: placementIndex))
                placementIndex += 1
            }
        }
        return out
    }
}
