import Foundation
import SwiftUI

struct PlantDef: Codable, Identifiable, Sendable, Hashable {
    var id: String
    var common: String
    var botanical: String
    var category: String
    var height: Double
    var spread: Double
    var zones: [Int]
    var evergreen: Bool
    var foliage: String
    var form: String
    var containers: [String]
    var sun: String?
    var water: String?
    var flower: String?
}

struct ContainerSize: Codable, Identifiable, Sendable {
    var id: String
    var label: String
    var scale: Double
}

struct ItemDef: Codable, Identifiable, Sendable, Hashable {
    var id: String
    var name: String
    var category: String
    var subcategory: String?
    var size: [Double]
}

struct MaterialDef: Codable, Identifiable, Sendable, Hashable {
    var id: String
    var name: String
    var category: String
    var size: Double
    var color: String
    var roughness: Double
}

final class Catalog: @unchecked Sendable {
    static let shared = Catalog()

    let plants: [PlantDef]
    let containers: [ContainerSize]
    let items: [ItemDef]
    let materials: [MaterialDef]

    private struct PlantsFile: Codable { var plants: [PlantDef]; var containers: [ContainerSize] }
    private struct MaterialEntry: Codable { var def: MaterialDef }

    init(bundle: Bundle = .main) {
        let dec = JSONDecoder()
        func data(_ name: String) -> Data {
            if let url = bundle.url(forResource: name, withExtension: "json", subdirectory: "Catalog"),
               let d = try? Data(contentsOf: url) { return d }
            if let url = bundle.url(forResource: name, withExtension: "json"),
               let d = try? Data(contentsOf: url) { return d }
            return Data("{}".utf8)
        }
        let plantsFile = (try? dec.decode(PlantsFile.self, from: data("plants"))) ?? PlantsFile(plants: [], containers: [])
        plants = plantsFile.plants
        containers = plantsFile.containers
        items = (try? dec.decode([ItemDef].self, from: data("items"))) ?? []
        materials = ((try? dec.decode([MaterialEntry].self, from: data("materials"))) ?? []).map(\.def)
    }

    func plant(_ id: String) -> PlantDef? { plants.first { $0.id == id } }
    func material(_ id: String) -> MaterialDef? { materials.first { $0.id == id } }

    func containerLabel(_ id: String) -> String {
        containers.first { $0.id == id }?.label ?? id
    }

    /// Installed price tier from container size, matching Studio's plant pricing bands.
    func priceTier(for plant: PlantDef) -> (label: String, usd: Double) {
        let ids = Set(plant.containers)
        if ids.contains("bb") || ids.contains("36box") { return ("Specimen / B&B", 650) }
        if ids.contains("24box") { return ("Large tree", 420) }
        if ids.contains("15gal") { return ("Large", 185) }
        if ids.contains("5gal") || ids.contains("7gal") { return ("Medium", 85) }
        return ("Small", 42)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var n: UInt64 = 0
        Scanner(string: s).scanHexInt64(&n)
        let r = Double((n >> 16) & 255) / 255
        let g = Double((n >> 8) & 255) / 255
        let b = Double(n & 255) / 255
        self.init(red: r, green: g, blue: b)
    }
}
