// Property capture: what a capture collects about one address (metadata.json). context.md, the capture
// prompt and the images to attach come from the shared capture code every Landscape Logics app
// uses (packages/studio src/gis/captureReport.ts, run here from Resources/web-interop.js), so a Mac
// capture reads exactly like one from Studio. The network and MapKit work is in PropertyCaptureEngine.swift.

import Foundation

public enum PropertyCapture {}

public struct CaptureOptions: Sendable, Equatable {
    public enum Coverage: String, CaseIterable, Sendable, Identifiable {
        case quick = "Quick", standard = "Standard", detailed = "Detailed"
        public var id: String { rawValue }
    }

    /// Apple Maps 3D (Flyover) views orbiting the building.
    public var flyover = true
    /// Google Photorealistic 3D Tiles views framed on the lot, landscape first (needs the Google key
    /// with Map Tiles API enabled).
    public var google3d = false
    /// Apple Look Around street-level views.
    public var lookAround = true
    /// Top-down aerial imagery (Esri) and Apple satellite and map views.
    public var aerial = true
    /// OpenStreetMap footprint and tags, nearby features, terrain slope.
    public var siteInfo = true
    /// Google Street View Static API (needs the user's own API key).
    public var streetView = false
    public var coverage: Coverage = .standard
    /// Close-up Street View shots of the facade, entry, beds and side yards (needs the Google key).
    public var closeups = true
    /// Street View shots aimed at each tree on the lot that the street can see, for naming species
    /// (needs the Google key and lidar, which finds the trees).
    public var treePhotos = true
    /// USGS lidar: building and tree heights, roof planes, 1 m terrain (US only; sets up Python on first use).
    public var lidar = false
    /// A point on the building to capture, picked on the map; nil to find it from the address.
    public var targetLat: Double?
    public var targetLon: Double?
    public init() {}
}

/// Another building near the property, in the report's local meters.
public struct NearbyBuilding: Codable, Sendable, Equatable {
    public var address: String?
    public var center: [Double]
    public var outline: [[Double]]
    public var areaM2: Double?
    public var heightM: Double?
}

/// How the capture made sure it is looking at the right house.
public struct AddressCheck: Codable, Sendable, Equatable {
    public enum Verdict: String, Codable, Sendable { case confirmed, mismatch, unverified }
    public struct Sighting: Codable, Sendable, Equatable {
        public var file: String
        public var numbers: [String]
        /// The building the photo was aimed at, when it was a close-up.
        public var building: String?
    }
    public var typedNumber: String?
    /// Address on the building record chosen as the target.
    public var recordAddress: String?
    public var parcelAddress: String?
    /// House numbers read in street-level photos.
    public var sightings: [Sighting] = []
    /// Addresses of the buildings around the target, for orientation.
    public var neighborAddresses: [String] = []
    public var verdict: Verdict = .unverified
    public var summary: String = ""
}

public struct CapturedImage: Codable, Sendable, Identifiable, Equatable {
    public var id: String { file }
    /// Path relative to the capture folder.
    public var file: String
    public var source: String
    /// orbit, top-down, street, aerial, map or contact-sheet.
    public var kind: String
    public var description: String
    /// Compass direction the camera looks (0 = north, 90 = east).
    public var headingDeg: Double?
    /// How far below the horizon the camera looks (0 = level, 90 = straight down).
    public var lookDownDeg: Double?
    /// Distance from the camera to what it looks at.
    public var distanceM: Double?
    /// Camera position in meters [x east, y north, z up] from the building centroid at ground level.
    public var camera: [Double]?
    public var fovDeg: Double?
    /// A good image to start with or to upload when only a few are allowed.
    public var key = false
    /// Imagery date, when the provider gives one.
    public var date: String?
    /// Street View panorama id and position, for revisiting or camera matching.
    public var panoID: String?
    public var panoLatLon: [Double]?
    /// Focal length in pixels (square image), from the field of view.
    public var focalPx: Double?
    /// House numbers read in the photo.
    public var numbers: [String]?
    /// The tree (T1…) the photo is aimed at.
    public var plantID: String?
    /// Footprint edges (walls E0…) a ruler was drawn on in this photo.
    public var walls: [Int]?

