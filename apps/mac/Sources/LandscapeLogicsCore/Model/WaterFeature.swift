import Foundation

public enum WaterKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case pool, spa, pond, stream
    public var id: Self { self }
    public var label: String {
        switch self {
        case .pool: "Swimming Pool"
        case .spa: "Spa"
        case .pond: "Pond"
        case .stream: "Stream"
        }
    }
}

/// A water feature uses the same editable, arc-aware outline as other hardscape.
public struct WaterFeature: Codable, Equatable, Sendable {
    public var kind: WaterKind
    public var depth: Double
    public var color: String
    public var spilloverEdge: Int?
    public var entryEdge: Int?
    public var light: Bool
    public var fountain: Bool
    public var grades: [BasinGrade]?
    public var gradeBearing: Double?
    public var entries: [BasinEntry]?
    public var glassEdges: [Int]?
    public var motion: Bool?
    public var steam: Bool?

    public init(_ kind: WaterKind) {
        self.kind = kind
        depth = switch kind { case .pool: 1.5; case .spa: 0.85; case .pond: 0.65; case .stream: 0.25 }
        color = switch kind { case .pool: "#318fae"; case .spa: "#458e9e"; case .pond: "#65826c"; case .stream: "#789394" }
        light = kind == .pool || kind == .spa
        fountain = false
    }
}

extension Factory {
    public static func water(_ points: [PathPoint], kind: WaterKind) -> HardscapeObj {
        var basin = hardscape(points, kind: .other)
        basin.height = kind == .spa ? 0.55 : 0.04
        basin.surface = MatRef(kind == .pool || kind == .spa ? "tile-glass-mosaic" : "river-rock")
        basin.coping.enabled = kind == .pool || kind == .spa
        basin.coping.width = kind == .spa ? 0.20 : 0.30
        basin.water = WaterFeature(kind)
        return basin
    }
}

public struct BasinGrade: Codable, Equatable, Sendable {
    public var fraction: Double
    public var depth: Double

    public init(fraction: Double, depth: Double) {
        self.fraction = fraction
        self.depth = depth
    }
}

public struct BasinEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case seat, stairs }
    public var id: String
    public var kind: Kind
    public var edge: Int
    public var offset: Double
    public var width: Double
    public var tread: Double
    public var rise: Double
    public var count: Int

    public init(kind: Kind, edge: Int) {
        id = uid("basin-entry")
        self.kind = kind
        self.edge = edge
        offset = 0.5
        width = kind == .seat ? 1.8 : 1.2
        tread = kind == .seat ? 0.5 : 0.3
        rise = kind == .seat ? 0.43 : 0.2
        count = kind == .seat ? 1 : 4
    }
}

public struct BasinFloor: Sendable {
    public let waterline: Double
    private let axis: Vec2
    private let lower: Double
    private let span: Double
    private let grades: [BasinGrade]

    public init(outline: [Vec2], rim: Double, water: WaterFeature) {
        waterline = rim - (water.spilloverEdge == nil ? 0.10 : 0.025)
        let direction = (water.gradeBearing ?? 0) * .pi / 180
        axis = Vec2(sin(direction), cos(direction))
        let projection = outline.map { $0.x * sin(direction) + $0.y * cos(direction) }
        let low = projection.min() ?? 0
        lower = low
        span = max(1e-9, (projection.max() ?? low) - low)
        let stations = (water.grades ?? []).filter { $0.fraction.isFinite && $0.depth.isFinite }
            .map { BasinGrade(fraction: min(1, max(0, $0.fraction)), depth: min(8, max(0.12, $0.depth))) }
        let base = max(0.12, water.depth)
        var unique = [0.0: base, 1.0: base]
        for station in stations { unique[station.fraction] = station.depth }
        grades = unique.sorted { $0.key < $1.key }.map { BasinGrade(fraction: $0.key, depth: $0.value) }
    }

    public func depth(x: Double, y: Double) -> Double {
        let t = min(1, max(0, (x * axis.x + y * axis.y - lower) / span))
        for (a, b) in zip(grades, grades.dropFirst()) where t <= b.fraction {
            let k = (t - a.fraction) / (b.fraction - a.fraction)
            return a.depth + (b.depth - a.depth) * k
        }
        return grades.last?.depth ?? 0.12
    }

    public func elevation(_ x: Double, _ y: Double) -> Double { waterline - depth(x: x, y: y) }

    /// Integrates the cross-sectional depth profile over a footprint.
    public func volume(in shape: Shape2D) -> Double {
        let triangles = Polygon.triangulate(shape)
        var result = 0.0
        for i in stride(from: 0, to: triangles.indices.count, by: 3) {
            let a = triangles.points[triangles.indices[i]]
            let b = triangles.points[triangles.indices[i + 1]]
            let c = triangles.points[triangles.indices[i + 2]]
            for (low, high) in zip(grades, grades.dropFirst()) {
                func t(_ point: Vec2) -> Double { (point.x * axis.x + point.y * axis.y - lower) / span }
                func clip(_ ring: [Vec2], station: Double, keepAbove: Bool) -> [Vec2] {
                    guard let last = ring.last else { return [] }
                    var out: [Vec2] = [], previous = last
                    for point in ring {
                        let a = t(previous), b = t(point)
                        let insideA = keepAbove ? a >= station : a <= station
                        let insideB = keepAbove ? b >= station : b <= station
                        if insideA != insideB {
                            let k = (station - a) / (b - a)
                            out.append(Vec2(previous.x + k * (point.x - previous.x), previous.y + k * (point.y - previous.y)))
                        }
                        if insideB { out.append(point) }
                        previous = point
                    }
                    return out
                }
                let band = clip(clip([a, b, c], station: low.fraction, keepAbove: true), station: high.fraction, keepAbove: false)
                guard band.count >= 3 else { continue }
                let center = Polygon.centroid(band)
                result += Polygon.area(band) * depth(x: center.x, y: center.y)
            }
        }
        return result
    }
}
