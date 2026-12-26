import Foundation

public struct SurveyPoints: Sendable {
    public let points: [Vec3]
    public let bounds: Rect2
    public let low: Double
    public let high: Double

    /// Reads coordinates in X, Y, Z order, or uses a header to locate named columns.
    public static func parse(_ input: String, metersPerUnit: Double) throws -> SurveyPoints {
        let lines = input.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        guard let first = lines.first else { throw ToolError("The survey file is empty.") }
        let delimiter: Character = first.contains("\t") ? "\t" : first.contains(";") ? ";" : ","
        func cells(_ line: Substring) -> [String] {
            line.split(separator: delimiter, omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"\u{FEFF}")))
            }
        }
        return try parse(rows: lines.map(cells), metersPerUnit: metersPerUnit)
    }

    public static func parse(rows: [[String]], metersPerUnit: Double) throws -> SurveyPoints {
        guard metersPerUnit.isFinite, metersPerUnit > 0 else { throw ToolError("Choose a valid survey unit.") }
        guard let first = rows.first else { throw ToolError("The survey is empty.") }
        let header = first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let aliases = [["x", "easting", "east"], ["y", "northing", "north"], ["z", "elevation", "height", "elev"]]
        let matches = aliases.compactMap { names in header.firstIndex(where: names.contains) }
        let hasHeader = matches.count == 3
        let indices = hasHeader ? matches : [0, 1, 2]
        let maximum = indices.max() ?? 2
        var unique: [Vec2: (sum: Double, count: Int)] = [:]
        for (index, columns) in rows.enumerated() where !hasHeader || index > 0 {
            let coordinates = maximum < columns.count ? indices.compactMap { Double(columns[$0].trimmingCharacters(in: .whitespacesAndNewlines)) } : []
            guard coordinates.count == 3, coordinates.allSatisfy({ $0.isFinite && abs($0 * metersPerUnit) < 100_000_000 }) else {
                throw ToolError("Survey row \(index + 1) needs numeric X, Y and Z values.")
            }
            let xy = Vec2(coordinates[0] * metersPerUnit, coordinates[1] * metersPerUnit)
            let z = coordinates[2] * metersPerUnit
            let old = unique[xy] ?? (0, 0)
            unique[xy] = (old.sum + z, old.count + 1)
        }
        guard let bounds = Rect2(Array(unique.keys)), unique.count >= 3, bounds.width > 0.01, bounds.height > 0.01 else {
            throw ToolError("Provide at least three distinct points spanning both survey axes.")
        }
        let points = unique.map { Vec3(x: $0.key.x, y: $0.key.y, z: $0.value.sum / Double($0.value.count)) }
            .sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        return SurveyPoints(points: points, bounds: bounds, low: points.map(\.z).min() ?? 0, high: points.map(\.z).max() ?? 0)
    }

    public func apply(to project: inout Project, fitSite: Bool, centerSurvey: Bool, normalize: Bool) {
        let cx = project.site.x + project.site.width / 2, cy = project.site.y + project.site.depth / 2
        let dx = centerSurvey ? bounds.center.x - cx : 0
        let dy = centerSurvey ? bounds.center.y - cy : 0
        if fitSite {
            project.site.width = max(3, bounds.width)
            project.site.depth = max(3, bounds.height)
            project.site.x = bounds.center.x - dx - project.site.width / 2
            project.site.y = bounds.center.y - dy - project.site.depth / 2
        }
        let site = project.site
        let spacing = max(0.25, max(site.width, site.depth) / 160)
        let nx = max(3, Int(ceil(site.width / spacing)) + 1)
        let ny = max(3, Int(ceil(site.depth / spacing)) + 1)
        let offset = normalize ? low : 0
        let tree = SurveyIndex(points[...], axis: 0)
        var elevations: [Float] = []
        elevations.reserveCapacity(nx * ny)
        for j in 0..<ny {
            for i in 0..<nx {
                let x = site.x + Double(i) * site.width / Double(nx - 1) + dx
                let y = site.y + Double(j) * site.depth / Double(ny - 1) + dy
                let near = tree.nearest(x, y)
                let z: Double
                if let closest = near.first, closest.distance < 1e-10 {
                    z = closest.elevation
                } else {
                    let weight = near.reduce(0.0) { $0 + 1 / $1.distance }
                    z = near.reduce(0.0) { $0 + $1.elevation / $1.distance } / max(1e-30, weight)
                }
                elevations.append(Float(z - offset))
            }
        }
        project.terrain.base = 0
        project.terrain.slope.enabled = false
        project.terrain.gis = GridData(nx: nx, ny: ny, data: TerrainEdit.encodeF32(elevations))
    }
}

private indirect enum SurveyIndex {
    case leaf
    case branch(Vec3, axis: Int, low: SurveyIndex, high: SurveyIndex)

    init(_ points: ArraySlice<Vec3>, axis: Int) {
        guard !points.isEmpty else { self = .leaf; return }
        let ordered = points.sorted { axis == 0 ? ($0.x, $0.y) < ($1.x, $1.y) : ($0.y, $0.x) < ($1.y, $1.x) }
        let middle = ordered.count / 2
        self = .branch(ordered[middle], axis: axis, low: SurveyIndex(ordered[..<middle], axis: 1 - axis),
                       high: SurveyIndex(ordered[(middle + 1)...], axis: 1 - axis))
    }

    func nearest(_ x: Double, _ y: Double) -> [(distance: Double, elevation: Double)] {
        var results: [(distance: Double, elevation: Double)] = []
        func query(_ node: SurveyIndex) {
            guard case .branch(let p, let axis, let low, let high) = node else { return }
            let dx = x - p.x, dy = y - p.y, d = dx * dx + dy * dy
            if results.count < 8 || d < (results.last?.distance ?? .infinity) {
                let index = results.firstIndex { $0.distance > d } ?? results.count
                results.insert((d, p.z), at: index)
                if results.count > 8 { results.removeLast() }
            }
            let split = axis == 0 ? dx : dy
            query(split <= 0 ? low : high)
            if results.count < 8 || split * split <= (results.last?.distance ?? .infinity) {
                query(split <= 0 ? high : low)
            }
        }
        query(self)
        return results
    }
}
