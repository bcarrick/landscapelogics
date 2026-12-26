// Factories for new projects and objects. Values match the web app's src/model/defaults.ts.

import Foundation

public let FT = 0.3048
public let IN = 0.0254

/// Short random id with a prefix, like the web app's uid().
public func uid(_ prefix: String) -> String {
    let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
    return prefix + String((0..<12).map { _ in chars.randomElement()! })
}

extension Project {
    public static func new(name: String = "Untitled Project", widthFt: Double = 80, depthFt: Double = 120) -> Project {
        let w = widthFt * FT, d = depthFt * FT
        let now = Date().timeIntervalSince1970 * 1000
        return Project(
            format: "groundwork", version: 1, id: uid("prj"), name: name, created: now, modified: now,
            units: .imperial, info: ProjectInfo(),
            site: Site(x: -w / 2, y: -d / 2, width: w, depth: d, north: 0, lat: nil, lon: nil, address: "", zone: nil),
            terrain: TerrainData(
                base: 0, slope: TerrainSlope(enabled: false, angle: 90, points: [SlopePoint(d: -d / 2, h: 0), SlopePoint(d: d / 2, h: 0)]),
                resolution: 0.4, sculpt: nil, paint: [], material: MatRef("grass-lawn"), detail: 0.6, gis: nil),
            background: nil, objects: [],
            layers: defaultLayers, cameras: .array([]),
            storyboard: .object(["keys": .array([]), "resolution": .string("1080p"), "fps": .number(30)]),
            pages: .array([]),
            env: ProjectEnvironment(time: 15, date: "2026-06-21", realSun: false, sky: "clear", surroundings: "suburban", season: "summer",
                             lightsAuto: true, lightsOn: false, fireOn: true, fog: 0.25, exposure: 1),
            customMaterials: .array([]), prices: [:], plantZoneFilter: false)
    }

    static var defaultLayers: JSONValue {
        func layer(_ id: String, _ name: String, _ color: String, _ dash: String, _ label: String? = nil) -> JSONValue {
            var o: [String: JSONValue] = ["id": .string(id), "name": .string(name), "color": .string(color), "visible": .bool(true), "locked": .bool(false), "dash": .string(dash)]
            if let label { o["lineLabel"] = .string(label) }
            return .object(o)
        }
        return .array([
            layer("dim", "Dimensions", "#1d3557", "solid"),
            layer("text", "Text & Callouts", "#222222", "solid"),
            layer("elec", "Electrical", "#d62828", "dash", "E"),
            layer("water", "Plumbing", "#1971c2", "dash", "W"),
            layer("gas", "Gas", "#e09f00", "dashdot", "G"),
            layer("irr", "Irrigation", "#2b8a3e", "dot", "IR"),
            layer("notes", "Notes", "#5f3dc4", "solid"),
        ])
    }
}

public enum Factory {
    public static func house(_ points: [PathPoint]) -> HouseObj {
        HouseObj(id: uid("h"), points: points, wallHeight: 10 * FT, floorHeight: 18 * IN, wallThickness: 10 * IN, roofOnly: false, postSize: 8 * IN,
                 roof: Roof(style: .hip, pitch: 6.0 / 12, overhang: 18 * IN, gableEdges: [], hipEdges: [], shedEdge: 0, fascia: 8 * IN, parapet: 2 * FT),
                 wall: MatRef("siding-lap-white"), roofMat: MatRef("roof-shingle-charcoal"), trim: MatRef("paint-white"), foundation: MatRef("cmu-plain"),
                 openings: [], interiorLights: true)
    }

    public static func wall(_ points: [PathPoint], kind: WallKind = .wall, closed: Bool = false) -> WallObj {
        let fence = kind == .fence || kind == .railing
        let height: Double = switch kind { case .fence: 6 * FT; case .railing: 36 * IN; case .hedge: 5 * FT; default: 3 * FT }
        return WallObj(
            id: uid("w"), kind: kind, points: points, closed: closed, height: height,
            thickness: fence ? 4 * IN : kind == .hedge ? 3 * FT : 12 * IN,
            align: "center", follow: "step", stepLength: 8 * FT, elevationMode: .relative, baseElevation: 0,
            material: MatRef(kind == .retaining ? "block-wall-tan" : "stacked-stone-gray"),
            cap: WallCap(enabled: !fence && kind != .hedge, overhang: 1 * IN, height: 3 * IN, material: MatRef("bluestone-pattern"), profile: "flat"),
            pillars: Pillars(enabled: false, width: 18 * IN, extra: 6 * IN, spacing: 10 * FT, round: false, cap: "flat", material: MatRef("stacked-stone-gray")),
            fence: FenceSpec(style: kind == .railing ? "baluster" : "privacy", postSpacing: kind == .railing ? 6 * FT : 8 * FT, postSize: 4 * IN,
                             color: kind == .railing ? "#f4f1ea" : "#b98a5e", material: MatRef(kind == .railing ? "wood-white" : "wood-cedar")),
            gates: [], retain: Retain(side: "left", backfill: false, distance: 3 * FT))
    }

