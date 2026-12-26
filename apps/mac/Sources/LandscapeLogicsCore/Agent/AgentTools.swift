// Claude tool implementations that read or change the project. Ported from the web app's
// src/agent/agentTools.ts so both apps follow the same tool contract.
//
// Coordinates are plan feet or meters (the project's units), origin at the site center, x east,
// y north. Lengths accept numbers (project units) or strings like 12'6" or 3.5m.
//
// Tools that need the app (rendering, windows, saving, undo) live in the app target.

import Foundation

public struct ToolError: LocalizedError, Sendable {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public struct AgentResult: Sendable {
    public var text: String
    public var image: Data?
    public var imageMime = "image/jpeg"
    public init(text: String, image: Data? = nil) { self.text = text; self.image = image }
}

public enum AgentTools {
    /// Tools handled here. Others (render_3d, render_plan, new_project, save_project, undo,
    /// load_lot_from_address) are handled by the app.
    public static let names: Set<String> = [
        "get_design", "search_catalog", "set_site", "add_object", "add_opening", "place_plants", "place_items",
        "update_object", "delete_objects", "set_terrain", "set_environment", "get_quantities",
    ]

    /// Runs a tool, changing `project` in place when the tool edits the design.
    public static func run(_ name: String, args: JSONValue, project: inout Project) throws -> AgentResult {
        var ctx = Context(project: project)
        let a = args.objectValue ?? [:]
        let result: JSONValue
        switch name {
        case "get_design": result = ctx.getDesign()
        case "search_catalog": result = try ctx.searchCatalog(a)
        case "set_site": result = try ctx.setSite(a)
        case "add_object": result = try ctx.addObject(a)
        case "add_opening": result = try ctx.addOpening(a)
        case "place_plants": result = try ctx.placePlants(a)
        case "place_items": result = try ctx.placeItems(a)
        case "update_object": result = try ctx.updateObject(a)
        case "delete_objects": result = try ctx.deleteObjects(a)
        case "set_terrain": result = try ctx.setTerrain(a)
        case "set_environment": result = ctx.setEnvironment(a)
        case "get_quantities": result = ctx.quantities()
        default: throw ToolError("Unknown tool \(name)")
        }
        project = ctx.project
        return AgentResult(text: result.prettyJSON)
    }

    /// Converts a length argument in project units to meters (exposed for the app's tools).
    public static func length(_ v: JSONValue?, units: Units, what: String = "length") throws -> Double? {
        guard let v, v != .null else { return nil }
        return try Context(project: .new()).withUnits(units).len(v, what)
    }

    /// The same object summary get_design returns.
    public static func describe(_ o: DesignObject, project: Project) -> JSONValue { Context(project: project).describe(o) }

    /// Meters to project units, rounded to 0.01.
    public static func out(_ m: Double, units: Units) -> Double {
        ((m / (units == .metric ? 1 : FT)) * 100).rounded() / 100
    }
}

// MARK: - Implementation

struct Context {
    var project: Project

    func withUnits(_ u: Units) -> Context { var c = self; c.project.units = u; return c }

    var unitM: Double { project.units == .metric ? 1 : FT }
    var u: String { project.units == .metric ? "m" : "ft" }
    func out(_ m: Double) -> JSONValue { .number(((m / unitM) * 100).rounded() / 100) }
    func fmt(_ m: Double) -> JSONValue { .string(LengthFormat.format(m, units: project.units)) }
    func fmtArea(_ a: Double) -> JSONValue {
        .string(project.units == .imperial ? String(format: "%.0f sq ft", a / (FT * FT)) : String(format: "%.1f m²", a))
    }

    func len(_ v: JSONValue, _ what: String = "length") throws -> Double {
        if case .number(let n) = v, n.isFinite { return n * unitM }
        if case .string(let s) = v, let r = LengthFormat.parse(s, units: project.units) { return r }
        throw ToolError("Could not read \(what): \(v.compactJSON)")
    }

    func optLen(_ v: JSONValue?, _ what: String = "length") throws -> Double? {
        guard let v, v != .null else { return nil }
        return try len(v, what)
    }

    func pt(_ v: JSONValue) throws -> PathPoint {
        if case .array(let a) = v, a.count >= 2 {
            var p = PathPoint(x: try len(a[0], "x"), y: try len(a[1], "y"))
            if a.count > 2, case .number(let b) = a[2], b != 0 { p.b = b }
            return p
        }
        if case .object(let o) = v, let x = o["x"], let y = o["y"] { return PathPoint(x: try len(x, "x"), y: try len(y, "y")) }
        throw ToolError("Bad point \(v.compactJSON); use [x, y] or [x, y, bulge]")
    }