    public init(file: String, source: String, kind: String, description: String, headingDeg: Double? = nil, lookDownDeg: Double? = nil,
                distanceM: Double? = nil, camera: [Double]? = nil, fovDeg: Double? = nil, key: Bool = false, date: String? = nil) {
        self.file = file; self.source = source; self.kind = kind; self.description = description
        self.headingDeg = headingDeg; self.lookDownDeg = lookDownDeg; self.distanceM = distanceM
        self.camera = camera; self.fovDeg = fovDeg; self.key = key; self.date = date
    }
}

public struct FootprintStats: Codable, Sendable, Equatable {
    public var areaM2: Double
    public var perimeterM: Double
    /// Sides of the smallest rectangle around the footprint.
    public var lengthM: Double
    public var widthM: Double
    /// Compass bearing of the long side, 0–180.
    public var longAxisBearingDeg: Double
    public var vertexCount: Int

    /// Stats for a footprint in local meters (x east, y north).
    public static func compute(_ pts: [Vec2]) -> FootprintStats? {
        guard pts.count >= 3 else { return nil }
        var perimeter = 0.0
        for i in pts.indices { let q = pts[(i + 1) % pts.count]; perimeter += hypot(q.x - pts[i].x, q.y - pts[i].y) }
        // The smallest-area bounding rectangle has a side along one of the polygon's edges.
        var best: (area: Double, a: Double, b: Double, dir: Vec2)?
        for i in pts.indices {
            let q = pts[(i + 1) % pts.count]
            let len = hypot(q.x - pts[i].x, q.y - pts[i].y)
            guard len > 1e-6 else { continue }
            let u = Vec2((q.x - pts[i].x) / len, (q.y - pts[i].y) / len), v = Vec2(-u.y, u.x)
            let us = pts.map { $0.x * u.x + $0.y * u.y }, vs = pts.map { $0.x * v.x + $0.y * v.y }
            let a = us.max()! - us.min()!, b = vs.max()! - vs.min()!
            if best == nil || a * b < best!.area - 1e-9 { best = (a * b, a, b, u) }
        }
        guard let r = best else { return nil }
        let longDir = r.a >= r.b ? r.dir : Vec2(-r.dir.y, r.dir.x)
        var bearing = PropertyCapture.bearing(Vec2(0, 0), longDir).truncatingRemainder(dividingBy: 180)
        if bearing < 0 { bearing += 180 }
        return FootprintStats(areaM2: Polygon.area(pts), perimeterM: perimeter, lengthM: max(r.a, r.b), widthM: min(r.a, r.b),
                              longAxisBearingDeg: bearing, vertexCount: pts.count)
    }
}

public struct SiteFeature: Codable, Sendable, Equatable {
    public var kind: String
    public var name: String?
    public var distanceM: Double
    /// Compass bearing from the building centroid.
    public var bearingDeg: Double
    public init(kind: String, name: String?, distanceM: Double, bearingDeg: Double) {
        self.kind = kind; self.name = name; self.distanceM = distanceM; self.bearingDeg = bearingDeg
    }
}

public struct SlopeInfo: Codable, Sendable, Equatable {
    /// Highest minus lowest point over the sampled area.
    public var rangeM: Double
    /// Average grade of the best-fit plane, in percent.
    public var gradePercent: Double
    /// Compass bearing the ground falls toward (nil when it is flat).
    public var downhillBearingDeg: Double?
    public var sampledSizeM: Double

