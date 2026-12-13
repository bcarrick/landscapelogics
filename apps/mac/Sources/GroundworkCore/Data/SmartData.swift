// Smart Data: automatic quantities for every design category and an installed-cost estimate.
// Ported from the web app's src/data/smartData.ts (same categories, columns and default prices).

import Foundation

public enum DataValue: Equatable, Sendable {
    case area(Double), length(Double), volume(Double), count(Double), text(String)

    public var number: Double? {
        switch self {
        case .area(let v), .length(let v), .volume(let v), .count(let v): v
        case .text: nil
        }
    }

    func withNumber(_ v: Double) -> DataValue {
        switch self {
        case .area: .area(v)
        case .length: .length(v)
        case .volume: .volume(v)
        case .count: .count(v)
        case .text: self
        }
    }

    /// Formatted in project units: sq ft / ft-in / cu yd, or m² / m / m³.
    public func formatted(_ units: Units) -> String {
        switch self {
        case .area(let v): units == .imperial ? Self.num(v / (FT * FT)) + " sq ft" : Self.num(v, 1) + " m²"
        case .length(let v): LengthFormat.format(v, units: units)
        case .volume(let v): units == .imperial ? Self.num(v / 0.764555, 1) + " cu yd" : Self.num(v, 2) + " m³"
        case .count(let v): Self.num(v)
        case .text(let s): s
        }
    }

    public static func num(_ v: Double, _ digits: Int = 0) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = digits
        f.minimumFractionDigits = digits
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }
}

public struct DataRow: Identifiable, Sendable {
    public var id: String
    public var label: String
    /// Objects this row counts (for selecting them in the plan).
    public var ids: [String]
    /// Material, species or item id for display.
    public var ref: String?
    public var values: [String: DataValue]
    public var warning: String?
}

public struct DataCategory: Identifiable, Sendable {
    public var id: String
    public var label: String
    public var columns: [(key: String, label: String)]
    public var rows: [DataRow]
    public var totals: [String: DataValue]
}

public struct CustomEstimateItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var quantity: Double
    public var unit: String
    public var price: Double

    public init(label: String = "", quantity: Double = 1, unit: String = "ea", price: Double = 0) {
        self.id = uid("estimate")
        self.label = label
        self.quantity = quantity
        self.unit = unit
        self.price = price
    }
}

public struct EstimateLine: Identifiable, Sendable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var qty: Double
    public var unit: String
    public var unitPrice: Double
    public var total: Double
    public var category: String
}

public struct PriceDef: Sendable {
    public var key: String
    public var label: String
    /// sqft, lf, cuyd or ea
    public var unit: String
    public var price: Double
}