    func shape(_ s: JSONValue?, closedNeeded: Bool) throws -> [PathPoint] {
        guard let s = s?.objectValue else { throw ToolError("A shape is required: {rect}, {circle} or {points}.") }
        if let r = s["rect"]?.objectValue {
            let cx = try len(r["x"] ?? .null, "rect.x"), cy = try len(r["y"] ?? .null, "rect.y")
            let w = try len(r["width"] ?? .null, "rect.width"), d = try len(r["depth"] ?? .null, "rect.depth")
            return PathOps.rect(cx - w / 2, cy - d / 2, cx + w / 2, cy + d / 2)
        }
        if let c = s["circle"]?.objectValue {
            return PathOps.circle(try len(c["x"] ?? .null), try len(c["y"] ?? .null), try len(c["radius"] ?? .null, "radius"))
        }
        if case .array(let list)? = s["points"] {
            let p = try list.map(pt)
            if p.count < (closedNeeded ? 3 : 2) { throw ToolError("Need at least \(closedNeeded ? 3 : 2) points.") }
            return p
        }
        throw ToolError("Shape must contain rect, circle or points.")
    }

    func matId(_ v: JSONValue?, _ what: String = "material") throws -> String {
        guard let s = v?.stringValue else { throw ToolError("\(what) must be a material id string") }
        if Catalog.shared.material(s) != nil || project.importedMaterials?[s] != nil { return s }
        if case .array(let custom) = project.customMaterials, custom.contains(where: { $0["id"]?.stringValue == s }) { return s }
        let q = s.lowercased()
        if let hit = Catalog.shared.materials.first(where: { $0.name.lowercased().contains(q) || $0.id.contains(q.replacingOccurrences(of: " ", with: "-")) }) { return hit.id }
        throw ToolError("Unknown material \"\(s)\". Use search_catalog with catalog \"materials\".")
    }

    func pitch(_ v: JSONValue) throws -> Double {
        if case .number(let n) = v { return n > 2 ? n / 12 : n }
        if case .string(let s) = v {
            let t = s.trimmingCharacters(in: .whitespaces)
            for sep in ["/", ":", "in"] {
                let parts = t.components(separatedBy: sep)
                if parts.count == 2, parts[1].trimmingCharacters(in: .whitespaces) == "12", let rise = Double(parts[0].trimmingCharacters(in: .whitespaces)) { return rise / 12 }
            }
            if let n = Double(t) { return n > 2 ? n / 12 : n }
        }
        throw ToolError("Roof pitch like \"6/12\" expected, got \(v.compactJSON)")
    }

    // MARK: Object JSON round trip

    func toJSON(_ o: DesignObject) -> [String: JSONValue] {
        (try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(o)))?.objectValue ?? [:]
    }

    func fromJSON(_ o: [String: JSONValue]) throws -> DesignObject {
        do { return try JSONDecoder().decode(DesignObject.self, from: JSONEncoder().encode(JSONValue.object(o))) }
        catch { throw ToolError("Invalid object fields: \(error.localizedDescription)") }
    }

