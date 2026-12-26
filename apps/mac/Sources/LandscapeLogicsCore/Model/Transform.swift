// Object bounds, centers and rotation (ports of the web app's src/model/transform.ts helpers).

import Foundation

extension PathPoint {
    func rotated(_ angle: Double, about c: Vec2) -> PathPoint {
        let s = sin(angle), co = cos(angle)
        let dx = x - c.x, dy = y - c.y
        return PathPoint(x: c.x + dx * co - dy * s, y: c.y + dx * s + dy * co, b: b)
    }
}

public enum PathOps {
    /// A rectangle path from two corners, counter-clockwise from the lower-left corner.
    public static func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [PathPoint] {
        let ax = min(x0, x1), bx = max(x0, x1), ay = min(y0, y1), by = max(y0, y1)
        return [PathPoint(x: ax, y: ay), PathPoint(x: bx, y: ay), PathPoint(x: bx, y: by), PathPoint(x: ax, y: by)]
    }

    /// A circle as four quarter arcs.
    public static func circle(_ cx: Double, _ cy: Double, _ r: Double) -> [PathPoint] {
        let b = tan(Double.pi / 8)
        return [PathPoint(x: cx + r, y: cy, b: b), PathPoint(x: cx, y: cy + r, b: b), PathPoint(x: cx - r, y: cy, b: b), PathPoint(x: cx, y: cy - r, b: b)]
    }

    /// The same closed path traversed counter-clockwise (bulges are flipped when reversing).
    public static func ensureCCW(_ pts: [PathPoint]) -> [PathPoint] {
        guard Polygon.signedArea(PathMath.tessellate(pts, closed: true)) < 0 else { return pts }
        let n = pts.count
        return (0..<n).map { j in
            let p = pts[n - 1 - j]
            let b = pts[((n - 2 - j) % n + n) % n].b
            return PathPoint(x: p.x, y: p.y, b: b.map { -$0 })
        }
    }

    /// Area of a closed path minus its holes. Curved edges count exactly (each arc adds or removes its circular
    /// segment), as in the web app's pathArea (src/geom/path.ts there), so both apps measure, and price, the same.
    public static func area(_ pts: [PathPoint], holes: [[PathPoint]] = []) -> Double {
        max(0, abs(signedArea(pts)) - holes.reduce(0) { $0 + abs(signedArea($1)) })
    }

    /// Signed area of a closed path with exact arcs (the web app's pathSignedArea).
    public static func signedArea(_ pts: [PathPoint]) -> Double {
        var a = 0.0
        let n = pts.count
        for i in 0..<n {
            let p = pts[i], q = pts[(i + 1) % n]
            a += (p.x * q.y - q.x * p.y) / 2
            if let arc = PathMath.arcInfo(p.vec, q.vec, p.b) {
                let th = abs(arc.sweep)
                a += (arc.sweep < 0 ? -1 : 1) * (arc.r * arc.r / 2) * (th - sin(th))
            }
        }
        return a
    }
}

extension DesignObject {
    /// Plan-space bounding box.
    public var bounds: Rect2? {
        if case .hardscape(let h) = self, let road = h.road { return Rect2(road.outline(extra: road.sidewalk).flatMap(\.outer)) }
        if let pts = points { return Rect2(PathMath.tessellate(pts, closed: isClosed)) }
        switch self {
        case .plant(let p):
            let r = (Catalog.shared.plant(p.species)?.spread ?? 1) * p.scale * (p.crownScale ?? 1) / 2
            return Rect2(minX: p.x - r, minY: p.y - r, maxX: p.x + r, maxY: p.y + r)
        case .item(let i):
            let s = i.footprintSize
            let r = max(s[0], s[1]) * i.scale / 2
            return Rect2(minX: i.x - r, minY: i.y - r, maxX: i.x + r, maxY: i.y + r)
        case .stairs(let s):
            let d = Vec2(cos(s.rotation), sin(s.rotation)), n = Vec2(-d.y, d.x)
            let run = Double(s.steps) * s.tread, hw = s.width / 2
            return Rect2([Vec2(s.x + n.x * hw, s.y + n.y * hw), Vec2(s.x - n.x * hw, s.y - n.y * hw),
                          Vec2(s.x + d.x * run + n.x * hw, s.y + d.y * run + n.y * hw), Vec2(s.x + d.x * run - n.x * hw, s.y + d.y * run - n.y * hw)])
        case .terrainPoint(let t): return Rect2(minX: t.x, minY: t.y, maxX: t.x, maxY: t.y)
        case .label(let l): return Rect2(minX: l.x, minY: l.y, maxX: l.x, maxY: l.y)
        case .other(_, let raw): return Rect2(Markup.points(raw))
        default: return nil
        }
    }

    public var center: Vec2? {
        switch self {
        case .plant(let p): Vec2(p.x, p.y)
        case .item(let i): Vec2(i.x, i.y)
        case .stairs(let s): Vec2(s.x, s.y)
        case .terrainPoint(let t): Vec2(t.x, t.y)
        case .label(let l): Vec2(l.x, l.y)
        default: bounds?.center
        }
    }

    /// Rotated counter-clockwise by `angle` radians about `c`.
    public func rotated(by angle: Double, about c: Vec2) -> DesignObject {
        func rp(_ pts: [PathPoint]) -> [PathPoint] { pts.map { $0.rotated(angle, about: c) } }
        func rv(_ x: Double, _ y: Double) -> (Double, Double) { let p = PathPoint(x: x, y: y).rotated(angle, about: c); return (p.x, p.y) }
        switch self {
        case .house(var o): o.points = rp(o.points); return .house(o)
        case .wall(var o): o.points = rp(o.points); return .wall(o)
        case .hardscape(var o):
            o.points = rp(o.points); o.holes = o.holes.map(rp)
            if let road = o.road { o.road?.centerline = rp(road.centerline) }
            if let bearing = o.water?.gradeBearing { o.water?.gradeBearing = bearing - angle * 180 / .pi }
            return .hardscape(o)
        case .deck(var o): o.points = rp(o.points); o.holes = o.holes.map(rp); o.boards.angle += angle * 180 / .pi; return .deck(o)
        case .planter(var o): o.points = rp(o.points); o.holes = o.holes.map(rp); return .planter(o)
        case .custom(var o): o.points = rp(o.points); o.holes = o.holes.map(rp); return .custom(o)
        case .pergola(var o): o.points = rp(o.points); o.angle += angle * 180 / .pi; return .pergola(o)
        case .kitchen(var o): o.points = rp(o.points); return .kitchen(o)
        case .terrainLine(var o): o.points = rp(o.points); return .terrainLine(o)
        case .propertyLine(var o): o.points = rp(o.points); return .propertyLine(o)
        case .plant(var o): (o.x, o.y) = rv(o.x, o.y); o.rotation += angle; return .plant(o)
        case .item(var o): (o.x, o.y) = rv(o.x, o.y); o.rotation += angle; return .item(o)
        case .stairs(var o): (o.x, o.y) = rv(o.x, o.y); o.rotation += angle; return .stairs(o)
        case .label(var o): (o.x, o.y) = rv(o.x, o.y); o.rotation += angle; return .label(o)
        case .terrainPoint(var o): (o.x, o.y) = rv(o.x, o.y); return .terrainPoint(o)
        case .other: return self
        }
    }
}

extension ItemObj {
    public var footprintSize: [Double] {
        if let modelSize, modelSize.count == 3 { return [modelSize[0], modelSize[2], modelSize[1]] }
        return Catalog.shared.item(item)?.size ?? [0.6, 0.6, 0.6]
    }
}