public enum SmartData {
    /// Default installed unit prices (USD, rough industry averages; editable per project).
    public static let defaultPrices: [PriceDef] = [
        PriceDef(key: "hardscape:pavers", label: "Paver patio / walk", unit: "sqft", price: 22),
        PriceDef(key: "hardscape:concrete", label: "Concrete flatwork", unit: "sqft", price: 10),
        PriceDef(key: "hardscape:stone", label: "Natural stone", unit: "sqft", price: 32),
        PriceDef(key: "hardscape:lawn", label: "Sod", unit: "sqft", price: 1.6),
        PriceDef(key: "hardscape:mulch", label: "Mulch bed", unit: "sqft", price: 3),
        PriceDef(key: "hardscape:gravel", label: "Gravel area", unit: "sqft", price: 5),
        PriceDef(key: "hardscape:coping", label: "Coping / border", unit: "lf", price: 38),
        PriceDef(key: "water:pool", label: "Pool shell and liner allowance", unit: "sqft", price: 0),
        PriceDef(key: "water:spa", label: "Spa allowance", unit: "ea", price: 0),
        PriceDef(key: "water:pond", label: "Pond liner allowance", unit: "sqft", price: 0),
        PriceDef(key: "water:stream", label: "Stream liner allowance", unit: "sqft", price: 0),
        PriceDef(key: "irrigation:pipe", label: "Irrigation pipe", unit: "lf", price: 0),
        PriceDef(key: "irrigation:sprinkler", label: "Sprinkler head", unit: "ea", price: 0),
        PriceDef(key: "irrigation:valve", label: "Irrigation valve", unit: "ea", price: 0),
        PriceDef(key: "deck:surface", label: "Wood deck (framed, installed)", unit: "sqft", price: 55),
        PriceDef(key: "deck:railing", label: "Deck railing", unit: "lf", price: 75),
        PriceDef(key: "wall:face", label: "Masonry / block wall", unit: "sqft", price: 48),
        PriceDef(key: "wall:cap", label: "Wall cap", unit: "lf", price: 30),
        PriceDef(key: "fence:lf", label: "Fence", unit: "lf", price: 42),
        PriceDef(key: "fence:gate", label: "Gate", unit: "ea", price: 650),
        PriceDef(key: "planter:wall", label: "Planter wall", unit: "sqft", price: 45),
        PriceDef(key: "planter:fill", label: "Planting soil", unit: "cuyd", price: 70),
        PriceDef(key: "pergola:area", label: "Pergola", unit: "sqft", price: 70),
        PriceDef(key: "kitchen:lf", label: "Outdoor kitchen island", unit: "lf", price: 900),
        PriceDef(key: "stairs:step", label: "Steps (per riser)", unit: "ea", price: 450),
        PriceDef(key: "grading:cuyd", label: "Grading (cut + fill)", unit: "cuyd", price: 55),
        PriceDef(key: "plant:small", label: "Plants, 1-3 gal", unit: "ea", price: 25),
        PriceDef(key: "plant:medium", label: "Plants, 5-7 gal", unit: "ea", price: 65),
        PriceDef(key: "plant:large", label: "Plants, 15 gal", unit: "ea", price: 180),
        PriceDef(key: "plant:tree", label: "Trees, box / B&B", unit: "ea", price: 650),
        PriceDef(key: "light:fixture", label: "Light fixture (installed)", unit: "ea", price: 285),
        PriceDef(key: "object:allowance", label: "Furnishings / fixtures allowance", unit: "ea", price: 0),
    ]
    public static func price(_ key: String) -> PriceDef? { defaultPrices.first { $0.key == key } }

    static func matName(_ id: String) -> String { Catalog.shared.material(id)?.name ?? id }
    static func name(_ o: DesignObject) -> String { o.name ?? o.typeLabel }

    static func category(_ id: String, _ label: String, _ columns: [(String, String)], _ rows: [DataRow], _ totalKeys: [String]) -> DataCategory? {
        guard !rows.isEmpty else { return nil }
        var totals: [String: DataValue] = [:]
        for k in totalKeys {
            var sum = 0.0
            var kind: DataValue?
            for r in rows { if let v = r.values[k], let n = v.number { sum += n; kind = v } }
            if let kind { totals[k] = kind.withNumber(sum) }
        }
        return DataCategory(id: id, label: label, columns: columns.map { (key: $0.0, label: $0.1) }, rows: rows, totals: totals)
    }

    static func shapeArea(_ outer: [Vec2], _ holes: [[Vec2]]) -> Double {
        max(0, Polygon.area(outer) - holes.reduce(0) { $0 + Polygon.area($1) })
    }

