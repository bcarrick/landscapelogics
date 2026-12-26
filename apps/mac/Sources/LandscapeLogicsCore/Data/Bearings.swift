// Surveyor bearings ("N 45°30'15\" E") and distances to a property-line outline.

import Foundation

public enum Bearings {
    /// Azimuth in degrees clockwise from true north, from a quadrant bearing such as
    /// N 45°30'15" E, N45-30-15E, S 12.5 W, or a plain azimuth such as 135.25.
    public static func azimuth(_ text: String) -> Double? {
        let s = text.uppercased().trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let first = s.first!, last = s.last!
        if "NS".contains(first), "EW".contains(last) {
            guard let angle = degrees(String(s.dropFirst().dropLast())), angle <= 90 else { return nil }
            switch (first, last) {
            case ("N", "E"): return angle
            case ("S", "E"): return 180 - angle
            case ("S", "W"): return 180 + angle
            default: return (360 - angle).truncatingRemainder(dividingBy: 360)
            }
        }
        guard let a = degrees(s), a < 360 else { return nil }
        return a
    }

    /// Degrees from "45°30'15\"", "45-30-15", "45 30 15" or "45.5".
    static func degrees(_ text: String) -> Double? {
        let parts = text.split(whereSeparator: { "°'\"′″- ".contains($0) }).map(String.init)
        guard (1...3).contains(parts.count) else { return nil }
        let nums = parts.compactMap(Double.init)
        guard nums.count == parts.count, nums.allSatisfy({ $0 >= 0 }) else { return nil }
        if nums.count > 1, nums.dropFirst().contains(where: { $0 >= 60 }) { return nil }
        return nums.enumerated().reduce(0) { $0 + $1.element / pow(60, Double($1.offset)) }
    }

    /// Walks the calls from `start`. `north` is true north clockwise from plan +y (degrees);
    /// distances are meters. Returns the corners, the start included.
    public static func trace(_ calls: [(azimuth: Double, distance: Double)], from start: Vec2, north: Double) -> [Vec2] {
        var pts = [start]
        var p = start
        for call in calls {
            let a = (north + call.azimuth) * .pi / 180
            p = Vec2(p.x + sin(a) * call.distance, p.y + cos(a) * call.distance)
            pts.append(p)
        }
        return pts
    }
}