    /// Fits a plane to an elevation grid (row 0 to the south, column 0 to the west).
    public static func fit(_ grid: [Float], nx: Int, ny: Int, sizeM: Double) -> SlopeInfo? {
        guard nx > 1, ny > 1, grid.count == nx * ny, let mn = grid.min(), let mx = grid.max() else { return nil }
        // Least squares z = a x + b y + c on a centered, symmetric grid: a and b separate.
        var sxz = 0.0, syz = 0.0, sxx = 0.0, syy = 0.0
        for j in 0..<ny {
            for i in 0..<nx {
                let x = -sizeM / 2 + sizeM * Double(i) / Double(nx - 1)
                let y = -sizeM / 2 + sizeM * Double(j) / Double(ny - 1)
                let z = Double(grid[j * nx + i])
                sxz += x * z; syz += y * z; sxx += x * x; syy += y * y
            }
        }
        let a = sxz / sxx, b = syz / syy
        let grade = hypot(a, b) * 100
        let downhill = grade < 0.5 ? nil : PropertyCapture.bearing(Vec2(0, 0), Vec2(-a, -b))
        return SlopeInfo(rangeM: Double(mx - mn), gradePercent: grade, downhillBearingDeg: downhill, sampledSizeM: sizeM)
    }
}

public struct PropertyReport: Codable, Sendable {
    /// The address as the user typed it.
    public var address: String
    /// The address as the geocoder matched it.
    public var resolvedAddress: String
    /// Where the camera aims: the building centroid when a footprint was found, else the geocoded point.
    public var lat: Double
    public var lon: Double
    public var geocodedLat: Double
    public var geocodedLon: Double
    public var createdAt: Date
    /// Main building outline in meters (x east, y north) from the building centroid, counter-clockwise.
    public var footprint: [[Double]]?
    public var buildingTags: [String: String] = [:]
    public var stats: FootprintStats?
    public var nearbyBuildings = 0
    /// Nearest named street, which the front of the house most likely faces.
    public var street: SiteFeature?
    public var features: [SiteFeature] = []
    public var slope: SlopeInfo?
    public var images: [CapturedImage] = []
    public var notes: [String] = []
    public var sources: [String] = []
    /// How the target building was chosen.
    public var targetMethod: String?
    public var buildingRecord: BuildingRecord?
    public var neighbors: [NearbyBuilding] = []
    public var parcel: ParcelRecord?
    /// Lot outline in local meters.
    public var parcelOutline: [[Double]]?
    public var addressCheck: AddressCheck?
    public var lidar: LidarSummary?
    /// The Landscape Logics design written into the capture folder.
    public var designFile: String?
    public var terrainSource: String?

    public init(address: String, resolvedAddress: String, lat: Double, lon: Double, createdAt: Date = Date()) {
        self.address = address; self.resolvedAddress = resolvedAddress
        self.lat = lat; self.lon = lon; geocodedLat = lat; geocodedLon = lon
        self.createdAt = createdAt
    }
}

// MARK: - Reading metadata.json

extension PropertyReport {
    /// Reads the metadata.json a capture wrote. The shared engine (TypeScript) leaves out empty lists,
    /// writes `null` for unknowns and puts milliseconds in its dates, so those are filled in and
    /// trimmed before decoding.
    public static func read(_ data: Data) -> PropertyReport? {
        guard var d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for (k, empty) in [("buildingTags", [String: String]() as Any), ("features", [Any]()), ("images", [Any]()), ("notes", [Any]()),
                           ("sources", [Any]()), ("neighbors", [Any]()), ("nearbyBuildings", 0)] where d[k] == nil || d[k] is NSNull {
            d[k] = empty
        }
        if let lat = d["lat"], d["geocodedLat"] == nil { d["geocodedLat"] = lat }
        if let lon = d["lon"], d["geocodedLon"] == nil { d["geocodedLon"] = lon }
        if let images = d["images"] as? [[String: Any]] {
            d["images"] = images.map { im -> [String: Any] in
                var im = im
                if im["key"] == nil || im["key"] is NSNull { im["key"] = false }
                return im
            }
        }
        if var check = d["addressCheck"] as? [String: Any] {
            for (k, empty) in [("sightings", [Any]() as Any), ("neighborAddresses", [Any]()), ("verdict", "unverified"), ("summary", "")]
                where check[k] == nil || check[k] is NSNull { check[k] = empty }
            d["addressCheck"] = check
        }
        // "2026-12-11T04:01:00.123Z" → "2026-12-11T04:01:00Z": ISO 8601 decoding takes whole seconds.
        if let date = d["createdAt"] as? String {
            d["createdAt"] = date.replacingOccurrences(of: #"\.\d+(?=Z|[+-]\d)"#, with: "", options: .regularExpression)
        }
        // Optional values the engine wrote as null decode as missing.
        func clean(_ v: Any) -> Any? {
            if v is NSNull { return nil }
            if let o = v as? [String: Any] { return o.compactMapValues(clean) }
            if let a = v as? [Any] { return a.map { clean($0) ?? NSNull() } }
            return v
        }
        guard let cleaned = clean(d), let json = try? JSONSerialization.data(withJSONObject: cleaned) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(PropertyReport.self, from: json)
    }
}

// MARK: - Helpers

extension PropertyCapture {
    /// Every capture folder ends with this, so a capture is recognizable as Landscape Logics': `<address>.landscapelogics`.
    public static let folderSuffix = ".landscapelogics"

