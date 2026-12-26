// "Export for Blender", as the web app builds it (src/presentation/blenderExport.ts there): a ZIP with the design as
// GLB (objects named and tagged with gw_category so build_blend.py sorts them into collections), the aerial photo,
// scene.json (cameras, sun, lights, aerial placement) and the web app's build_blend.py with its launchers
// (Resources/blender, copied from the web app by its export script, which checks they stay the same).
//
// Coordinates: Blender is Z-up with the plan's axes. This app's GLB is centered on the site and on the ground height
// there, so plan (x, y, height) lands at Blender (x - cx, y - cy, height - ground), and scene.json uses the same.

import Foundation
import simd

public enum BlenderPackage {
    public static let collections = ["House", "Hardscape", "Structures", "Plants", "Furniture", "Lighting", "Terrain", "Other"]

    /// Plan-only object types with no place in a 3D scene.
    static let skipTypes: Set<String> = ["label", "markup", "measure", "guide", "section", "terrainLine", "terrainPoint"]

    /// The web app's file-name rule (safeName).
    public static func safeName(_ s: String) -> String {
        let kept = String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == " " || $0 == "_" })
        let out = kept.trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: "-")
        return out.isEmpty ? "project" : out
    }

    /// The Blender collection an object goes in, or nil for plan-only objects.
    public static func collection(for o: DesignObject) -> String? {
        if skipTypes.contains(o.type) { return nil }
        switch o {
        case .house: return "House"
        case .hardscape, .wall, .stairs: return "Hardscape"
        case .deck, .pergola, .kitchen, .planter, .custom: return "Structures"
        case .plant: return "Plants"
        case .other("stringLights", _): return "Lighting"
        case .item(let i): return Catalog.shared.item(i.item)?.category == "lighting" ? "Lighting" : "Furniture"
        default: return "Other"
        }
    }

    public static func label(for o: DesignObject) -> String {
        if let n = o.name, !n.isEmpty { return n }
        switch o {
        case .plant(let p): return Catalog.shared.plant(p.species)?.common ?? "Plant"
        case .item(let i): return Catalog.shared.item(i.item)?.name ?? "Object"
        default: return o.typeLabel
        }
    }

    /// The glTF extras the web app writes on an object's node.
    public static func extras(for o: DesignObject, category: String) -> [String: String] {
        var x = ["gw_category": category, "gw_type": o.type, "gw_id": o.id]
        if case .plant(let p) = o {
            x["gw_species"] = p.species
            if let b = Catalog.shared.plant(p.species)?.botanical, !b.isEmpty { x["gw_botanical"] = b }
        }
        if case .item(let i) = o { x["gw_item"] = i.item }
        return x
    }

    static func r4(_ v: Double) -> Double { (v * 1e4).rounded() / 1e4 }

    static func numbers(_ v: JSONValue?) -> [Double]? {
        guard case .array(let a)? = v else { return nil }
        return a.compactMap(\.doubleValue)
    }

    /// Light fixtures from items, as the web app's 3D view places them (SceneSync there), in 3D world coordinates
    /// (x, height, -north): each item's catalog light at its offset, turned and scaled with the item, with the
    /// item's own on / color / intensity / tilt.
    public static func fixtureLights(_ project: Project) -> [(name: String, kind: String, pos: SIMD3<Double>, target: SIMD3<Double>?,
                                                             color: String, intensity: Double, distance: Double, angle: Double, penumbra: Double)] {
        let site = SiteModel(project)
        var out: [(String, String, SIMD3<Double>, SIMD3<Double>?, String, Double, Double, Double, Double)] = []
        for object in project.objects where !object.isHidden {
            guard case .item(let o) = object else { continue }
            guard let def = Catalog.shared.item(o.item), let L = def.light, o.light?.on != false else { continue }
            let kind = L["kind"]?.stringValue ?? "point"
            if kind == "glow" { continue }
            let z = o.autoElevate ? site.surfaceAt(o.x, o.y, excluding: o.id, counters: def.small == true || def.category == "kitchen") + o.elevation : o.elevation
            let c = cos(o.rotation), s = sin(o.rotation)
            // Rotation about the vertical axis, as three.js applies rotation.y.
            func turn(_ v: SIMD3<Double>) -> SIMD3<Double> { SIMD3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z) }
            let offset = numbers(L["pos"]) ?? [0, 0, 0]
            let local = SIMD3(offset.count > 0 ? offset[0] : 0, offset.count > 1 ? offset[1] : 0, offset.count > 2 ? offset[2] : 0)
            let pos = SIMD3(o.x, z, -o.y) + turn(local * o.scale)
            var target: SIMD3<Double>?
            if kind == "spot" {
                let d0 = numbers(L["dir"]) ?? [0, -1, 0]
                var d = simd_normalize(SIMD3(d0.count > 0 ? d0[0] : 0, d0.count > 1 ? d0[1] : -1, d0.count > 2 ? d0[2] : 0))
                if let tilt = o.light?.tilt, d.y > 0 {
                    let tr = tilt * .pi / 180
                    d = SIMD3(0, cos(tr), sin(tr))
                }
                target = pos + simd_normalize(turn(d)) * 3
            }
            out.append((label(for: .item(o)), kind == "spot" ? "spot" : "point", pos, target, o.light?.color ?? L["color"]?.stringValue ?? "#ffffff",
                        (o.light?.intensity ?? 1) * (L["intensity"]?.doubleValue ?? 1), L["distance"]?.doubleValue ?? 0,
                        L["angle"]?.doubleValue ?? 0.7, L["penumbra"]?.doubleValue ?? 0.6))
        }
        return out.map { (name: $0.0, kind: $0.1, pos: $0.2, target: $0.3, color: $0.4, intensity: $0.5, distance: $0.6, angle: $0.7, penumbra: $0.8) }
    }

    static func rgb(_ hex: String) -> [Double] {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        let v = UInt32(h.prefix(6), radix: 16) ?? 0xFFFFFF
        return [Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255].map(r4)
    }

    /// The aerial photo's bytes and file extension, from its data URL.
    public static func aerialImage(_ bg: BackgroundImage) -> (data: Data, ext: String, width: Int, height: Int)? {
        guard let comma = bg.image.firstIndex(of: ","), bg.image.hasPrefix("data:image/"),
              let data = Data(base64Encoded: String(bg.image[bg.image.index(after: comma)...])) else { return nil }
        let ext = bg.image.hasPrefix("data:image/png") ? "png" : "jpg"
        guard let (w, h) = imageSize(data) else { return nil }
        return (data, ext, w, h)
    }

    static func imageSize(_ data: Data) -> (Int, Int)? {
        let b = [UInt8](data)
        if b.count > 24, b[0] == 0x89, b[1] == 0x50 {      // PNG: IHDR width and height
            let w = Int(b[16]) << 24 | Int(b[17]) << 16 | Int(b[18]) << 8 | Int(b[19])
            let h = Int(b[20]) << 24 | Int(b[21]) << 16 | Int(b[22]) << 8 | Int(b[23])
            return (w, h)
        }
        var i = 2                                          // JPEG: the first start-of-frame marker
        while i + 9 < b.count {
            guard b[i] == 0xFF else { i += 1; continue }
            let m = b[i + 1]
            if (0xC0...0xCF).contains(m), m != 0xC4, m != 0xC8, m != 0xCC {
                return (Int(b[i + 7]) << 8 | Int(b[i + 8]), Int(b[i + 5]) << 8 | Int(b[i + 6]))
            }
            i += 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
        }
        return nil
    }

    public struct Sun {
        /// Direction toward the sun in 3D world coordinates (x, up, -north).
        public var direction: SIMD3<Double>
        public var elevationDeg: Double
        public var azimuthDeg: Double
        public var night: Double
        public init(direction: SIMD3<Double>, elevationDeg: Double, azimuthDeg: Double, night: Double) {
            self.direction = direction
            self.elevationDeg = elevationDeg
            self.azimuthDeg = azimuthDeg
            self.night = night
        }
    }

    /// The package's files: `glb` is the tagged design; `ground` the height the GLB was lowered by.
    public static func files(_ project: Project, glb: Data, ground: Double, sun: Sun, collections counts: [String: Int],
                             exported: Date = Date()) throws -> (name: String, entries: [ZipWriter.Entry]) {
        let name = safeName(project.name)
        let s = project.site
        let cx = s.x + s.width / 2, cy = s.y + s.depth / 2
        func toBlender(_ v: SIMD3<Double>) -> [Double] { [r4(v.x - cx), r4(-v.z - cy), r4(v.y - ground)] }
        func vec(_ a: [Double]) -> SIMD3<Double> { SIMD3(a.count > 0 ? a[0] : 0, a.count > 1 ? a[1] : 0, a.count > 2 ? a[2] : 0) }

        var cameras: [[String: Any]] = project.savedCameras.map { c in
            ["name": c.name, "position": toBlender(vec(c.position)), "target": toBlender(vec(c.target)), "fov": c.fov,
             "time": c.time.map { $0 as Any } ?? NSNull(), "date": c.sunDate.map { $0 as Any } ?? NSNull(), "auto": c.id == "property-approach"]
        }
        if cameras.isEmpty {
            // An overview from the south-west, as the Mac's default 3D view frames the site.
            let d = max(s.width, s.depth)
            let ground0 = SiteModel(project).terrain.heightAt(cx, cy)
            let target = SIMD3(cx, ground0, -cy), eye = target + SIMD3(-0.55 * d, 0.62 * d, 0.85 * d)
            cameras = [["name": "Overview", "position": toBlender(eye), "target": toBlender(target), "fov": 50, "time": NSNull(), "date": NSNull(), "auto": true]]
        }
        let lights: [[String: Any]] = fixtureLights(project).map { L in
            ["name": L.name, "kind": L.kind, "position": toBlender(L.pos), "target": L.target.map { toBlender($0) as Any } ?? NSNull(),
             "color": rgb(L.color), "intensity": r4(L.intensity), "distance": r4(L.distance), "angle": r4(L.angle), "penumbra": r4(L.penumbra)]
        }

        var entries: [ZipWriter.Entry] = []
        var aerial: Any = NSNull()
        if let bg = project.background, let img = aerialImage(bg) {
            let file = "aerial.\(img.ext)"
            entries.append(.init(path: "\(name)-blender/\(file)", data: img.data))
            aerial = ["file": file, "top_left": [r4(bg.x - cx), r4(bg.y - cy)], "width_m": r4(Double(img.width) * bg.scale),
                      "height_m": r4(Double(img.height) * bg.scale), "rotation_deg": bg.rotation, "opacity": max(0.2, bg.opacity),
                      "drape": bg.show3d && bg.visible, "source": bg.source.map { $0 as Any } ?? NSNull()] as [String: Any]
        }

        let env = project.env
        let sunDir = [sun.direction.x, -sun.direction.z, sun.direction.y].map(r4)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let scene: [String: Any] = [
            "format": "landscapelogics-blender", "version": 1, "project": project.name, "blend_name": name,
            "exported": iso.string(from: exported), "units": project.units.rawValue,
            "origin_note": "Blender origin = site center. Blender x = plan x - site_center[0] (east), y = plan y - site_center[1] (north), z = height (m) above the ground at the site center.",
            "site_center": [r4(cx), r4(cy)],
            "site": ["width": s.width, "depth": s.depth, "north_deg": s.north, "lat": s.lat.map { $0 as Any } ?? NSNull(), "lon": s.lon.map { $0 as Any } ?? NSNull(),
                     "address": s.address.isEmpty ? project.info.address : s.address] as [String: Any],
            "sun": ["direction": sunDir, "elevation_deg": r4(sun.elevationDeg), "azimuth_deg": r4(sun.azimuthDeg), "time": env.time, "date": env.date,
                    "real_sun": env.realSun, "sky": env.sky, "night": r4(sun.night)] as [String: Any],
            "cameras": cameras, "lights": lights, "lights_on": sun.night > 0.3 || env.lightsOn, "aerial": aerial, "collections": counts,
        ]
        let json = try JSONSerialization.data(withJSONObject: scene, options: [.prettyPrinted, .sortedKeys])

        func resource(_ file: String) throws -> String {
            let parts = file.split(separator: ".", maxSplits: 1).map(String.init)
            guard let url = Bundle.module.url(forResource: "Resources/blender/\(parts[0])", withExtension: parts.count > 1 ? parts[1] : nil) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: file])
            }
            return try String(contentsOf: url, encoding: .utf8)
        }
        let dir = "\(name)-blender/"
        entries += [
            .init(path: dir + "design.glb", data: glb),
            .init(path: dir + "scene.json", data: json),
            .init(path: dir + "build_blend.py", data: Data(try resource("build_blend.py").utf8)),
            .init(path: dir + "README.txt", data: Data(try resource("README.txt").replacingOccurrences(of: "{{NAME}}", with: name).utf8)),
            .init(path: dir + "Build-Blend-File.command", data: Data(try resource("Build-Blend-File.command").utf8), executable: true),
            .init(path: dir + "Build-Blend-File.bat", data: Data(try resource("Build-Blend-File.bat").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n").utf8)),
        ]
        return (name, entries)
    }
}
