import Foundation

public struct RoadSpec: Codable, Equatable, Sendable {
    public enum Marking: String, Codable, CaseIterable, Sendable { case none, dashed, solid, double }
    public var centerline: [PathPoint]
    public var laneCount = 2
    public var laneWidth = 3.1
    public var shoulder = 0.35
    public var sidewalk = 1.45
    public var curb = true
    public var marking = Marking.dashed
    public var crosswalk = false

    public init(centerline: [PathPoint]) { self.centerline = centerline }

    public var pavementWidth: Double { Double(max(1, min(8, laneCount))) * max(0.7, laneWidth) + 2 * max(0, shoulder) }
    public var path: [Vec2] { PathMath.tessellate(centerline, closed: false) }

    public func outline(extra: Double = 0) -> [Shape2D] {
        Polygon.group(Offset.stroke(path, closed: false, width: pavementWidth + max(0, extra) * 2, join: .round))
    }

    public func markings() -> [[Vec2]] {
        let path = path
        guard path.count > 1 else { return [] }
        let lanes = min(8, max(1, laneCount))
        let offsets = (1..<lanes).flatMap { index -> [Double] in
            let offset = (Double(index) - Double(lanes) / 2) * laneWidth
            return marking == .double && offset == 0 ? [-0.13, 0.13] : [offset]
        }
        var out: [[Vec2]] = []
        var distance = 0.0
        for (a, b) in zip(path, path.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0.01 else { continue }
            let u = Vec2((b.x-a.x)/length, (b.y-a.y)/length)
            let n = Vec2(-u.y,u.x)
            func stripe(_ from: Double, _ to: Double, _ left: Double, _ width: Double) -> [Vec2] {
                func p(_ along: Double, _ across: Double) -> Vec2 {
                    Vec2(a.x + u.x*along + n.x*across, a.y + u.y*along + n.y*across)
                }
                return [p(from,left-width/2), p(to,left-width/2), p(to,left+width/2), p(from,left+width/2)]
            }
            if marking != .none {
                for offset in offsets {
                    if marking == .dashed {
                        var start = -distance.truncatingRemainder(dividingBy: 5)
                        while start < length {
                            let lo = max(0, start), hi = min(length, start + 2)
                            if hi > lo { out.append(stripe(lo, hi, offset, 0.10)) }
                            start += 5
                        }
                    } else {
                        out.append(stripe(0, length, offset, 0.10))
                    }
                }
            }
            if crosswalk, b == path.last, length >= 3 {
                var offset = -Double(lanes) * laneWidth / 2 + 0.28
                while offset < Double(lanes) * laneWidth / 2 {
                    out.append(stripe(length-2.8, length-0.35, offset, 0.32))
                    offset += 0.63
                }
            }
            distance += length
        }
        return out
    }
}

extension Factory {
    public static func road(_ road: RoadSpec) -> HardscapeObj? {
        guard let shape = road.outline().max(by: { Polygon.area($0.outer) < Polygon.area($1.outer) }) else { return nil }
        var h = hardscape(shape.outer.map { PathPoint(x: $0.x, y: $0.y) }, kind: .driveway)
        h.name = "Road"
        h.height = 0.025
        h.road = road
        h.surface = MatRef("asphalt")
        return h
    }
}
