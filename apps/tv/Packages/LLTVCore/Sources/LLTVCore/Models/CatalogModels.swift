import Foundation

/// Exact native catalog models matching `npm run catalogs:native` (`plants.json`, `items.json`, `materials.json`, `wall-presets.json`).
public struct PlantDef: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var common: String
    public var botanical: String
    public var category: String
    /// Mature height and canopy spread in meters.
    public var height: Double
    public var spread: Double
    public var zones: [Int]
    public var evergreen: Bool
    public var foliage: String
    public var foliage2: String?
    public var form: String
    public var symbol: String
    public var containers: [String]
    public var flower: String?
    public var bark: String?
    public var tags: [String]?
    public var bloom: [Int]?
    public var fall: String?
    public var sun: String?
    public var water: String?

    public init(
        id: String,
        common: String,
        botanical: String,
        category: String,
        height: Double,
        spread: Double,
        zones: [Int],
        evergreen: Bool,
        foliage: String,
        foliage2: String? = nil,
        form: String,
        symbol: String,
        containers: [String],
        flower: String? = nil,
        bark: String? = nil,
        tags: [String]? = nil,
        bloom: [Int]? = nil,
        fall: String? = nil,
        sun: String? = nil,
        water: String? = nil
    ) {
        self.id = id
        self.common = common
        self.botanical = botanical
        self.category = category
        self.height = height
        self.spread = spread
        self.zones = zones
        self.evergreen = evergreen
        self.foliage = foliage
        self.foliage2 = foliage2
        self.form = form
        self.symbol = symbol
        self.containers = containers
        self.flower = flower
        self.bark = bark
        self.tags = tags
        self.bloom = bloom
        self.fall = fall
        self.sun = sun
        self.water = water
    }

    public var zoneRangeLabel: String {
        guard let lo = zones.first else { return "All Zones" }
        let hi = zones.last ?? lo
        return lo == hi ? "Zone \(lo)" : "Zones \(lo)–\(hi)"
    }

    public var sunLabel: String {
        switch sun {
        case "full": "Full Sun"
        case "full-part": "Full to Part Sun"
        case "part": "Part Shade"
        case "part-shade": "Part to Full Shade"
        case "shade": "Full Shade"
        default: "Adaptable Light"
        }
    }

    public var waterLabel: String {
        switch water {
        case "low": "Low Water"
        case "medium": "Moderate Water"
        case "high": "High Water"
        default: "Average Water"
        }
    }

    public var categoryLabel: String {
        category
            .split(separator: "-")
            .map { $0.capitalized }
            .joined(separator: " ")
    }

    public func isHardy(in zone: Int) -> Bool {
        guard let lo = zones.first else { return true }
        let hi = zones.last ?? lo
        return zone >= lo && zone <= hi
    }

    /// Reference installed price tier derived from default container size and SmartData defaults.
    public var startingInstalledPrice: Double {
        if containers.contains(where: { $0.contains("box") || $0 == "bb" }) && category.contains("tree") {
            return 650
        }
        if containers.contains("15gal") && (category.contains("tree") || category == "conifer" || category == "palm") {
            return 180
        }
        if containers.contains("5gal") || containers.contains("7gal") {
            return 65
        }
        return 25
    }
}

public struct ContainerSize: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var scale: Double

    public init(id: String, label: String, scale: Double) {
        self.id = id
        self.label = label
        self.scale = scale
    }
}

public struct ColorSlot: Codable, Equatable, Hashable, Sendable {
    public var key: String
    public var label: String
    public var `default`: String

    public init(key: String, label: String, default: String) {
        self.key = key
        self.label = label
        self.default = `default`
    }
}

public struct ItemDef: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: String
    public var subcategory: String?
    /// [width (x), depth, height] in meters.
    public var size: [Double]
    public var colorSlots: [ColorSlot]?
    public var tags: [String]?
    public var fire: JSONValue?
    public var light: JSONValue?
    public var small: Bool?

    public var hasFire: Bool { fire != nil }
    public var isLight: Bool { light != nil }

    public var primaryColorHex: String {
        colorSlots?.first?.default ?? "#7A847D"
    }

    public var categoryLabel: String {
        category.capitalized
    }

    public var dimensionsFeetLabel: String {
        guard size.count >= 3 else { return "Standard" }
        let w = size[0] / 0.3048
        let d = size[1] / 0.3048
        let h = size[2] / 0.3048
        return String(format: "%.1f' × %.1f' × %.1f' H", w, d, h)
    }
}