    public static func hardscape(_ points: [PathPoint], kind: HardscapeKind = .patio) -> HardscapeObj {
        let surface: String = switch kind {
        case .patio: "paver-herringbone-tan"
        case .walkway: "paver-running-gray"
        case .driveway: "concrete-broom"
        case .step: "bluestone-pattern"
        case .lawn: "grass-lawn"
        case .bed: "mulch-brown"
        case .gravel: "gravel-pea"
        case .kitchen: "stacked-stone-tan"
        case .other: "concrete-smooth"
        }
        let follow = [.driveway, .walkway, .lawn, .bed, .gravel].contains(kind)
        let height: Double = switch kind { case .step: 6 * IN; case .kitchen: 0.85; case .lawn, .bed, .gravel: 0.015; default: 0.03 }
        return HardscapeObj(
            id: uid("hs"), kind: kind, points: points, holes: [], height: height, thickness: kind == .driveway ? 6 * IN : 4 * IN,
            elevationMode: .relative, followTerrain: follow, surface: MatRef(surface), sides: nil,
            coping: Coping(enabled: kind == .patio, width: 12 * IN, lip: 0.5 * IN, raise: 0.5 * IN, material: MatRef("bluestone-pattern"), profile: "bullnose"),
            scoring: Scoring(lines: [], grid: kind == .driveway ? 10 * FT : 0, gridAngle: 0), grade: 4 * FT,
            railing: Railing(enabled: false, style: "baluster", height: 36 * IN, color: "#f4f1ea"))
    }

    public static func deck(_ points: [PathPoint]) -> DeckObj {
        DeckObj(id: uid("d"), points: points, holes: [], height: 2 * FT, elevationMode: .relative,
                boards: DeckBoards(material: MatRef("composite-gray"), width: 5.5 * IN, gap: 0.25 * IN, angle: 0, thickness: 1 * IN, pictureFrame: true),
                framing: DeckFraming(joistSpacing: 16 * IN, joistDepth: 9.25 * IN, beamDepth: 11.25 * IN, postSpacing: 6 * FT, postSize: 5.5 * IN, material: MatRef("deck-pt-pine")),
                skirt: DeckSkirt(enabled: true, style: "boards", material: MatRef("composite-gray")),
                fascia: DeckFascia(enabled: true, material: MatRef("composite-gray")),
                railing: DeckRailing(enabled: true, style: "baluster", height: 36 * IN, color: "#f4f1ea", material: MatRef("wood-white"), skipEdges: []),
                stairs: [])
    }

    public static func planter(_ points: [PathPoint]) -> PlanterObj {
        PlanterObj(id: uid("p"), points: points, holes: [], height: 18 * IN, wallThickness: 8 * IN, followTerrain: true, elevationMode: .relative,
                   wall: MatRef("stacked-stone-tan"), fill: MatRef("mulch-brown"), fillDepth: 2 * IN,
                   cap: PlanterCap(enabled: true, overhang: 1 * IN, material: MatRef("bluestone-pattern")),
                   curb: Curb(enabled: false, width: 6 * IN, height: 4 * IN, sunken: 2 * IN, inside: false, profile: "round", material: MatRef("concrete-smooth")))
    }

    public static func custom(_ points: [PathPoint]) -> CustomObj {
        CustomObj(id: uid("c"), points: points, holes: [], height: 1 * FT, elevation: 0, elevationMode: .relative, pointHeights: [],
                  tilt: Tilt(x: 0, y: 0), edge: EdgeProfile(profile: "square", size: 1 * IN), material: MatRef("stacked-stone-gray"))
    }

    public static func pergola(_ points: [PathPoint]) -> PergolaObj {
        PergolaObj(id: uid("pg"), points: points, height: 8.5 * FT, elevationMode: .relative, baseElevation: 0, angle: 0,
                   posts: PergolaPosts(size: 6 * IN, spacing: 12 * FT, round: false, attachedEdge: -1),
                   beams: PergolaBeams(width: 1.5 * IN, depth: 9.25 * IN, overhang: 12 * IN, double: true),
                   rafters: PergolaRafters(width: 1.5 * IN, depth: 7.25 * IN, spacing: 16 * IN, overhang: 12 * IN, tail: "angled"),
                   slats: PergolaSlats(enabled: true, width: 1.5 * IN, depth: 1.5 * IN, spacing: 6 * IN),
                   cover: PergolaCover(kind: "none", tilt: 0, material: MatRef("roof-metal-bronze"), louverAngle: 45),
                   material: MatRef("wood-cedar"))
    }

