// Resolves object elevations against the terrain, builds the terrain grading, and answers
// "what surface is under this point" for placing plants and objects. Ported from the web app's
// src/model/site.ts.

import Foundation
import simd

public struct PreparedShape: Sendable {
    public var outer: [Vec2]
    public var holes: [[Vec2]]
    public var bounds: Rect2
    public var centroid: Vec2

    public init(points: [PathPoint], holes: [[PathPoint]] = []) {
        var o = PathMath.tessellate(points, closed: true)
        if Polygon.signedArea(o) < 0 { o.reverse() }
        outer = o
        self.holes = holes.filter { $0.count >= 3 }.map {
            var r = PathMath.tessellate($0, closed: true)
            if Polygon.signedArea(r) > 0 { r.reverse() }
            return r
        }
        bounds = Rect2(o) ?? Rect2(minX: 0, minY: 0, maxX: 0, maxY: 0)
        centroid = Polygon.centroid(o)
    }

    public func contains(_ p: Vec2) -> Bool {
        guard p.x >= bounds.minX, p.x <= bounds.maxX, p.y >= bounds.minY, p.y <= bounds.maxY, Polygon.contains(outer, p) else { return false }
        return !holes.contains { Polygon.contains($0, p) }
    }
}

public final class SiteModel: @unchecked Sendable {
    public let project: Project
    public let terrain: TerrainField
    private var shapes: [String: PreparedShape] = [:]
    private let lock = NSLock()

    public init(_ project: Project) {
        self.project = project
        terrain = TerrainBuilder.compute(project) { field in SiteModel.grading(project, field) }
    }

    func shape(_ id: String, _ points: [PathPoint], _ holes: [[PathPoint]] = []) -> PreparedShape {
        lock.lock(); defer { lock.unlock() }
        if let s = shapes[id] { return s }
        let s = PreparedShape(points: points, holes: holes)
        shapes[id] = s
        return s
    }

    /// Ground reference for relative-mode objects: existing grade at the centroid (0 when absolute).
    public func ref(_ id: String, _ points: [PathPoint], holes: [[PathPoint]] = [], mode: ElevationMode = .relative) -> Double {
        if mode == .absolute { return 0 }
        let c = shape(id, points, holes).centroid
        return terrain.baseAt(c.x, c.y)
    }

    public func hardscapeTop(_ o: HardscapeObj) -> Double { ref(o.id, o.points, holes: o.holes, mode: o.elevationMode) + o.height }
    public func hardscapeTopAt(_ o: HardscapeObj, _ x: Double, _ y: Double) -> Double {
        o.followTerrain ? terrain.heightAt(x, y) + max(0.012, o.height) : hardscapeTop(o)
    }
    public func deckTop(_ o: DeckObj) -> Double { ref(o.id, o.points, holes: o.holes, mode: o.elevationMode) + o.height }
    public func planterTop(_ o: PlanterObj) -> Double { ref(o.id, o.points, holes: o.holes, mode: o.elevationMode) + o.height }
    public func planterTopAt(_ o: PlanterObj, _ x: Double, _ y: Double) -> Double {
        o.followTerrain && o.height >= 0 ? terrain.heightAt(x, y) + o.height : planterTop(o)
    }
    public func customBase(_ o: CustomObj) -> Double { ref(o.id, o.points, holes: o.holes, mode: o.elevationMode) + o.elevation }
    public func houseGround(_ o: HouseObj) -> Double { ref(o.id, o.points) }
    public func houseFloor(_ o: HouseObj) -> Double { houseGround(o) + o.floorHeight }
    public func pergolaBase(_ o: PergolaObj) -> Double { ref(o.id, o.points, mode: o.elevationMode) + o.baseElevation }
    public func kitchenBase(_ o: KitchenObj) -> Double {
        if o.elevationMode == .absolute { return o.baseElevation }
        let line = PathMath.tessellate(o.points, closed: false)
        guard let first = line.first else { return o.baseElevation }
        let c = line.count > 1 ? Vec2((first.x + line[line.count - 1].x) / 2, (first.y + line[line.count - 1].y) / 2) : first
        return surfaceAt(c.x, c.y, excluding: o.id, counters: false) + o.baseElevation
    }
    public func stairsTop(_ o: StairsObj) -> Double {
        o.elevationMode == .absolute ? o.topElevation : terrain.baseAt(o.x, o.y) + o.topElevation
    }
    public func wallBaseAt(_ o: WallObj, _ x: Double, _ y: Double) -> Double {
        if o.follow == "level" {
            if o.elevationMode == .absolute { return o.baseElevation }
            let c = Polygon.centroid(PathMath.tessellate(o.points, closed: o.closed))
            return terrain.baseAt(c.x, c.y) + o.baseElevation
        }
        // A backfilled retaining wall raises the ground on its high side up to its own line, so the final
        // surface there is the backfill, not the footing. Stand the wall on the existing grade instead.
        if o.kind == .retaining && o.retain.backfill { return terrain.baseAt(x, y) + o.baseElevation }
        return terrain.heightAt(x, y) + o.baseElevation
    }