    /// Quantities per category. With `only`, just those objects (and no terrain category).
    public static func compute(_ project: Project, site: SiteModel, only: [DesignObject]? = nil) -> [DataCategory] {
        let objs = (only ?? project.objects).filter { !$0.isHidden }
        var cats: [DataCategory?] = []

        // Hardscape
        var rows: [DataRow] = []
        for case .hardscape(let o) in objs where o.water == nil {
            let area = PathOps.area(o.points, holes: o.holes)
            let perim = PathMath.length(o.points, closed: true)
            var surf = area, cop = 0.0
            if o.coping.enabled {
                let pr = PreparedShape(points: o.points, holes: o.holes)
                surf = Polygon.group(Offset.polygon(pr.outer, by: -o.coping.width)).reduce(0) { $0 + shapeArea($1.outer, $1.holes) }
                surf = max(0, surf - pr.holes.reduce(0) { $0 + Polygon.area($1) })
                cop = max(0, area - surf)
            }
            let depth = o.kind == .bed || o.kind == .gravel ? 3 * IN : o.thickness
            rows.append(DataRow(id: o.id, label: (o.name ?? "Hardscape") + " (\(o.kind.rawValue))", ids: [o.id], ref: o.surface.id,
                                values: ["material": .text(matName(o.surface.id)), "area": .area(surf), "coping": .area(cop),
                                         "copingLf": .length(o.coping.enabled ? perim : 0), "perimeter": .length(perim), "volume": .volume(surf * depth)]))
        }
        cats.append(category("hardscapes", "Hardscapes", [("material", "Material"), ("area", "Area"), ("coping", "Coping"), ("copingLf", "Coping LF"), ("perimeter", "Perimeter"), ("volume", "Base / fill")], rows, ["area", "coping", "copingLf", "perimeter", "volume"]))

        var waterRows: [DataRow] = []
        for case .hardscape(let basin) in objs {
            guard let water = basin.water else { continue }
            let area = PathOps.area(basin.points, holes: basin.holes)
            let perimeter = PathMath.length(basin.points, closed: true)
            let shape = PreparedShape(points: basin.points, holes: basin.holes)
            let floor = BasinFloor(outline: shape.outer, rim: site.hardscapeTop(basin), water: water)
            let volume = floor.volume(in: Shape2D(outer: shape.outer, holes: shape.holes))
            waterRows.append(DataRow(id: basin.id, label: basin.name ?? water.kind.label, ids: [basin.id], ref: basin.surface.id,
                                     values: ["area": .area(area), "perimeter": .length(perimeter), "depth": .length(water.depth),
                                              "volume": .volume(volume), "coping": .length(basin.coping.enabled ? perimeter : 0)]))
        }
        cats.append(category("water", "Water Features", [("area", "Basin area"), ("perimeter", "Perimeter"), ("depth", "Depth"),
                             ("volume", "Approx. volume"), ("coping", "Coping")], waterRows, ["area", "perimeter", "volume", "coping"]))

        // Decks
        rows = []
        for case .deck(let o) in objs {
            let area = PathOps.area(o.points, holes: o.holes)
            let perim = PathMath.length(o.points, closed: true)
            let boardsLf = area / (o.boards.width + o.boards.gap) * 1.1
            let b = PreparedShape(points: o.points).bounds
            let span = max(b.width, b.height)
            let joists = ceil(span / o.framing.joistSpacing) + 1
            let posts = max(4, ceil(area / (o.framing.postSpacing * 3)) + 2)
            var railing = 0.0
            if o.railing.enabled {
                let n = o.points.count
                for i in 0..<n where !o.railing.skipEdges.contains(i) { railing += hypot(o.points[(i + 1) % n].x - o.points[i].x, o.points[(i + 1) % n].y - o.points[i].y) }
                railing -= o.stairs.reduce(0) { $0 + $1.width }
            }
            let risers = Double(o.stairs.count) * max(1, ceil(o.height / 0.19))
            rows.append(DataRow(id: o.id, label: o.name ?? "Wood Deck", ids: [o.id], ref: o.boards.material.id,
                                values: ["material": .text(matName(o.boards.material.id)), "area": .area(area), "boards": .length(boardsLf), "joists": .count(joists),
                                         "posts": .count(posts), "railing": .length(max(0, railing)), "fascia": .length(o.fascia.enabled ? perim : 0), "stairs": .count(risers)]))
        }
        cats.append(category("decks", "Wood Decks", [("material", "Boards"), ("area", "Area"), ("boards", "Board LF"), ("joists", "Joists"), ("posts", "Posts"), ("railing", "Railing"), ("fascia", "Fascia"), ("stairs", "Steps")], rows, ["area", "boards", "joists", "posts", "railing", "fascia", "stairs"]))

        // Walls and fences
        var walls: [DataRow] = [], fences: [DataRow] = []
        for case .wall(let o) in objs {
            let len = PathMath.length(o.points, closed: o.closed) - o.gates.reduce(0) { $0 + $1.width }
            switch o.kind {
            case .fence, .railing:
                fences.append(DataRow(id: o.id, label: (o.name ?? "Fence") + " (\(o.fence.style))", ids: [o.id], values: [
                    "height": .length(o.height), "length": .length(len), "posts": .count(ceil(len / o.fence.postSpacing) + 1 + Double(o.gates.count)),
                    "gates": .count(Double(o.gates.filter { $0.style != "opening" }.count))]))
            case .hedge:
                fences.append(DataRow(id: o.id, label: (o.name ?? "Hedge") + " (hedge)", ids: [o.id], values: ["height": .length(o.height), "length": .length(len), "posts": .count(0), "gates": .count(0)]))
            default:
                let face = len * o.height
                walls.append(DataRow(id: o.id, label: (o.name ?? "Wall") + " (\(o.kind.rawValue))", ids: [o.id], ref: o.material.id, values: [
                    "material": .text(matName(o.material.id)), "height": .length(o.height), "length": .length(len), "face": .area(face),
                    "blocks": .count(ceil(face / (16 * IN * 8 * IN) * 1.05)), "cap": .length(o.cap.enabled ? len : 0),
                    "pillars": .count(o.pillars.enabled ? (len / o.pillars.spacing).rounded() + 1 : 0)]))
            }
        }
        cats.append(category("walls", "Walls", [("material", "Material"), ("height", "Height"), ("length", "Length"), ("face", "Face area"), ("blocks", "Blocks 16×8"), ("cap", "Cap LF"), ("pillars", "Pillars")], walls, ["length", "face", "blocks", "cap", "pillars"]))
        cats.append(category("fences", "Fences, Railings & Hedges", [("height", "Height"), ("length", "Length"), ("posts", "Posts"), ("gates", "Gates")], fences, ["length", "posts", "gates"]))

        // Planters
        rows = []
        for case .planter(let o) in objs {
            let perim = PathMath.length(o.points, closed: true)
            let pr = PreparedShape(points: o.points, holes: o.holes)
            let inner = Offset.polygon(pr.outer, by: -o.wallThickness).filter { Polygon.signedArea($0) > 0 }.reduce(0) { $0 + Polygon.area($1) }
            let depth = max(0.05, abs(o.height) - o.fillDepth)
            rows.append(DataRow(id: o.id, label: o.name ?? "Planter", ids: [o.id], ref: o.fill.id, values: [
                "fill": .text(matName(o.fill.id)), "area": .area(inner), "volume": .volume(inner * depth), "wall": .area(perim * abs(o.height)), "curb": .length(o.curb.enabled ? perim : 0)]))
        }
        cats.append(category("planters", "Planters", [("fill", "Fill"), ("area", "Planting area"), ("volume", "Fill volume"), ("wall", "Wall face"), ("curb", "Curb LF")], rows, ["area", "volume", "wall", "curb"]))

        // Pergolas
        rows = []
        for case .pergola(let o) in objs {
            let outline = PathMath.tessellate(o.points, closed: true)
            let b = Rect2(outline) ?? Rect2(minX: 0, minY: 0, maxX: 0, maxY: 0)
            var posts = 0.0
            for i in outline.indices {
                let l = hypot(outline[(i + 1) % outline.count].x - outline[i].x, outline[(i + 1) % outline.count].y - outline[i].y)
                posts += max(1, ceil(l / max(0.5, o.posts.spacing)))
            }
            rows.append(DataRow(id: o.id, label: o.name ?? "Pergola", ids: [o.id], ref: o.material.id, values: [
                "area": .area(Polygon.area(outline)), "posts": .count(posts), "rafters": .count((max(b.width, b.height) / o.rafters.spacing).rounded() + 1),
                "beams": .length(PathMath.length(o.points, closed: true) / 2 + o.beams.overhang * 4), "cover": .text(o.cover.kind)]))
        }
        cats.append(category("pergolas", "Pergolas & Covers", [("area", "Footprint"), ("posts", "Posts"), ("rafters", "Rafters"), ("beams", "Beam LF"), ("cover", "Cover")], rows, ["area", "posts", "rafters", "beams"]))

        // Staircases (with a riser and tread check)
        rows = []
        for o in objs {
            if case .stairs(let s) = o {
                let ok = s.riser >= 4 * IN && s.riser <= 7.75 * IN && s.tread >= 10 * IN
                rows.append(DataRow(id: s.id, label: s.name ?? "Steps", ids: [s.id], ref: s.material.id, values: [
                    "steps": .count(Double(s.steps)), "riser": .length(s.riser), "tread": .length(s.tread), "width": .length(s.width), "rise": .length(Double(s.steps) * s.riser)],
                                    warning: ok ? nil : "Riser should be 4\" to 7¾\" and tread at least 10\""))
            }
            if case .deck(let d) = o {
                for st in d.stairs {
                    let n = max(1, ceil(d.height / 0.19))
                    rows.append(DataRow(id: d.id + st.id, label: (d.name ?? "Wood Deck") + " stairs", ids: [d.id], values: [
                        "steps": .count(n), "riser": .length(d.height / n), "tread": .length(0.28), "width": .length(st.width), "rise": .length(d.height)]))
                }
            }
        }
        cats.append(category("staircases", "Staircases", [("steps", "Risers"), ("riser", "Riser"), ("tread", "Tread"), ("width", "Width"), ("rise", "Total rise")], rows, ["steps"]))

        // Concrete scoring
        rows = []
        for case .hardscape(let o) in objs {
            var lf = o.scoring.lines.reduce(0) { $0 + hypot($1.b.x - $1.a.x, $1.b.y - $1.a.y) }
            if o.scoring.grid > 0.3 { lf += PathOps.area(o.points) / o.scoring.grid * 2 }
            if lf > 0 { rows.append(DataRow(id: o.id, label: o.name ?? "Hardscape", ids: [o.id], values: ["length": .length(lf)])) }
        }
        cats.append(category("scoring", "Concrete Scoring", [("length", "Score / joint LF")], rows, ["length"]))

        // Kitchens
        rows = []
        for case .kitchen(let o) in objs {
            let len = PathMath.length(o.points, closed: false)
            let top = site.kitchenFootprint(o).map { Polygon.area($0) } ?? len * o.depth
            rows.append(DataRow(id: o.id, label: o.name ?? "Kitchen Island", ids: [o.id], ref: o.counter.id, values: [
                "counter": .text(matName(o.counter.id)), "length": .length(len), "top": .area(top), "face": .area(len * o.height * 1.6)]))
        }
        cats.append(category("kitchens", "Outdoor Kitchens", [("counter", "Countertop"), ("length", "Length"), ("top", "Counter area"), ("face", "Veneer face")], rows, ["length", "top", "face"]))

        // House
        rows = []
        for case .house(let o) in objs {
            let area = PathOps.area(o.points)
            rows.append(DataRow(id: o.id, label: o.name ?? "House", ids: [o.id], values: [
                "footprint": .area(area), "roof": .area(o.roof.style == .none ? 0 : area * sqrt(1 + o.roof.pitch * o.roof.pitch) * 1.12),
                "doors": .count(Double(o.openings.filter { $0.sill == 0 }.count)), "windows": .count(Double(o.openings.filter { $0.sill > 0 }.count))]))
        }
        cats.append(category("house", "House", [("footprint", "Footprint"), ("roof", "Roof area"), ("doors", "Doors"), ("windows", "Windows")], rows, ["footprint", "roof"]))

        // Property line
        rows = []
        for case .propertyLine(let o) in objs {
            rows.append(DataRow(id: o.id, label: o.name ?? "Property Line", ids: [o.id], values: [
                "perimeter": .length(PathMath.length(o.points, closed: o.closed)), "area": .area(o.closed ? PathOps.area(o.points) : 0)]))
        }
        cats.append(category("propertyLine", "Property Line", [("perimeter", "Perimeter"), ("area", "Lot area")], rows, []))

        // Plant schedule, grouped by species and container
        var plantGroups: [String: DataRow] = [:]
        for case .plant(let o) in objs {
            let key = o.species + "|" + o.container
            let def = Catalog.shared.plant(o.species)
            var g = plantGroups[key] ?? DataRow(id: key, label: def?.common ?? o.species, ids: [], ref: o.species, values: [
                "botanical": .text(def?.botanical ?? ""), "container": .text(Catalog.shared.container(o.container)?.label ?? o.container),
                "qty": .count(0), "spacing": .length(def?.spread ?? 0)])
            g.ids.append(o.id)
            g.values["qty"] = .count(Double(g.ids.count))
            plantGroups[key] = g
        }
        cats.append(category("plants", "Plant Schedule", [("botanical", "Botanical name"), ("container", "Size"), ("qty", "Qty"), ("spacing", "Mature spread")],
                             plantGroups.values.sorted { $0.label < $1.label }, ["qty"]))

        // Objects and lighting
        var itemGroups: [String: DataRow] = [:], lights: [String: DataRow] = [:]
        for o in objs {
            if case .item(let i) = o {
                let def = Catalog.shared.item(i.item)
                let isLight = def?.light != nil
                var g = (isLight ? lights[i.item] : itemGroups[i.item]) ?? DataRow(id: i.item, label: def?.name ?? i.item, ids: [], ref: i.item, values: ["category": .text(def?.category ?? ""), "qty": .count(0)])
                g.ids.append(i.id)
                g.values["qty"] = .count(Double(g.ids.count))
                if isLight { lights[i.item] = g } else { itemGroups[i.item] = g }
            }
            if case .other(let type, let raw) = o, type == "stringLights" {
                let pts: [PathPoint] = (try? JSONDecoder().decode([PathPoint].self, from: JSONEncoder().encode(raw["points"] ?? .array([])))) ?? []
                let len = PathMath.length(pts, closed: false)
                let spacing = raw["spacing"]?.doubleValue ?? 0.6
                lights[o.id] = DataRow(id: o.id, label: "String lights", ids: [o.id], values: ["category": .text("\(Int((len / FT).rounded())) ft run"), "qty": .count(floor(len / spacing) + 1)])
            }
        }
        cats.append(category("objects", "Objects & Furniture", [("category", "Category"), ("qty", "Qty")], itemGroups.values.sorted { $0.label < $1.label }, ["qty"]))
        cats.append(category("lighting", "Lighting", [("category", "Type"), ("qty", "Fixtures")], lights.values.sorted { $0.label < $1.label }, ["qty"]))

        // Utility runs drawn as construction markup lines, by layer
        var runs: [String: DataRow] = [:]
        var layerNames: [String: String] = [:]
        if case .array(let layers) = project.layers { for l in layers { if let id = l["id"]?.stringValue { layerNames[id] = l["name"]?.stringValue ?? id } } }
        for case .other(let type, let raw) in objs where type == "markup" && raw["kind"]?.stringValue == "line" {
            let layer = raw["layer"]?.stringValue ?? ""
            let pts: [PathPoint] = (try? JSONDecoder().decode([PathPoint].self, from: JSONEncoder().encode(raw["points"] ?? .array([])))) ?? []
            var r = runs[layer] ?? DataRow(id: layer, label: layerNames[layer] ?? layer, ids: [], values: ["length": .length(0)])
            r.ids.append(raw["id"]?.stringValue ?? "")
            r.values["length"] = .length((r.values["length"]?.number ?? 0) + PathMath.length(pts, closed: false))
            runs[layer] = r
        }
        cats.append(category("markup", "Utility Runs (Construction Markup)", [("length", "Length")], Array(runs.values), ["length"]))

        var irrigation: [String: DataRow] = [:]
        for case .other("markup", let raw) in objs {
            guard let type = MarkupKind(rawValue: raw["kind"]?.stringValue ?? ""),
                  [.irrigationPipe, .sprinkler, .irrigationValve].contains(type) else { continue }
            let key = type.rawValue
            var row = irrigation[key] ?? DataRow(id: key, label: type.label, ids: [], values: [:])
            if let id = raw["id"]?.stringValue { row.ids.append(id) }
            row.values["qty"] = .count(Double(row.ids.count))
            if type == .irrigationPipe { row.values["length"] = .length((row.values["length"]?.number ?? 0) + Markup.runLength(raw)) }
            irrigation[key] = row
        }
        cats.append(category("irrigation", "Irrigation", [("qty", "Quantity"), ("length", "Pipe length")],
                             irrigation.values.sorted { $0.label < $1.label }, ["qty", "length"]))

        if only == nil {
            let heads = IrrigationHydraulics.compute(project) { point in site.terrain.heightAt(point.x, point.y) }
            let hydraulics = heads.enumerated().map { index, head in
                let pressure = head.pressurePSI.map { String(format: "%.1f psi", $0) } ?? "—"
                return DataRow(id: head.id, label: "Head \(index + 1)", ids: [head.id], values: [
                    "flow": .text(String(format: "%.2f gpm", head.flowGPM)),
                    "pressure": .text(pressure),
                    "minimum": .text(String(format: "%.1f psi", head.minimumPSI)),
                    "status": .text(head.issue ?? "Meets minimum")
                ], warning: head.issue)
            }
            cats.append(category("irrigation-hydraulics", "Irrigation Pressure Estimate",
                                 [("flow", "Demand"), ("pressure", "Estimated pressure"), ("minimum", "Minimum"), ("status", "Status")],
                                 hydraulics, []))
        }

        // Terrain (whole project only)
        if only == nil {
            let cf = site.terrain.cutFill()
            var covered = 0.0
            for o in objs {
                switch o {
                case .hardscape(let h): covered += PathOps.area(h.points)
                case .deck(let d): covered += PathOps.area(d.points)
                case .house(let h): covered += PathOps.area(h.points)
                case .planter(let p): covered += PathOps.area(p.points)
                default: break
                }
            }
            let lawn = max(0, project.site.width * project.site.depth - covered)
            let drawnLawn = objs.reduce(0.0) { if case .hardscape(let h) = $1, h.kind == .lawn { return $0 + PathOps.area(h.points) }; return $0 }
            var trows = [
                DataRow(id: "cut", label: "Cut (excavation)", ids: [], values: ["value": .volume(cf.cut)]),
                DataRow(id: "fill", label: "Fill", ids: [], values: ["value": .volume(cf.fill)]),
                DataRow(id: "lawn", label: "Open lawn (approx.)", ids: [], values: ["value": .area(lawn)]),
            ]
            if drawnLawn > 0 { trows.append(DataRow(id: "sod", label: "Drawn lawn areas", ids: [], values: ["value": .area(drawnLawn)])) }
            cats.append(category("terrain", "Terrain & Grading", [("value", "Quantity")], trows, []))
        }
        return cats.compactMap { $0 }
    }

