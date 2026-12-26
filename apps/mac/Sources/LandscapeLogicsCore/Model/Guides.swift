// Construction guides, as in the web app (newGuide in src/model/defaults.ts, drawn and snapped to in its plan):
// a line through two points, shown dashed across the whole plan, that drawing snaps to. Stored as the web app
// stores it, { id, type: "guide", a, b }, so guides drawn in either app (and in Landscape Logics Field) are the same.

import Foundation
import simd

public enum Guides {
    public static func make(_ a: Vec2, _ b: Vec2) -> DesignObject {
        .other(type: "guide", raw: .object([
            "id": .string(uid("g")), "type": .string("guide"),
            "a": .object(["x": .number(a.x), "y": .number(a.y)]),
            "b": .object(["x": .number(b.x), "y": .number(b.y)]),
        ]))
    }

    /// A guide's two points, or nil for anything else.
    public static func line(_ o: DesignObject) -> (a: Vec2, b: Vec2)? {
        guard case .other("guide", let raw) = o,
              let ax = raw["a"]?["x"]?.doubleValue, let ay = raw["a"]?["y"]?.doubleValue,
              let bx = raw["b"]?["x"]?.doubleValue, let by = raw["b"]?["y"]?.doubleValue,
              hypot(bx - ax, by - ay) > 1e-9 else { return nil }
        return (Vec2(ax, ay), Vec2(bx, by))
    }
}

extension DesignObject {
    /// A hardscape with one more score line (a saw cut or joint drawn across it); nil for anything else.
    public func withScoreLine(_ a: Vec2, _ b: Vec2) -> DesignObject? {
        guard case .hardscape(var h) = self else { return nil }
        h.scoring.lines.append(ScoreLine(a: a, b: b))
        return .hardscape(h)
    }
}

/// Saved 3D measurements, as the web app stores them (newMeasure): { id, type: "measure", a, b, show3d }, where a
/// and b carry a height (z) from the surface they were taken on. Shown in the plan and, with show3d, in 3D.
public enum Measurements {
    public struct Ends: Equatable, Sendable {
        public var a: SIMD3<Double>
        public var b: SIMD3<Double>
        /// Straight-line length, rise (↕) and run (↔).
        public var length: Double { simd_distance(a, b) }
        public var rise: Double { abs(b.z - a.z) }
        public var run: Double { hypot(b.x - a.x, b.y - a.y) }
    }

    public static func make(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> DesignObject {
        func point(_ p: SIMD3<Double>) -> JSONValue { .object(["x": .number(p.x), "y": .number(p.y), "z": .number(p.z)]) }
        return .other(type: "measure", raw: .object(["id": .string(uid("ms")), "type": .string("measure"), "a": point(a), "b": point(b), "show3d": .bool(true)]))
    }

    public static func ends(_ o: DesignObject) -> Ends? {
        guard case .other("measure", let raw) = o else { return nil }
        func point(_ v: JSONValue?) -> SIMD3<Double>? {
            guard let x = v?["x"]?.doubleValue, let y = v?["y"]?.doubleValue else { return nil }
            return SIMD3(x, y, v?["z"]?.doubleValue ?? 0)
        }
        guard let a = point(raw["a"]), let b = point(raw["b"]) else { return nil }
        return Ends(a: a, b: b)
    }

    public static func showsIn3D(_ o: DesignObject) -> Bool {
        guard case .other("measure", let raw) = o else { return false }
        return raw["show3d"]?.boolValue ?? true
    }
}