public struct MaterialDef: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: String
    public var size: Double
    public var color: String
    public var roughness: Double
    public var tags: [String]?

    public init(
        id: String,
        name: String,
        category: String,
        size: Double,
        color: String,
        roughness: Double,
        tags: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.size = size
        self.color = color
        self.roughness = roughness
        self.tags = tags
    }

    public var categoryLabel: String {
        category
            .split(separator: "-")
            .map { $0.capitalized }
            .joined(separator: " ")
    }

    public var installedPricePerSqFt: Double {
        switch category {
        case "concrete": 10
        case "natural-stone", "tile": 32
        case "lawn", "turf": 1.6
        case "mulch", "soil": 3
        case "gravel", "rock": 5
        case "wood", "decking": 55
        default: 22
        }
    }
}

public struct WallPreset: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: String
    public var patch: JSONValue
}

public final class NativeCatalog: Sendable {
    public static let shared = NativeCatalog.load()

    public let plants: [PlantDef]
    public let containers: [ContainerSize]
    public let items: [ItemDef]
    public let materials: [MaterialDef]
    public let wallPresets: [WallPreset]

    private let plantByID: [String: PlantDef]
    private let itemByID: [String: ItemDef]
    private let materialByID: [String: MaterialDef]
    private let containerByID: [String: ContainerSize]

    private struct PlantsFile: Codable {
        var plants: [PlantDef]
        var containers: [ContainerSize]
    }

    private struct MaterialEntry: Codable {
        var def: MaterialDef
    }

    public init(
        plants: [PlantDef],
        containers: [ContainerSize],
        items: [ItemDef],
        materials: [MaterialDef],
        wallPresets: [WallPreset]
    ) {
        self.plants = plants
        self.containers = containers
        self.items = items
        self.materials = materials
        self.wallPresets = wallPresets
        self.plantByID = Dictionary(plants.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.itemByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.materialByID = Dictionary(materials.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.containerByID = Dictionary(containers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public static func load(bundle: Bundle = .main, directory: URL? = nil) -> NativeCatalog {
        let dec = JSONDecoder()
        let plantsData = readResource("plants", bundle: bundle, directory: directory)
        let itemsData = readResource("items", bundle: bundle, directory: directory)
        let materialsData = readResource("materials", bundle: bundle, directory: directory)
        let presetsData = readResource("wall-presets", bundle: bundle, directory: directory)

        let pFile = plantsData.flatMap { try? dec.decode(PlantsFile.self, from: $0) }
            ?? PlantsFile(plants: [], containers: [])
        let items = itemsData.flatMap { try? dec.decode([ItemDef].self, from: $0) } ?? []
        let materials = (materialsData.flatMap { try? dec.decode([MaterialEntry].self, from: $0) } ?? []).map(\.def)
        let presets = presetsData.flatMap { try? dec.decode([WallPreset].self, from: $0) } ?? []

        return NativeCatalog(
            plants: pFile.plants,
            containers: pFile.containers,
            items: items,
            materials: materials,
            wallPresets: presets
        )
    }

    private static func readResource(_ name: String, bundle: Bundle, directory: URL?) -> Data? {
        if let directory {
            let direct = directory.appendingPathComponent("\(name).json")
            if let data = try? Data(contentsOf: direct) { return data }
        }
        if let url = bundle.url(forResource: name, withExtension: "json", subdirectory: "Catalog"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        if let url = bundle.url(forResource: name, withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        return nil
    }

    public func plant(_ id: String) -> PlantDef? { plantByID[id] }
    public func item(_ id: String) -> ItemDef? { itemByID[id] }
    public func material(_ id: String) -> MaterialDef? { materialByID[id] }
    public func container(_ id: String) -> ContainerSize? { containerByID[id] }

    public func materialColorHex(id: String, tint: String? = nil) -> String {
        if let tint, !tint.isEmpty { return tint }
        return material(id)?.color ?? "#8E928C"
    }

    public var plantCategories: [String] {
        Array(Set(plants.map(\.category))).sorted()
    }

    public var materialCategories: [String] {
        Array(Set(materials.map(\.category))).sorted()
    }

    public var itemCategories: [String] {
        Array(Set(items.map(\.category))).sorted()
    }
}
