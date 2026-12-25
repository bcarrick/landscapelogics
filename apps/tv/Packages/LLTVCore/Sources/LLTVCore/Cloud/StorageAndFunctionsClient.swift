import Compression
import Foundation

// MARK: - Firebase Storage REST

public enum StorageREST: Sendable {
    public static func encoded(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path
    }

    public static func objectURL(_ path: String, media: Bool = false) -> URL {
        URL(string: "\(CloudConfig.storageBaseURL)/\(encoded(path))\(media ? "?alt=media" : "")")!
    }

    private static func authorized(_ url: URL, idToken: String, method: String = "GET") -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
        return req
    }

    public static func listProjectMediaIDs(uid: String, projectID: String, idToken: String, http: any CloudHTTP) async throws -> [String] {
        guard PathSafety.isSafeSegment(uid), PathSafety.isSafeSegment(projectID) else { return [] }
        let prefix = "users/\(uid)/media/\(projectID)/"
        var ids: [String] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(string: CloudConfig.storageBaseURL)!
            c.percentEncodedQueryItems = [
                URLQueryItem(name: "prefix", value: encoded(prefix)),
                URLQueryItem(name: "delimiter", value: encoded("/")),
                URLQueryItem(name: "maxResults", value: "200"),
            ] + (pageToken.map { [URLQueryItem(name: "pageToken", value: encoded($0))] } ?? [])
            let obj = try await http.jsonObject(authorized(c.url!, idToken: idToken))
            for item in obj["items"]?.arrayValue ?? [] {
                guard let name = item["name"]?.stringValue, name.hasPrefix(prefix) else { continue }
                let id = String(name.dropFirst(prefix.count))
                if PathSafety.isSafeSegment(id) { ids.append(id) }
            }
            pageToken = obj["nextPageToken"]?.stringValue
        } while pageToken != nil
        return ids
    }

    public static func fetchProjectMediaMetadata(
        uid: String,
        projectID: String,
        mediaID: String,
        idToken: String,
        http: any CloudHTTP
    ) async throws -> ProjectMediaItem? {
        let path = "users/\(uid)/media/\(projectID)/\(mediaID)"
        let obj = try await http.jsonObject(authorized(objectURL(path), idToken: idToken))
        let meta = obj["metadata"]?.objectValue ?? [:]
        let kind = ProjectMediaKind(rawValue: meta["kind"]?.stringValue ?? "") ?? .image
        let created = Double(meta["created"]?.stringValue ?? "") ?? 0
        let name = meta["name"]?.stringValue ?? mediaID
        let contentType = obj["contentType"]?.stringValue ?? "image/jpeg"
        return ProjectMediaItem(
            id: mediaID,
            projectId: projectID,
            kind: kind,
            name: name,
            created: created,
            width: meta["width"]?.stringValue.flatMap(Int.init),
            height: meta["height"]?.stringValue.flatMap(Int.init),
            contentType: contentType
        )
    }

    public static func downloadObject(path: String, idToken: String, http: any CloudHTTP) async throws -> Data {
        let (data, response) = try await http.sendWrapped(authorized(objectURL(path, media: true), idToken: idToken))
        guard (200..<300).contains(response.statusCode) else {
            throw CloudError.server(response.statusCode, "Couldn’t download Storage file (HTTP \(response.statusCode)).")
        }
        return data
    }

    public static func downloadFieldVisitPackage(
        uid: String,
        visit: FieldVisitRecord,
        idToken: String,
        http: any CloudHTTP
    ) async throws -> Data {
        guard PathSafety.isSafeSegment(uid), PathSafety.isSafeSegment(visit.id), PathSafety.isSafeSegment(visit.packageId) else {
            throw CloudError.server(400, "Invalid Field visit package path.")
        }
        let path = "users/\(uid)/fieldVisits/\(visit.id)/\(visit.packageId)"
        return try await downloadObject(path: path, idToken: idToken, http: http)
    }

    public static func captureFilePath(uid: String, capture: CaptureRecord, storageName: String) -> String? {
        guard PathSafety.isSafeSegment(uid),
              PathSafety.isSafeSegment(capture.propertyId),
              PathSafety.isSafeSegment(capture.id),
              PathSafety.isSafeSegment(storageName) else { return nil }
        return "users/\(uid)/captures/\(capture.propertyId)/\(capture.id)/\(storageName)"
    }
}