    /// Options shared by add_object and update_object (mirrors applyCommon in the web app).
    func applyCommon(_ o: inout [String: JSONValue], _ a: [String: JSONValue]) throws {
        let type = o["type"]?.stringValue ?? ""
        if let preset = a["preset"]?.stringValue {
            guard let pr = Catalog.shared.wallPresets.first(where: { $0.id == preset || $0.name.lowercased() == preset.lowercased() }) else {
                throw ToolError("Unknown preset \"\(preset)\". Presets: \(Catalog.shared.wallPresets.map(\.id).joined(separator: ", "))")
            }
            guard type == "wall" else { throw ToolError("Presets apply to walls, fences, railings and hedges.") }
            o.deepMerge(pr.patch.objectValue ?? [:])
        }
        if let name = a["name"]?.stringValue { o["name"] = .string(name) }
        if let kind = a["kind"]?.stringValue, o["kind"] != nil { o["kind"] = .string(kind) }
        if let h = try optLen(a["height"], "height") {
            if type == "house" { o["wallHeight"] = .number(h) }
            else if type == "stairs" { o["topElevation"] = .number(h) }
            else if o["height"] != nil { o["height"] = .number(h) }
        }
        if let t = try optLen(a["thickness"], "thickness") {
            if type == "wall" { o["thickness"] = .number(t) }
            else if type == "planter" { o["wallThickness"] = .number(t) }
            else if o["thickness"] != nil { o["thickness"] = .number(t) }
        }
        if let e = try optLen(a["elevation"], "elevation") {
            if ["custom", "item", "plant", "image3d", "terrainPoint", "terrainLine"].contains(type) { o["elevation"] = .number(e) }
            else if ["pergola", "kitchen", "wall"].contains(type) { o["baseElevation"] = .number(e) }
            else if type == "house" { o["floorHeight"] = .number(e) }
        }
        if a["material"] != nil, a["material"] != .null {
            let m = JSONValue.string(try matId(a["material"]))
            switch type {
            case "hardscape": o.set(["surface", "id"], m)
            case "deck": o.set(["boards", "material", "id"], m); o.set(["skirt", "material", "id"], m); o.set(["fascia", "material", "id"], m)
            case "planter", "house": o.set(["wall", "id"], m)
            case "wall":
                let k = o["kind"]?.stringValue
                if k == "fence" || k == "railing" { o.set(["fence", "material", "id"], m) } else { o.set(["material", "id"], m) }
            case "kitchen": o.set(["base", "id"], m)
            default: if o["material"] != nil { o.set(["material", "id"], m) }
            }
        }
        if a["secondary_material"] != nil, a["secondary_material"] != .null {
            let m = JSONValue.string(try matId(a["secondary_material"], "secondary_material"))
            switch type {
            case "hardscape": o.set(["coping", "material", "id"], m); o.set(["coping", "enabled"], .bool(true))
            case "planter": o.set(["fill", "id"], m)
            case "house": o.set(["roofMat", "id"], m)
            case "wall": o.set(["cap", "material", "id"], m); o.set(["cap", "enabled"], .bool(true))
            case "kitchen": o.set(["counter", "id"], m)
            case "custom": o["sideMaterial"] = .object(["id": m])
            case "pergola": o.set(["cover", "material"], .object(["id": m]))
            default: break
            }
        }
        if case .bool(let f)? = a["follow_terrain"], o["followTerrain"] != nil { o["followTerrain"] = .bool(f) }
        if case .bool(let c)? = a["coping"], type == "hardscape" { o.set(["coping", "enabled"], .bool(c)) }
        if case .bool(let r)? = a["railing"], ["deck", "hardscape", "stairs"].contains(type) { o.set(["railing", "enabled"], .bool(r)) }
        if let rs = a["roof_style"]?.stringValue, type == "house" { o.set(["roof", "style"], .string(rs)) }
        if let rp = a["roof_pitch"], rp != .null, type == "house" { o.set(["roof", "pitch"], .number(try pitch(rp))) }
        if let fs = a["fence_style"]?.stringValue, type == "wall" { o.set(["fence", "style"], .string(fs)) }
        if case .bool(let c)? = a["closed"], o["closed"] != nil { o["closed"] = .bool(c) }
        if let t = a["text"]?.stringValue, o["text"] != nil { o["text"] = .string(t) }
        if case .number(let n)? = a["steps"], type == "stairs" {
            let steps = max(1, Int(n.rounded()))
            o["steps"] = .number(Double(steps))
            o["topElevation"] = .number(Double(steps) * (o["riser"]?.doubleValue ?? 0.165))
        }
        if let props = a["properties"]?.objectValue { o.deepMerge(props) }
    }

    // MARK: Describe

    func describe(_ obj: DesignObject) -> JSONValue {
        var d: [String: JSONValue] = ["id": .string(obj.id), "type": .string(obj.type)]
        let raw = toJSON(obj)
        if let k = raw["kind"]?.stringValue, !k.isEmpty { d["kind"] = .string(k) }
        if let n = obj.name { d["name"] = .string(n) }
        if let c = obj.center { d["center"] = .array([out(c.x), out(c.y)]) }
        if let pts = obj.points, let b = obj.bounds {
            d["size"] = .array([out(b.width), out(b.height)])
            if obj.isClosed {
                let holes = (raw["holes"].flatMap { try? JSONDecoder().decode([[PathPoint]].self, from: JSONEncoder().encode($0)) }) ?? []
                d["area"] = fmtArea(PathOps.area(pts, holes: holes))
            } else {
                d["length"] = fmt(PathMath.length(pts, closed: false))
            }
        }
        switch obj {
        case .house(let h):
            d["wall_height"] = fmt(h.wallHeight)
            d["roof"] = .string("\(h.roof.style.rawValue) \(Int((h.roof.pitch * 12).rounded()))/12")
            d["openings"] = .number(Double(h.openings.count))
            d["corners"] = .array(h.points.map { .array([out($0.x), out($0.y)]) })
        case .hardscape(let h):
            d["surface"] = .string(h.surface.id); d["height"] = fmt(h.height); d["follow_terrain"] = .bool(h.followTerrain)
            d["coping"] = h.coping.enabled ? .string(h.coping.material.id) : .bool(false)
            if let water = h.water {
                d["kind"] = .string(water.kind.rawValue)
                d["water_depth"] = fmt(water.depth)
            }
        case .deck(let x): d["height"] = fmt(x.height); d["boards"] = .string(x.boards.material.id); d["stairs"] = .number(Double(x.stairs.count))
        case .wall(let w):
            d["height"] = fmt(w.height)
            if w.kind == .fence || w.kind == .railing { d["style"] = .string(w.fence.style) } else { d["material"] = .string(w.material.id) }
            d["gates"] = .number(Double(w.gates.count))
        case .planter(let p): d["height"] = fmt(p.height); d["wall"] = .string(p.wall.id)
        case .custom(let c): d["height"] = fmt(c.height); d["material"] = .string(c.material.id)
        case .pergola(let g): d["height"] = fmt(g.height); d["cover"] = .string(g.cover.kind)
        case .plant(let p):
            d["species"] = .string(p.species); d["scale"] = .number(p.scale)
            if let c = Catalog.shared.plant(p.species)?.common { d["common"] = .string(c) }
        case .item(let i):
            d["item"] = .string(i.item); d["rotation_deg"] = .number((i.rotation * 180 / .pi).rounded())
            if let n = Catalog.shared.item(i.item)?.name { d["label"] = .string(n) }
        case .stairs(let s): d["steps"] = .number(Double(s.steps))
        case .terrainPoint(let t): d["elevation"] = fmt(t.elevation)
        case .terrainLine(let t): d["elevation"] = fmt(t.elevation)
        case .label(let l): d["text"] = .string(l.text)
        default: break
        }
        return .object(d)
    }