    public static func plant(_ species: String, x: Double, y: Double) -> PlantObj {
        PlantObj(id: uid("pl"), species: species, x: x, y: y, rotation: Double.random(in: 0..<(2 * .pi)), scale: 1, container: "5gal",
                 seed: Double(Int.random(in: 0..<1_000_000)), elevation: 0)
    }

    public static func item(_ item: String, x: Double, y: Double, rotation: Double = 0) -> ItemObj {
        ItemObj(id: uid("i"), item: item, x: x, y: y, rotation: rotation, elevation: 0, autoElevate: true, scale: 1, colors: [:])
    }

    public static func kitchen(_ points: [PathPoint]) -> KitchenObj {
        KitchenObj(id: uid("k"), points: points, depth: 30 * IN, height: 36 * IN, counterThickness: 1.5 * IN, overhang: 1.5 * IN, side: "right",
                   bar: KitchenBar(enabled: false, height: 42 * IN, depth: 12 * IN), elevationMode: .relative, baseElevation: 0,
                   base: MatRef("stacked-stone-tan"), counter: MatRef("granite-black"))
    }

    public static func stairs(x: Double, y: Double, rotation: Double) -> StairsObj {
        StairsObj(id: uid("st"), x: x, y: y, rotation: rotation, width: 4 * FT, steps: 3, riser: 6.5 * IN, tread: 13 * IN, elevationMode: .relative,
                  topElevation: 3 * 6.5 * IN, sweep: 0, radius: 3 * FT, material: MatRef("bluestone-pattern"),
                  sides: StairSides(kind: "none", thickness: 8 * IN, material: MatRef("stacked-stone-gray")),
                  railing: StairRailing(enabled: false, style: "wrought-iron", color: "#222222", sides: "both"))
    }

    /// String lights aren't modeled natively yet; they're created in the web format and kept as raw JSON.
    public static func stringLights(_ points: [PathPoint]) -> DesignObject {
        let pts: [JSONValue] = points.map { p in
            var o: [String: JSONValue] = ["x": .number(p.x), "y": .number(p.y)]
            if let b = p.b { o["b"] = .number(b) }
            return .object(o)
        }
        return .other(type: "stringLights", raw: .object([
            "id": .string(uid("sl")), "type": .string("stringLights"), "points": .array(pts),
            "heights": .array(points.map { _ in .number(8 * FT) }), "sag": .number(1 * FT), "spacing": .number(2 * FT),
            "color": .string("#ffd59a"), "bulb": .string("globe"),
        ]))
    }

    public static func terrainLine(_ points: [PathPoint], elevation: Double, closed: Bool = false) -> TerrainLineObj {
        TerrainLineObj(id: uid("tl"), points: points, closed: closed, elevation: elevation, radius: 6)
    }

    public static func terrainPoint(x: Double, y: Double, elevation: Double) -> TerrainPointObj {
        TerrainPointObj(id: uid("tp"), x: x, y: y, elevation: elevation, radius: 6)
    }

    public static func propertyLine(_ points: [PathPoint], closed: Bool = true) -> PropertyLineObj {
        PropertyLineObj(id: uid("pl"), points: points, closed: closed, setback: 0, showBearings: true)
    }

    public static func label(x: Double, y: Double, text: String) -> LabelObj {
        LabelObj(id: uid("lb"), x: x, y: y, text: text, size: 0.35, color: "#1f2a1f", rotation: 0, show3d: false)
    }

    public static func opening(kind: String, edge: Int, offset: Double) -> Opening {
        let presets: [String: (Double, Double, Double)] = [
            "window": (3 * FT, 4.5 * FT, 3 * FT), "picture": (6 * FT, 5 * FT, 2 * FT), "door": (3 * FT, 6.8 * FT, 0),
            "french": (6 * FT, 6.8 * FT, 0), "slider": (8 * FT, 6.8 * FT, 0), "garage": (16 * FT, 7 * FT, 0), "opening": (4 * FT, 7 * FT, 0),
        ]
        let k = presets[kind] == nil ? "window" : kind
        let (w, h, s) = presets[k]!
        return Opening(id: uid("o"), edge: edge, offset: offset, width: w, height: h, sill: s, kind: k, color: k == "door" ? "#7a2e22" : "#ffffff",
                       grid: k == "window" ? [2, 3] : k == "french" ? [2, 5] : nil, shutters: false)
    }

    /// A rectangle path centered on (cx, cy), counter-clockwise.
    public static func rect(cx: Double, cy: Double, width: Double, depth: Double) -> [PathPoint] {
        let hw = width / 2, hd = depth / 2
        return [PathPoint(x: cx - hw, y: cy - hd), PathPoint(x: cx + hw, y: cy - hd), PathPoint(x: cx + hw, y: cy + hd), PathPoint(x: cx - hw, y: cy + hd)]
    }
}
