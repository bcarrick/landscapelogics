// Cross-section profiles along a section line: terrain, cut objects (with top and bottom
// outlines), house roofs, and plants and items seen beyond the cut. Ported from the web app's
// src/construction/crossSection.ts. Drawing lives in the app target.

import Foundation

/// A section line object (stored as raw JSON, type "section").
public struct SectionLine: Sendable, Equatable {
    public var id: String
    public var a: Vec2
    public var b: Vec2
    public var label: String
    /// How far beyond the cut (meters) plants and items are shown.
    public var depth: Double

    public init(id: String = uid("sec"), a: Vec2, b: Vec2, label: String, depth: Double = 4) {
        self.id = id; self.a = a; self.b = b; self.label = label; self.depth = depth
    }

    public init?(_ o: DesignObject) {
        guard case .other("section", let raw) = o, let a = raw["a"], let b = raw["b"],
              let ax = a["x"]?.doubleValue, let ay = a["y"]?.doubleValue, let bx = b["x"]?.doubleValue, let by = b["y"]?.doubleValue else { return nil }
        self.init(id: o.id, a: Vec2(ax, ay), b: Vec2(bx, by), label: raw["label"]?.stringValue ?? "A", depth: raw["depth"]?.doubleValue ?? 4)
    }

    public var object: DesignObject {
        .other(type: "section", raw: .object([
            "id": .string(id), "type": .string("section"), "label": .string(label), "depth": .number(depth),
            "a": .object(["x": .number(a.x), "y": .number(a.y)]), "b": .object(["x": .number(b.x), "y": .number(b.y)]),
        ]))
    }
}

public struct SectionProfile: Sendable {
    public struct Span: Sendable {
        public var s0: Double, s1: Double
        /// Top and bottom elevations sampled evenly from s0 to s1.
        public var top: [Double], bottom: [Double]
        public var color: String
        public var label: String?
        public var roof: (peak: Double, s0: Double, s1: Double)?
        public func topAt(_ s: Double) -> Double { sample(top, s) }
        func sample(_ v: [Double], _ s: Double) -> Double {
            guard v.count > 1, s1 > s0 else { return v.first ?? 0 }
            let t = max(0, min(1, (s - s0) / (s1 - s0))) * Double(v.count - 1)
            let i = min(v.count - 2, Int(t))
            return v[i] + (v[i + 1] - v[i]) * (t - Double(i))
        }
    }

    public struct Beyond: Sendable {
        public enum Kind: Sendable { case plant(height: Double, spread: Double, foliage: String), item(width: Double, height: Double) }
        public var s: Double
        public var distance: Double
        public var base: Double
        public var kind: Kind
    }

    public var length: Double
    /// Terrain elevations at length * i / (terrain.count - 1).
    public var terrain: [Double]
    public var spans: [Span]
    /// Sorted far to near so nearer ones draw on top.
    public var beyond: [Beyond]
    public var zMin: Double, zMax: Double
    public var depth: Double = 4