    // MARK: Tools

    func siteSummary() -> JSONValue {
        let s = project.site
        return .object([
            "width": out(s.width), "depth": out(s.depth),
            "x_range": .array([out(s.x), out(s.x + s.width)]), "y_range": .array([out(s.y), out(s.y + s.depth)]),
            "north_deg": .number(s.north), "usda_zone": s.zone.map { .number($0) } ?? .null,
            "address": .string(s.address.isEmpty ? project.info.address : s.address),
        ])
    }

    func getDesign() -> JSONValue {
        let e = project.env
        var views: [JSONValue] = []
        if case .array(let cams) = project.cameras { views = cams.compactMap { $0["name"] } }
        return .object([
            "name": .string(project.name), "units": .string(u), "site": siteSummary(),
            "environment": .object(["time": .number(e.time), "season": .string(e.season), "sky": .string(e.sky), "surroundings": .string(e.surroundings),
                                    "lights": e.lightsAuto ? .string("auto") : .bool(e.lightsOn)]),
            "saved_views": .array(views),
            "object_count": .number(Double(project.objects.count)),
            "objects": .array(project.objects.filter { $0.type != "markup" }.map(describe)),
        ])
    }

    func searchCatalog(_ a: [String: JSONValue]) throws -> JSONValue {
        guard let catalog = a["catalog"]?.stringValue else { throw ToolError("catalog must be plants, items or materials") }
        let words = (a["query"]?.stringValue ?? "").lowercased().split(separator: " ").map(String.init)
        let category = a["category"]?.stringValue
        let limit = min(60, Int(a["limit"]?.doubleValue ?? 20))
        func match(_ s: String) -> Bool { words.allSatisfy { s.contains($0) } }
        switch catalog {
        case "plants":
            let zone = a["zone"]?.doubleValue.map { Int($0) }
            let r = Catalog.shared.plants.filter { p in
                (category == nil || p.category == category) && (zone == nil || (p.zones.count == 2 && zone! >= p.zones[0] && zone! <= p.zones[1]))
                    && (words.isEmpty || match("\(p.common) \(p.botanical) \(p.category) \(p.form) \((p.tags ?? []).joined(separator: " "))".lowercased()))
            }
            return .object([
                "total": .number(Double(r.count)),
                "results": .array(r.prefix(limit).map { p in
                    .object(["id": .string(p.id), "common": .string(p.common), "botanical": .string(p.botanical), "category": .string(p.category),
                             "height": fmt(p.height), "spread": fmt(p.spread), "zones": .array(p.zones.map { .number(Double($0)) }), "evergreen": .bool(p.evergreen)])
                }),
                "containers": .array(Catalog.shared.containers.map { .string($0.id) }),
            ])
        case "items":
            let r = Catalog.shared.items.filter { i in
                (category == nil || i.category == category) && (words.isEmpty || match("\(i.name) \(i.category) \(i.subcategory ?? "") \((i.tags ?? []).joined(separator: " "))".lowercased()))
            }
            return .object([
                "total": .number(Double(r.count)),
                "results": .array(r.prefix(limit).map { i in
                    .object(["id": .string(i.id), "name": .string(i.name), "category": .string(i.category), "size_wdh": .array(i.size.map(fmt)),
                             "light": .bool(i.light != nil), "fire": .bool(i.fire != nil), "colors": .array((i.colorSlots ?? []).map { .string($0.key) })])
                }),
            ])
        case "materials":
            let r = Catalog.shared.materials.filter { m in
                (category == nil || m.category == category) && (words.isEmpty || match("\(m.name) \(m.category) \(m.id) \((m.tags ?? []).joined(separator: " "))".lowercased()))
            }
            return .object(["total": .number(Double(r.count)),
                            "results": .array(r.prefix(limit).map { .object(["id": .string($0.id), "name": .string($0.name), "category": .string($0.category)]) })])
        default:
            throw ToolError("catalog must be plants, items or materials")
        }
    }

