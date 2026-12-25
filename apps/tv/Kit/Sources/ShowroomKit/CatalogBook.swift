// The shared native catalog, ready to browse: filters, sizes in feet, and the studio's default price for each entry.

import CoreGraphics
import Foundation
import GroundworkCore
import ShowroomScene

public struct CatalogEntry: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case plants = "Plants", hardscape = "Hardscape & Materials", features = "Furnishings & Features"
        public var id: Self { self }
    }
    public struct Fact: Hashable, Sendable, Identifiable {
        public var name: String, value: String, symbol: String
        public var id: String { name }
    }
    /// One size of a plant with what the studio charges for it.
    public struct PriceTier: Hashable, Sendable, Identifiable {
        public var name: String, price: Double, unit: String
        public var id: String { name }
    }
    public var kind: Kind
    public var ref: String
    public var name: String
    public var detail: String
    public var category: String
    public var facts: [Fact]
    public var prices: [PriceTier]
    public var search: String
    public var id: String { "\(kind.rawValue)|\(ref)" }
}

public enum CatalogBook {
    public static let entries: [CatalogEntry.Kind: [CatalogEntry]] = [
        .plants: Catalog.shared.plants.map(plant), .hardscape: Catalog.shared.materials.map(material), .features: Catalog.shared.items.map(item),
    ]

    public static func categories(_ kind: CatalogEntry.Kind) -> [String] {
        var seen = Set<String>()
        return (entries[kind] ?? []).map(\.category).filter { seen.insert($0).inserted }
    }

    public static func find(_ kind: CatalogEntry.Kind, category: String?, query: String = "") -> [CatalogEntry] {
        let words = query.lowercased().split(separator: " ")
        return (entries[kind] ?? []).filter { e in (category == nil || e.category == category) && words.allSatisfy { e.search.contains($0) } }
    }

    public static func title(_ category: String) -> String { category.split(separator: "-").map(\.capitalized).joined(separator: " ") }

    /// The estimate's price key for a plant container (SmartData.estimate).
    static func priceKey(container c: String) -> String {
        c.contains("box") || c == "bb" ? "plant:tree" : c == "15gal" ? "plant:large" : c == "5gal" || c == "7gal" ? "plant:medium" : "plant:small"
    }
    /// The estimate's price key for paving in a material (SmartData.hardscapeKey). Nil when the estimate prices that material some other way.
    static func priceKey(material m: MaterialDef) -> String? {
        switch m.category {
        case "concrete": "hardscape:concrete"
        case "natural-stone", "tile": "hardscape:stone"
        case "pavers", "brick": "hardscape:pavers"
        case "gravel": "hardscape:gravel"
        case "mulch": "hardscape:mulch"
        case "grass": "hardscape:lawn"
        case "wood-decking", "composite-decking": "deck:surface"
        case "wall-stone", "block": "wall:face"
        default: nil
        }
    }

    static func feet(_ m: Double) -> String {
        let inches = (m / 0.0254).rounded()
        if inches < 24 { return "\(Int(inches))″" }
        let f = Int(inches) / 12, i = Int(inches) % 12
        return i == 0 || f >= 6 ? "\(Int((inches / 12).rounded()))′" : "\(f)′ \(i)″"
    }
    static func months(_ list: [Int]?) -> String? {
        guard let list, !list.isEmpty else { return nil }
        let names = Calendar(identifier: .gregorian).shortMonthSymbols
        let valid = list.filter { (1...12).contains($0) }
        guard let first = valid.first, let last = valid.last else { return nil }
        return first == last ? names[first - 1] : "\(names[first - 1]) to \(names[last - 1])"
    }
    static func sun(_ s: String?) -> String? {
        switch s { case "full": "Full sun"; case "full-part": "Sun to part shade"; case "part": "Part sun"; case "part-shade": "Part shade"; case "shade": "Shade"; default: nil }
    }

