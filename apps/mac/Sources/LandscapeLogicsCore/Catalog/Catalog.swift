// Plant, object and material catalogs. The JSON in Resources is generated from the web app's TypeScript catalogs
// with `npm run catalogs:native` in that repo; edit the catalogs there, not the JSON.

import Foundation

public struct PlantDef: Codable, Sendable, Identifiable {
    public var id: String
    public var common: String
    public var botanical: String
    public var category: String
    /// Mature height and canopy spread, meters.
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
    /// Bloom months (1 to 12), fall color, and growing conditions. Used by the 3D plant models.
    public var bloom: [Int]?
    public var fall: String?
    public var sun: String?
    public var water: String?
}

public struct ContainerSize: Codable, Sendable, Identifiable {
    public var id: String
    public var label: String
    /// Installed size as a fraction of mature size.
    public var scale: Double
}

public struct ColorSlot: Codable, Sendable {
    public var key: String
    public var label: String
    public var `default`: String
}

public struct ItemDef: Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: String
    public var subcategory: String?
    /// [width (x), depth, height], meters.
    public var size: [Double]
    public var colorSlots: [ColorSlot]?
    public var tags: [String]?
    /// Fire effect position and size, for fire features.
    public var fire: JSONValue?
    /// Built-in light (point or spot), for light fixtures.
    public var light: JSONValue?
    public var small: Bool?
    public var hasFire: Bool { fire != nil }
}

public struct MaterialDef: Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: String
    /// Real-world texture tile size, meters.
    public var size: Double
    public var color: String
    public var roughness: Double
    public var tags: [String]?
}

public struct WallPreset: Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: String
    /// Raw wall fields (meters) merged into a wall object.
    public var patch: JSONValue
}

public final class Catalog: @unchecked Sendable {
    public static let shared = Catalog()

    public let plants: [PlantDef]
    public let containers: [ContainerSize]
    public let items: [ItemDef]
    public let materials: [MaterialDef]
    public let wallPresets: [WallPreset]
    private let plantIndex: [String: PlantDef]
    private let itemIndex: [String: ItemDef]
    private let materialIndex: [String: MaterialDef]

    private struct PlantsFile: Codable { var plants: [PlantDef]; var containers: [ContainerSize] }
    private struct MaterialEntry: Codable { var def: MaterialDef }

    init() {
        let dec = JSONDecoder()
        let p = (try? dec.decode(PlantsFile.self, from: Catalog.data("plants"))) ?? PlantsFile(plants: [], containers: [])
        plants = p.plants
        containers = p.containers
        items = (try? dec.decode([ItemDef].self, from: Catalog.data("items"))) ?? []
        materials = ((try? dec.decode([MaterialEntry].self, from: Catalog.data("materials"))) ?? []).map(\.def)
        wallPresets = (try? dec.decode([WallPreset].self, from: Catalog.data("wall-presets"))) ?? []
        plantIndex = Dictionary(plants.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        itemIndex = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        materialIndex = Dictionary(materials.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Catalog files live in the app's Resources/Catalog folder, or in the package bundle when testing.
    private static func data(_ name: String) -> Data {
        if let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Catalog"), let d = try? Data(contentsOf: url) { return d }
        if let url = Bundle.module.url(forResource: "Resources/\(name)", withExtension: "json"), let d = try? Data(contentsOf: url) { return d }
        return Data("[]".utf8)
    }

    public func plant(_ id: String) -> PlantDef? { plantIndex[id] }
    public func item(_ id: String) -> ItemDef? { itemIndex[id] }
    public func material(_ id: String) -> MaterialDef? { materialIndex[id] }
    public func container(_ id: String) -> ContainerSize? { containers.first { $0.id == id } }

    /// Base color of a material reference (hex), including its tint.
    public func color(of ref: MatRef) -> String { ref.tint ?? material(ref.id)?.color ?? "#9a9a9a" }
}
