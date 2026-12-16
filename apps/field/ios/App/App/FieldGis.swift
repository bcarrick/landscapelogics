import Foundation

enum FieldGis {
    static let monroeParcelsURL = "https://services1.arcgis.com/yisUfwZZ4fyubK3R/arcgis/rest/services/Monroe_County_Parcels/FeatureServer/0"
    static let nysOrthoURL = "https://orthos.its.ny.gov/arcgis/rest/services/wms/2023/MapServer"
    static let nysAddressURL = "https://nysgeohub.ny.gov/arcgis/rest/services/Geocoder/NYS_Geocoder/GeocodeServer"
    static let usaStructuresURL = "https://services2.arcgis.com/FiaPA4ga0iQKduv3/arcgis/rest/services/USA_Structures_View/FeatureServer/0"
    static let usgs3depURL = "https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer/exportImage"
    static let nysCredit = "NYS ITS Geospatial Services · 2023 orthoimagery"
    private static let parcelFields = "OBJECTID,COUNTYSBL,PRINTKEY,PARCELADDRESS,PARCELADDRESSNUMBER,ACRES,YEARBUILT,NUMBEROFSTORIES"
    private static let usaFields = "PROP_ADDR,PROP_CITY,PROP_ST,PROP_ZIP,SQMETERS,HEIGHT,OCC_CLS,PRIM_OCC,COUNTY,STATE"

    struct AddressSuggestion: Identifiable {
        let label: String
        let magicKey: String
        var id: String { magicKey }
    }

    private static let coordinatePattern = #"^([+-]?(?:\d+(?:\.\d*)?|\.\d+))(?:\s*,\s*|\s+)([+-]?(?:\d+(?:\.\d*)?|\.\d+))$"#
    private static let addressBias = "-77.61,43.15" // Rochester, NY

    static func canSuggestAddresses(_ query: String) -> Bool {
        query.count >= 5 && query.rangeOfCharacter(from: .letters) != nil
    }

