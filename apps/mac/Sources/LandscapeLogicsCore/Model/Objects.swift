// Design objects. Field names and meanings match the web app's src/model/types.ts exactly, so
// projects round-trip between the two. All lengths are meters; angles are radians unless noted.

import Foundation

public struct Vec2: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct Vec3: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
}

/// A path vertex. `b` is the DXF bulge of the segment that starts here (tan(sweep/4)).
public struct PathPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var b: Double?
    public init(x: Double, y: Double, b: Double? = nil) { self.x = x; self.y = y; self.b = b }
    public var vec: Vec2 { Vec2(x, y) }
}

/// Reference to a library or custom material with per-use adjustments.
public struct MatRef: Codable, Equatable, Sendable {
    public var id: String
    public var tint: String?
    /// Texture rotation in degrees.
    public var rot: Double?
    public var scale: Double?
    public init(_ id: String) { self.id = id }
}

public enum ElevationMode: String, Codable, Sendable { case relative, absolute }
public enum RoofStyle: String, Codable, Sendable, CaseIterable { case hip, gable, flat, shed, none }
public enum WallKind: String, Codable, Sendable, CaseIterable { case wall, fence, railing, retaining, hedge }
public enum HardscapeKind: String, Codable, Sendable, CaseIterable { case patio, walkway, driveway, step, lawn, bed, gravel, kitchen, other }

// MARK: - House

public struct Opening: Codable, Equatable, Sendable {
    public var id: String
    public var edge: Int
    public var offset: Double
    public var width: Double
    public var height: Double
    public var sill: Double
    /// window, picture, door, french, slider, garage, opening
    public var kind: String
    public var color: String?
    public var grid: [Int]?
    public var shutters: Bool?
    public var recess: Double?
}

public struct Roof: Codable, Equatable, Sendable {
    public var style: RoofStyle
    /// Rise over run (6/12 = 0.5).
    public var pitch: Double
    public var overhang: Double
    public var gableEdges: [Int]
    public var hipEdges: [Int]
    public var shedEdge: Int
    public var fascia: Double
    public var parapet: Double
}

public struct HouseObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var points: [PathPoint]
    public var wallHeight: Double
    public var floorHeight: Double
    public var wallThickness: Double
    public var roofOnly: Bool
    public var postSize: Double
    public var roof: Roof
    public var wall: MatRef
    public var roofMat: MatRef
    public var trim: MatRef
    public var foundation: MatRef
    public var openings: [Opening]
    public var interiorLights: Bool
    public var facadeDetail: Bool?
}

// MARK: - Walls, fences, railings

public struct Gate: Codable, Equatable, Sendable {
    public var id: String
    public var position: Double
    public var width: Double
    public var style: String
}

public struct WallCap: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var overhang: Double
    public var height: Double
    public var material: MatRef
    public var profile: String
}

public struct Pillars: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var width: Double
    public var extra: Double
    public var spacing: Double
    public var round: Bool
    public var cap: String
    public var material: MatRef
}

public struct FenceSpec: Codable, Equatable, Sendable {
    public var style: String
    public var postSpacing: Double
    public var postSize: Double
    public var color: String
    public var material: MatRef
}

public struct Retain: Codable, Equatable, Sendable {
    public var side: String
    public var backfill: Bool
    public var distance: Double
}

public struct WallObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var kind: WallKind
    public var points: [PathPoint]
    public var closed: Bool
    public var height: Double
    public var thickness: Double
    /// center, left, right
    public var align: String
    /// step, slope, level
    public var follow: String
    public var stepLength: Double
    public var elevationMode: ElevationMode
    public var baseElevation: Double
    public var material: MatRef
    public var cap: WallCap
    public var pillars: Pillars
    public var fence: FenceSpec
    public var gates: [Gate]
    public var retain: Retain
}

// MARK: - Hardscape

public struct ScoreLine: Codable, Equatable, Sendable {
    public var a: Vec2
    public var b: Vec2
}

public struct Coping: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var width: Double
    public var lip: Double
    public var raise: Double
    public var material: MatRef
    public var profile: String
}

