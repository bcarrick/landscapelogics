// GIS: geocoding (OpenStreetMap Nominatim), aerial imagery tiles (Esri World Imagery or USGS),
// elevation (open Terrarium terrain tiles) and building footprints (OpenStreetMap Overpass).
// Ported from the web app's src/gis/gis.ts. Every request is made by the user's own action.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct GeoResult: Sendable, Identifiable, Hashable {
    public var id: String { "\(lat),\(lon)" }
    public var lat: Double
    public var lon: Double
    public var label: String
}

public struct GISOptions: Sendable {
    public var imagery = true
    /// esri or usgs
    public var source = "esri"
    public var terrain = true
    public var buildings = true
    public init() {}
}

public struct GISResult: Sendable {
    public var site: Site
    public var background: BackgroundImage?
    public var gis: GridData?
    public var houses: [HouseObj]
    public var notes: [String]
}

public enum GIS {
    static let earthR = 6_378_137.0
    /// A generic client name (no personal details), as Nominatim's usage policy asks for one.
    static let userAgent = "LandscapeLogicsNative/0.1 (landscape design app)"

    public struct Source: Sendable { public var id, label, url: String; public var maxZoom: Int }
    public static let sources = [
        Source(id: "esri", label: "Esri World Imagery (high resolution, see Esri terms)", url: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}", maxZoom: 19),
        Source(id: "usgs", label: "USGS National Map imagery (public domain, US only)", url: "https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}", maxZoom: 16),
    ]