    // MARK: - Estimate

    static func hardscapeKey(_ o: HardscapeObj) -> String {
        switch o.kind {
        case .lawn: return "hardscape:lawn"
        case .bed: return "hardscape:mulch"
        case .gravel: return "hardscape:gravel"
        default:
            let c = Catalog.shared.material(o.surface.id)?.category
            if c == "concrete" { return "hardscape:concrete" }
            if c == "natural-stone" || c == "tile" { return "hardscape:stone" }
            return "hardscape:pavers"
        }
    }

    /// Estimate lines: quantities times unit prices (project overrides, else defaults).
    public static func estimate(_ project: Project, site: SiteModel) -> [EstimateLine] {
        let sqft = FT * FT, cuyd = 0.764555
        var qty: [String: Double] = [:]
        func add(_ k: String, _ v: Double) { qty[k, default: 0] += v }
        for o in project.objects where !o.isHidden {
            switch o {
            case .hardscape(let h):
                let area = PathOps.area(h.points, holes: h.holes) / sqft
                if let water = h.water { add("water:" + water.kind.rawValue, water.kind == .spa ? 1 : area) }
                else { add(hardscapeKey(h), area) }
                if h.coping.enabled { add("hardscape:coping", PathMath.length(h.points, closed: true) / FT) }
            case .deck(let d):
                add("deck:surface", PathOps.area(d.points, holes: d.holes) / sqft)
                if d.railing.enabled { add("deck:railing", PathMath.length(d.points, closed: true) / FT) }
                for _ in d.stairs { add("stairs:step", max(1, ceil(d.height / 0.19))) }
            case .wall(let w):
                // Gate openings aren't built as fence or wall, so take their widths off the run.
                let len = max(0, PathMath.length(w.points, closed: w.closed) - w.gates.reduce(0) { $0 + $1.width })
                let gates = Double(w.gates.filter { $0.style != "opening" }.count)
                if w.kind == .fence || w.kind == .railing {
                    add("fence:lf", len / FT)
                    add("fence:gate", gates)
                } else if w.kind != .hedge {
                    add("wall:face", len * w.height / sqft)
                    if w.cap.enabled { add("wall:cap", len / FT) }
                    add("fence:gate", gates)
                }
            case .planter(let p):
                add("planter:wall", PathMath.length(p.points, closed: true) * abs(p.height) / sqft)
                add("planter:fill", PathOps.area(p.points) * max(0.05, abs(p.height) - p.fillDepth) / cuyd)
            case .pergola(let g): add("pergola:area", PathOps.area(g.points) / sqft)
            case .kitchen(let k): add("kitchen:lf", PathMath.length(k.points, closed: false) / FT)
            case .stairs(let s): add("stairs:step", Double(s.steps))
            case .plant(let p) where p.estimatedExisting != true:
                let c = p.container
                add(c.contains("box") || c == "bb" ? "plant:tree" : c == "15gal" ? "plant:large" : c == "5gal" || c == "7gal" ? "plant:medium" : "plant:small", 1)
            case .item(let i): add(Catalog.shared.item(i.item)?.light != nil ? "light:fixture" : "object:allowance", 1)
            case .other("markup", let raw):
                switch raw["kind"]?.stringValue {
                case "irrigationPipe": add("irrigation:pipe", Markup.runLength(raw) / FT)
                case "sprinkler": add("irrigation:sprinkler", 1)
                case "irrigationValve": add("irrigation:valve", 1)
                default: break
                }
            case .other(let t, _) where t == "stringLights": add("light:fixture", 1)
            default: break
            }
        }
        let cf = site.terrain.cutFill()
        if cf.cut + cf.fill > 0.5 { add("grading:cuyd", (cf.cut + cf.fill) / cuyd) }
        var lines: [EstimateLine] = []
        for def in defaultPrices {
            guard let q = qty[def.key], q > 0 else { continue }
            let price = project.prices[def.key] ?? def.price
            let rq = def.unit == "ea" ? q.rounded() : (q * 10).rounded() / 10
            lines.append(EstimateLine(key: def.key, label: def.label, qty: rq, unit: def.unit, unitPrice: price, total: rq * price, category: String(def.key.split(separator: ":")[0])))
        }
        lines += (project.customEstimateItems ?? []).map { item in
            let price = project.prices[item.id] ?? item.price
            return EstimateLine(key: item.id, label: item.label, qty: item.quantity, unit: item.unit,
                                unitPrice: price, total: price * item.quantity, category: "custom")
        }
        return lines.sorted { ($0.category, $0.label) < ($1.category, $1.label) }
    }

    /// CSV of all categories and the estimate.
    public static func csv(_ project: Project, site: SiteModel) -> String {
        func esc(_ s: String) -> String { (s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r")) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        var out = ""
        for c in compute(project, site: site) {
            out += esc(c.label) + "\n" + (["Item"] + c.columns.map(\.label)).map(esc).joined(separator: ",") + "\n"
            for r in c.rows { out += ([r.label] + c.columns.map { r.values[$0.key]?.formatted(project.units) ?? "" }).map(esc).joined(separator: ",") + "\n" }
            if !c.totals.isEmpty { out += (["Total"] + c.columns.map { c.totals[$0.key]?.formatted(project.units) ?? "" }).map(esc).joined(separator: ",") + "\n" }
            out += "\n"
        }
        let est = estimate(project, site: site)
        out += "Estimate\nItem,Quantity,Unit,Unit price,Total\n"
        for l in est { out += [l.label, DataValue.num(l.qty, 1), l.unit, String(format: "%.2f", l.unitPrice), String(format: "%.0f", l.total)].map(esc).joined(separator: ",") + "\n" }
        out += "Total,,,," + String(format: "%.0f", est.reduce(0) { $0 + $1.total }) + "\n"
        return out
    }
}