public struct Scoring: Codable, Equatable, Sendable {
    public var lines: [ScoreLine]
    public var grid: Double
    public var gridAngle: Double
}

public struct Railing: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var style: String
    public var height: Double
    public var color: String
}

public struct HardscapeObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var kind: HardscapeKind
    public var points: [PathPoint]
    public var holes: [[PathPoint]]
    public var height: Double
    public var thickness: Double
    public var elevationMode: ElevationMode
    public var followTerrain: Bool
    public var surface: MatRef
    public var sides: MatRef?
    public var coping: Coping
    public var scoring: Scoring
    public var grade: Double
    public var railing: Railing
    public var water: WaterFeature?
    public var road: RoadSpec?
}

// MARK: - Decks

public struct DeckStair: Codable, Equatable, Sendable {
    public var id: String
    public var edge: Int
    public var offset: Double
    public var width: Double
    public var railing: Bool
}

public struct DeckBoards: Codable, Equatable, Sendable {
    public var material: MatRef
    public var width: Double
    public var gap: Double
    public var angle: Double
    public var thickness: Double
    public var pictureFrame: Bool
}

public struct DeckFraming: Codable, Equatable, Sendable {
    public var joistSpacing: Double
    public var joistDepth: Double
    public var beamDepth: Double
    public var postSpacing: Double
    public var postSize: Double
    public var material: MatRef
}

public struct DeckSkirt: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var style: String
    public var material: MatRef
}

public struct DeckFascia: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var material: MatRef
}

public struct DeckRailing: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var style: String
    public var height: Double
    public var color: String
    public var material: MatRef
    public var skipEdges: [Int]
}

public struct DeckObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var points: [PathPoint]
    public var holes: [[PathPoint]]
    public var height: Double
    public var elevationMode: ElevationMode
    public var boards: DeckBoards
    public var framing: DeckFraming
    public var skirt: DeckSkirt
    public var fascia: DeckFascia
    public var railing: DeckRailing
    public var stairs: [DeckStair]
}

// MARK: - Planters

public struct PlanterCap: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var overhang: Double
    public var material: MatRef
}

public struct Curb: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var width: Double
    public var height: Double
    public var sunken: Double
    public var inside: Bool
    public var profile: String
    public var material: MatRef
}

public struct PlanterObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var points: [PathPoint]
    public var holes: [[PathPoint]]
    public var height: Double
    public var wallThickness: Double
    public var followTerrain: Bool
    public var elevationMode: ElevationMode
    public var wall: MatRef
    public var fill: MatRef
    public var fillDepth: Double
    public var cap: PlanterCap
    public var curb: Curb
}

// MARK: - Custom shapes

public struct Tilt: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
}

public struct EdgeProfile: Codable, Equatable, Sendable {
    public var profile: String
    public var size: Double
}

public struct CustomObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var points: [PathPoint]
    public var holes: [[PathPoint]]
    public var height: Double
    public var elevation: Double
    public var elevationMode: ElevationMode
    public var pointHeights: [Double]
    public var tilt: Tilt
    public var edge: EdgeProfile
    public var material: MatRef
    public var sideMaterial: MatRef?
    public var fire: Bool?
    public var primitive: SolidPrimitive?
    public var taper: Double?
    public var decal: SurfaceDecal?
}

// MARK: - Pergolas

public struct PergolaPosts: Codable, Equatable, Sendable {
    public var size: Double
    public var spacing: Double
    public var round: Bool
    public var attachedEdge: Int
}

public struct PergolaBeams: Codable, Equatable, Sendable {
    public var width: Double
    public var depth: Double
    public var overhang: Double
    public var double: Bool
}

public struct PergolaRafters: Codable, Equatable, Sendable {
    public var width: Double
    public var depth: Double
    public var spacing: Double
    public var overhang: Double
    public var tail: String
}

public struct PergolaSlats: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var width: Double
    public var depth: Double
    public var spacing: Double
}

public struct PergolaCover: Codable, Equatable, Sendable {
    public var kind: String
    public var tilt: Double
    public var material: MatRef
    public var louverAngle: Double
}

