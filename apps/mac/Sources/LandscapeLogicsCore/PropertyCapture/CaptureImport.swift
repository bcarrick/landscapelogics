// Turns a Property Capture into a Landscape Logics design: the house from its outline and lidar heights,
// the lot lines, neighboring buildings, trees and shrubs from lidar, and a saved view matching each
// Street View photo. The app adds the aerial photo and terrain (GIS.load) and opens it in a window.
// Everything goes through AgentTools, the same code the assistants use, so units and validation match.

import Foundation

public enum CaptureImport {
    /// The design file written into a capture folder: a Landscape Logics for Mac design (.landscapelogics, JSON inside).
    public static let fileExtension = "landscapelogics"
    /// The ending designs had before December 2026. Never written now; still opened everywhere.
    public static let legacyFileExtension = "gwnative"

    /// Whether a file name is a design's: today's ending or the older ones, and the plain JSON variants.
    /// Capture folders end in .landscapelogics too, so callers walking a disk must also check it isn't a folder.
    public static func isDesignFileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return hasDesignExtension(lower) || lower.hasSuffix(".landscapelogics.json") || lower.hasSuffix(".groundwork.json")
    }

    /// Whether a file name has a design's own ending (.landscapelogics, or the older .gwnative).
    public static func hasDesignExtension(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix("." + fileExtension) || lower.hasSuffix("." + legacyFileExtension)
    }

    public static func fileName(_ address: String) -> String { PropertyCapture.folderName(address) + "." + fileExtension }

    /// Builds the design, adds the aerial photo and terrain, and writes it into the capture folder.
    public static func writeDesign(_ r: PropertyReport, to folder: URL) async throws -> String {
        let us = r.buildingRecord != nil || r.parcel != nil
        var p = try project(from: r, units: us ? .imperial : .metric)
        var o = GISOptions()
        o.buildings = false
        // USGS 1 m bare earth (lidar-derived) when it covers the site; the global tiles are ~5 m and
        // noisy enough to put cliffs in a front yard, so they are only the fallback.
        let dep = await terrain3DEP(lat: r.lat, lon: r.lon, site: p.site)
        o.terrain = dep == nil
        let gis = await GIS.load(p, GeoResult(lat: r.lat, lon: r.lon, label: r.resolvedAddress), options: o)
        GIS.apply(gis, to: &p)
        // Orthographic imagery remains available for tracing in plan.
        p.background?.show3d = false
        if let dep { p.terrain.gis = dep }
        settle(&p)
        let name = fileName(r.address)
        try p.encoded().write(to: folder.appendingPathComponent(name))
        return name
    }

    /// The site's bare earth from USGS 3DEP at about 1 m, lowest point 0, or nil outside its coverage.
    static func terrain3DEP(lat: Double, lon: Double, site: Site) async -> GridData? {
        let side = max(site.width, site.depth)
        let n = max(41, min(161, Int(side.rounded()) + 1))
        guard let g = await GIS.fetch3DEP(lat: lat, lon: lon, sizeM: side, n: n), let lo = g.min() else { return nil }
        return GridData(nx: n, ny: n, data: TerrainEdit.encodeF32(g.map { $0 - lo }))
    }

    /// Puts the design on its terrain: every house's floor sits a little above the highest ground along
    /// its walls (Landscape Logics measures a house's floor from the ground at its center, so on a slope the
    /// uphill side would otherwise be buried and the downhill side shows a walkout), and each photo's
    /// saved view stands at camera height above the ground instead of above zero.
    static func settle(_ p: inout Project) {
        let field = TerrainBuilder.compute(p)
        for (i, o) in p.objects.enumerated() {
            guard case .house(var h) = o, h.points.count > 2 else { continue }
            let center = PreparedShape(points: h.points).centroid
            let edge = PathMath.tessellate(h.points, closed: true)
            var high = -Double.infinity
            for (k, a) in edge.enumerated() {
                let b = edge[(k + 1) % edge.count]
                for t in stride(from: 0.0, to: 1.0, by: 0.25) {
                    high = max(high, field.baseAt(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
                }
            }
            guard high.isFinite else { continue }
            h.floorHeight = max(0.15, high + 0.3 - field.baseAt(center.x, center.y))
            p.objects[i] = .house(h)
        }
        guard case .array(let cams) = p.cameras else { return }
        p.cameras = .array(cams.map { c in
            guard case .object(var d) = c, case .array(let pos) = d["position"], pos.count == 3,
                  case .number(let x) = pos[0], case .number(let y) = pos[1], case .number(let z) = pos[2] else { return c }
            let g = field.baseAt(x, -z)
            func up(_ v: JSONValue?) -> JSONValue? {
                guard case .array(let a) = v, a.count == 3, case .number(let vy) = a[1] else { return v }
                return .array([a[0], .number(((vy + g) * 1000).rounded() / 1000), a[2]])
            }
            d["position"] = .array([.number(x), .number(((y + g) * 1000).rounded() / 1000), .number(z)])
            d["target"] = up(d["target"])
            return .object(d)
        })
    }

    /// Builds the design. The site is centered on the building, the report's origin.
    public static func project(from r: PropertyReport, units: Units = .imperial) throws -> Project {
        var p = Project.new(name: r.address)
        p.units = units
        p.env.time = 15.5
        p.env.sky = "scattered"
        p.env.groundVariation = true
        p.env.fog = 0.05
        if !r.neighbors.isEmpty { p.env.surroundings = "meadow" }
        // Site: the lot and the house with a margin, between 50 and 160 m square.
        var ext = 20.0
        for pt in (r.parcelOutline ?? []) + (r.footprint ?? []) { ext = max(ext, abs(pt[0]), abs(pt[1])) }
        let side = min(160, max(50, ext * 2 + 16))
        p.site.width = side; p.site.depth = side
        p.site.x = -side / 2; p.site.y = -side / 2

        func run(_ tool: String, _ args: [String: Any]) throws {
            let v = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: args))
            _ = try AgentTools.run(tool, args: v, project: &p)
        }
        func m(_ v: Double) -> String { String(format: "%.3fm", v) }
        func pts(_ list: [[Double]]) -> [[String]] { list.map { [m($0[0]), m($0[1])] } }
        func inside(_ x: Double, _ y: Double) -> Bool { abs(x) < side / 2 - 0.5 && abs(y) < side / 2 - 0.5 }

        try run("set_site", ["address": r.resolvedAddress, "project_name": r.address])

        if let fp = r.footprint, fp.count > 2 {
            let roof = roofGuess(r)
            var house: [String: Any] = ["type": "house", "name": "House (from the capture)", "shape": ["points": pts(fp)],
                                        "height": m(wallHeight(r)), "roof_style": roof.style, "elevation": m(0.3)]
            if let pitch = roof.pitch { house["roof_pitch"] = pitch }
            try run("add_object", house)
            if let index = p.objects.indices.last, case .house(var building) = p.objects[index] {
                detailFacade(&building, report: r)
                p.objects[index] = .house(building)
            }
        }
        for n in r.neighbors where n.outline.count > 2 && n.outline.allSatisfy({ inside($0[0], $0[1]) }) {
            try run("add_object", ["type": "house", "name": n.address ?? "Neighbor", "shape": ["points": pts(n.outline)],
                                   "height": m(n.heightM.map { $0 * 0.6 } ?? 5.5), "roof_style": "hip", "roof_pitch": "6/12"])
        }
        if let lot = r.parcelOutline, lot.count > 2 {
            // Keep the part of the lot inside the site; long, deep lots are clipped at the edge.
            let clipped = lot.map { [max(-side / 2 + 0.2, min(side / 2 - 0.2, $0[0])), max(-side / 2 + 0.2, min(side / 2 - 0.2, $0[1]))] }
            try run("add_object", ["type": "property_line", "name": "Lot lines (tax parcel)", "shape": ["points": pts(clipped)], "closed": true])
        }
        if let l = r.lidar {
            for tree in l.trees where inside(tree.x, tree.y) {
                let species = treeSpecies(tree)
                guard let def = Catalog.shared.plant(species) else { continue }
                var plant = Factory.plant(species, x: tree.x, y: tree.y)
                plant.scale = max(0.12, min(3, tree.heightM / def.height))
                plant.crownScale = max(0.3, min(3, tree.crownRadiusM * 2 / (def.spread * plant.scale)))
                plant.estimatedExisting = true
                // The capture's label (T1…), so a survey naming that tree's species is easy to match up.
                if let id = tree.id { plant.name = "\(id) (species to confirm)" }
                p.objects.append(.plant(plant))
            }
            for shrub in (l.shrubs ?? []) where inside(shrub.x, shrub.y) {
                let species = shrub.lengthM > 4 ? "dense-yew" : "korean-spice-viburnum"
                guard let def = Catalog.shared.plant(species) else { continue }
                var plant = Factory.plant(species, x: shrub.x, y: shrub.y)
                plant.scale = max(0.18, min(2, shrub.heightM / def.height))
                plant.crownScale = max(0.35, min(3, sqrt(shrub.areaM2 * 4 / .pi) / (def.spread * plant.scale)))
                plant.estimatedExisting = true
                if let id = shrub.id { plant.name = "\(id) (species to confirm)" }
                p.objects.append(.plant(plant))
            }
        }
        var views = cameras(r)
        if let overview = propertyView(r) {
            views.append(overview)
            p.initialCameraID = "property-approach"
        }
        p.cameras = .array(views)
        return p
    }

    /// Eave height above the floor: lidar, else the assessor's or OpenStreetMap's floor count.
    static func wallHeight(_ r: PropertyReport) -> Double {
        if let e = r.lidar?.building?.eaveM, e > 2 { return e - 0.3 }
        let stories = r.parcel?.stories ?? r.buildingTags["building:levels"].flatMap(Double.init) ?? 2
        return stories * 2.75
    }

    /// Roof style and pitch: lidar planes when measured (four or more sizable faces → hip, else gable),
    /// otherwise OpenStreetMap's roof:shape tag.
    static func roofGuess(_ r: PropertyReport) -> (style: String, pitch: String?) {
        if let planes = r.lidar?.building?.roofPlanes, !planes.isEmpty {
            let total = planes.reduce(0) { $0 + $1.areaM2 }
            let major = planes.filter { $0.areaM2 >= total * 0.12 && $0.facesDeg != nil }
            if major.isEmpty { return ("flat", nil) }
            let style = major.count >= 4 ? "hip" : major.count == 1 ? "shed" : "gable"
            let weighted = major.reduce(0) { $0 + ($1.pitch12 ?? tan($1.pitchDeg * .pi / 180) * 12) * $1.areaM2 } / major.reduce(0) { $0 + $1.areaM2 }
            return (style, "\(Int(weighted.rounded()))/12")
        }
        switch r.buildingTags["roof:shape"] {
        case "gabled", "saltbox", "gambrel": return ("gable", nil)
        case "flat": return ("flat", nil)
        case "skillion", "lean_to": return ("shed", nil)
        default: return ("hip", nil)
        }
    }

    /// Lidar can't tell species; pick a typical northeastern tree by size so the model looks right.
    static func treeSpecies(_ t: LidarTree) -> String {
        if t.heightM >= 18 { return t.crownRadiusM < 4 ? "eastern-white-pine" : "red-oak" }
        if t.heightM >= 9 { return "red-maple" }
        return "kwanzan-cherry"
    }

    private static func propertyView(_ report: PropertyReport) -> JSONValue? {
        guard let outline = report.footprint, let bounds = Rect2(outline.compactMap { $0.count >= 2 ? Vec2($0[0], $0[1]) : nil }) else { return nil }
        let length = max(bounds.width, bounds.height)
        guard length > 1 else { return nil }
        let street = report.street?.bearingDeg ?? 185
        let angle = (street - 25) * .pi / 180
        let distance = max(10, length * 1.72)
        let x = bounds.center.x + sin(angle) * distance
        let y = bounds.center.y + cos(angle) * distance
        let eye = [x, max(2.5, length * 0.20), -y]
        let target = [bounds.center.x, max(1.4, wallHeight(report) * 0.48), -bounds.center.y]
        return .object(["id": .string("property-approach"), "name": .string("Property Approach"),
                        "position": .array(eye.map(JSONValue.number)), "target": .array(target.map(JSONValue.number)),
                        "fov": .number(50)])
    }

    /// A saved view for each Street View photo, from its camera, heading, pitch and field of view.
    static func cameras(_ r: PropertyReport) -> [JSONValue] {
        let shots = r.images.filter { $0.source == "Google Street View" && $0.camera != nil && $0.headingDeg != nil && !$0.file.contains("/numbers/") }
        let chosen = (shots.filter { $0.file.contains("/closeups/") } + shots.filter { !$0.file.contains("/closeups/") }).prefix(24)
        return chosen.enumerated().map { i, im in
            let c = im.camera!, h = im.headingDeg! * .pi / 180, pitch = -(im.lookDownDeg ?? 0) * .pi / 180
            let eye = [c[0], c.count > 2 ? c[2] : 2.5, -c[1]]
            let dir = [sin(h) * cos(pitch), sin(pitch), -cos(h) * cos(pitch)]
            let target = (0..<3).map { eye[$0] + dir[$0] * 20 }
            let name = (im.file.split(separator: "/").last.map(String.init) ?? im.file).replacingOccurrences(of: ".jpg", with: "")
            func r3(_ v: [Double]) -> JSONValue { .array(v.map { .number(($0 * 1000).rounded() / 1000) }) }
            return .object(["id": .string("capture-\(i + 1)"), "name": .string("Photo: \(name)"), "position": r3(eye), "target": r3(target),
                            "fov": .number(im.fovDeg ?? 60)])
        }
    }
}