// MARK: - In-Memory ZIP Reader (Field Visit Packages & Site Photos)

public struct ZipReader: Sendable {
    public struct Entry: Equatable, Sendable {
        public let name: String
        public let method: UInt16
        public let compressedSize: Int
        public let size: Int
        let localHeaderOffset: Int
    }

    public enum ZipError: LocalizedError, Equatable, Sendable {
        case notAZip
        case unsupported(String)
        case tooLarge(String)
        case corrupt(String)

        public var errorDescription: String? {
            switch self {
            case .notAZip: "This file isn’t a readable ZIP archive."
            case .unsupported(let n): "“\(n)” uses an unsupported ZIP compression method."
            case .tooLarge(let n): "“\(n)” exceeds the maximum supported file size."
            case .corrupt(let n): "“\(n)” is damaged inside the ZIP archive."
            }
        }
    }

    public let entries: [Entry]
    private let data: Data

    public init(_ data: Data) throws {
        self.data = data
        self.entries = try Self.parseCentralDirectory(data)
    }

    public func contents(of entry: Entry, maxBytes: Int = 100 * 1024 * 1024) throws -> Data {
        guard entry.size <= maxBytes else { throw ZipError.tooLarge(entry.name) }
        let local = entry.localHeaderOffset
        guard u32(local) == 0x0403_4b50 else { throw ZipError.corrupt(entry.name) }
        let start = local + 30 + Int(u16(local + 26)) + Int(u16(local + 28))
        guard start >= 0, start + entry.compressedSize <= data.count else { throw ZipError.corrupt(entry.name) }
        let raw = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + entry.compressedSize))
        switch entry.method {
        case 0:
            return raw
        case 8:
            if entry.size == 0 { return Data() }
            var out = Data(count: entry.size)
            let written = out.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { src in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!,
                        entry.size,
                        src.bindMemory(to: UInt8.self).baseAddress!,
                        raw.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            guard written == entry.size else { throw ZipError.corrupt(entry.name) }
            return out
        default:
            throw ZipError.unsupported(entry.name)
        }
    }

    /// Extracts ordered site photos from a Field visit package using `metadata.json` (`fieldVisit.photos[]`).
    public func extractFieldPhotos(maxBytesPerPhoto: Int = 30 * 1024 * 1024) -> [(number: Int, id: String, data: Data)] {
        guard let metaEntry = entries.first(where: { $0.name == "metadata.json" || $0.name.hasSuffix("/metadata.json") }),
              let metaData = try? contents(of: metaEntry, maxBytes: 4 * 1024 * 1024),
              let json = (try? JSONSerialization.jsonObject(with: metaData)) as? [String: Any],
              let visit = json["fieldVisit"] as? [String: Any],
              let photos = visit["photos"] as? [[String: Any]] else {
            return []
        }
        let root = metaEntry.name.lastIndex(of: "/").map { String(metaEntry.name[...$0]) } ?? ""
        var result: [(Int, String, Data)] = []
        for (idx, photo) in photos.enumerated() {
            guard let id = photo["id"] as? String,
                  let relFile = photo["file"] as? String else { continue }
            let full = root + relFile
            if let entry = entries.first(where: { $0.name == full }),
               let bytes = try? contents(of: entry, maxBytes: maxBytesPerPhoto) {
                result.append((idx + 1, id, bytes))
            }
        }
        return result
    }

    private static func parseCentralDirectory(_ data: Data) throws -> [Entry] {
        guard data.count >= 22 else { throw ZipError.notAZip }
        var eocd = -1
        var i = data.count - 22
        let floor = max(0, data.count - 22 - 65_535)
        while i >= floor {
            if readU32(data, i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let count = Int(readU16(data, eocd + 10))
        var offset = Int(readU32(data, eocd + 16))
        var list: [Entry] = []
        for _ in 0..<count {
            guard offset + 46 <= data.count, readU32(data, offset) == 0x0201_4b50 else { throw ZipError.notAZip }
            let method = readU16(data, offset + 10)
            let comp = Int(readU32(data, offset + 20))
            let size = Int(readU32(data, offset + 24))
            let nameLen = Int(readU16(data, offset + 28))
            let extraLen = Int(readU16(data, offset + 30))
            let commentLen = Int(readU16(data, offset + 32))
            let local = Int(readU32(data, offset + 42))
            guard offset + 46 + nameLen <= data.count else { throw ZipError.notAZip }
            let nameData = data.subdata(in: (data.startIndex + offset + 46)..<(data.startIndex + offset + 46 + nameLen))
            let name = String(decoding: nameData, as: UTF8.self)
            list.append(Entry(name: name, method: method, compressedSize: comp, size: size, localHeaderOffset: local))
            offset += 46 + nameLen + extraLen + commentLen
        }
        return list
    }

    private func u16(_ at: Int) -> UInt16 { Self.readU16(data, at) }
    private func u32(_ at: Int) -> UInt32 { Self.readU32(data, at) }

    private static func readU16(_ data: Data, _ at: Int) -> UInt16 {
        guard at >= 0, at + 2 <= data.count else { return 0 }
        let i = data.startIndex + at
        return UInt16(data[i]) | UInt16(data[i + 1]) << 8
    }

    private static func readU32(_ data: Data, _ at: Int) -> UInt32 {
        guard at >= 0, at + 4 <= data.count else { return 0 }
        let i = data.startIndex + at
        return UInt32(data[i]) | UInt32(data[i + 1]) << 8 | UInt32(data[i + 2]) << 16 | UInt32(data[i + 3]) << 24
    }
}

// MARK: - Cloud Functions Client (designGenerate, mapsKey, apiKeyStatus, aiLocalConfigStatus, testAiRouting)

public struct TVDesignStylePreset: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let promptGuidance: String
    public let accentHex: String
    public let symbol: String

    public static let all: [TVDesignStylePreset] = [
        TVDesignStylePreset(
            id: "modern-architectural",
            name: "Modern Architectural",
            subtitle: "Clean porcelain slabs, architectural grasses & warm uplighting",
            promptGuidance: "Large-format pavers, clean geometric planting beds, ornamental grasses, specimen Japanese maple, subtle architectural uplighting and linear fire feature.",
            accentHex: "#A6CBB0",
            symbol: "square.grid.3x3.topleft.filled"
        ),
        TVDesignStylePreset(
            id: "resort-outdoor-living",
            name: "Resort Outdoor Living",
            subtitle: "Entertainer's kitchen, cedar pergola, fire lounge & lush screening",
            promptGuidance: "Full outdoor living transformation with natural stone patio, cedar pergola, outdoor kitchen island, sunken fire lounge, and layered evergreen privacy screening.",
            accentHex: "#19C37D",
            symbol: "flame.fill"
        ),
        TVDesignStylePreset(
            id: "native-pollinator",
            name: "Native Pollinator Sanctuary",
            subtitle: "Low-water native perennials, curving flagstone & shade canopy",
            promptGuidance: "Drought-tolerant native perennials and grasses, organic irregular flagstone walkway, boulder accents, multi-stem native ornamental trees, and pollinator bloom succession.",
            accentHex: "#B6F23A",
            symbol: "leaf.fill"
        ),
        TVDesignStylePreset(
            id: "coastal-retreat",
            name: "Coastal Retreat",
            subtitle: "Bright travertine, palms/olive trees & breezy shade pavilion",
            promptGuidance: "Sunlit ivory travertine patio, coastal evergreens and multi-stem olive or ornamental specimens, crisp white/wood accents, and relaxed resort seating.",
            accentHex: "#0B9FC4",
            symbol: "water.waves"
        ),
        TVDesignStylePreset(
            id: "woodland-shade",
            name: "Woodland Shade Retreat",
            subtitle: "Bluestone terrace, ferns, hydrangeas & warm pathway glow",
            promptGuidance: "Thermal bluestone terrace nestled into layered shade beds with hydrangeas, ferns, hostas, Japanese maple focal tree, and warm copper path lighting.",
            accentHex: "#63E6BE",
            symbol: "tree.fill"
        ),
    ]
}