    mutating func setSite(_ a: [String: JSONValue]) throws -> JSONValue {
        if let w = try optLen(a["width"]) { project.site.width = w; project.site.x = -w / 2 }
        if let d = try optLen(a["depth"]) { project.site.depth = d; project.site.y = -d / 2 }
        if let n = a["north_deg"]?.doubleValue { project.site.north = n }
        if let z = a["usda_zone"]?.doubleValue { project.site.zone = z }
        if let s = a["address"]?.stringValue { project.info.address = s }
        if let s = a["client"]?.stringValue { project.info.client = s }
        if let s = a["project_name"]?.stringValue, !s.isEmpty { project.name = s }
        return getDesign()
    }

    mutating func addObject(_ a: [String: JSONValue]) throws -> JSONValue {
        let t = a["type"]?.stringValue ?? ""
        let closed = a["closed"] == .bool(true)
        var obj: DesignObject
        switch t {
        case "house": obj = .house(Factory.house(PathOps.ensureCCW(try shape(a["shape"], closedNeeded: true))))
        case "hardscape": obj = .hardscape(Factory.hardscape(try shape(a["shape"], closedNeeded: true), kind: HardscapeKind(rawValue: a["kind"]?.stringValue ?? "patio") ?? .patio))
        case "pool", "spa", "pond", "stream":
            let kind = WaterKind(rawValue: t) ?? .pool
            var basin = Factory.water(PathOps.ensureCCW(try shape(a["shape"], closedNeeded: true)), kind: kind)
            if let depth = try optLen(a["water_depth"], "water_depth") { basin.water?.depth = max(0.12, min(depth, 8)) }
            obj = .hardscape(basin)
        case "irrigation_pipe":
            let points = try shape(a["shape"], closedNeeded: false)
            obj = Markup.make(.irrigationPipe, layer: "irr", points: points.map(\.vec))
        case "sprinkler", "irrigation_valve":
            guard let position = a["position"] else { throw ToolError("Set the irrigation fixture position [x, y].") }
            let point = try pt(position)
            obj = Markup.make(t == "sprinkler" ? .sprinkler : .irrigationValve, layer: "irr", points: [point.vec])
            if t == "sprinkler", case .other(let type, var spec) = obj {
                if let radius = try optLen(a["coverage_radius"], "coverage_radius") { spec = spec.setting("radius", .number(max(0.1, min(100, radius)))) }
                if let bearing = a["bearing_deg"]?.doubleValue { spec = spec.setting("bearing", .number(bearing.truncatingRemainder(dividingBy: 360))) }
                if let sweep = a["sweep_deg"]?.doubleValue { spec = spec.setting("sweep", .number(max(1, min(360, sweep)))) }
                obj = .other(type: type, raw: spec)
            }
        case "deck": obj = .deck(Factory.deck(PathOps.ensureCCW(try shape(a["shape"], closedNeeded: true))))
        case "wall": obj = .wall(Factory.wall(try shape(a["shape"], closedNeeded: false), kind: WallKind(rawValue: a["kind"]?.stringValue ?? "wall") ?? .wall, closed: closed))
        case "fence": obj = .wall(Factory.wall(try shape(a["shape"], closedNeeded: false), kind: .fence, closed: closed))
        case "planter": obj = .planter(Factory.planter(try shape(a["shape"], closedNeeded: true)))
        case "custom": obj = .custom(Factory.custom(try shape(a["shape"], closedNeeded: true)))
        case "pergola":
            var pg = Factory.pergola(PathOps.ensureCCW(try shape(a["shape"], closedNeeded: true)))
            var best = 0.0, ang = 0.0
            for (i, p) in pg.points.enumerated() {
                let q = pg.points[(i + 1) % pg.points.count]
                let l = hypot(q.x - p.x, q.y - p.y)
                if l > best { best = l; ang = atan2(q.y - p.y, q.x - p.x) }
            }
            pg.angle = (ang * 180 / .pi + 90).truncatingRemainder(dividingBy: 180)
            obj = .pergola(pg)
        case "kitchen": obj = .kitchen(Factory.kitchen(try shape(a["shape"], closedNeeded: false)))
        case "steps":
            guard let pos = a["position"] else { throw ToolError("steps need position [x, y] (top edge center) and direction_deg (downhill direction: 0 = east, 90 = north, 270 = south).") }
            let p = try pt(pos)
            var st = Factory.stairs(x: p.x, y: p.y, rotation: (a["direction_deg"]?.doubleValue ?? 270) * .pi / 180)
            if let w = try optLen(a["width"], "width") { st.width = w }
            obj = .stairs(st)
        case "string_lights":
            obj = Factory.stringLights(try shape(a["shape"], closedNeeded: false))
        case "terrain_line":
            obj = .terrainLine(Factory.terrainLine(try shape(a["shape"], closedNeeded: false), elevation: try len(a["elevation_value"] ?? .number(0), "elevation_value"), closed: closed))
        case "property_line":
            obj = .propertyLine(Factory.propertyLine(try shape(a["shape"], closedNeeded: true), closed: a["closed"] != .bool(false)))
        case "label":
            guard let pos = a["position"] else { throw ToolError("label needs position [x, y] and text.") }
            let p = try pt(pos)
            obj = .label(Factory.label(x: p.x, y: p.y, text: a["text"]?.stringValue ?? "Label"))
        default:
            throw ToolError("Unknown type \"\(t)\". Types: house, hardscape, pool, spa, pond, stream, irrigation_pipe, sprinkler, irrigation_valve, deck, wall, fence, planter, custom, pergola, kitchen, steps, string_lights, terrain_line, property_line, label.")
        }
        var raw = toJSON(obj)
        try applyCommon(&raw, a)
        obj = try fromJSON(raw)
        if let r = a["rotation_deg"]?.doubleValue, r != 0, obj.points != nil, let c = obj.center { obj = obj.rotated(by: r * .pi / 180, about: c) }
        project.objects.append(obj)
        return .object(["added": .array([describe(obj)])])
    }