    public static func compute(_ sec: SectionLine, project: Project, site: SiteModel) -> SectionProfile? {
        let a = sec.a, b = sec.b
        let L = hypot(b.x - a.x, b.y - a.y)
        guard L >= 0.1 else { return nil }
        let ux = (b.x - a.x) / L, uy = (b.y - a.y) / L
        func at(_ s: Double) -> Vec2 { Vec2(a.x + ux * s, a.y + uy * s) }
        let N = max(60, Int((L / 0.1).rounded(.up)))
        let water = project.objects.compactMap { object -> (PreparedShape, BasinFloor)? in
            guard !object.isHidden, case .hardscape(let basin) = object, let spec = basin.water else { return nil }
            let shape = PreparedShape(points: basin.points, holes: basin.holes)
            return (shape, BasinFloor(outline: shape.outer, rim: site.hardscapeTop(basin), water: spec))
        }
        let ground = { (s: Double) -> Double in
            let p = at(s)
            let grade = site.terrain.heightAt(p.x, p.y)
            return water.reduce(grade) { $1.0.contains(p) ? min($0, $1.1.elevation(p.x, p.y)) : $0 }
        }
        let terr = (0...N).map { ground(L * Double($0) / Double(N)) }

        func intervals(_ inside: (Vec2) -> Bool) -> [(Double, Double)] {
            var out: [(Double, Double)] = []
            var start = -1.0
            for i in 0...N {
                let s = L * Double(i) / Double(N)
                let ins = inside(at(s))
                if ins && start < 0 { start = s }
                if (!ins || i == N) && start >= 0 {
                    out.append((start, ins ? s : s - L / Double(N)))
                    start = -1
                }
            }
            return out
        }
        func span(_ s0: Double, _ s1: Double, top: (Double) -> Double, bottom: (Double) -> Double, color: String, label: String?) -> Span {
            let n = max(2, Int(((s1 - s0) / L * Double(N)).rounded(.up)))
            let ss = (0...n).map { s0 + (s1 - s0) * Double($0) / Double(n) }
            return Span(s0: s0, s1: s1, top: ss.map(top), bottom: ss.map(bottom), color: color, label: label)
        }
        let cat = Catalog.shared
        var spans: [Span] = []
        for o in project.objects where !o.isHidden {
            var shape: PreparedShape?
            var color = "#999999"
            var top: ((Double) -> Double)?
            var bottom: (Double) -> Double = { ground($0) - 0.1 }
            var label: String?
            switch o {
            case .hardscape(let basin) where basin.water != nil:
                guard let spec = basin.water else { break }
                shape = PreparedShape(points: basin.points, holes: basin.holes)
                let floor = BasinFloor(outline: shape?.outer ?? [], rim: site.hardscapeTop(basin), water: spec)
                top = { _ in floor.waterline }
                bottom = { s in let point = at(s); return floor.elevation(point.x, point.y) }
                color = spec.color
                label = spec.kind.label
            case .hardscape(let h):
                shape = PreparedShape(points: h.points, holes: h.holes)
                color = cat.color(of: h.surface)
                let t = { (s: Double) -> Double in let p = at(s); return site.hardscapeTopAt(h, p.x, p.y) }
                top = t
                bottom = { min(t($0) - h.thickness, ground($0)) }
                label = h.kind.rawValue
            case .deck(let d):
                shape = PreparedShape(points: d.points, holes: d.holes)
                color = cat.color(of: d.boards.material)
                let t = site.deckTop(d)
                top = { _ in t }
                bottom = { _ in t - 0.3 }
                label = "deck"
            case .planter(let pl):
                shape = PreparedShape(points: pl.points, holes: pl.holes)
                color = cat.color(of: pl.wall)
                top = { s in let p = at(s); return site.planterTopAt(pl, p.x, p.y) }
                label = "planter"
            case .custom(let c):
                shape = PreparedShape(points: c.points, holes: c.holes)
                color = cat.color(of: c.material)
                let base = site.customBase(c)
                top = { _ in base + c.height }
                bottom = { _ in base }
            case .kitchen(let k):
                guard let fp = site.kitchenFootprint(k) else { continue }
                color = cat.color(of: k.counter)
                let base = site.kitchenBase(k)
                for (s0, s1) in intervals({ Polygon.contains(fp, $0) }) {
                    spans.append(span(s0, s1, top: { _ in base + k.height }, bottom: bottom, color: color, label: "kitchen"))
                }
                continue
            case .house(let h):
                let sh = PreparedShape(points: h.points)
                let wallTop = site.houseFloor(h) + h.wallHeight
                for (s0, s1) in intervals({ sh.contains($0) }) {
                    var sp = span(s0, s1, top: { _ in wallTop }, bottom: { ground($0) - 0.3 }, color: "#d8d4cc", label: "house")
                    if h.roof.style != .flat && h.roof.style != .none {
                        sp.roof = (wallTop + (s1 - s0) / 2 * h.roof.pitch, s0 - h.roof.overhang, s1 + h.roof.overhang)
                    }
                    spans.append(sp)
                }
                continue
            case .wall(let w):
                let pts = PathMath.tessellate(w.points, closed: w.closed)
                guard pts.count >= 2 else { continue }
                let hw = max(w.thickness / 2, 0.06)
                let segs = (0..<(pts.count - 1)).map { (pts[$0], pts[$0 + 1]) } + (w.closed && pts.count > 2 ? [(pts[pts.count - 1], pts[0])] : [])
                let near = { (p: Vec2) -> Bool in segs.contains { Self.distance(p, $0.0, $0.1) <= hw } }
                let c = w.kind == .fence ? w.fence.color : cat.color(of: w.material)
                for (s0, s1) in intervals(near) {
                    spans.append(span(s0, s1, top: { s in let p = at(s); return site.wallBaseAt(w, p.x, p.y) + w.height }, bottom: { ground($0) - 0.3 }, color: c, label: w.kind.rawValue))
                }
                continue
            default: continue
            }
            guard let shape, let top else { continue }
            for (s0, s1) in intervals({ shape.contains($0) }) { spans.append(span(s0, s1, top: top, bottom: bottom, color: color, label: label)) }
        }

        var beyond: [Beyond] = []
        for o in project.objects where !o.isHidden {
            let x: Double, y: Double, kind: Beyond.Kind
            switch o {
            case .plant(let p):
                let d = cat.plant(p.species)
                (x, y) = (p.x, p.y)
                kind = .plant(height: (d?.height ?? 1) * p.scale, spread: (d?.spread ?? 1) * p.scale, foliage: p.tint ?? d?.foliage ?? "#4c7a36")
            case .item(let i):
                let sz = cat.item(i.item)?.size ?? [0.6, 0.6, 0.8]
                (x, y) = (i.x, i.y)
                kind = .item(width: sz[0] * i.scale, height: sz[2] * i.scale)
            default: continue
            }
            let s = (x - a.x) * ux + (y - a.y) * uy
            let d = abs(-(x - a.x) * uy + (y - a.y) * ux)
            guard s >= 0, s <= L, d <= sec.depth else { continue }
            let base: Double = if case .item = kind { site.surfaceAt(x, y, excluding: o.id) } else { ground(s) }
            beyond.append(Beyond(s: s, distance: d, base: base, kind: kind))
        }
        beyond.sort { $0.distance > $1.distance }

        var zMin = (terr.min() ?? 0) - 0.6, zMax = (terr.max() ?? 0) + 1
        for sp in spans { zMax = max(zMax, sp.topAt((sp.s0 + sp.s1) / 2) + 0.3, sp.roof?.peak ?? -.infinity) }
        for n in beyond {
            switch n.kind {
            case .plant(let h, _, _), .item(_, let h): zMax = max(zMax, n.base + h + 0.3)
            }
        }
        zMin = min(zMin, spans.flatMap(\.bottom).min() ?? zMin)
        return SectionProfile(length: L, terrain: terr, spans: spans, beyond: beyond, zMin: zMin, zMax: zMax, depth: sec.depth)
    }

    static func distance(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        let t = l2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2)) : 0
        return hypot(p.x - (a.x + dx * t), p.y - (a.y + dy * t))
    }
}

extension Project {
    public var sectionLines: [SectionLine] { objects.compactMap(SectionLine.init) }
}
