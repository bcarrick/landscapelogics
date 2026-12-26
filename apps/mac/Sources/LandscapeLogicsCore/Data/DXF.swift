// AutoCAD DXF export (R12 ASCII, in feet, with layers, bulged polylines, circles, text and
// contours) and import (lines, polylines, circles, arcs, text) for plot plans and CAD linework.
// Export follows the web app's src/construction/dxf.ts; import is a small native parser.

import Foundation

public enum DXF {
    static let layers: [(String, Int)] = [
        ("PROPERTY", 1), ("HOUSE", 8), ("HARDSCAPE", 33), ("DECK", 42), ("WALLS", 9), ("FENCE", 34), ("PLANTERS", 52), ("STRUCTURES", 30),
        ("PLANTS", 3), ("OBJECTS", 5), ("CONTOURS", 23), ("MARKUP", 7), ("TEXT", 7), ("DIMENSIONS", 4), ("SECTIONS", 1),
    ]

    // MARK: - Export

    /// The plan as DXF text, in feet.
    public static func export(_ project: Project, site: SiteModel? = nil) -> String {
        var out: [String] = []
        func g(_ code: Int, _ v: String) { out.append(String(code)); out.append(v) }
        func g(_ code: Int, _ v: Int) { g(code, String(v)) }
        func g(_ code: Int, _ v: Double) { g(code, String(format: "%.6f", v)) }
        func ft(_ m: Double) -> Double { m / FT }

        g(0, "SECTION"); g(2, "HEADER"); g(9, "$ACADVER"); g(1, "AC1009"); g(9, "$INSUNITS"); g(70, 2); g(0, "ENDSEC")
        g(0, "SECTION"); g(2, "TABLES"); g(0, "TABLE"); g(2, "LAYER"); g(70, layers.count)
        for (name, color) in layers { g(0, "LAYER"); g(2, name); g(70, 0); g(62, color); g(6, "CONTINUOUS") }
        g(0, "ENDTAB"); g(0, "ENDSEC")
        g(0, "SECTION"); g(2, "ENTITIES")

        func poly(_ layer: String, _ pts: [PathPoint], closed: Bool) {
            guard pts.count >= 2 else { return }
            g(0, "POLYLINE"); g(8, layer); g(66, 1); g(70, closed ? 1 : 0); g(10, 0.0); g(20, 0.0); g(30, 0.0)
            let segs = closed ? pts.count : pts.count - 1
            for (i, p) in pts.enumerated() {
                g(0, "VERTEX"); g(8, layer); g(10, ft(p.x)); g(20, ft(p.y)); g(30, 0.0)
                if let b = p.b, b != 0, i < segs { g(42, b) }
            }
            g(0, "SEQEND")
        }
        func poly(_ layer: String, _ pts: [Vec2], closed: Bool) { poly(layer, pts.map { PathPoint(x: $0.x, y: $0.y) }, closed: closed) }
        func line(_ layer: String, _ a: Vec2, _ b: Vec2) {
            g(0, "LINE"); g(8, layer); g(10, ft(a.x)); g(20, ft(a.y)); g(30, 0.0); g(11, ft(b.x)); g(21, ft(b.y)); g(31, 0.0)
        }
        func circle(_ layer: String, _ c: Vec2, _ r: Double) {
            g(0, "CIRCLE"); g(8, layer); g(10, ft(c.x)); g(20, ft(c.y)); g(30, 0.0); g(40, ft(r))
        }
        func text(_ layer: String, _ p: Vec2, _ h: Double, _ t: String) {
            guard !t.isEmpty else { return }
            g(0, "TEXT"); g(8, layer); g(10, ft(p.x)); g(20, ft(p.y)); g(30, 0.0); g(40, ft(h)); g(1, t.replacingOccurrences(of: "\n", with: " "))
        }

        let cat = Catalog.shared
        let site = site ?? SiteModel(project)
        for o in project.objects where !o.isHidden {
            switch o {
            case .wall(let w): poly(w.kind == .fence || w.kind == .railing ? "FENCE" : "WALLS", w.points, closed: w.closed)
            case .kitchen(let k): if let fp = site.kitchenFootprint(k) { poly("STRUCTURES", fp, closed: true) }
            case .plant(let p): circle("PLANTS", Vec2(p.x, p.y), (cat.plant(p.species)?.spread ?? 1) / 2 * project.plantScale(p) * (p.crownScale ?? 1))
            case .item(let i):
                let sz = i.footprintSize
                let hw = sz[0] / 2 * i.scale, hd = sz[1] / 2 * i.scale
                let c = cos(i.rotation), s = sin(i.rotation)
                poly("OBJECTS", [(-hw, -hd), (hw, -hd), (hw, hd), (-hw, hd)].map { Vec2(i.x + $0.0 * c - $0.1 * s, i.y + $0.0 * s + $0.1 * c) }, closed: true)
            case .label(let l): text("TEXT", Vec2(l.x, l.y), l.size, l.text)
            case .stairs:
                if let b = o.bounds { poly("HARDSCAPE", [Vec2(b.minX, b.minY), Vec2(b.maxX, b.minY), Vec2(b.maxX, b.maxY), Vec2(b.minX, b.maxY)], closed: true) }
            case .hardscape(let h) where h.road != nil:
                guard let road = h.road else { continue }
                poly("ROAD_CENTERLINE", road.centerline, closed: false)
                for shape in road.outline() {
                    poly("ROAD_PAVEMENT", shape.outer, closed: true)
                    for hole in shape.holes { poly("ROAD_PAVEMENT", hole, closed: true) }
                }
                for marking in road.markings() { poly("ROAD_MARKINGS", marking, closed: true) }
            case .other(let type, let raw):
                let pts = Markup.points(raw)
                if type == "section", pts.count == 2 {
                    line("SECTIONS", pts[0], pts[1])
                    text("SECTIONS", pts[0], 0.3, raw["label"]?.stringValue ?? "A")
                    text("SECTIONS", pts[1], 0.3, (raw["label"]?.stringValue ?? "A") + "'")
                    continue
                }
                guard type == "markup" else { continue }
                let fs = raw["fontSize"]?.doubleValue ?? 0.3
                switch raw["kind"]?.stringValue ?? "" {
                case "irrigationPipe":
                    poly("IRRIGATION", pts, closed: false)
                case "sprinkler":
                    if let head = pts.first { circle("IRRIGATION", head, 0.08) }
                    poly("IRR_COVERAGE", Markup.sprinklerCoverage(raw, north: project.site.north), closed: true)
                case "irrigationValve":
                    if let valve = pts.first { text("IRRIGATION", valve, 0.18, "V") }
                case "symbol" where raw["symbolID"]?.stringValue != nil:
                    if let center = pts.first, let symbol = project.planSymbols.first(where: { $0.id == raw["symbolID"]?.stringValue }) {
                        let size = raw["size"]?.doubleValue ?? 0.9
                        for path in symbol.paths { poly("SYMBOLS", path.map { Vec2(center.x + size * $0.x, center.y + size * $0.y) }, closed: false) }
                    }
                case "text", "symbol": if let p = pts.first { text("TEXT", p, fs, raw["text"]?.stringValue ?? raw["symbol"]?.stringValue ?? "") }
                case "dimension" where pts.count >= 2:
                    line("DIMENSIONS", pts[0], pts[1])
                    let len = hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y)
                    text("DIMENSIONS", Vec2((pts[0].x + pts[1].x) / 2, (pts[0].y + pts[1].y) / 2), 0.25, raw["text"]?.stringValue ?? String(format: "%.2f'", len / FT))
                case "callout" where pts.count >= 2:
                    line("TEXT", pts[0], pts[1])
                    text("TEXT", pts[1], fs, raw["text"]?.stringValue ?? "")
                case "rect", "cloud" where pts.count >= 2:
                    if let r = Rect2(Array(pts.prefix(2))) { poly("MARKUP", [Vec2(r.minX, r.minY), Vec2(r.maxX, r.minY), Vec2(r.maxX, r.maxY), Vec2(r.minX, r.maxY)], closed: true) }
                case "circle" where pts.count >= 2:
                    circle("MARKUP", pts[0], hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y))
                default: poly("MARKUP", pts, closed: raw["closed"] == .bool(true))
                }
            default:
                guard let pts = o.points else { continue }
                let layer: String = switch o.type {
                case "propertyLine": "PROPERTY"
                case "house": "HOUSE"
                case "hardscape": "HARDSCAPE"
                case "deck": "DECK"
                case "planter": "PLANTERS"
                case "custom", "pergola": "STRUCTURES"
                case "terrainLine": "CONTOURS"
                default: "MARKUP"
                }
                poly(layer, pts, closed: o.isClosed)
                for h in o.holeList { poly(layer, h, closed: true) }
            }
        }
        if !site.terrain.isFlat {
            for c in TerrainBuilder.contours(site.terrain, interval: FT) { for (a, b) in c.segments { line("CONTOURS", a, b) } }
        }
        g(0, "ENDSEC"); g(0, "EOF")
        return out.joined(separator: "\n") + "\n"
    }

    // MARK: - Import

    public enum ImportUnits: String, CaseIterable, Sendable { case inches, feet, meters, millimeters
        public var meters: Double { switch self { case .inches: IN; case .feet: FT; case .meters: 1; case .millimeters: 0.001 } }
    }

    public struct Shape: Sendable { public var points: [PathPoint]; public var closed: Bool; public var layer: String }
    public struct Text: Sendable { public var at: Vec2; public var text: String; public var height: Double }
    public struct Drawing: Sendable {
        public var shapes: [Shape] = []
        public var texts: [Text] = []
        /// $INSUNITS from the header, when present.
        public var units: ImportUnits?
        public var bounds: Rect2? { Rect2(shapes.flatMap { $0.points.map(\.vec) } + texts.map(\.at)) }
    }

    public struct ParseError: Error, CustomStringConvertible { public var description: String; public init(description: String) { self.description = description } }

    /// Parses ASCII DXF entities in drawing units.
    public static func parse(_ text: String) throws -> Drawing {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var pairs: [(Int, String)] = []
        pairs.reserveCapacity(lines.count / 2)
        var i = 0
        while i + 1 < lines.count {
            if let c = Int(lines[i]) { pairs.append((c, lines[i + 1])) }
            i += 2
        }
        guard !pairs.isEmpty else { throw ParseError(description: "This doesn't look like a DXF file (binary DXF and DWG aren't supported).") }
        var d = Drawing()
        if let u = pairs.firstIndex(where: { $0 == (9, "$INSUNITS") }), u + 1 < pairs.count, let v = Int(pairs[u + 1].1) {
            d.units = [1: .inches, 2: .feet, 4: .millimeters, 6: .meters][v]
        }
        guard let start = pairs.firstIndex(where: { $0 == (2, "ENTITIES") }) else { throw ParseError(description: "The DXF file has no ENTITIES section.") }
        // Group into entities: each starts at a 0 code.
        var ents: [(type: String, codes: [(Int, String)])] = []
        for (c, v) in pairs[(start + 1)...] {
            if c == 0 {
                if v == "ENDSEC" { break }
                ents.append((v, []))
            } else if !ents.isEmpty {
                ents[ents.count - 1].codes.append((c, v))
            }
        }
        func num(_ codes: [(Int, String)], _ c: Int) -> Double? { codes.first { $0.0 == c }.flatMap { Double($0.1) } }
        func str(_ codes: [(Int, String)], _ c: Int) -> String? { codes.first { $0.0 == c }?.1 }
        var k = 0
        while k < ents.count {
            let e = ents[k], c = e.codes
            let layer = str(c, 8) ?? "0"
            switch e.type {
            case "LINE":
                if let x1 = num(c, 10), let y1 = num(c, 20), let x2 = num(c, 11), let y2 = num(c, 21) {
                    d.shapes.append(Shape(points: [PathPoint(x: x1, y: y1), PathPoint(x: x2, y: y2)], closed: false, layer: layer))
                }
            case "LWPOLYLINE":
                var pts: [PathPoint] = []
                for (code, v) in c {
                    switch code {
                    case 10: pts.append(PathPoint(x: Double(v) ?? 0, y: 0))
                    case 20: if !pts.isEmpty { pts[pts.count - 1].y = Double(v) ?? 0 }
                    case 42: if !pts.isEmpty, let b = Double(v), b != 0 { pts[pts.count - 1].b = b }
                    default: break
                    }
                }
                let closed = (Int(str(c, 70) ?? "0") ?? 0) & 1 == 1
                if pts.count >= 2 { d.shapes.append(Shape(points: pts, closed: closed, layer: layer)) }
            case "POLYLINE":
                let closed = (Int(str(c, 70) ?? "0") ?? 0) & 1 == 1
                var pts: [PathPoint] = []
                k += 1
                while k < ents.count, ents[k].type == "VERTEX" {
                    let v = ents[k].codes
                    var p = PathPoint(x: num(v, 10) ?? 0, y: num(v, 20) ?? 0)
                    if let b = num(v, 42), b != 0 { p.b = b }
                    pts.append(p)
                    k += 1
                }
                if pts.count >= 2 { d.shapes.append(Shape(points: pts, closed: closed, layer: layer)) }
                continue
            case "CIRCLE":
                if let x = num(c, 10), let y = num(c, 20), let r = num(c, 40), r > 0 {
                    d.shapes.append(Shape(points: PathOps.circle(x, y, r), closed: true, layer: layer))
                }
            case "ARC":
                if let x = num(c, 10), let y = num(c, 20), let r = num(c, 40), let a0d = num(c, 50), let a1d = num(c, 51) {
                    let a0 = a0d * .pi / 180
                    var sweep = (a1d - a0d) * .pi / 180
                    if sweep <= 0 { sweep += 2 * .pi }
                    // Split big arcs so each bulge stays under a half circle.
                    let n = max(1, Int((sweep / (.pi / 2)).rounded(.up)))
                    let step = sweep / Double(n)
                    var pts: [PathPoint] = (0..<n).map { j in PathPoint(x: x + r * cos(a0 + step * Double(j)), y: y + r * sin(a0 + step * Double(j)), b: tan(step / 4)) }
                    pts.append(PathPoint(x: x + r * cos(a0 + sweep), y: y + r * sin(a0 + sweep)))
                    d.shapes.append(Shape(points: pts, closed: false, layer: layer))
                }
            case "TEXT", "MTEXT":
                if let x = num(c, 10), let y = num(c, 20) {
                    var t = c.filter { $0.0 == 3 }.map(\.1).joined() + (str(c, 1) ?? "")
                    t = t.replacingOccurrences(of: "\\P", with: "\n")
                    t = t.replacingOccurrences(of: #"\\[A-Za-z][^;]*;|[{}]"#, with: "", options: .regularExpression)
                    if !t.isEmpty { d.texts.append(Text(at: Vec2(x, y), text: t, height: num(c, 40) ?? 1)) }
                }
            default: break
            }
            k += 1
        }
        guard !d.shapes.isEmpty || !d.texts.isEmpty else { throw ParseError(description: "No supported geometry (lines, polylines, arcs, circles or text) in this DXF.") }
        return d
    }

    /// Converts a parsed drawing to design objects centered on `center`: closed shapes as hardscape
    /// (when `asHardscape`) or markup lines on `layer`, and text as markup text.
    public static func objects(_ d: Drawing, units: ImportUnits, center: Vec2, asHardscape: Bool, layer: String = "notes") -> [DesignObject] {
        guard let b = d.bounds else { return [] }
        let k = units.meters
        let c = b.center
        func tr(_ p: PathPoint) -> PathPoint { PathPoint(x: (p.x - c.x) * k + center.x, y: (p.y - c.y) * k + center.y, b: p.b) }
        var out: [DesignObject] = []
        for s in d.shapes {
            let pts = s.points.map(tr)
            if asHardscape, s.closed, pts.count >= 3 {
                var h = Factory.hardscape(PathOps.ensureCCW(pts), kind: .other)
                h.coping.enabled = false
                h.name = s.layer == "0" ? nil : s.layer
                out.append(.hardscape(h))
            } else {
                let flat = PathMath.tessellate(pts, closed: false)
                var obj = Markup.make(.line, layer: layer, points: flat)
                if case .other(let t, let raw) = obj {
                    obj = .other(type: t, raw: raw.setting("closed", s.closed ? .bool(true) : nil).setting("color", .string("#5f3dc4")).setting("width", .number(1)).setting("dash", .string("solid")))
                }
                out.append(obj)
            }
        }
        for t in d.texts {
            let p = tr(PathPoint(x: t.at.x, y: t.at.y))
            out.append(Markup.make(.text, layer: "text", points: [p.vec], text: t.text, fontSize: t.height * k))
        }
        return out
    }
}

extension DesignObject {
    /// Holes of shapes that have them.
    public var holeList: [[PathPoint]] {
        switch self {
        case .hardscape(let o): o.holes
        case .deck(let o): o.holes
        case .planter(let o): o.holes
        case .custom(let o): o.holes
        default: []
        }
    }
}