public struct PergolaObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var points: [PathPoint]
    public var height: Double
    public var elevationMode: ElevationMode
    public var baseElevation: Double
    /// Rafter direction, degrees.
    public var angle: Double
    public var posts: PergolaPosts
    public var beams: PergolaBeams
    public var rafters: PergolaRafters
    public var slats: PergolaSlats
    public var cover: PergolaCover
    public var material: MatRef
}

// MARK: - Steps

public struct StairSides: Codable, Equatable, Sendable {
    public var kind: String
    public var thickness: Double
    public var material: MatRef
}

public struct StairRailing: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var style: String
    public var color: String
    public var sides: String
}

public struct StairsObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var x: Double
    public var y: Double
    /// Direction the stairs descend.
    public var rotation: Double
    public var width: Double
    public var steps: Int
    public var riser: Double
    public var tread: Double
    public var elevationMode: ElevationMode
    public var topElevation: Double
    /// Degrees; 0 = straight.
    public var sweep: Double
    public var radius: Double
    public var material: MatRef
    public var sides: StairSides
    public var railing: StairRailing
}

// MARK: - Kitchens

public struct KitchenBar: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var height: Double
    public var depth: Double
}

public struct KitchenObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    /// Back line of the counter (open polyline).
    public var points: [PathPoint]
    public var depth: Double
    public var height: Double
    public var counterThickness: Double
    public var overhang: Double
    /// left or right of the drawn line
    public var side: String
    public var bar: KitchenBar
    public var elevationMode: ElevationMode
    public var baseElevation: Double
    public var base: MatRef
    public var counter: MatRef
}

// MARK: - Plants and objects

public struct PlantObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var species: String
    public var x: Double
    public var y: Double
    public var rotation: Double
    /// Size relative to mature size.
    public var scale: Double
    public var container: String
    public var seed: Double
    public var elevation: Double
    public var symbol: String?
    public var tint: String?
    /// Horizontal scale adjustment independent of height, e.g. for a measured crown.
    public var crownScale: Double?
    public var identifiedBy: String?
    public var estimatedExisting: Bool?
}

public struct ItemLight: Codable, Equatable, Sendable {
    public var on: Bool
    public var color: String?
    public var intensity: Double?
    public var tilt: Double?
}

public struct ItemObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var item: String
    public var x: Double
    public var y: Double
    public var rotation: Double
    public var elevation: Double
    public var autoElevate: Bool
    public var scale: Double
    public var colors: [String: String]
    public var light: ItemLight?
    public var modelAsset: String?
    public var modelSize: [Double]?
    public var animateModel: Bool?
}

// MARK: - Terrain shaping, property, labels

public struct TerrainLineObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var points: [PathPoint]
    public var closed: Bool
    public var elevation: Double
    public var radius: Double
}

public struct TerrainPointObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var x: Double
    public var y: Double
    public var elevation: Double
    public var radius: Double
}

public struct PropertyLineObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var points: [PathPoint]
    public var closed: Bool
    public var setback: Double
    public var showBearings: Bool
}

public struct LabelObj: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var hidden: Bool?
    public var locked: Bool?
    public var groupId: String?
    public var x: Double
    public var y: Double
    public var text: String
    public var size: Double
    public var color: String
    public var rotation: Double
    public var show3d: Bool
}

// MARK: - Any object

/// One design object. Types the native app doesn't model yet are kept as raw JSON.
public enum DesignObject: Codable, Equatable, Sendable, Identifiable {
    case house(HouseObj)
    case wall(WallObj)
    case hardscape(HardscapeObj)
    case deck(DeckObj)
    case planter(PlanterObj)
    case custom(CustomObj)
    case pergola(PergolaObj)
    case stairs(StairsObj)
    case kitchen(KitchenObj)
    case plant(PlantObj)
    case item(ItemObj)
    case terrainLine(TerrainLineObj)
    case terrainPoint(TerrainPointObj)
    case propertyLine(PropertyLineObj)
    case label(LabelObj)
    /// Native markup and string lights, plus other raw objects from existing designs.
    case other(type: String, raw: JSONValue)