public struct GeneratedAIDesignConcept: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var tier: AITier
    public var styleName: String
    public var brief: String
    public var summary: String
    public var scope: [String]
    public var keyPlants: [String]
    public var keyMaterials: [String]
    public var estimatedBudget: Double
    public var routeUsed: String
    public var modelUsed: String
    public var latencyMs: Int
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String,
        tier: AITier,
        styleName: String,
        brief: String,
        summary: String,
        scope: [String],
        keyPlants: [String],
        keyMaterials: [String],
        estimatedBudget: Double,
        routeUsed: String,
        modelUsed: String,
        latencyMs: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.tier = tier
        self.styleName = styleName
        self.brief = brief
        self.summary = summary
        self.scope = scope
        self.keyPlants = keyPlants
        self.keyMaterials = keyMaterials
        self.estimatedBudget = estimatedBudget
        self.routeUsed = routeUsed
        self.modelUsed = modelUsed
        self.latencyMs = latencyMs
        self.createdAt = createdAt
    }
}

public enum CloudFunctionsClient: Sendable {
    public static func call(
        _ name: String,
        data: [String: Any],
        timeout: TimeInterval = 60,
        idToken: String,
        appCheckToken: String?,
        http: any CloudHTTP
    ) async throws -> [String: JSONValue] {
        var request = URLRequest(url: CloudConfig.functionURL(name))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        AppCheckService.apply(appCheckToken, to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["data": data])

        let (body, response) = try await http.sendWrapped(request)
        let decoded = (try? JSONDecoder().decode(JSONValue.self, from: body))?.objectValue ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            let errObj = decoded["error"]?.objectValue
            let code = errObj?["details"]?["code"]?.stringValue
            let message = errObj?["message"]?.stringValue ?? ""
            if code == "api-key-missing" { throw CloudError.apiKeyMissing }
            if message.contains("(App Check)") {
                throw CloudError.appCheckRequired(AppCheckService.explain(message))
            }
            throw CloudError.server(
                response.statusCode,
                message.isEmpty ? "Cloud Function \(name) failed (HTTP \(response.statusCode))." : message
            )
        }
        return decoded["result"]?.objectValue ?? [:]
    }

    public static func fetchMapsKey(
        purpose: String = "capture",
        idToken: String,
        appCheckToken: String?,
        http: any CloudHTTP
    ) async throws -> String {
        let res = try await call("mapsKey", data: ["purpose": purpose], timeout: 25, idToken: idToken, appCheckToken: appCheckToken, http: http)
        guard let key = res["key"]?.stringValue, !key.isEmpty else {
            throw CloudError.server(200, "No Google Maps key was returned.")
        }
        return key
    }

    public static func apiKeyStatus(idToken: String, appCheckToken: String?, http: any CloudHTTP) async throws -> (set: Bool, last4: String?) {
        let res = try await call("apiKeyStatus", data: [:], timeout: 20, idToken: idToken, appCheckToken: appCheckToken, http: http)
        return (res["set"]?.boolValue ?? false, res["last4"]?.stringValue)
    }

    public static func aiLocalConfigStatus(idToken: String, appCheckToken: String?, http: any CloudHTTP) async throws -> AILocalEndpointStatus {
        let res = try await call("aiLocalConfigStatus", data: [:], timeout: 25, idToken: idToken, appCheckToken: appCheckToken, http: http)
        return AILocalEndpointStatus(
            configured: res["configured"]?.boolValue ?? false,
            baseUrl: res["baseUrl"]?.stringValue,
            keySet: res["keySet"]?.boolValue ?? false,
            last4: res["last4"]?.stringValue
        )
    }

    public static func testAiRouting(idToken: String, appCheckToken: String?, http: any CloudHTTP) async throws -> AIRoutingTestResult {
        let res = try await call("testAiRouting", data: ["compare": true], timeout: 120, idToken: idToken, appCheckToken: appCheckToken, http: http)
        func probe(_ v: JSONValue?) -> AIRoutingTestResult.Probe? {
            guard let o = v?.objectValue else { return nil }
            return AIRoutingTestResult.Probe(
                ok: o["ok"]?.boolValue ?? false,
                model: o["model"]?.stringValue ?? "",
                latencyMs: o["latencyMs"]?.doubleValue ?? 0,
                error: o["error"]?.stringValue
            )
        }
        let local = res["local"]?.objectValue
        return AIRoutingTestResult(
            localConfigured: local?["configured"]?.boolValue ?? false,
            models: (local?["models"]?.arrayValue ?? []).compactMap { $0.stringValue },
            local: probe(local?["chat"]),
            gemini: probe(res["gemini"])
        )
    }

    /// Invokes the live `designGenerate` Cloud Function honoring the user's Gemini vs Local AI routing.
    /// Sends the optional site photo (JPEG inlineData) + Field site visit brief + style preset + tier,
    /// returning a structured landscape design concept ready for the TV gallery & proposal flow.
    public static func generateDesignConcept(
        projectName: String,
        address: String,
        zone: Double?,
        brief: String,
        style: TVDesignStylePreset,
        tier: AITier,
        sitePhotoJPEG: Data?,
        idToken: String,
        appCheckToken: String?,
        http: any CloudHTTP
    ) async throws -> GeneratedAIDesignConcept {
        let schema: [String: Any] = [
            "type": "OBJECT",
            "properties": [
                "title": ["type": "STRING"],
                "brief": ["type": "STRING"],
                "summary": ["type": "STRING"],
                "scope": ["type": "ARRAY", "items": ["type": "STRING"]],
                "keyPlants": ["type": "ARRAY", "items": ["type": "STRING"]],
                "keyMaterials": ["type": "ARRAY", "items": ["type": "STRING"]],
                "estimatedBudget": ["type": "NUMBER"],
            ],
            "required": ["title", "brief", "summary", "scope", "keyPlants", "keyMaterials", "estimatedBudget"],
        ]

        let systemInstruction = """
        You are the senior landscape architecture assistant inside Landscape Logics.
        Craft a realistic, buildable \(tier.label)-tier landscape design concept tailored to the property, site photo, client brief, and chosen aesthetic.
        Return crisp, executive-ready JSON matching the schema with concrete scope items, hardy plant names, real hardscape materials, and a realistic installed USD budget.
        """

        let promptText = """
        Project: \(projectName)
        Property Address: \(address.isEmpty ? "Residential Property" : address)
        USDA Hardiness Zone: \(zone.map { String(Int($0.rounded())) } ?? "Standard US")
        Tier: \(tier.label)
        Style Preset: \(style.name) — \(style.promptGuidance)

        Client & Site Visit Brief:
        \(brief.isEmpty ? "Create an elevated, cohesive outdoor living and planting design suitable for a live homeowner presentation." : brief)
        """

        var parts: [[String: Any]] = [["text": promptText]]
        if let jpeg = sitePhotoJPEG, !jpeg.isEmpty, jpeg.count <= 4_500_000 {
            parts.append([
                "inlineData": [
                    "mimeType": "image/jpeg",
                    "data": jpeg.base64EncodedString(),
                ]
            ])
        }

        var lastError: Error?
        for model in CloudConfig.fallbackAIModels {
            do {
                let payload: [String: Any] = [
                    "model": model,
                    "systemInstruction": systemInstruction,
                    "responseSchema": schema,
                    "thinking": model == CloudConfig.buildAIModel,
                    "contents": [
                        ["role": "user", "parts": parts]
                    ],
                ]
                let res = try await call("designGenerate", data: payload, timeout: 240, idToken: idToken, appCheckToken: appCheckToken, http: http)
                let text = res["text"]?.stringValue ?? ""
                let routeUsed = res["route"]?.stringValue ?? "gemini"
                let modelUsed = res["model"]?.stringValue ?? model
                let latencyMs = res["latencyMs"]?.intValue ?? 0

                guard let parsed = (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))?.objectValue else {
                    throw CloudError.server(200, "AI returned an unreadable design response.")
                }

                return GeneratedAIDesignConcept(
                    title: parsed["title"]?.stringValue ?? "\(style.name) (\(tier.label))",
                    tier: tier,
                    styleName: style.name,
                    brief: parsed["brief"]?.stringValue ?? brief,
                    summary: parsed["summary"]?.stringValue ?? "",
                    scope: (parsed["scope"]?.arrayValue ?? []).compactMap { $0.stringValue },
                    keyPlants: (parsed["keyPlants"]?.arrayValue ?? []).compactMap { $0.stringValue },
                    keyMaterials: (parsed["keyMaterials"]?.arrayValue ?? []).compactMap { $0.stringValue },
                    estimatedBudget: max(0, parsed["estimatedBudget"]?.doubleValue ?? 0),
                    routeUsed: routeUsed,
                    modelUsed: modelUsed,
                    latencyMs: latencyMs
                )
            } catch {
                lastError = error
                if case CloudError.appCheckRequired = error { throw error }
                if case CloudError.unauthorized = error { throw error }
            }
        }
        throw lastError ?? CloudError.server(503, "All AI design models are temporarily unavailable.")
    }

    /// Builds a high-resolution satellite map URL using Google Maps Static API (when Maps key is available)
    /// or Esri World Imagery public aerial export as an instant zero-key aerial fallback.
    public static func aerialSatelliteURL(lat: Double, lon: Double, zoom: Int = 19, mapsKey: String?) -> URL? {
        if let mapsKey, !mapsKey.isEmpty {
            var comps = URLComponents(string: "https://maps.googleapis.com/maps/api/staticmap")!
            comps.queryItems = [
                URLQueryItem(name: "center", value: "\(lat),\(lon)"),
                URLQueryItem(name: "zoom", value: "\(zoom)"),
                URLQueryItem(name: "size", value: "640x360"),
                URLQueryItem(name: "scale", value: "2"),
                URLQueryItem(name: "maptype", value: "satellite"),
                URLQueryItem(name: "key", value: mapsKey),
            ]
            return comps.url
        }
        // Public Esri World Imagery aerial tile bbox around lat/lon
        let spanDeg = 0.00055 * pow(2.0, Double(19 - zoom))
        let bbox = "\(lon - spanDeg * 1.6),\(lat - spanDeg),\(lon + spanDeg * 1.6),\(lat + spanDeg)"
        var comps = URLComponents(string: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/export")!
        comps.queryItems = [
            URLQueryItem(name: "bbox", value: bbox),
            URLQueryItem(name: "bboxSR", value: "4326"),
            URLQueryItem(name: "imageSR", value: "4326"),
            URLQueryItem(name: "size", value: "1280,720"),
            URLQueryItem(name: "format", value: "jpg"),
            URLQueryItem(name: "f", value: "image"),
        ]
        return comps.url
    }
}