    /// Highest walkable surface at a plan point (terrain, hardscape, decks, planter soil, custom
    /// shapes, house floors, kitchen counters).
    public func surfaceAt(_ x: Double, _ y: Double, excluding: String? = nil, counters: Bool = true) -> Double {
        var best = terrain.heightAt(x, y)
        let p = Vec2(x, y)
        for o in project.objects where !o.isHidden && o.id != excluding {
            var top: Double?
            switch o {
            case .hardscape(let h): if shape(h.id, h.points, h.holes).contains(p) { top = hardscapeTopAt(h, x, y) }
            case .deck(let d): if shape(d.id, d.points, d.holes).contains(p) { top = deckTop(d) }
            case .planter(let pl): if shape(pl.id, pl.points, pl.holes).contains(p) { top = planterTopAt(pl, x, y) - pl.fillDepth }
            case .custom(let c) where c.decal == nil: if c.tilt.x == 0, c.tilt.y == 0, shape(c.id, c.points, c.holes).contains(p) { top = customBase(c) + c.height }
            case .house(let h): if shape(h.id, h.points).contains(p) { top = houseFloor(h) }
            case .kitchen(let k):
                if counters, let fp = kitchenFootprint(k), Polygon.contains(fp, p) { top = kitchenBase(k) + k.height }
            default: break
            }
            if let top, top > best - 1e-4 { best = top }
        }
        return best
    }

    /// Kitchen counter footprint: the back line offset toward the counter side by its depth.
    public func kitchenFootprint(_ o: KitchenObj) -> [Vec2]? {
        let pts = PathMath.tessellate(o.points, closed: false)
        guard pts.count >= 2 else { return nil }
        let sgn: Double = o.side == "right" ? -1 : 1
        var left: [Vec2] = []
        for i in pts.indices {
            let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
            let l = max(1e-9, hypot(b.x - a.x, b.y - a.y))
            left.append(Vec2(pts[i].x + -(b.y - a.y) / l * o.depth * sgn, pts[i].y + (b.x - a.x) / l * o.depth * sgn))
        }
        return pts + left.reversed()
    }

    // MARK: - Grading

    static func affectsTerrain(_ o: DesignObject) -> Bool {
        switch o {
        case .wall(let w): w.kind == .retaining && w.retain.backfill
        case .hardscape(let h): h.water == nil && !h.followTerrain
        case .planter(let p): p.height < 0 || !p.followTerrain
        case .house(let h): !h.roofOnly
        case .deck: true
        default: false
        }
    }

    /// Grows an outline by d (true offset; falls back to scaling about the centroid).
    static func grow(_ pts: [Vec2], _ d: Double) -> [Vec2] {
        if let r = Offset.polygon(pts, by: d).max(by: { Polygon.area($0) < Polygon.area($1) }), r.count >= 3 { return r }
        guard let b = Rect2(pts), b.width > 0, b.height > 0 else { return pts }
        let c = Polygon.centroid(pts)
        let sx = 1 + 2 * d / b.width, sy = 1 + 2 * d / b.height
        return pts.map { Vec2(c.x + ($0.x - c.x) * sx, c.y + ($0.y - c.y) * sy) }
    }