    mutating func addOpening(_ a: [String: JSONValue]) throws -> JSONValue {
        guard let hid = a["house_id"]?.stringValue, let idx = project.index(of: hid), case .house(var h) = project.objects[idx] else {
            throw ToolError("No house with id \(a["house_id"]?.stringValue ?? "")")
        }
        guard !project.isLocked(.house(h)) else { throw ToolError("Unlock the house in Design Objects before editing openings.") }
        let n = h.points.count
        var edge = a["edge"]?.doubleValue.map { Int($0) }
        if edge == nil, let wall = a["wall"]?.stringValue {
            let want: (Double, Double) = ["north": (0, 1), "south": (0, -1), "east": (1, 0), "west": (-1, 0)][wall] ?? (0, -1)
            var best = -2.0
            for i in 0..<n {
                let p = h.points[i], q = h.points[(i + 1) % n]
                let l = max(1e-9, hypot(q.x - p.x, q.y - p.y))
                let dot = (q.y - p.y) / l * want.0 - (q.x - p.x) / l * want.1
                if dot > best + 1e-6 { best = dot; edge = i }
            }
        }
        guard let e = edge, e >= 0, e < n else { throw ToolError("Give edge (0..\(n - 1)) or wall (north/south/east/west).") }
        let p = h.points[e], q = h.points[(e + 1) % n]
        let l = hypot(q.x - p.x, q.y - p.y)
        var op = Factory.opening(kind: a["kind"]?.stringValue ?? "window", edge: e, offset: try optLen(a["offset"], "offset") ?? l / 2)
        if let w = try optLen(a["width"]) { op.width = w }
        if let hh = try optLen(a["height"]) { op.height = hh }
        if let s = try optLen(a["sill"]) { op.sill = s }
        if let c = a["color"]?.stringValue { op.color = c }
        if let recess = try optLen(a["recess"], "recess") { op.recess = max(0, min(h.wallThickness, recess)) }
        op.offset = max(op.width / 2 + 0.05, min(l - op.width / 2 - 0.05, op.offset))
        h.openings.append(op)
        project.objects[idx] = .house(h)
        return .object(["house": .string(h.id), "edge": .number(Double(e)), "wall_length": fmt(l),
                        "opening": .object(["id": .string(op.id), "kind": .string(op.kind), "offset_from_corner": fmt(op.offset), "width": fmt(op.width), "height": fmt(op.height)])])
    }

    mutating func placePlants(_ a: [String: JSONValue]) throws -> JSONValue {
        let q = (a["species"]?.stringValue ?? "").lowercased()
        guard let def = Catalog.shared.plant(a["species"]?.stringValue ?? "")
            ?? Catalog.shared.plants.first(where: { $0.common.lowercased() == q || $0.botanical.lowercased() == q })
            ?? Catalog.shared.plants.first(where: { !q.isEmpty && $0.common.lowercased().contains(q) }) else {
            throw ToolError("Unknown plant \"\(a["species"]?.stringValue ?? "")\". Use search_catalog with catalog \"plants\".")
        }
        var pts: [PathPoint] = []
        if case .array(let list)? = a["positions"] { pts += try list.map(pt) }
        if let row = a["row"]?.objectValue {
            let f = try pt(row["from"] ?? .null), t = try pt(row["to"] ?? .null)
            let count = max(1, Int((row["count"]?.doubleValue ?? 1).rounded()))
            for i in 0..<count {
                let k = count == 1 ? 0.5 : Double(i) / Double(count - 1)
                pts.append(PathPoint(x: f.x + (t.x - f.x) * k, y: f.y + (t.y - f.y) * k))
            }
        }
        guard !pts.isEmpty else { throw ToolError("Give positions [[x,y],...] or a row {from, to, count}.") }
        let isTree = def.category.contains("tree") || def.category == "conifer" || def.category == "palm"
        let objs: [DesignObject] = pts.map { p in
            var o = Factory.plant(def.id, x: p.x, y: p.y)
            if let s = a["scale"]?.doubleValue, s > 0 { o.scale = max(0.05, min(3, s)) }
            o.container = a["container"]?.stringValue ?? (isTree ? "24box" : "5gal")
            return .plant(o)
        }
        project.objects += objs
        return .object(["species": .string(def.id), "common": .string(def.common), "placed": .number(Double(objs.count)), "ids": .array(objs.map { .string($0.id) }),
                        "mature_spread": fmt(def.spread), "mature_height": fmt(def.height)])
    }