    /// A Finder-safe folder name for an address.
    public static func folderName(_ address: String) -> String {
        var s = address.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "\\", with: "-")
        s = s.components(separatedBy: .newlines).joined(separator: " ")
        s = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while s.hasPrefix(".") { s.removeFirst() }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ,."))
        if s.count > 120 { s = String(s.prefix(120)).trimmingCharacters(in: CharacterSet(charactersIn: " ,.")) }
        return s.isEmpty ? "Property" : s
    }

    /// `base/name<suffix>`, or `base/name 2<suffix>`, `name 3<suffix>`… when it already exists.
    public static func uniqueFolder(in base: URL, name: String, suffix: String = "", exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var url = base.appendingPathComponent(name + suffix, isDirectory: true)
        var n = 2
        while exists(url) { url = base.appendingPathComponent("\(name) \(n)\(suffix)", isDirectory: true); n += 1 }
        return url
    }

    /// Compass bearing in degrees (0 = north, 90 = east) from a to b, in local meters.
    public static func bearing(_ a: Vec2, _ b: Vec2) -> Double {
        var d = atan2(b.x - a.x, b.y - a.y) * 180 / .pi
        if d < 0 { d += 360 }
        return d
    }

    public static func compass(_ deg: Double) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        let d = (deg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return names[Int((d + 22.5) / 45) % 8]
    }

    /// A point `meters` away from a latitude/longitude toward a compass bearing.
    public static func offset(lat: Double, lon: Double, bearing: Double, meters: Double) -> (lat: Double, lon: Double) {
        let r = 6_378_137.0, b = bearing * .pi / 180
        return (lat + meters * cos(b) / r * 180 / .pi, lon + meters * sin(b) / (r * cos(lat * .pi / 180)) * 180 / .pi)
    }

    /// Where a camera sits that looks at the origin from `distance` meters, `pitch` degrees off
    /// straight down (MapKit's convention) and facing `heading`.
    public static func orbitCamera(heading: Double, pitch: Double, distance: Double) -> [Double] {
        let h = heading * .pi / 180, p = pitch * .pi / 180
        let horiz = distance * sin(p)
        // "+ 0" turns -0.0 into 0.0 so the file reads cleanly.
        return [-sin(h) * horiz, -cos(h) * horiz, distance * cos(p)].map { ($0 * 10).rounded() / 10 + 0 }
    }

    public struct OrbitShot: Sendable, Equatable {
        public var heading: Double
        /// MapKit pitch: degrees off straight down.
        public var pitch: Double
        /// Multiple of the base orbit distance.
        public var distance: Double
    }

    /// The 3D views to take around the building for a coverage level.
    public static func orbitPlan(_ c: CaptureOptions.Coverage) -> [OrbitShot] {
        let rings: [(pitch: Double, count: Int, distance: Double)]
        switch c {
        case .quick: rings = [(45, 8, 1), (65, 8, 1)]
        case .standard: rings = [(35, 12, 1), (55, 12, 1), (70, 12, 0.85), (50, 4, 2.4)]
        case .detailed: rings = [(30, 24, 1), (45, 24, 1), (60, 24, 0.9), (72, 24, 0.8), (50, 8, 2.4)]
        }
        return rings.flatMap { ring in
            (0..<ring.count).map { OrbitShot(heading: Double($0) * 360 / Double(ring.count), pitch: ring.pitch, distance: ring.distance) }
        }
    }