    static func grading(_ project: Project, _ field: TerrainField) -> ([TerrainModifier], [Backfill]) {
        var mods: [TerrainModifier] = [], fills: [Backfill] = []
        func refOf(_ points: [PathPoint], _ holes: [[PathPoint]] = [], _ mode: ElevationMode = .relative) -> Double {
            if mode == .absolute { return 0 }
            let c = PreparedShape(points: points, holes: holes).centroid
            return field.baseAt(c.x, c.y)
        }
        let order = ["wall", "house", "deck", "hardscape", "planter"]
        let objs = project.objects.filter { !$0.isHidden && affectsTerrain($0) }
            .sorted { (order.firstIndex(of: $0.type) ?? 9) < (order.firstIndex(of: $1.type) ?? 9) }
        for o in objs {
            switch o {
            case .wall(let w):
                let pts = PathMath.tessellate(w.points, closed: w.closed)
                let minB = pts.map { field.baseAt($0.x, $0.y) }.min() ?? 0
                let base: Double
                if w.follow != "level" { base = minB + w.baseElevation }
                else if w.elevationMode == .absolute { base = w.baseElevation }
                else {
                    let c = Polygon.centroid(pts)
                    base = field.baseAt(c.x, c.y) + w.baseElevation
                }
                let top = base + w.height
                fills.append(Backfill(pts: pts, top: top - 0.05, leftSide: w.retain.side == "left", distance: w.retain.distance))
            case .house(let h):
                guard !h.roofOnly else { break }
                let pr = PreparedShape(points: h.points)
                let floor = refOf(h.points) + h.floorHeight
                let clearance = min(0.15, max(0, h.floorHeight * 0.5))
                // Only cut terrain that rises above the first-floor clearance; never excavate a valley below it.
                mods.append(TerrainModifier(outer: grow(pr.outer, 0.2), holes: [], level: floor - clearance, mode: .cut, grade: 1.5))
            case .deck(let d):
                let pr = PreparedShape(points: d.points)
                mods.append(TerrainModifier(outer: pr.outer, holes: [], level: refOf(d.points, d.holes, d.elevationMode) + d.height - 0.35, mode: .cut, grade: 0.6))
            case .hardscape(let h):
                let pr = PreparedShape(points: h.points, holes: h.holes)
                let top = refOf(h.points, h.holes, h.elevationMode) + h.height
                mods.append(TerrainModifier(outer: pr.outer, holes: pr.holes, level: top - 0.03, mode: h.height <= 0.08 ? .cutfill : .cut, grade: h.grade))
            case .planter(let p):
                let pr = PreparedShape(points: p.points, holes: p.holes)
                if p.height < 0 {
                    let r = p.followTerrain ? field.baseAt(pr.centroid.x, pr.centroid.y) : refOf(p.points, p.holes, p.elevationMode)
                    mods.append(TerrainModifier(outer: pr.outer, holes: pr.holes, level: r + p.height, mode: .carve, grade: 0))
                } else {
                    mods.append(TerrainModifier(outer: pr.outer, holes: [], level: refOf(p.points, p.holes, p.elevationMode) - 0.02, mode: .cut, grade: 0.4))
                }
            default: break
            }
        }
        return (mods, fills)
    }
}

extension SiteModel {
    /// Where a 3D view ray (RealityKit space: y up, z = -north) first meets the design's surfaces (ground, patios,
    /// deck tops: surfaceAt), as plan x, y and height. Steps along the ray, then narrows the crossing down.
    public func firstSurfaceHit(origin: SIMD3<Double>, direction: SIMD3<Double>, maxDistance: Double = 2000) -> SIMD3<Double>? {
        let d = simd_normalize(direction)
        func above(_ t: Double) -> Double {
            let q = origin + d * t
            return q.y - surfaceAt(q.x, -q.z)
        }
        guard above(0) > 0 else { return nil }
        var t0 = 0.0, step = 0.05, t = 0.05
        while t < maxDistance {
            if above(t) <= 0 {
                var lo = t0, hi = t
                for _ in 0..<30 { let mid = (lo + hi) / 2; if above(mid) > 0 { lo = mid } else { hi = mid } }
                let q = origin + d * hi
                return SIMD3(q.x, -q.z, surfaceAt(q.x, -q.z))
            }
            t0 = t
            step = min(step * 1.05, 0.5)
            t += step
        }
        return nil
    }
}