    static func coordinates(in query: String) throws -> AddressCandidate? {
        guard query.range(of: coordinatePattern, options: .regularExpression) != nil else { return nil }
        let parts = query.split { $0 == "," || $0.isWhitespace }.compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        let point: Position = [parts[1], parts[0]]
        guard FieldGeo.validPosition(point) else {
            throw NSError(domain: "FieldGis", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Enter latitude between −90 and 90 and longitude between −180 and 180."
            ])
        }
        return AddressCandidate(label: query, point: point)
    }

    static func addressSuggestions(_ query: String) async throws -> [AddressSuggestion] {
        let json = try await addressResponse("suggest", [
            URLQueryItem(name: "text", value: query),
            URLQueryItem(name: "maxSuggestions", value: "5"),
            URLQueryItem(name: "returnCollections", value: "false")
        ])
        guard let suggestions = json["suggestions"] as? [[String: Any]] else { throw addressServiceError }
        var labels = Set<String>()
        return suggestions.compactMap { item in
            guard item["isCollection"] as? Bool != true,
                  let label = item["text"] as? String, !label.isEmpty,
                  let key = item["magicKey"] as? String, !key.isEmpty,
                  labels.insert(label).inserted else { return nil }
            return AddressSuggestion(label: label, magicKey: key)
        }
    }

    static func addressSearch(_ query: String, magicKey: String? = nil) async throws -> [AddressCandidate] {
        var items = [
            URLQueryItem(name: "SingleLine", value: query),
            URLQueryItem(name: "maxLocations", value: magicKey == nil ? "6" : "1"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "outFields", value: "Addr_type"),
            URLQueryItem(name: "matchOutOfRange", value: "false")
        ]
        if let magicKey { items.append(URLQueryItem(name: "magicKey", value: magicKey)) }
        let json = try await addressResponse("findAddressCandidates", items)
        guard let candidates = json["candidates"] as? [[String: Any]] else { throw addressServiceError }
        let propertyTypes: Set<String> = ["PointAddress", "Subaddress", "StreetAddress", "StreetInt"]
        var seen = Set<String>()
        return candidates.compactMap { candidate in
            guard let score = candidate["score"] as? Double, score >= 80,
                  let attributes = candidate["attributes"] as? [String: Any],
                  let type = attributes["Addr_type"] as? String, propertyTypes.contains(type),
                  let label = candidate["address"] as? String, !label.isEmpty,
                  let location = candidate["location"] as? [String: Any],
                  let x = location["x"] as? Double, let y = location["y"] as? Double,
                  FieldGeo.validPosition([x, y]) else { return nil }
            let match = AddressCandidate(label: label, point: [x, y])
            return seen.insert(match.id).inserted ? match : nil
        }
    }

    private static var addressServiceError: NSError {
        NSError(domain: "FieldGis", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Address search is unavailable. Check your connection and try again."
        ])
    }

    private static func addressResponse(_ operation: String, _ items: [URLQueryItem]) async throws -> [String: Any] {
        var components = URLComponents(string: "\(nysAddressURL)/\(operation)")!
        components.queryItems = items + [
            URLQueryItem(name: "location", value: addressBias),
            URLQueryItem(name: "category", value: "Address"),
            URLQueryItem(name: "f", value: "json")
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let data = try await httpData(components.url!, timeout: 10)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], json["error"] == nil else {
            throw addressServiceError
        }
        return json
    }

    static func parcelsAt(lon: Double, lat: Double) async throws -> [Parcel] {
        var comps = URLComponents(string: "\(monroeParcelsURL)/query")!
        comps.queryItems = [
            URLQueryItem(name: "outFields", value: parcelFields),
            URLQueryItem(name: "returnGeometry", value: "true"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "f", value: "json"),
            URLQueryItem(name: "geometry", value: "\(lon),\(lat)"),
            URLQueryItem(name: "geometryType", value: "esriGeometryPoint"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "where", value: "1=1")
        ]
        let data = try await httpData(comps.url!, timeout: 15)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = json["features"] as? [[String: Any]] else {
            return []
        }
        return features.compactMap { f in
            guard let attrs = f["attributes"] as? [String: Any],
                  let geom = f["geometry"] as? [String: Any],
                  let rawRings = geom["rings"] as? [[[Double]]] else { return nil }
            let rings = rawRings.filter { $0.count >= 4 && $0.allSatisfy(FieldGeo.validPosition) }
            guard let outer = rings.first else { return nil }
            var addr = cleanString(attrs["PARCELADDRESS"])
            if let num = cleanString(attrs["PARCELADDRESSNUMBER"]), let a = addr, !a.hasPrefix(num) {
                addr = "\(num) \(a)"
            }
            let sbl = cleanString(attrs["COUNTYSBL"])
            let printKey = cleanString(attrs["PRINTKEY"])
            let oid = cleanString(attrs["OBJECTID"])
            let parcelID = printKey ?? sbl ?? oid
            guard let id = sbl ?? parcelID else { return nil }
            let record = ParcelRecord(
                address: addr,
                outline: outer.map { [$0[1], $0[0]] },
                acres: positiveDouble(attrs["ACRES"]),
                yearBuilt: positiveInt(attrs["YEARBUILT"]),
                stories: positiveDouble(attrs["NUMBEROFSTORIES"]),
                parcelID: parcelID,
                source: "Monroe County, NY tax parcels",
                serviceURL: monroeParcelsURL
            )
            return Parcel(id: id, record: record, rings: rings)
        }
    }

    static func downloadPack(visit: Visit, previous: JobPack?, mediaURL: (String) throws -> URL, progress: @Sendable (String) -> Void) async -> JobPack {
        let b = FieldGeo.packBounds(visit)
        let (w, s, e, n) = (b[0], b[1], b[2], b[3])
        let center: Position = [(w + e) / 2.0, (s + n) / 2.0]
        let spanXY = FieldGeo.projectPoint(origin: [w, s], point: [e, n])
        let widthM = max(1.0, spanXY.x), heightM = max(1.0, spanXY.y)
        let span = max(widthM, heightM) + 3.0
        let dLat = span / 2.0 / 111320.0
        let dLon = dLat / cos(center[1] * .pi / 180.0)
        let gridSize = min(361, Int(ceil(span)) + 1)

        // Keep the saved imagery while it still covers the visit. If the parcel changed and it no longer does,
        // download it again rather than keep tiles that fall outside the new visit area.
        let reuse = FieldPackBounds.reusable(previous?.tiles ?? [], bounds: b)
        var tiles = reuse.covers ? reuse.tiles : []
        if !reuse.covers {
            progress("Downloading NYS 2023 orthoimagery…")
            tiles = (try? await fetchNysTiles(bounds: b, widthM: widthM, heightM: heightM, mediaURL: mediaURL)) ?? []
        }

        var terrain = previous?.terrain
        if terrain == nil {
            progress("Downloading USGS 3DEP terrain…")
            if let values = try? await fetch3DEP(lat: center[1], lon: center[0], sizeM: span, n: gridSize) {
                terrain = TerrainPatch(
                    bounds: [center[0] - dLon, center[1] - dLat, center[0] + dLon, center[1] + dLat],
                    size: gridSize,
                    values: values
                )
            }
        }

        var buildings = previous?.buildings
        if buildings == nil {
            progress("Downloading building outlines…")
            let radius = hypot(widthM, heightM) / 2.0
            if let usa = try? await fetchUSAStructures(lat: center[1], lon: center[0], radiusM: radius), !usa.isEmpty {
                buildings = usa
            } else {
                buildings = (try? await fetchOsmBuildings(lat: center[1], lon: center[0], radiusM: radius)) ?? []
            }
        }

        // NYS returns each tile's extent stretched north/south, so the pack covers the visit and every tile.
        var pack = JobPack(bounds: FieldPackBounds.withTiles(b, tiles: tiles), tiles: tiles, imagery: nysCredit,
                           buildings: buildings, terrain: terrain, savedAt: nil)
        if !tiles.isEmpty && terrain != nil && buildings != nil && visit.parcel != nil {
            pack.savedAt = Date().timeIntervalSince1970 * 1000.0
        }
        return pack
    }

    private static func fetchNysTiles(bounds b: Bounds, widthM: Double, heightM: Double, mediaURL: (String) throws -> URL) async throws -> [RasterTile] {
        let (w, s, e, n) = (b[0], b[1], b[2], b[3])
        let cols = min(4, max(1, Int(ceil(widthM / 115.0))))
        let rows = min(4, max(1, Int(ceil(heightM / 115.0))))
        var out: [RasterTile] = []
        for i in 0..<(rows * cols) {
            let col = i % cols, row = i / cols
            let tw = w + Double(col) / Double(cols) * (e - w)
            let ts = s + Double(row) / Double(rows) * (n - s)
            let te = w + Double(col + 1) / Double(cols) * (e - w)
            let tn = s + Double(row + 1) / Double(rows) * (n - s)
            let pxW = min(768, max(128, Int(ceil((widthM / Double(cols)) / 0.30))))
            let pxH = min(768, max(128, Int(ceil((heightM / Double(rows)) / 0.30))))
            var comps = URLComponents(string: "\(nysOrthoURL)/export")!
            comps.queryItems = [
                URLQueryItem(name: "bbox", value: "\(tw),\(ts),\(te),\(tn)"),
                URLQueryItem(name: "bboxSR", value: "4326"),
                URLQueryItem(name: "imageSR", value: "4326"),
                URLQueryItem(name: "size", value: "\(pxW),\(pxH)"),
                URLQueryItem(name: "format", value: "png32"),
                URLQueryItem(name: "transparent", value: "true"),
                URLQueryItem(name: "f", value: "image")
            ]
            let imgURL = comps.url!
            comps.queryItems?.removeLast()
            comps.queryItems?.append(URLQueryItem(name: "f", value: "json"))
            let jsonURL = comps.url!

            async let imgData = httpData(imgURL, timeout: 30)
            async let metaData = httpData(jsonURL, timeout: 20)
            let (bytes, descBytes) = try await (imgData, metaData)
            guard let desc = try JSONSerialization.jsonObject(with: descBytes) as? [String: Any],
                  let ext = desc["extent"] as? [String: Any],
                  let xmin = ext["xmin"] as? Double, let ymin = ext["ymin"] as? Double,
                  let xmax = ext["xmax"] as? Double, let ymax = ext["ymax"] as? Double,
                  FieldPackBounds.valid([xmin, ymin, xmax, ymax]) else { continue }
            let rel = "maps/nys-\(i).png"
            let dest = try mediaURL(rel)
            try bytes.write(to: dest, options: .atomic)
            out.append(RasterTile(id: "nys-\(i)", file: rel, bounds: [xmin, ymin, xmax, ymax]))
        }
        return out
    }

    static func fetch3DEP(lat: Double, lon: Double, sizeM: Double, n: Int) async throws -> [Double]? {
        let dLat = sizeM / 2.0 / 111320.0
        let dLon = sizeM / 2.0 / (111320.0 * cos(lat * .pi / 180.0))
        var comps = URLComponents(string: usgs3depURL)!
        comps.queryItems = [
            URLQueryItem(name: "bbox", value: "\(lon - dLon),\(lat - dLat),\(lon + dLon),\(lat + dLat)"),
            URLQueryItem(name: "bboxSR", value: "4326"),
            URLQueryItem(name: "imageSR", value: "4326"),
            URLQueryItem(name: "size", value: "\(n),\(n)"),
            URLQueryItem(name: "format", value: "tiff"),
            URLQueryItem(name: "pixelType", value: "F32"),
            URLQueryItem(name: "noData", value: "-9999"),
            URLQueryItem(name: "interpolation", value: "RSP_BilinearInterpolation"),
            URLQueryItem(name: "f", value: "image")
        ]
        let bytes = try await httpData(comps.url!, timeout: 30)
        return parseFloatTiffSouthFirst(bytes)
    }

    static func parseFloatTiffSouthFirst(_ data: Data) -> [Double]? {
        guard data.count > 8 else { return nil }
        let bytes = [UInt8](data)
        let le: Bool
        if bytes[0] == 0x49 && bytes[1] == 0x49 { le = true }
        else if bytes[0] == 0x4D && bytes[1] == 0x4D { le = false }
        else { return nil }

        func u16(_ o: Int) -> Int {
            guard o >= 0 && o + 2 <= bytes.count else { return 0 }
            return le ? (Int(bytes[o]) | (Int(bytes[o + 1]) << 8)) : ((Int(bytes[o]) << 8) | Int(bytes[o + 1]))
        }
        func u32(_ o: Int) -> Int {
            guard o >= 0 && o + 4 <= bytes.count else { return 0 }
            if le {
                return Int(bytes[o]) | (Int(bytes[o + 1]) << 8) | (Int(bytes[o + 2]) << 16) | (Int(bytes[o + 3]) << 24)
            }
            return (Int(bytes[o]) << 24) | (Int(bytes[o + 1]) << 16) | (Int(bytes[o + 2]) << 8) | Int(bytes[o + 3])
        }
        func f32(_ o: Int) -> Float {
            let bits = UInt32(truncatingIfNeeded: u32(o))
            return Float(bitPattern: bits)
        }
        func readOffsets(_ entry: Int, _ type: Int, _ cnt: Int) -> [Int] {
            if cnt == 1 { return [type == 3 ? u16(entry + 8) : u32(entry + 8)] }
            let ptr = u32(entry + 8)
            let stride = type == 3 ? 2 : 4
            var res: [Int] = []
            for i in 0..<cnt {
                let o = ptr + i * stride
                if o < 0 || o + stride > bytes.count { return [] }
                res.append(type == 3 ? u16(o) : u32(o))
            }
            return res
        }

        let ifd = u32(4)
        guard ifd > 0 && ifd + 2 <= bytes.count else { return nil }
        let count = u16(ifd)
        var w = 0, h = 0, bits = 0, compression = 1, format = 1, tw = 0, th = 0, rps = 0
        var offsets: [Int] = [], tileOffsets: [Int] = []

        for k in 0..<count {
            let e = ifd + 2 + k * 12
            if e + 12 > bytes.count { break }
            let tag = u16(e), type = u16(e + 2), cnt = u32(e + 4)
            let val = type == 3 ? u16(e + 8) : u32(e + 8)
            switch tag {
            case 256: w = val
            case 257: h = val
            case 258: bits = val
            case 259: compression = val
            case 273: offsets = readOffsets(e, type, cnt)
            case 278: rps = val
            case 322: tw = val
            case 323: th = val
            case 324: tileOffsets = readOffsets(e, type, cnt)
            case 339: format = val
            default: break
            }
        }
        guard w > 0 && h > 0 && bits == 32 && compression == 1 && format == 3 else { return nil }
        var raw = [Float](repeating: 0, count: w * h)
        if !tileOffsets.isEmpty && tw > 0 && th > 0 {
            let across = (w + tw - 1) / tw
            for (t, off) in tileOffsets.enumerated() {
                let tx = (t % across) * tw, ty = (t / across) * th
                for r in 0..<th where ty + r < h {
                    for c in 0..<tw where tx + c < w {
                        let o = off + (r * tw + c) * 4
                        guard o >= 0 && o + 4 <= bytes.count else { return nil }
                        raw[(ty + r) * w + tx + c] = f32(o)
                    }
                }
            }
        } else if !offsets.isEmpty {
            let rowsPerStrip = rps > 0 ? rps : max(1, h / offsets.count)
            var written = 0
            for (si, off) in offsets.enumerated() {
                let rows = min(rowsPerStrip, h - si * rowsPerStrip)
                for k in 0..<(rows * w) {
                    let o = off + k * 4
                    guard o >= 0 && o + 4 <= bytes.count && written < w * h else { return nil }
                    raw[written] = f32(o)
                    written += 1
                }
            }
            if written != w * h { return nil }
        } else {
            return nil
        }

        var out = [Double](repeating: 0, count: w * h)
        var sum = 0.0
        var validCnt = 0
        for r in 0..<h {
            for c in 0..<w {
                let v = Double(raw[(h - 1 - r) * w + c])
                if v.isFinite && v > -1000 && v < 10000 {
                    sum += v
                    validCnt += 1
                }
                out[r * w + c] = v
            }
        }
        guard validCnt > 0 else { return nil }
        let fallback = sum / Double(validCnt)
        for i in 0..<out.count where !out[i].isFinite || out[i] <= -1000 || out[i] >= 10000 {
            out[i] = fallback
        }
        return out
    }

    private static func fetchUSAStructures(lat: Double, lon: Double, radiusM: Double) async throws -> [BuildingRecord] {
        let dLat = radiusM / 111320.0
        let dLon = radiusM / (111320.0 * cos(lat * .pi / 180.0))
        var comps = URLComponents(string: "\(usaStructuresURL)/query")!
        comps.queryItems = [
            URLQueryItem(name: "outFields", value: usaFields),
            URLQueryItem(name: "returnGeometry", value: "true"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "f", value: "json"),
            URLQueryItem(name: "geometry", value: "\(lon - dLon),\(lat - dLat),\(lon + dLon),\(lat + dLat)"),
            URLQueryItem(name: "geometryType", value: "esriGeometryEnvelope"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "where", value: "1=1")
        ]
        let data = try await httpData(comps.url!, timeout: 20)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = json["features"] as? [[String: Any]] else { return [] }
        return features.compactMap { f in
            guard let geom = f["geometry"] as? [String: Any],
                  let rings = geom["rings"] as? [[[Double]]],
                  let ring = rings.first, ring.count >= 3 else { return nil }
            let attrs = f["attributes"] as? [String: Any] ?? [:]
            let outline = ring.map { [$0[1], $0[0]] }
            let meanLat = outline.reduce(0.0) { $0 + $1[0] } / Double(outline.count)
            let meanLon = outline.reduce(0.0) { $0 + $1[1] } / Double(outline.count)
            return BuildingRecord(
                address: cleanString(attrs["PROP_ADDR"]),
                lat: meanLat,
                lon: meanLon,
                outline: outline,
                areaM2: positiveDouble(attrs["SQMETERS"]),
                heightM: positiveDouble(attrs["HEIGHT"]),
                source: "USA Structures"
            )
        }
    }

    private static func fetchOsmBuildings(lat: Double, lon: Double, radiusM: Double) async throws -> [BuildingRecord] {
        let r = min(250, max(40, Int(radiusM.rounded())))
        let q = "[out:json][timeout:15];way[\"building\"](around:\(r),\(lat),\(lon));out body;>;out skel qt;"
        var req = URLRequest(url: URL(string: "https://overpass-api.de/api/interpreter")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = "data=\(q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q)".data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elements = json["elements"] as? [[String: Any]] else { return [] }
        var nodes: [Int64: [Double]] = [:]
        for el in elements where (el["type"] as? String) == "node" {
            if let id = el["id"] as? Int64, let la = el["lat"] as? Double, let lo = el["lon"] as? Double {
                nodes[id] = [la, lo]
            }
        }
        return elements.compactMap { el in
            guard (el["type"] as? String) == "way", let nds = el["nodes"] as? [Int64] else { return nil }
            let outline = nds.compactMap { nodes[$0] }
            guard outline.count >= 3 else { return nil }
            let meanLat = outline.reduce(0.0) { $0 + $1[0] } / Double(outline.count)
            let meanLon = outline.reduce(0.0) { $0 + $1[1] } / Double(outline.count)
            return BuildingRecord(lat: meanLat, lon: meanLon, outline: outline, source: "OpenStreetMap")
        }
    }

    private static func httpData(_ url: URL, timeout: TimeInterval) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("LandscapeLogicsField/0.2", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw NSError(domain: "FieldGis", code: code, userInfo: [NSLocalizedDescriptionKey: "Service returned HTTP \(code)."])
        }
        return data
    }

    private static func cleanString(_ value: Any?) -> String? {
        guard let v = value, !(v is NSNull) else { return nil }
        let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty || s.lowercased() == "null" ? nil : s
    }

    private static func positiveDouble(_ value: Any?) -> Double? {
        if let d = value as? Double, d.isFinite, d > 0 { return d }
        if let s = value as? String, let d = Double(s), d.isFinite, d > 0 { return d }
        return nil
    }

    private static func positiveInt(_ value: Any?) -> Int? {
        if let i = value as? Int, i > 0 { return i }
        if let d = value as? Double, d > 0 { return Int(d) }
        return nil
    }
}