    mutating func placeItems(_ a: [String: JSONValue]) throws -> JSONValue {
        let q = (a["item"]?.stringValue ?? "").lowercased()
        guard let def = Catalog.shared.item(a["item"]?.stringValue ?? "")
            ?? Catalog.shared.items.first(where: { $0.name.lowercased() == q })
            ?? Catalog.shared.items.first(where: { !q.isEmpty && $0.name.lowercased().contains(q) }) else {
            throw ToolError("Unknown object \"\(a["item"]?.stringValue ?? "")\". Use search_catalog with catalog \"items\".")
        }
        guard case .array(let list)? = a["positions"], !list.isEmpty else {
            throw ToolError("positions is required: [[x, y, rotation_deg], ...]. Rotation 0 faces south (toward -y).")
        }
        let objs: [DesignObject] = try list.map { v in
            let p = try pt(v)
            var rot = 0.0
            if case .array(let arr) = v, arr.count > 2, case .number(let r) = arr[2] { rot = r }
            var o = Factory.item(def.id, x: p.x, y: p.y, rotation: rot * .pi / 180)
            if let colors = a["colors"]?.objectValue { o.colors = colors.compactMapValues { $0.stringValue } }
            if let s = a["scale"]?.doubleValue, s > 0 { o.scale = s }
            let tags = def.tags ?? []
            if tags.contains("wall-mount") { o.elevation = 1.8 } else if tags.contains("hanging") { o.elevation = 2.2 }
            return .item(o)
        }
        project.objects += objs
        return .object(["item": .string(def.id), "name": .string(def.name), "placed": .number(Double(objs.count)), "ids": .array(objs.map { .string($0.id) }),
                        "size_wdh": .array(def.size.map(fmt))])
    }

    mutating func updateObject(_ a: [String: JSONValue]) throws -> JSONValue {
        guard let id = a["id"]?.stringValue, let idx = project.index(of: id) else { throw ToolError("No object with id \(a["id"]?.stringValue ?? "")") }
        var obj = project.objects[idx]
        guard !project.isLocked(obj) else { throw ToolError("Unlock this object in Design Objects before editing it.") }
        if case .other(let type, _) = obj, type != "markup", type != "stringLights" {
            throw ToolError("Objects of type \(obj.type) can't be edited in Landscape Logics for Mac yet.")
        }
        var raw = toJSON(obj)
        if raw["water"] != nil, let depth = try optLen(a["water_depth"], "water_depth") {
            raw.set(["water", "depth"], .number(max(0.12, min(depth, 8))))
        }
        try applyCommon(&raw, a)
        // rotation_deg sets the facing of a plant, object, label or steps (0 = south); a shape turns by it, as in add_object.
        if let r = a["rotation_deg"]?.doubleValue, obj.points == nil, raw["rotation"] != nil { raw["rotation"] = .number(r * .pi / 180) }
        if let s = a["shape"], s != .null, raw["points"] != nil {
            raw["points"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(try shape(s, closedNeeded: obj.isClosed)))
        }
        if let pos = a["position"], pos != .null, raw["x"] != nil {
            let p = try pt(pos)
            raw["x"] = .number(p.x); raw["y"] = .number(p.y)
        }
        obj = try fromJSON(raw)
        if case .array(let mv)? = a["move"], mv.count >= 2 { obj = obj.translated(dx: try len(mv[0], "move x"), dy: try len(mv[1], "move y")) }
        if let r = a["rotate_deg"]?.doubleValue, r != 0, let c = obj.center { obj = obj.rotated(by: r * .pi / 180, about: c) }
        if let r = a["rotation_deg"]?.doubleValue, r != 0, obj.points != nil, let c = obj.center { obj = obj.rotated(by: r * .pi / 180, about: c) }
        project.objects[idx] = obj
        return .object(["updated": describe(obj)])
    }

    mutating func deleteObjects(_ a: [String: JSONValue]) throws -> JSONValue {
        guard case .array(let ids)? = a["ids"] else { throw ToolError("ids must be a list of object ids") }
        let set = Set(ids.compactMap(\.stringValue))
        let before = project.objects.count
        let removable = Set(project.objects.filter { set.contains($0.id) && !project.isLocked($0) }.map(\.id))
        project.objects.removeAll { removable.contains($0.id) }
        return .object(["deleted": .number(Double(before - project.objects.count))])
    }