    /// Points around the property to look at it from, for street-level sources: the property first.
    public static func ringPoints(_ c: CaptureOptions.Coverage) -> [(bearing: Double, meters: Double)] {
        let rings: [(meters: Double, count: Int)]
        switch c {
        case .quick: rings = [(25, 4)]
        case .standard: rings = [(20, 8), (40, 4)]
        case .detailed: rings = [(15, 8), (30, 8), (50, 8)]
        }
        return [(0, 0)] + rings.flatMap { r in (0..<r.count).map { (Double($0) * 360 / Double(r.count), r.meters) } }
    }

    /// How far the 3D orbit camera sits, from the building's longest side.
    public static func orbitDistance(buildingSize: Double?) -> Double {
        max(120, (buildingSize ?? 18) * 4.5)
    }
}

// MARK: - context.md (shared code)

extension PropertyReport {
    /// Where a point is relative to the house: front, back or side yard (as seen from the street),
    /// plus distance and direction from the house center. Labels the plant photos; context.md gets the
    /// same words from the shared code's yardDescription.
    public func yardDescription(_ x: Double, _ y: Double) -> String {
        let d = hypot(x, y)
        let dir = PropertyCapture.compass(PropertyCapture.bearing(Vec2(0, 0), Vec2(x, y)))
        let meters = String(format: "%.0f", d)
        guard let fp = footprint, fp.count > 2 else { return "\(meters) m \(dir) of the house" }
        let b = (street?.bearingDeg ?? 180) * .pi / 180
        let s = Vec2(sin(b), cos(b)), t = Vec2(s.y, -s.x)
        let ps = fp.map { $0[0] * s.x + $0[1] * s.y }, pt = fp.map { $0[0] * t.x + $0[1] * t.y }
        let along = x * s.x + y * s.y, across = x * t.x + y * t.y
        let zone: String
        if along > ps.max()! + 0.5 { zone = "front yard" }
        else if along < ps.min()! - 0.5 { zone = "back yard" }
        else if across > pt.max()! { zone = "left side yard" }   // +t is the viewer's left, facing the house
        else if across < pt.min()! { zone = "right side yard" }
        else { zone = "against the house" }
        return "\(zone), \(meters) m \(dir) of the house center"
    }

    /// This report as metadata.json holds it, as plain JSON values for the shared code.
    func sharedJSON() -> Any {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(self), let object = try? JSONSerialization.jsonObject(with: data) else { return [String: Any]() }
        return object
    }

    /// Calls the shared capture code (packages/studio src/gis/captureReport.ts, in Resources/web-interop.js).
    func shared(_ name: String) -> Result<Any?, Error> {
        Result { try WebInterop.shared.invoke(name, [sharedJSON()]) }
    }

    /// The Markdown file a person hands to an assistant along with the images: only what helps build the
    /// model, landscape first. Everything else the capture found stays in `metadata.json`.
    public func contextMarkdown() -> String {
        switch shared("captureContextMarkdown") {
        case .success(let text as String): return text
        case .success: return Self.sharedFailure("no text came back")
        case .failure(let error): return Self.sharedFailure(error.localizedDescription)
        }
    }

    /// The capture prompt as a plain text file next to context.md.
    public static let promptFile = "prompt.txt"

    /// Build this property in the open Landscape Logics design through Landscape Logics' MCP tools,
    /// the landscape first, then the yard, then the house.
    public func capturePrompt() -> String { (try? shared("capturePrompt").get()) as? String ?? "" }

    /// The images to attach, most useful first and at most 19 (a chat typically takes 20 files in a message,
    /// counting context.md).
    public func startImages() -> [CapturedImage] {
        let picked = ((try? shared("captureStartImages").get()) as? [[String: Any]]) ?? []
        return picked.compactMap { p in images.first { $0.file == p["file"] as? String } }
    }

    /// What context.md says when the shared code couldn't run, so the capture's other files still get used.
    static func sharedFailure(_ why: String) -> String {
        "# Property context\n\nLandscape Logics couldn't write this file (\(why)). Everything the capture found is in `metadata.json`, and the images are in this folder.\n"
    }
}