    static func plant(_ p: PlantDef) -> CatalogEntry {
        var facts: [CatalogEntry.Fact] = [.init(name: "Mature size", value: "\(feet(p.height)) tall, \(feet(p.spread)) wide", symbol: "ruler")]
        if let a = p.zones.first, let b = p.zones.last { facts.append(.init(name: "USDA zones", value: a == b ? "\(a)" : "\(a) to \(b)", symbol: "thermometer.medium")) }
        if let s = sun(p.sun) { facts.append(.init(name: "Light", value: s, symbol: "sun.max")) }
        if let w = p.water { facts.append(.init(name: "Water", value: w.capitalized, symbol: "drop")) }
        if let b = months(p.bloom) { facts.append(.init(name: "Blooms", value: b, symbol: "camera.macro")) }
        facts.append(.init(name: "Foliage", value: p.evergreen ? "Evergreen" : "Drops its leaves", symbol: "leaf"))
        let prices = p.containers.compactMap { c -> CatalogEntry.PriceTier? in
            guard let size = Catalog.shared.container(c), let price = SmartData.price(priceKey(container: c)) else { return nil }
            return .init(name: size.label, price: price.price, unit: "each")
        }
        return CatalogEntry(kind: .plants, ref: p.id, name: p.common, detail: p.botanical, category: p.category, facts: facts, prices: prices,
                            search: ([p.common, p.botanical, p.category] + (p.tags ?? [])).joined(separator: " ").lowercased())
    }

    static func material(_ m: MaterialDef) -> CatalogEntry {
        let price = priceKey(material: m).flatMap(SmartData.price)
        return CatalogEntry(kind: .hardscape, ref: m.id, name: m.name, detail: title(m.category), category: m.category,
                            facts: [.init(name: "Pattern repeat", value: feet(m.size), symbol: "square.grid.3x3"),
                                    .init(name: "Finish", value: m.roughness < 0.35 ? "Polished" : m.roughness < 0.65 ? "Honed" : "Textured", symbol: "sparkles")],
                            prices: price.map { [.init(name: $0.label, price: $0.price, unit: unit($0.unit))] } ?? [],
                            search: ([m.name, m.category] + (m.tags ?? [])).joined(separator: " ").lowercased())
    }

    static func item(_ i: ItemDef) -> CatalogEntry {
        var facts: [CatalogEntry.Fact] = []
        if i.size.count == 3 { facts.append(.init(name: "Size", value: "\(feet(i.size[0])) wide, \(feet(i.size[1])) deep, \(feet(i.size[2])) high", symbol: "ruler")) }
        if i.light != nil { facts.append(.init(name: "Lighting", value: "Lights up at night", symbol: "lightbulb")) }
        if i.hasFire { facts.append(.init(name: "Fire", value: "Live flame", symbol: "flame")) }
        let price = i.light != nil ? SmartData.price("light:fixture") : nil
        return CatalogEntry(kind: .features, ref: i.id, name: i.name, detail: title(i.subcategory ?? i.category), category: i.category, facts: facts,
                            prices: price.map { [.init(name: $0.label, price: $0.price, unit: unit($0.unit))] } ?? [],
                            search: ([i.name, i.category, i.subcategory ?? ""] + (i.tags ?? [])).joined(separator: " ").lowercased())
    }

    static func unit(_ u: String) -> String { switch u { case "sqft": "per sq ft"; case "lf": "per foot"; case "cuyd": "per cu yd"; default: "each" } }

    /// The entry's picture, drawn once from the same 3D model or texture the designs use and then kept on disk.
    @MainActor
    public static func picture(_ e: CatalogEntry, maxPixels: Int, images: ImageStore = .shared) async throws -> Picture? {
        let key = "catalog-2|\(e.id)"
        return try await images.picture(key, maxPixels: maxPixels) {
            switch e.kind {
            case .hardscape:
                let ref = e.ref
                return await Task.detached { PropertyImages.swatch(ref).flatMap { ImageCoding.jpeg($0) } }.value
            case .plants, .features: return try await RenderQueue.shared.catalog(e)
            }
        }
    }
}