    mutating func setTerrain(_ a: [String: JSONValue]) throws -> JSONValue {
        if a["slope"] == .null { project.terrain.slope.enabled = false }
        else if let s = a["slope"]?.objectValue {
            let drop = try len(s["drop"] ?? .null, "drop")
            let dir = s["downhill"]?.stringValue ?? "south"
            let angle: Double = ["south": 90, "north": 270, "west": 0, "east": 180][dir] ?? 90
            let span = dir == "north" || dir == "south" ? project.site.depth : project.site.width
            project.terrain.slope = TerrainSlope(enabled: true, angle: angle, points: [SlopePoint(d: -span / 2, h: -drop / 2), SlopePoint(d: span / 2, h: drop / 2)])
        }
        if a["clear_points"] == .bool(true) { project.objects.removeAll { $0.type == "terrainPoint" || $0.type == "terrainLine" } }
        if a["ground_material"] != nil, a["ground_material"] != .null { project.terrain.material.id = try matId(a["ground_material"], "ground_material") }
        var added = 0
        if case .array(let list)? = a["elevation_points"] {
            for e in list {
                guard case .array(let arr) = e, arr.count >= 3 else { throw ToolError("elevation_points entries are [x, y, elevation] or [x, y, elevation, blend_radius].") }
                let p = try pt(e)
                var tp = Factory.terrainPoint(x: p.x, y: p.y, elevation: try len(arr[2], "elevation"))
                if arr.count > 3 { tp.radius = try len(arr[3], "blend radius") }
                project.objects.append(.terrainPoint(tp))
                added += 1
            }
        }
        return .object(["slope": .bool(project.terrain.slope.enabled), "elevation_points_added": .number(Double(added)),
                        "terrain_range": .array([fmt(SiteModel(project).terrain.minMax().0), fmt(SiteModel(project).terrain.minMax().1)])])
    }

    mutating func setEnvironment(_ a: [String: JSONValue]) -> JSONValue {
        if let t = a["time"]?.doubleValue { project.env.time = max(0, min(24, t)) }
        if let s = a["season"]?.stringValue { project.env.season = s }
        if let s = a["sky"]?.stringValue { project.env.sky = s }
        if let s = a["surroundings"]?.stringValue { project.env.surroundings = s }
        if let l = a["lights"]?.stringValue { project.env.lightsAuto = l == "auto"; project.env.lightsOn = l == "on" }
        if case .bool(let f)? = a["fire"] { project.env.fireOn = f }
        if let f = a["fog"]?.doubleValue { project.env.fog = max(0, min(1, f)) }
        let e = project.env
        return .object(["time": .number(e.time), "season": .string(e.season), "sky": .string(e.sky), "surroundings": .string(e.surroundings),
                        "lights": .string(e.lightsAuto ? "auto" : e.lightsOn ? "on" : "off"), "fire": .bool(e.fireOn), "fog": .number(e.fog)])
    }

    func quantities() -> JSONValue {
        let site = SiteModel(project)
        let cats = SmartData.compute(project, site: site)
        let est = SmartData.estimate(project, site: site)
        return .object([
            "categories": .array(cats.map { c in
                .object([
                    "category": .string(c.label),
                    "rows": .array(c.rows.prefix(25).map { r in
                        var o: [String: JSONValue] = ["item": .string(r.label)]
                        for col in c.columns { if let v = r.values[col.key] { o[col.label] = .string(v.formatted(project.units)) } }
                        if let w = r.warning { o["warning"] = .string(w) }
                        return .object(o)
                    }),
                    "totals": .object(Dictionary(uniqueKeysWithValues: c.columns.compactMap { col in c.totals[col.key].map { (col.label, JSONValue.string($0.formatted(project.units))) } })),
                ])
            }),
            "estimate": .object([
                "lines": .array(est.map { .object(["item": .string($0.label), "qty": .number($0.qty), "unit": .string($0.unit), "unit_price": .number($0.unitPrice), "total": .number($0.total.rounded())]) }),
                "total_usd": .number(est.reduce(0) { $0 + $1.total }.rounded()),
            ]),
        ])
    }

}

// MARK: - JSON helpers

extension JSONValue {
    public var objectValue: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }

    public var prettyJSON: String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(decoding: e.encode(self), as: UTF8.self)) ?? "{}"
    }

    public var compactJSON: String {
        (try? String(decoding: JSONEncoder().encode(self), as: UTF8.self)) ?? "?"
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    /// Sets a nested value, creating objects along the path.
    mutating func set(_ path: [String], _ value: JSONValue) {
        guard let first = path.first else { return }
        if path.count == 1 { self[first] = value; return }
        var child = self[first]?.objectValue ?? [:]
        child.set(Array(path.dropFirst()), value)
        self[first] = .object(child)
    }

    /// Recursively merges objects; other values replace.
    mutating func deepMerge(_ src: [String: JSONValue]) {
        for (k, v) in src {
            if case .object(let so) = v, case .object(var to)? = self[k] {
                to.deepMerge(so)
                self[k] = .object(to)
            } else {
                self[k] = v
            }
        }
    }
}