    private enum TypeKey: String, CodingKey { case type, id }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TypeKey.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "house": self = .house(try HouseObj(from: decoder))
        case "wall": self = .wall(try WallObj(from: decoder))
        case "hardscape": self = .hardscape(try HardscapeObj(from: decoder))
        case "deck": self = .deck(try DeckObj(from: decoder))
        case "planter": self = .planter(try PlanterObj(from: decoder))
        case "custom": self = .custom(try CustomObj(from: decoder))
        case "pergola": self = .pergola(try PergolaObj(from: decoder))
        case "stairs": self = .stairs(try StairsObj(from: decoder))
        case "kitchen": self = .kitchen(try KitchenObj(from: decoder))
        case "plant": self = .plant(try PlantObj(from: decoder))
        case "item": self = .item(try ItemObj(from: decoder))
        case "terrainLine": self = .terrainLine(try TerrainLineObj(from: decoder))
        case "terrainPoint": self = .terrainPoint(try TerrainPointObj(from: decoder))
        case "propertyLine": self = .propertyLine(try PropertyLineObj(from: decoder))
        case "label": self = .label(try LabelObj(from: decoder))
        default: self = .other(type: type, raw: try JSONValue(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .other(_, let raw):
            try raw.encode(to: encoder)
            return
        case .house(let o): try o.encode(to: encoder)
        case .wall(let o): try o.encode(to: encoder)
        case .hardscape(let o): try o.encode(to: encoder)
        case .deck(let o): try o.encode(to: encoder)
        case .planter(let o): try o.encode(to: encoder)
        case .custom(let o): try o.encode(to: encoder)
        case .pergola(let o): try o.encode(to: encoder)
        case .stairs(let o): try o.encode(to: encoder)
        case .kitchen(let o): try o.encode(to: encoder)
        case .plant(let o): try o.encode(to: encoder)
        case .item(let o): try o.encode(to: encoder)
        case .terrainLine(let o): try o.encode(to: encoder)
        case .terrainPoint(let o): try o.encode(to: encoder)
        case .propertyLine(let o): try o.encode(to: encoder)
        case .label(let o): try o.encode(to: encoder)
        }
        var c = encoder.container(keyedBy: TypeKey.self)
        try c.encode(type, forKey: .type)
    }

    public var type: String {
        switch self {
        case .house: "house"
        case .wall: "wall"
        case .hardscape: "hardscape"
        case .deck: "deck"
        case .planter: "planter"
        case .custom: "custom"
        case .pergola: "pergola"
        case .stairs: "stairs"
        case .kitchen: "kitchen"
        case .plant: "plant"
        case .item: "item"
        case .terrainLine: "terrainLine"
        case .terrainPoint: "terrainPoint"
        case .propertyLine: "propertyLine"
        case .label: "label"
        case .other(let t, _): t
        }
    }

    public var id: String {
        switch self {
        case .house(let o): o.id
        case .wall(let o): o.id
        case .hardscape(let o): o.id
        case .deck(let o): o.id
        case .planter(let o): o.id
        case .custom(let o): o.id
        case .pergola(let o): o.id
        case .stairs(let o): o.id
        case .kitchen(let o): o.id
        case .plant(let o): o.id
        case .item(let o): o.id
        case .terrainLine(let o): o.id
        case .terrainPoint(let o): o.id
        case .propertyLine(let o): o.id
        case .label(let o): o.id
        case .other(_, let raw): raw["id"]?.stringValue ?? ""
        }
    }

    public var name: String? {
        switch self {
        case .house(let o): o.name
        case .wall(let o): o.name
        case .hardscape(let o): o.name
        case .deck(let o): o.name
        case .planter(let o): o.name
        case .custom(let o): o.name
        case .pergola(let o): o.name
        case .stairs(let o): o.name
        case .kitchen(let o): o.name
        case .plant(let o): o.name
        case .item(let o): o.name
        case .terrainLine(let o): o.name
        case .terrainPoint(let o): o.name
        case .propertyLine(let o): o.name
        case .label(let o): o.name
        case .other(_, let raw): raw["name"]?.stringValue
        }
    }

