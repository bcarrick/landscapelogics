import Foundation

/// Surveyed geometry and identified plants expressed in the design’s local meter coordinates.
public struct PropertyEvidence: Codable, Equatable, Sendable {
    public struct Facade: Codable, Equatable, Sendable {
        public var houseID: String?
        public var outline: [PathPoint]?
        public var wallHeight: Double?
        public var openings: [Opening]?
        /// The walls (footprint edges) the openings were surveyed on. When given, only those walls'
        /// openings are replaced and the rest keep theirs; when nil, `openings` replaces them all.
        public var edges: [Int]?
    }

    public struct Plant: Codable, Equatable, Sendable {
        /// The capture's label for the plant (T1, S2…), kept as the plant's name.
        public var id: String?
        /// A Landscape Logics species ID, or a botanical or common name that matches one.
        public var species: String
        public var location: Vec2
        public var height: Double?
        public var spread: Double?
    }

    public var source: String
    public var facade: Facade?
    public var plants: [Plant]?
    public var replaceEstimatedPlants: Bool?

    public func apply(to project: inout Project) throws {
        var result = project
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ToolError("Include the source of the field measurements.") }
        if let facade {
            let index = facade.houseID.flatMap(result.index(of:)) ?? (facade.houseID == nil ? result.objects.firstIndex {
                if case .house = $0 { return true }
                return false
            } : nil)
            guard let index, case .house(var house) = result.objects[index], !result.isLocked(result.objects[index]) else {
                throw ToolError("Select an editable house that matches the supplied façade survey.")
            }
            if let outline = facade.outline {
                guard outline.count >= 3, PathOps.area(outline) >= 0.01, facade.openings != nil else {
                    throw ToolError("Supply a valid footprint and its openings together so the edge numbers stay aligned.")
                }
                house.points = outline
                house.roof.gableEdges = []
                house.roof.hipEdges = []
                house.roof.shedEdge = 0
            }
            if let wallHeight = facade.wallHeight {
                guard wallHeight.isFinite, wallHeight > 0.2 else { throw ToolError("Wall height must be positive.") }
                house.wallHeight = wallHeight
            }
            if let openings = facade.openings {
                guard Set(openings.map(\.id)).count == openings.count, openings.allSatisfy({ opening in
                    guard house.points.indices.contains(opening.edge), opening.width > 0.14, opening.height > 0.14,
                          opening.sill >= 0, opening.sill + opening.height <= house.wallHeight + 0.001 else { return false }
                    let a = house.points[opening.edge], b = house.points[(opening.edge + 1) % house.points.count]
                    let length = hypot(b.x-a.x, b.y-a.y)
                    return opening.offset >= opening.width/2 && opening.offset <= length-opening.width/2
                }) else { throw ToolError("A surveyed opening doesn’t fit its wall or repeats an opening ID.") }
                if let edges = facade.edges, facade.outline == nil {
                    let surveyed = Set(edges).union(openings.map(\.edge))
                    house.openings = house.openings.filter { !surveyed.contains($0.edge) } + openings
                } else {
                    house.openings = openings
                }
            }
            result.objects[index] = .house(house)
        }
        if let plants {
            let mapped = try plants.map { record -> DesignObject in
                guard let species = Self.species(record.species) else {
                    throw ToolError("“\(record.species)”\(record.id.map { " (\($0))" } ?? "") isn’t a Landscape Logics species. Use a species ID from the capture’s context.md, or a botanical name in the catalog.")
                }
                guard record.location.x.isFinite, record.location.y.isFinite, (record.height ?? 1) > 0, (record.spread ?? 1) > 0 else {
                    throw ToolError("A field plant has invalid dimensions.")
                }
                var plant = Factory.plant(species.id, x: record.location.x, y: record.location.y)
                if let id = record.id { plant.name = "\(id) \(species.common)" }
                plant.estimatedExisting = true
                plant.identifiedBy = source
                if let height = record.height, species.height > 0 { plant.scale = height / species.height }
                if let spread = record.spread, species.spread > 0, plant.scale > 0 { plant.crownScale = spread / (species.spread * plant.scale) }
                return .plant(plant)
            }
            if replaceEstimatedPlants == true {
                let unlockedEstimates = Set(result.objects.compactMap { object -> String? in
                    guard case .plant(let plant) = object, plant.estimatedExisting == true, plant.identifiedBy == nil, !result.isLocked(object) else { return nil }
                    return object.id
                })
                result.objects.removeAll { unlockedEstimates.contains($0.id) }
            }
            result.objects += mapped
        }
        var sources = result.propertyEvidenceSources ?? []
        if !sources.contains(source) { sources.append(source) }
        result.propertyEvidenceSources = sources
        project = result
    }

    /// A catalog plant by ID, else by botanical or common name (case and punctuation ignored), else
    /// by botanical genus and species alone (so a cultivar name or a missing one still matches).
    public static func species(_ name: String) -> PlantDef? {
        if let p = Catalog.shared.plant(name) { return p }
        func norm(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: "‘", with: "'").replacingOccurrences(of: "’", with: "'")
                .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted).filter { !$0.isEmpty }.joined(separator: " ")
        }
        let n = norm(name)
        guard !n.isEmpty else { return nil }
        let plants = Catalog.shared.plants
        if let p = plants.first(where: { norm($0.id) == n || norm($0.botanical) == n || norm($0.common) == n }) { return p }
        func binomial(_ s: String) -> String { norm(s).split(separator: " ").filter { !$0.contains("'") }.prefix(2).joined(separator: " ") }
        let b = binomial(name)
        guard b.contains(" ") else { return nil }
        return plants.first { binomial($0.botanical) == b }
    }
}
