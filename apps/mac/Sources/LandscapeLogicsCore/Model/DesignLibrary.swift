import Foundation

public struct DesignLibrary: Codable, Equatable, Sendable {
    public var title: String
    public var attribution: String
    public var models: [ImportedModel]?
    public var materials: [ImportedMaterial]?
    public var plantPhotos: [String: Data]?
    public var symbols: [PlanSymbol]?
    public var presets: [DesignPreset]?

    public func importInto(_ project: inout Project) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !attribution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolError("Library packs need a title and a source or license attribution.")
        }
        guard (models ?? []).allSatisfy({ !$0.id.isEmpty && !$0.usdz.isEmpty && $0.size.count == 3 && $0.size.allSatisfy { $0.isFinite && $0 >= 0 } }),
              (materials ?? []).allSatisfy({ !$0.id.isEmpty && !$0.albedo.isEmpty && $0.tileSize > 0 }),
              (plantPhotos ?? [:]).allSatisfy({ Catalog.shared.plant($0.key) != nil && !$0.value.isEmpty }),
              (symbols ?? []).allSatisfy({ !$0.id.isEmpty && !$0.paths.isEmpty && $0.paths.allSatisfy { $0.count > 1 } }),
              (presets ?? []).allSatisfy({ !$0.id.isEmpty && !$0.objects.isEmpty }) else {
            throw ToolError("The library has incomplete assets or unknown plant IDs.")
        }
        var modelMap = project.importedModels ?? [:], materialMap = project.importedMaterials ?? [:]
        for model in models ?? [] {
            if let existing = modelMap[model.id], existing != model {
                throw ToolError("A different model already uses ID \(model.id).")
            }
            modelMap[model.id] = model
        }
        for material in materials ?? [] {
            if let existing = materialMap[material.id], existing != material {
                throw ToolError("A different material already uses ID \(material.id).")
            }
            materialMap[material.id] = material
        }
        var catalogs = project.designLibraries ?? [:]
        catalogs[title] = DesignLibrary(title: title, attribution: attribution, models: nil, materials: nil,
                                       plantPhotos: plantPhotos, symbols: symbols, presets: presets)
        project.importedModels = modelMap.isEmpty ? nil : modelMap
        project.importedMaterials = materialMap.isEmpty ? nil : materialMap
        project.designLibraries = catalogs
    }
}

public struct PlanSymbol: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Paths in normalized plan coordinates, centered on the symbol’s insertion point.
    public var paths: [[Vec2]]

    public init(id: String, name: String, paths: [[Vec2]]) {
        self.id = id
        self.name = name
        self.paths = paths
    }

    public static let original: [PlanSymbol] = {
        let ring = (0...24).map { i in Vec2(cos(Double(i) * .pi / 12) * 0.42, sin(Double(i) * .pi / 12) * 0.42) }
        return [
            PlanSymbol(id: "groundwork-tree", name: "Tree canopy", paths: [ring, [Vec2(-0.12,0),Vec2(0.12,0)], [Vec2(0,-0.12),Vec2(0,0.12)]]),
            PlanSymbol(id: "groundwork-valve", name: "Valve", paths: [[Vec2(-0.42,-0.27),Vec2(0.42,0.27),Vec2(0.42,-0.27),Vec2(-0.42,0.27),Vec2(-0.42,-0.27)]]),
            PlanSymbol(id: "groundwork-bench", name: "Bench", paths: [[Vec2(-0.48,-0.18),Vec2(0.48,-0.18),Vec2(0.48,0.18),Vec2(-0.48,0.18),Vec2(-0.48,-0.18)],
                                                                   [Vec2(-0.48,0.06),Vec2(0.48,0.06)], [Vec2(-0.48,-0.06),Vec2(0.48,-0.06)]])
        ]
    }()
}

public struct DesignPreset: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var objects: [DesignObject]

    public func placed(at point: Vec2) throws -> [DesignObject] {
        let source = Rect2(objects.compactMap(\.bounds).flatMap { [Vec2($0.minX,$0.minY), Vec2($0.maxX,$0.maxY)] })?.center ?? Vec2(0,0)
        return try objects.map { model in
            let translated = model.translated(dx: point.x-source.x, dy: point.y-source.y)
            let raw = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(translated))
                .setting("id", .string(uid(model.type)))
            return try JSONDecoder().decode(DesignObject.self, from: JSONEncoder().encode(raw))
        }
    }

    public static let original: [DesignPreset] = [
        DesignPreset(id: "pool-courtyard", name: "Pool courtyard", objects: [
            .hardscape(Factory.hardscape(Factory.rect(cx: 0, cy: 0, width: 10, depth: 7), kind: .patio)),
            .hardscape(Factory.water(Factory.rect(cx: 0, cy: 0, width: 7, depth: 3.6), kind: .pool)),
            .item(Factory.item("chaise-lounge", x: -1.3, y: 2.7)), .item(Factory.item("chaise-lounge", x: 1.3, y: 2.7))
        ]),
        DesignPreset(id: "planted-courtyard", name: "Planted courtyard", objects: [
            .hardscape(Factory.hardscape(Factory.rect(cx: 0, cy: 0, width: 5.8, depth: 4.4), kind: .patio)),
            .hardscape(Factory.hardscape(Factory.rect(cx: 0, cy: 3, width: 5.8, depth: 1.6), kind: .bed)),
            .plant(Factory.plant("annabelle-hydrangea", x: -1.8, y: 3)), .plant(Factory.plant("annabelle-hydrangea", x: 0, y: 3)),
            .plant(Factory.plant("annabelle-hydrangea", x: 1.8, y: 3))
        ])
    ]
}

extension Project {
    public var planSymbols: [PlanSymbol] {
        var symbols = Dictionary(uniqueKeysWithValues: PlanSymbol.original.map { ($0.id, $0) })
        for library in (designLibraries ?? [:]).values.sorted(by: { $0.title < $1.title }) {
            for symbol in library.symbols ?? [] { symbols[symbol.id] = symbol }
        }
        return symbols.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    public func plantPhoto(_ id: String) -> Data? {
        (designLibraries ?? [:]).values.sorted { $0.title < $1.title }.lazy.compactMap { $0.plantPhotos?[id] }.first
    }
}