    public var isLocked: Bool {
        switch self {
        case .house(let o): o.locked == true
        case .wall(let o): o.locked == true
        case .hardscape(let o): o.locked == true
        case .deck(let o): o.locked == true
        case .planter(let o): o.locked == true
        case .custom(let o): o.locked == true
        case .pergola(let o): o.locked == true
        case .stairs(let o): o.locked == true
        case .kitchen(let o): o.locked == true
        case .plant(let o): o.locked == true
        case .item(let o): o.locked == true
        case .terrainLine(let o): o.locked == true
        case .terrainPoint(let o): o.locked == true
        case .propertyLine(let o): o.locked == true
        case .label(let o): o.locked == true
        case .other(_, let raw): raw["locked"] == .bool(true)
        }
    }

    public func settingHidden(_ value: Bool) -> DesignObject {
        let flag: Bool? = value ? true : nil
        switch self {
        case .house(var o): o.hidden = flag; return .house(o)
        case .wall(var o): o.hidden = flag; return .wall(o)
        case .hardscape(var o): o.hidden = flag; return .hardscape(o)
        case .deck(var o): o.hidden = flag; return .deck(o)
        case .planter(var o): o.hidden = flag; return .planter(o)
        case .custom(var o): o.hidden = flag; return .custom(o)
        case .pergola(var o): o.hidden = flag; return .pergola(o)
        case .stairs(var o): o.hidden = flag; return .stairs(o)
        case .kitchen(var o): o.hidden = flag; return .kitchen(o)
        case .plant(var o): o.hidden = flag; return .plant(o)
        case .item(var o): o.hidden = flag; return .item(o)
        case .terrainLine(var o): o.hidden = flag; return .terrainLine(o)
        case .terrainPoint(var o): o.hidden = flag; return .terrainPoint(o)
        case .propertyLine(var o): o.hidden = flag; return .propertyLine(o)
        case .label(var o): o.hidden = flag; return .label(o)
        case .other(let type, let raw): return .other(type: type, raw: raw.setting("hidden", flag.map(JSONValue.bool)))
        }
    }

    public func settingLocked(_ value: Bool) -> DesignObject {
        let flag: Bool? = value ? true : nil
        switch self {
        case .house(var o): o.locked = flag; return .house(o)
        case .wall(var o): o.locked = flag; return .wall(o)
        case .hardscape(var o): o.locked = flag; return .hardscape(o)
        case .deck(var o): o.locked = flag; return .deck(o)
        case .planter(var o): o.locked = flag; return .planter(o)
        case .custom(var o): o.locked = flag; return .custom(o)
        case .pergola(var o): o.locked = flag; return .pergola(o)
        case .stairs(var o): o.locked = flag; return .stairs(o)
        case .kitchen(var o): o.locked = flag; return .kitchen(o)
        case .plant(var o): o.locked = flag; return .plant(o)
        case .item(var o): o.locked = flag; return .item(o)
        case .terrainLine(var o): o.locked = flag; return .terrainLine(o)
        case .terrainPoint(var o): o.locked = flag; return .terrainPoint(o)
        case .propertyLine(var o): o.locked = flag; return .propertyLine(o)
        case .label(var o): o.locked = flag; return .label(o)
        case .other(let type, let raw): return .other(type: type, raw: raw.setting("locked", flag.map(JSONValue.bool)))
        }
    }

    public var isHidden: Bool {
        switch self {
        case .house(let o): o.hidden == true
        case .wall(let o): o.hidden == true
        case .hardscape(let o): o.hidden == true
        case .deck(let o): o.hidden == true
        case .planter(let o): o.hidden == true
        case .custom(let o): o.hidden == true
        case .pergola(let o): o.hidden == true
        case .stairs(let o): o.hidden == true
        case .kitchen(let o): o.hidden == true
        case .plant(let o): o.hidden == true
        case .item(let o): o.hidden == true
        case .terrainLine(let o): o.hidden == true
        case .terrainPoint(let o): o.hidden == true
        case .propertyLine(let o): o.hidden == true
        case .label(let o): o.hidden == true
        case .other(_, let raw): raw["hidden"] == .bool(true)
        }
    }

