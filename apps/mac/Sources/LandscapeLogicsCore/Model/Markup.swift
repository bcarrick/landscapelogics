// Construction markup objects (stored as raw JSON, type "markup", same shape as the web app):
// utility lines on layers, dimensions, text, callouts, clouds, rectangles, circles and arrows.

import Foundation

public enum MarkupKind: String, CaseIterable, Sendable {
    case line, dimension, text, callout, cloud, rect, circle, arrow, symbol, irrigationPipe, sprinkler, irrigationValve
    /// Kinds drawn by clicking several points (the rest use two points or one click).
    public var isPolyline: Bool { self == .line || self == .arrow || self == .irrigationPipe }
    public var isPoint: Bool { [.text, .symbol, .sprinkler, .irrigationValve].contains(self) }
    public var label: String {
        switch self {
        case .line: "Utility Line"
        case .dimension: "Dimension"
        case .text: "Text"
        case .callout: "Callout"
        case .cloud: "Revision Cloud"
        case .rect: "Rectangle"
        case .circle: "Circle"
        case .arrow: "Arrow"
        case .symbol: "Symbol"
        case .irrigationPipe: "Irrigation Pipe"
        case .sprinkler: "Sprinkler"
        case .irrigationValve: "Irrigation Valve"
        }
    }
}

public enum Markup {
    public static func make(_ kind: MarkupKind, layer: String, points: [Vec2], text: String? = nil, fontSize: Double? = nil) -> DesignObject {
        var o: [String: JSONValue] = [
            "id": .string(uid("mk")), "type": .string("markup"), "kind": .string(kind.rawValue), "layer": .string(layer),
            "points": .array(points.map { .object(["x": .number($0.x), "y": .number($0.y)]) }),
        ]
        if kind == .sprinkler {
            o["radius"] = .number(3)
            o["sweep"] = .number(90)
            o["bearing"] = .number(0)
        }
        if let text { o["text"] = .string(text) }
        if let fontSize { o["fontSize"] = .number(fontSize) }
        return .other(type: "markup", raw: .object(o))
    }

    /// True-north bearing, clockwise, with a centered sweep. Returns a CCW plan outline.
    public static func sprinklerCoverage(_ raw: JSONValue, north: Double = 0) -> [Vec2] {
        guard let head = points(raw).first else { return [] }
        let radius = max(0.1, min(100, raw["radius"]?.doubleValue ?? 3))
        let sweep = max(1, min(360, raw["sweep"]?.doubleValue ?? 90))
        let mid = (raw["bearing"]?.doubleValue ?? 0) - north
        let steps = max(2, Int(ceil(sweep / 5)))
        let start = mid + sweep / 2
        let count = sweep >= 360 ? steps - 1 : steps
        let arc = (0...count).map { i -> Vec2 in
            let angle = (start - sweep * Double(i) / Double(steps)) * .pi / 180
            return Vec2(head.x + sin(angle) * radius, head.y + cos(angle) * radius)
        }
        return sweep >= 360 ? arc : [head] + arc
    }

    /// The default markup layers (same as the web app's).
    public static let defaultLayers: JSONValue = .array([
        layer("dim", "Dimensions", "#1d3557"), layer("text", "Text & Callouts", "#222222"),
        layer("elec", "Electrical", "#d62828", dash: "dash", label: "E"), layer("water", "Plumbing", "#1971c2", dash: "dash", label: "W"),
        layer("gas", "Gas", "#e09f00", dash: "dashdot", label: "G"), layer("irr", "Irrigation", "#2b8a3e", dash: "dot", label: "IR"),
        layer("notes", "Notes", "#5f3dc4"),
    ])

    static func layer(_ id: String, _ name: String, _ color: String, dash: String = "solid", label: String? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(id), "name": .string(name), "color": .string(color), "visible": .bool(true), "locked": .bool(false), "dash": .string(dash)]
        if let label { o["lineLabel"] = .string(label) }
        return .object(o)
    }

    public static func runLength(_ raw: JSONValue) -> Double {
        let pts = points(raw)
        return zip(pts, pts.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Plan points of a markup or section object.
    public static func points(_ raw: JSONValue) -> [Vec2] {
        if case .array(let a)? = raw["points"] {
            return a.compactMap { p in p["x"]?.doubleValue.flatMap { x in p["y"]?.doubleValue.map { Vec2(x, $0) } } }
        }
        return ["a", "b"].compactMap { k in raw[k].flatMap { p in p["x"]?.doubleValue.flatMap { x in p["y"]?.doubleValue.map { Vec2(x, $0) } } } }
    }
}

extension JSONValue {
    /// A copy with one key of an object set (or removed with nil).
    public func setting(_ key: String, _ value: JSONValue?) -> JSONValue {
        guard case .object(var o) = self else { return self }
        o[key] = value
        return .object(o)
    }

    /// Moves "points" and "a"/"b" plan coordinates in a raw object.
    func translatedPoints(dx: Double, dy: Double) -> JSONValue {
        guard case .object(var o) = self else { return self }
        func mv(_ p: JSONValue) -> JSONValue {
            guard let x = p["x"]?.doubleValue, let y = p["y"]?.doubleValue else { return p }
            return p.setting("x", .number(x + dx)).setting("y", .number(y + dy))
        }
        if case .array(let a)? = o["points"] { o["points"] = .array(a.map(mv)) }
        for k in ["a", "b"] { if let p = o[k] { o[k] = mv(p) } }
        return .object(o)
    }
}

extension Project {
    public func isLocked(_ object: DesignObject) -> Bool {
        if object.isLocked { return true }
        guard case .other("markup", let raw) = object, let id = raw["layer"]?.stringValue,
              case .array(let layers) = markupLayerList else { return false }
        return layers.first { $0["id"]?.stringValue == id }?["locked"] == .bool(true)
    }

    public func isVisible(_ object: DesignObject) -> Bool {
        if object.isHidden { return false }
        guard case .other("markup", let raw) = object, let id = raw["layer"]?.stringValue,
              case .array(let layers) = markupLayerList else { return true }
        return layers.first { $0["id"]?.stringValue == id }?["visible"] != .bool(false)
    }

    /// Markup layers, with the defaults when the project has none.
    public var markupLayerList: JSONValue {
        if case .array(let a) = layers, !a.isEmpty { return layers }
        return Markup.defaultLayers
    }
}
