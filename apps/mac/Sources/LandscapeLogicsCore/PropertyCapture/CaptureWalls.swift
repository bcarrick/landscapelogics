// The house's walls as numbered footprint edges (the same edge numbers Landscape Logics' openings use), for
// importing the survey Claude returns. The capture's own wall geometry (rulers, camera model) is in the
// shared engine (packages/studio src/gis/captureExtras.ts).

import CoreGraphics
import Foundation

/// One wall of the main building: footprint edge `index` from corner `start` to corner `end`.
public struct CaptureWall: Sendable, Equatable {
    public var index: Int
    public var start: Vec2
    public var end: Vec2
    public var length: Double
    /// Compass bearing the wall's outside faces.
    public var facesDeg: Double
    /// front, back or side, as seen from the street (nil without a street).
    public var side: String?
    public var name: String { "E\(index)" }
}

extension PropertyReport {
    /// The main building's walls, numbered like the footprint's edges (and the design's house edges).
    public func walls() -> [CaptureWall] {
        guard let fp = footprint, fp.count > 2 else { return [] }
        let pts = fp.map { Vec2($0[0], $0[1]) }
        let toStreet = street.map { Vec2(sin($0.bearingDeg * .pi / 180), cos($0.bearingDeg * .pi / 180)) }
        return pts.indices.compactMap { i in
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 0.05 else { return nil }
            // The footprint runs counter-clockwise, so the outside is to the right of a → b.
            let n = Vec2((b.y - a.y) / len, -(b.x - a.x) / len)
            var side: String?
            if let s = toStreet {
                let d = n.x * s.x + n.y * s.y
                side = d > 0.45 ? "front" : d < -0.45 ? "back" : "side"
            }
            return CaptureWall(index: i, start: a, end: b, length: len, facesDeg: PropertyCapture.bearing(Vec2(0, 0), n), side: side)
        }
    }
}