    /// The object's path, for path-based types.
    public var points: [PathPoint]? {
        switch self {
        case .house(let o): o.points
        case .wall(let o): o.points
        case .hardscape(let o): o.road?.centerline ?? o.points
        case .deck(let o): o.points
        case .planter(let o): o.points
        case .custom(let o): o.points
        case .pergola(let o): o.points
        case .kitchen(let o): o.points
        case .terrainLine(let o): o.points
        case .propertyLine(let o): o.points
        default: nil
        }
    }

    /// Whether the path is a closed outline.
    public var isClosed: Bool {
        switch self {
        case .house, .deck, .planter, .custom, .pergola: true
        case .hardscape(let h): h.road == nil
        case .wall(let o): o.closed
        case .terrainLine(let o): o.closed
        case .propertyLine(let o): o.closed
        default: false
        }
    }

    /// Display label for the object type (matches the web app's TYPE_LABELS).
    public var typeLabel: String {
        if case .hardscape(let basin) = self {
            if let water = basin.water { return water.kind.label }
            if basin.road != nil { return "Road" }
        }
        return switch type {
        case "house": "House"
        case "wall": "Wall"
        case "hardscape": "Hardscape"
        case "deck": "Wood Deck"
        case "planter": "Planter"
        case "custom": "Custom Shape"
        case "pergola": "Pergola"
        case "stairs": "Steps"
        case "kitchen": "Kitchen Island"
        case "plant": "Plant"
        case "item": "Object"
        case "terrainLine": "Terrain Line"
        case "terrainPoint": "Elevation Point"
        case "propertyLine": "Property Line"
        case "label": "Label"
        case "markup": "Markup"
        case "measure": "3D Measurement"
        case "image3d": "3D Image"
        case "stringLights": "String Lights"
        case "guide": "Guide"
        case "section": "Cross Section"
        default: type
        }
    }

    /// Returns a copy moved by (dx, dy) in plan meters.
    public func translated(dx: Double, dy: Double) -> DesignObject {
        func mv(_ pts: [PathPoint]) -> [PathPoint] { pts.map { PathPoint(x: $0.x + dx, y: $0.y + dy, b: $0.b) } }
        switch self {
        case .house(var o): o.points = mv(o.points); return .house(o)
        case .wall(var o): o.points = mv(o.points); return .wall(o)
        case .hardscape(var o): o.points = mv(o.points); o.holes = o.holes.map(mv); if let road = o.road { o.road?.centerline = mv(road.centerline) }; return .hardscape(o)
        case .deck(var o): o.points = mv(o.points); o.holes = o.holes.map(mv); return .deck(o)
        case .planter(var o): o.points = mv(o.points); o.holes = o.holes.map(mv); return .planter(o)
        case .custom(var o): o.points = mv(o.points); o.holes = o.holes.map(mv); return .custom(o)
        case .pergola(var o): o.points = mv(o.points); return .pergola(o)
        case .kitchen(var o): o.points = mv(o.points); return .kitchen(o)
        case .terrainLine(var o): o.points = mv(o.points); return .terrainLine(o)
        case .propertyLine(var o): o.points = mv(o.points); return .propertyLine(o)
        case .stairs(var o): o.x += dx; o.y += dy; return .stairs(o)
        case .plant(var o): o.x += dx; o.y += dy; return .plant(o)
        case .item(var o): o.x += dx; o.y += dy; return .item(o)
        case .terrainPoint(var o): o.x += dx; o.y += dy; return .terrainPoint(o)
        case .label(var o): o.x += dx; o.y += dy; return .label(o)
        case .other(let type, let raw): return ["markup", "section", "stringLights", "guide", "measure"].contains(type) ? .other(type: type, raw: raw.translatedPoints(dx: dx, dy: dy)) : self
        }
    }
}