    static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    public static func geocode(_ query: String) async throws -> [GeoResult] {
        var c = URLComponents(string: "https://nominatim.openstreetmap.org/search")!
        c.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "limit", value: "5"), URLQueryItem(name: "q", value: query)]
        let (data, resp) = try await URLSession.shared.data(for: request(c.url!))
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw ToolError("Address lookup failed (\(h.statusCode)).") }
        struct Row: Decodable { var lat: String; var lon: String; var display_name: String }
        return try JSONDecoder().decode([Row].self, from: data).compactMap { r in
            guard let lat = Double(r.lat), let lon = Double(r.lon) else { return nil }
            return GeoResult(lat: lat, lon: lon, label: r.display_name)
        }
    }

    static func lonLatToPixel(_ lon: Double, _ lat: Double, _ z: Int) -> (x: Double, y: Double) {
        let n = 256 * pow(2, Double(z))
        let s = sin(lat * .pi / 180)
        return ((lon + 180) / 360 * n, (0.5 - log((1 + s) / (1 - s)) / (4 * .pi)) * n)
    }

    public static func metersPerPixel(_ lat: Double, _ z: Int) -> Double {
        2 * .pi * earthR * cos(lat * .pi / 180) / (256 * pow(2, Double(z)))
    }

    /// Local plan meters (x east, y north) relative to an origin.
    public static func toLocal(_ lat0: Double, _ lon0: Double, _ lat: Double, _ lon: Double) -> Vec2 {
        Vec2((lon - lon0) * .pi / 180 * earthR * cos(lat0 * .pi / 180), (lat - lat0) * .pi / 180 * earthR)
    }

    static func image(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func fetchImage(_ url: URL) async -> CGImage? {
        guard let (data, resp) = try? await URLSession.shared.data(for: request(url)), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return image(data)
    }

    /// Aerial imagery covering `sizeM` meters square around a point, as JPEG, with meters per pixel.
    public static func fetchAerial(lat: Double, lon: Double, sizeM: Double, source: String) async -> (jpeg: Data, mpp: Double, px: Int)? {
        let src = sources.first { $0.id == source } ?? sources[0]
        var z = src.maxZoom
        while z > 12, sizeM / metersPerPixel(lat, z) > 2048 { z -= 1 }
        let mpp = metersPerPixel(lat, z)
        let half = sizeM / 2 / mpp
        let c = lonLatToPixel(lon, lat, z)
        let x0 = c.x - half, y0 = c.y - half
        let px = Int(ceil(half * 2))
        guard px > 0, let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0.48, green: 0.54, blue: 0.42, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: px, height: px))
        let tx0 = Int(floor(x0 / 256)), ty0 = Int(floor(y0 / 256))
        let tx1 = Int(floor((x0 + Double(px)) / 256)), ty1 = Int(floor((y0 + Double(px)) / 256))
        var tiles: [(Int, Int, CGImage)] = []
        await withTaskGroup(of: (Int, Int, CGImage?).self) { group in
            for ty in ty0...ty1 {
                for tx in tx0...tx1 {
                    let s = src.url.replacingOccurrences(of: "{z}", with: "\(z)").replacingOccurrences(of: "{x}", with: "\(tx)").replacingOccurrences(of: "{y}", with: "\(ty)")
                    guard let url = URL(string: s) else { continue }
                    group.addTask { (tx, ty, await fetchImage(url)) }
                }
            }
            for await (tx, ty, img) in group { if let img { tiles.append((tx, ty, img)) } }
        }
        guard !tiles.isEmpty else { return nil }
        for (tx, ty, img) in tiles {
            // CoreGraphics is y-up: tile row ty starts at pixel y = ty*256 - y0 from the top.
            let left = Double(tx * 256) - x0, top = Double(ty * 256) - y0
            ctx.draw(img, in: CGRect(x: left, y: Double(px) - top - 256, width: 256, height: 256))
        }
        guard let out = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (data as Data, mpp, px)
    }

    /// Elevation grid over the site (meters relative to its lowest point) from Terrarium tiles.
    public static func fetchElevation(lat: Double, lon: Double, widthM: Double, depthM: Double, nx: Int = 41, ny: Int = 41) async -> (nx: Int, ny: Int, data: [Float], range: Double)? {
        let z = 15
        var cache: [String: [UInt8]?] = [:]
        func tile(_ tx: Int, _ ty: Int) async -> [UInt8]? {
            let k = "\(tx)/\(ty)"
            if let c = cache[k] { return c }
            var px: [UInt8]?
            if let img = await fetchImage(URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(z)/\(tx)/\(ty).png")!) {
                var buf = [UInt8](repeating: 0, count: 256 * 256 * 4)
                if let ctx = CGContext(data: &buf, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 256, height: 256))
                    px = buf
                }
            }
            cache[k] = px
            return px
        }
        let mLat = .pi / 180 * earthR, mLon = mLat * cos(lat * .pi / 180)
        var data = [Float](repeating: 0, count: nx * ny)
        var any = false
        for j in 0..<ny {
            for i in 0..<nx {
                let x = -widthM / 2 + widthM * Double(i) / Double(nx - 1)
                let y = -depthM / 2 + depthM * Double(j) / Double(ny - 1)
                let p = lonLatToPixel(lon + x / mLon, lat + y / mLat, z)
                // Bilinear sample of the four nearest tile pixels (smoother than the nearest pixel).
                func height(_ gx: Int, _ gy: Int) async -> Double? {
                    let tx = Int(floor(Double(gx) / 256)), ty = Int(floor(Double(gy) / 256))
                    guard let t = await tile(tx, ty) else { return nil }
                    let px = gx - tx * 256, py = gy - ty * 256
                    let k = ((255 - py) * 256 + px) * 4
                    return Double(t[k]) * 256 + Double(t[k + 1]) + Double(t[k + 2]) / 256 - 32768
                }
                let fx = p.x - 0.5, fy = p.y - 0.5
                let x0 = Int(floor(fx)), y0 = Int(floor(fy))
                let ax = fx - Double(x0), ay = fy - Double(y0)
                guard let h00 = await height(x0, y0), let h10 = await height(x0 + 1, y0),
                      let h01 = await height(x0, y0 + 1), let h11 = await height(x0 + 1, y0 + 1) else { continue }
                any = true
                data[j * nx + i] = Float(h00 * (1 - ax) * (1 - ay) + h10 * ax * (1 - ay) + h01 * (1 - ax) * ay + h11 * ax * ay)
            }
        }
        guard any, let mn = data.min(), let mx = data.max() else { return nil }
        return (nx, ny, data.map { $0 - mn }, Double(mx - mn))
    }

    /// Building footprints near a point, in local meters.
    public static func fetchBuildings(lat: Double, lon: Double, radiusM: Double) async throws -> [[Vec2]] {
        let q = "[out:json][timeout:20];way[\"building\"](around:\(Int(radiusM.rounded())),\(lat),\(lon));out geom;"
        let data = try await overpass(q)
        struct Out: Decodable { struct El: Decodable { struct G: Decodable { var lat: Double; var lon: Double }; var geometry: [G]? }; var elements: [El] }
        return try JSONDecoder().decode(Out.self, from: data).elements.compactMap { el in
            guard let g = el.geometry, g.count >= 4 else { return nil }
            return g.dropLast().map { toLocal(lat, lon, $0.lat, $0.lon) }
        }
    }

    /// Runs an Overpass query on the main server, then public mirrors, then all of them again after a
    /// pause: the servers are often briefly overloaded, and a broken mirror can answer 200 with an HTML error.
    /// Public Overpass servers, fastest first as of December 2026. Their speed and health change
    /// (a mirror can answer instantly with an error page while its database is down), so they race.
    static let overpassEndpoints = ["https://overpass.openstreetmap.fr/api/interpreter", "https://overpass-api.de/api/interpreter",
                                    "https://overpass.private.coffee/api/interpreter", "https://overpass.kumi.systems/api/interpreter",
                                    "https://maps.mail.ru/osm/tools/overpass/api/interpreter"]

    /// Runs an Overpass query. The next server starts when the last one fails or hasn't answered
    /// within 3 s; the first good answer wins and the rest are cancelled.
    static func overpass(_ q: String) async throws -> Data {
        enum Event: Sendable { case answer(Result<Data, Error>), waited(Int) }
        let endpoints = overpassEndpoints
        let result: Result<Data, Error> = await withTaskGroup(of: Event.self) { group in
            var next = 0, running = 0
            var lastError: Error = ToolError("OpenStreetMap lookup failed.")
            func launch(_ group: inout TaskGroup<Event>) {
                let endpoint = endpoints[next], index = next
                next += 1; running += 1
                group.addTask { .answer(await overpassOnce(q, endpoint: endpoint)) }
                group.addTask {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    return .waited(index)
                }
            }
            launch(&group)
            while let event = await group.next() {
                switch event {
                case .answer(.success(let d)):
                    group.cancelAll()
                    return .success(d)
                case .answer(.failure(let e)):
                    running -= 1
                    if !(e is CancellationError) { lastError = e }
                    if next < endpoints.count { launch(&group) } else if running == 0 { group.cancelAll(); return .failure(lastError) }
                case .waited(let index):
                    // Only the newest server's timer starts another, so failures and timers don't double up.
                    if index == next - 1, next < endpoints.count, !Task.isCancelled { launch(&group) }
                }
            }
            return .failure(lastError)
        }
        try Task.checkCancellation()
        return try result.get()
    }

    static func overpassOnce(_ q: String, endpoint: String) async -> Result<Data, Error> {
        var r = request(URL(string: endpoint)!)
        r.httpMethod = "POST"
        r.timeoutInterval = 30
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = ("data=" + (q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")).data(using: .utf8)
        do {
            let (d, resp) = try await URLSession.shared.data(for: r)
            if let h = resp as? HTTPURLResponse, h.statusCode != 200 { return .failure(ToolError("OpenStreetMap lookup failed (\(h.statusCode)).")) }
            // JSON output, and no runtime error remark (a timed-out query returns partial data with one).
            guard d.first(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09) }) == UInt8(ascii: "{") else {
                return .failure(ToolError("OpenStreetMap server is unavailable."))
            }
            if let tail = String(data: d.suffix(600), encoding: .utf8), tail.contains("\"remark\""), tail.contains("error") {
                return .failure(ToolError("OpenStreetMap server is busy."))
            }
            return .success(d)
        } catch { return .failure(error) }
    }

    /// Loads aerial imagery, terrain and buildings for a location onto the project's site.
    public static func load(_ p: Project, _ geo: GeoResult, options o: GISOptions, progress: @Sendable (String) -> Void = { _ in }) async -> GISResult {
        let cx = p.site.x + p.site.width / 2, cy = p.site.y + p.site.depth / 2
        let span = max(p.site.width, p.site.depth) * 1.6
        var site = p.site
        site.lat = geo.lat; site.lon = geo.lon; site.address = geo.label
        var result = GISResult(site: site, background: nil, gis: nil, houses: [], notes: [])
        if o.imagery {
            progress("Downloading aerial imagery…")
            if let a = await fetchAerial(lat: geo.lat, lon: geo.lon, sizeM: span, source: o.source) {
                let size = Double(a.px) * a.mpp
                result.background = BackgroundImage(image: "data:image/jpeg;base64," + a.jpeg.base64EncodedString(), x: cx - size / 2, y: cy + size / 2,
                                                    scale: a.mpp, rotation: 0, opacity: 1, visible: true, show3d: true, locked: true, source: "GIS " + o.source)
            } else { result.notes.append("Aerial imagery wasn't available.") }
        }
        if o.terrain {
            progress("Downloading terrain elevation…")
            if let e = await fetchElevation(lat: geo.lat, lon: geo.lon, widthM: p.site.width, depthM: p.site.depth) {
                result.gis = GridData(nx: e.nx, ny: e.ny, data: TerrainEdit.encodeF32(e.data))
                result.notes.append(String(format: "Terrain varies %.1f m across the lot.", e.range))
            } else { result.notes.append("Terrain elevation wasn't available.") }
        }
        if o.buildings {
            progress("Looking up building footprints…")
            do {
                for ring in try await fetchBuildings(lat: geo.lat, lon: geo.lon, radiusM: span / 2) {
                    let pts = PathOps.ensureCCW(ring.map { PathPoint(x: $0.x + cx, y: $0.y + cy) })
                    result.houses.append(Factory.house(pts))
                }
            } catch {
                result.notes.append("Buildings unavailable: \(error.localizedDescription)")
            }
        }
        return result
    }

    /// Applies a GIS result to the project.
    public static func apply(_ r: GISResult, to p: inout Project) {
        p.site = r.site
        if let bg = r.background { p.background = bg }
        if let g = r.gis { p.terrain.gis = g }
        p.objects += r.houses.map { .house($0) }
        if p.info.address.isEmpty { p.info.address = r.site.address }
    }
}

extension BackgroundImage {
    /// A plot plan or other image: (x, y) is the image's top-left corner in plan meters.
    public init(plotPlan dataURL: String, x: Double, y: Double, metersPerPixel: Double, source: String?) {
        self.init(image: dataURL, x: x, y: y, scale: metersPerPixel, rotation: 0, opacity: 0.65, visible: true, show3d: false, locked: false, source: source)
    }

    /// Rescales the image about a fixed plan point (scale calibration).
    public mutating func rescale(by k: Double, about p: Vec2) {
        guard k > 0, k.isFinite else { return }
        x = p.x + (x - p.x) * k
        y = p.y + (y - p.y) * k
        scale *= k
    }

    /// Decoded image bytes from the data URL.
    public var imageData: Data? {
        guard let comma = image.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(image[image.index(after: comma)...]))
    }
}
