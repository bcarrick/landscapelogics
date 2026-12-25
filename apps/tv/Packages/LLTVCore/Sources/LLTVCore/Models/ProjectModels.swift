import Foundation

public enum UnitsSystem: String, Codable, Sendable, CaseIterable {
    case imperial
    case metric

    public var label: String {
        self == .imperial ? "Imperial (ft / sq ft)" : "Metric (m / m²)"
    }
}

/// Pipeline stages matching both web (`site-visit`, `proposal-sent`, `in-construction`)
/// and Mac (`siteVisit`, `proposalSent`, `inConstruction`) raw values.
public enum ProjectStage: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case lead = "lead"
    case siteVisit = "site-visit"
    case designing = "designing"
    case proposalSent = "proposal-sent"
    case approved = "approved"
    case inConstruction = "in-construction"
    case completed = "completed"
    case archived = "archived"

    public var id: String { rawValue }

    public init(rawFlexible: String?) {
        switch (rawFlexible ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "lead": self = .lead
        case "site-visit", "sitevisit": self = .siteVisit
        case "designing": self = .designing
        case "proposal-sent", "proposalsent": self = .proposalSent
        case "approved": self = .approved
        case "in-construction", "inconstruction": self = .inConstruction
        case "completed": self = .completed
        case "archived": self = .archived
        default: self = .designing
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let raw = try c.decode(String.self)
        self = ProjectStage(rawFlexible: raw)
    }

    public var label: String {
        switch self {
        case .lead: "New Lead"
        case .siteVisit: "Site Visit"
        case .designing: "Designing"
        case .proposalSent: "Proposal Sent"
        case .approved: "Approved"
        case .inConstruction: "In Construction"
        case .completed: "Completed"
        case .archived: "Archived"
        }
    }

    public var shortLabel: String {
        switch self {
        case .lead: "New Lead"
        case .siteVisit: "Site Visit"
        case .designing: "Designing"
        case .proposalSent: "Proposal Sent"
        case .approved: "Approved"
        case .inConstruction: "Building"
        case .completed: "Completed"
        case .archived: "Archived"
        }
    }

    public var symbol: String {
        switch self {
        case .lead: "person.badge.plus"
        case .siteVisit: "mappin.and.ellipse"
        case .designing: "pencil.and.ruler"
        case .proposalSent: "paperplane.fill"
        case .approved: "checkmark.seal.fill"
        case .inConstruction: "hammer.fill"
        case .completed: "flag.checkered"
        case .archived: "archivebox"
        }
    }

    public var hexColor: String {
        switch self {
        case .lead: "#74C0FC"
        case .siteVisit: "#66D9E8"
        case .designing: "#A6CBB0"
        case .proposalSent: "#FFD43B"
        case .approved: "#63E6BE"
        case .inConstruction: "#FFA94D"
        case .completed: "#8CE99A"
        case .archived: "#868E96"
        }
    }

    /// Filter chips shown prominently in the Home Hub.
    public static let tvQuickFilters: [ProjectStage] = [
        .lead, .siteVisit, .designing, .proposalSent, .approved, .inConstruction, .completed
    ]
}

/// Summary metadata stored in Firestore `users/{uid}/projects/{projectId}.meta`.
public struct ProjectMeta: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Epoch milliseconds.
    public var modified: Double
    public var objects: Int
    public var thumb: String?
    public var client: String?
    public var clientId: String?
    public var clientPhone: String?
    public var clientEmail: String?
    public var address: String?
    public var status: String?
    public var estimateTotal: Double?
    public var followUpDate: String?
    public var followUpNote: String?
    public var optionTier: String?
    public var optionLabel: String?
    public var quoteNumber: String?
    public var pendingRevisions: Int?

    public init(
        id: String,
        name: String,
        modified: Double,
        objects: Int = 0,
        thumb: String? = nil,
        client: String? = nil,
        clientId: String? = nil,
        clientPhone: String? = nil,
        clientEmail: String? = nil,
        address: String? = nil,
        status: String? = nil,
        estimateTotal: Double? = nil,
        followUpDate: String? = nil,
        followUpNote: String? = nil,
        optionTier: String? = nil,
        optionLabel: String? = nil,
        quoteNumber: String? = nil,
        pendingRevisions: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.modified = modified
        self.objects = objects
        self.thumb = thumb
        self.client = client
        self.clientId = clientId
        self.clientPhone = clientPhone
        self.clientEmail = clientEmail
        self.address = address
        self.status = status
        self.estimateTotal = estimateTotal
        self.followUpDate = followUpDate
        self.followUpNote = followUpNote
        self.optionTier = optionTier
        self.optionLabel = optionLabel
        self.quoteNumber = quoteNumber
        self.pendingRevisions = pendingRevisions
    }

    public var stage: ProjectStage {
        ProjectStage(rawFlexible: status)
    }

    public var modifiedDate: Date {
        Date(timeIntervalSince1970: modified / 1000.0)
    }

    public var displayClient: String {
        let c = (client ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? "Private Residence" : c
    }

    public var displayAddress: String {
        (address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var tierLabel: String? {
        if let label = optionLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        switch (optionTier ?? "").lowercased() {
        case "good": return "Good"
        case "better": return "Better"
        case "best": return "Best"
        case "custom": return "Custom"
        default: return nil
        }
    }

    public static func parse(id: String, fields: [String: JSONValue]) -> ProjectMeta {
        ProjectMeta(
            id: fields["id"]?.stringValue ?? id,
            name: fields["name"]?.stringValue ?? "Untitled Project",
            modified: fields["modified"]?.doubleValue ?? 0,
            objects: fields["objects"]?.intValue ?? 0,
            thumb: fields["thumb"]?.stringValue,
            client: fields["client"]?.stringValue,
            clientId: fields["clientId"]?.stringValue,
            clientPhone: fields["clientPhone"]?.stringValue,
            clientEmail: fields["clientEmail"]?.stringValue,
            address: fields["address"]?.stringValue,
            status: fields["status"]?.stringValue,
            estimateTotal: fields["estimateTotal"]?.doubleValue,
            followUpDate: fields["followUpDate"]?.stringValue,
            followUpNote: fields["followUpNote"]?.stringValue,
            optionTier: fields["optionTier"]?.stringValue,
            optionLabel: fields["optionLabel"]?.stringValue,
            quoteNumber: fields["quoteNumber"]?.stringValue,
            pendingRevisions: fields["pendingRevisions"]?.intValue
        )
    }
}

/// Top-level Firestore document `users/{uid}/projects/{projectId}`.
public struct CloudProjectRecord: Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var meta: ProjectMeta
    public var modified: Double
    public var version: Double
    public var chunks: Int
    public var deleted: Bool

    public init(id: String, meta: ProjectMeta, modified: Double, version: Double, chunks: Int, deleted: Bool) {
        self.id = id
        self.meta = meta
        self.modified = modified
        self.version = version
        self.chunks = chunks
        self.deleted = deleted
    }

    public static func parse(id: String, fields: [String: JSONValue]) -> CloudProjectRecord? {
        guard let modified = fields["modified"]?.doubleValue else { return nil }
        let metaObj = fields["meta"]?.objectValue ?? [:]
        let meta = ProjectMeta.parse(id: id, fields: metaObj)
        return CloudProjectRecord(
            id: id,
            meta: meta,
            modified: modified,
            version: fields["version"]?.doubleValue ?? 0,
            chunks: fields["chunks"]?.intValue ?? 0,
            deleted: fields["deleted"]?.boolValue ?? false
        )
    }
}

// MARK: - Full Decoded Project Document (from chunks / .gwnative)

public struct Vec2: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct PathPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var b: Double?
    public init(x: Double, y: Double, b: Double? = nil) { self.x = x; self.y = y; self.b = b }
}

public struct MatRef: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var tint: String?
    public var rot: Double?
    public var scale: Double?

    public init(id: String, tint: String? = nil, rot: Double? = nil, scale: Double? = nil) {
        self.id = id
        self.tint = tint
        self.rot = rot
        self.scale = scale
    }
}

public struct ProjectInfo: Codable, Equatable, Sendable {
    public var client: String
    public var clientPhone: String
    public var clientEmail: String
    public var address: String
    public var designer: String
    public var company: String
    public var notes: String

    public init(
        client: String = "",
        clientPhone: String = "",
        clientEmail: String = "",
        address: String = "",
        designer: String = "",
        company: String = "",
        notes: String = ""
    ) {
        self.client = client
        self.clientPhone = clientPhone
        self.clientEmail = clientEmail
        self.address = address
        self.designer = designer
        self.company = company
        self.notes = notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        client = try c.decodeIfPresent(String.self, forKey: .client) ?? ""
        clientPhone = try c.decodeIfPresent(String.self, forKey: .clientPhone) ?? ""
        clientEmail = try c.decodeIfPresent(String.self, forKey: .clientEmail) ?? ""
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        designer = try c.decodeIfPresent(String.self, forKey: .designer) ?? ""
        company = try c.decodeIfPresent(String.self, forKey: .company) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
    }
}

public struct SiteInfo: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var depth: Double
    public var north: Double
    public var lat: Double?
    public var lon: Double?
    public var address: String
    public var zone: Double?

    public init(
        x: Double = -15,
        y: Double = -15,
        width: Double = 30,
        depth: Double = 30,
        north: Double = 0,
        lat: Double? = nil,
        lon: Double? = nil,
        address: String = "",
        zone: Double? = nil
    ) {
        self.x = x
        self.y = y
        self.width = width
        self.depth = depth
        self.north = north
        self.lat = lat
        self.lon = lon
        self.address = address
        self.zone = zone
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? -15
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? -15
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 30
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? 30
        north = try c.decodeIfPresent(Double.self, forKey: .north) ?? 0
        lat = try c.decodeIfPresent(Double.self, forKey: .lat)
        lon = try c.decodeIfPresent(Double.self, forKey: .lon)
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        zone = try c.decodeIfPresent(Double.self, forKey: .zone)
    }
}

public struct BackgroundImageInfo: Codable, Equatable, Sendable {
    public var image: String
    public var x: Double
    public var y: Double
    public var scale: Double
    public var rotation: Double
    public var opacity: Double
    public var visible: Bool
    public var source: String?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? ""
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 0.1
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        source = try c.decodeIfPresent(String.self, forKey: .source)
    }
}

public struct SavedCamera: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var position: [Double]
    public var target: [Double]
    public var fov: Double
    public var time: Double?
    public var thumb: String?

    public init(id: String, name: String, position: [Double] = [], target: [Double] = [], fov: Double = 50, time: Double? = nil, thumb: String? = nil) {
        self.id = id
        self.name = name
        self.position = position
        self.target = target
        self.fov = fov
        self.time = time
        self.thumb = thumb
    }
}

public struct CustomEstimateItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var quantity: Double
    public var unit: String
    public var price: Double

    public init(id: String = UUID().uuidString, label: String, quantity: Double, unit: String, price: Double) {
        self.id = id
        self.label = label
        self.quantity = quantity
        self.unit = unit
        self.price = price
    }
}

public struct FieldVisitOrigin: Codable, Equatable, Sendable {
    public var visitId: String
    public var revision: Int
    public var packageId: String
    public var photoIds: [String]?
    public var assetIds: [String]?
    public var linkedProjectId: String
    public var importedAt: Double
    public var appliedModified: Double?

    public init(
        visitId: String,
        revision: Int,
        packageId: String,
        photoIds: [String]? = nil,
        assetIds: [String]? = nil,
        linkedProjectId: String = "",
        importedAt: Double = 0,
        appliedModified: Double? = nil
    ) {
        self.visitId = visitId
        self.revision = revision
        self.packageId = packageId
        self.photoIds = photoIds
        self.assetIds = assetIds
        self.linkedProjectId = linkedProjectId
        self.importedAt = importedAt
        self.appliedModified = appliedModified
    }
}

/// Lightweight, resilient representation of any Landscape Logics design object for 2D/3D site plan rendering
/// and SmartData takeoff calculations. Decodes directly from `.gwnative` or web Firestore chunks.
public struct PlanObject: Equatable, Identifiable, Sendable {
    public var id: String
    public var type: String
    public var name: String?
    public var hidden: Bool
    public var points: [PathPoint]
    public var holes: [[PathPoint]]
    public var x: Double?
    public var y: Double?
    public var rotation: Double
    public var height: Double
    public var depth: Double
    public var width: Double
    public var scale: Double
    public var crownScale: Double?
    public var kind: String?
    public var materialID: String?
    public var materialTint: String?
    public var species: String?
    public var container: String?
    public var estimatedExisting: Bool
    public var itemID: String?
    public var waterKind: String?
    public var waterDepth: Double?
    public var copingEnabled: Bool
    public var railingEnabled: Bool
    public var capEnabled: Bool
    public var closed: Bool
    public var stepsCount: Int
    public var gateCount: Int
    public var gateWidthTotal: Double
    public var fillDepth: Double
    public var labelText: String?
    public var raw: JSONValue

    public init(from raw: JSONValue) {
        self.raw = raw
        self.id = raw["id"]?.stringValue ?? UUID().uuidString
        self.type = raw["type"]?.stringValue ?? "unknown"
        self.name = raw["name"]?.stringValue
        self.hidden = raw["hidden"]?.boolValue ?? false
        self.points = Self.decodePoints(raw["points"])
        self.holes = (raw["holes"]?.arrayValue ?? []).map { Self.decodePoints($0) }
        self.x = raw["x"]?.doubleValue
        self.y = raw["y"]?.doubleValue
        self.rotation = raw["rotation"]?.doubleValue ?? 0
        self.height = raw["height"]?.doubleValue ?? raw["wallHeight"]?.doubleValue ?? 0
        self.depth = raw["depth"]?.doubleValue ?? 0
        self.width = raw["width"]?.doubleValue ?? 0
        self.scale = raw["scale"]?.doubleValue ?? 1.0
        self.crownScale = raw["crownScale"]?.doubleValue
        self.kind = raw["kind"]?.stringValue
        self.closed = raw["closed"]?.boolValue ?? (type != "wall" && type != "kitchen")

        let matNode = raw["surface"] ?? raw["material"] ?? raw["wall"] ?? raw["boards"]?["material"] ?? raw["counter"]
        self.materialID = matNode?["id"]?.stringValue
        self.materialTint = matNode?["tint"]?.stringValue

        self.species = raw["species"]?.stringValue
        self.container = raw["container"]?.stringValue
        self.estimatedExisting = raw["estimatedExisting"]?.boolValue ?? false
        self.itemID = raw["item"]?.stringValue
        self.waterKind = raw["water"]?["kind"]?.stringValue
        self.waterDepth = raw["water"]?["depth"]?.doubleValue
        self.copingEnabled = raw["coping"]?["enabled"]?.boolValue ?? false
        self.railingEnabled = raw["railing"]?["enabled"]?.boolValue ?? false
        self.capEnabled = raw["cap"]?["enabled"]?.boolValue ?? false
        self.stepsCount = raw["steps"]?.intValue ?? (raw["stairs"]?.arrayValue?.count ?? 0) * max(1, Int(ceil((raw["height"]?.doubleValue ?? 0.6) / 0.19)))

        let gates = raw["gates"]?.arrayValue ?? []
        self.gateCount = gates.filter { $0["style"]?.stringValue != "opening" }.count
        self.gateWidthTotal = gates.reduce(0) { $0 + ($1["width"]?.doubleValue ?? 0) }
        self.fillDepth = raw["fillDepth"]?.doubleValue ?? 0.15
        self.labelText = raw["text"]?.stringValue
    }

    private static func decodePoints(_ node: JSONValue?) -> [PathPoint] {
        guard let arr = node?.arrayValue else { return [] }
        return arr.compactMap { pt in
            if let obj = pt.objectValue,
               let x = obj["x"]?.doubleValue,
               let y = obj["y"]?.doubleValue {
                return PathPoint(x: x, y: y, b: obj["b"]?.doubleValue)
            }
            if let pair = pt.arrayValue, pair.count >= 2,
               let x = pair[0].doubleValue,
               let y = pair[1].doubleValue {
                return PathPoint(x: x, y: y, b: pair.count >= 3 ? pair[2].doubleValue : nil)
            }
            return nil
        }
    }
}

/// Decoded full Landscape Logics design (from Firestore `chunks` or Field Visit `.gwnative`).
public struct ProjectDocument: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var created: Double
    public var modified: Double
    public var units: UnitsSystem
    public var info: ProjectInfo
    public var site: SiteInfo
    public var background: BackgroundImageInfo?
    public var objects: [PlanObject]
    public var cameras: [SavedCamera]
    public var prices: [String: Double]
    public var customEstimateItems: [CustomEstimateItem]
    public var fieldVisit: FieldVisitOrigin?
    public var crmRaw: JSONValue?
    public var photoDesignImageData: Data?
    public var photoDesignName: String?

    public init(
        id: String,
        name: String,
        created: Double = 0,
        modified: Double = 0,
        units: UnitsSystem = .imperial,
        info: ProjectInfo = ProjectInfo(),
        site: SiteInfo = SiteInfo(),
        background: BackgroundImageInfo? = nil,
        objects: [PlanObject] = [],
        cameras: [SavedCamera] = [],
        prices: [String: Double] = [:],
        customEstimateItems: [CustomEstimateItem] = [],
        fieldVisit: FieldVisitOrigin? = nil,
        crmRaw: JSONValue? = nil,
        photoDesignImageData: Data? = nil,
        photoDesignName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.created = created
        self.modified = modified
        self.units = units
        self.info = info
        self.site = site
        self.background = background
        self.objects = objects
        self.cameras = cameras
        self.prices = prices
        self.customEstimateItems = customEstimateItems
        self.fieldVisit = fieldVisit
        self.crmRaw = crmRaw
        self.photoDesignImageData = photoDesignImageData
        self.photoDesignName = photoDesignName
    }

    public static func decode(from data: Data) throws -> ProjectDocument {
        let root = try JSONDecoder().decode(JSONValue.self, from: data)
        guard case .object(let obj) = root else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Project JSON must be an object"))
        }
        let decoder = JSONDecoder()
        func decodeSub<T: Decodable>(_ type: T.Type, key: String) -> T? {
            guard let v = obj[key], v != .null, let d = try? JSONEncoder().encode(v) else { return nil }
            return try? decoder.decode(type, from: d)
        }

        let id = obj["id"]?.stringValue ?? UUID().uuidString
        let name = obj["name"]?.stringValue ?? "Untitled Design"
        let created = obj["created"]?.doubleValue ?? 0
        let modified = obj["modified"]?.doubleValue ?? created
        let units = UnitsSystem(rawValue: obj["units"]?.stringValue ?? "imperial") ?? .imperial
        let info = decodeSub(ProjectInfo.self, key: "info") ?? ProjectInfo()
        let site = decodeSub(SiteInfo.self, key: "site") ?? SiteInfo()
        let background = decodeSub(BackgroundImageInfo.self, key: "background")
        let objects = (obj["objects"]?.arrayValue ?? []).map { PlanObject(from: $0) }
        let cameras = decodeSub([SavedCamera].self, key: "cameras") ?? []
        let prices: [String: Double] = (obj["prices"]?.objectValue ?? [:]).compactMapValues { $0.doubleValue }
        let customItems = decodeSub([CustomEstimateItem].self, key: "customEstimateItems") ?? []
        let fieldVisit = decodeSub(FieldVisitOrigin.self, key: "fieldVisit")
        let crmRaw = obj["crm"]

        var photoData: Data?
        var photoName: String?
        if let pd = obj["photoDesign"]?.objectValue {
            photoName = pd["name"]?.stringValue
            if let imgStr = pd["image"]?.stringValue {
                photoData = Self.decodeDataURLOrBase64(imgStr)
            }
        }

        return ProjectDocument(
            id: id,
            name: name,
            created: created,
            modified: modified,
            units: units,
            info: info,
            site: site,
            background: background,
            objects: objects,
            cameras: cameras,
            prices: prices,
            customEstimateItems: customItems,
            fieldVisit: fieldVisit,
            crmRaw: crmRaw,
            photoDesignImageData: photoData,
            photoDesignName: photoName
        )
    }

    public static func decodeDataURLOrBase64(_ raw: String) -> Data? {
        if let comma = raw.firstIndex(of: ","), raw.hasPrefix("data:") {
            let b64 = String(raw[raw.index(after: comma)...])
            return Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
        }
        return Data(base64Encoded: raw, options: .ignoreUnknownCharacters)
    }

    public var requirementsText: String {
        (crmRaw?["requirements"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var crmStage: ProjectStage {
        ProjectStage(rawFlexible: crmRaw?["status"]?.stringValue ?? crmRaw?["stage"]?.stringValue)
    }

    public var crmClientID: String? {
        crmRaw?["clientId"]?.stringValue ?? crmRaw?["clientID"]?.stringValue
    }

    public var crmOptionTier: String? {
        crmRaw?["optionTier"]?.stringValue
    }

    public var crmOptionLabel: String? {
        crmRaw?["optionLabel"]?.stringValue
    }

    public var crmQuoteNumber: String? {
        crmRaw?["quoteNumber"]?.stringValue ?? crmRaw?["proposal"]?["quoteNumber"]?.stringValue
    }

    public var crmDepositPercent: Double {
        crmRaw?["depositPercent"]?.doubleValue ?? crmRaw?["proposal"]?["depositPercent"]?.doubleValue ?? 30
    }

    public var crmPaymentSchedule: String {
        crmRaw?["paymentSchedule"]?.stringValue
            ?? crmRaw?["proposal"]?["paymentSchedule"]?.stringValue
            ?? "30% deposit upon approval · 40% upon mobilization · 30% upon completion."
    }

    public var crmTerms: String {
        crmRaw?["terms"]?.stringValue
            ?? crmRaw?["proposal"]?["terms"]?.stringValue
            ?? "Pricing reflects current nursery and hardscape availability and is valid for 30 days."
    }

    public var crmFinancingAPR: Double {
        crmRaw?["financing"]?["apr"]?.doubleValue ?? crmRaw?["proposal"]?["financingAPR"]?.doubleValue ?? 8.99
    }

    public var crmFinancingTermMonths: Int {
        crmRaw?["financing"]?["termMonths"]?.intValue ?? crmRaw?["proposal"]?["financingTermMonths"]?.intValue ?? 120
    }

    public var aiSourceProjectID: String? {
        let src = crmRaw?["aiBrief"]?["sourceId"]?.stringValue
        return (src?.isEmpty == false && src != id) ? src : nil
    }

    public var savedAIOptionSets: [AIOptionSet] {
        guard let arr = crmRaw?["aiOptionSets"]?.arrayValue else {
            if let planVal = crmRaw?["aiPlan"], let data = try? JSONEncoder().encode(planVal),
               let legacy = try? JSONDecoder().decode(SavedAIPlan.self, from: data), !legacy.options.isEmpty {
                let set = AIOptionSet(
                    id: planVal["setId"]?.stringValue ?? "set-\(Int(legacy.created))",
                    created: legacy.created,
                    modified: legacy.created,
                    title: "",
                    input: legacy.input,
                    brief: legacy.brief,
                    options: legacy.options.map { AISetOption(from: $0) },
                    model: nil,
                    style: legacy.style
                )
                return [set]
            }
            return []
        }
        return arr.compactMap { node in
            guard let d = try? JSONEncoder().encode(node) else { return nil }
            return try? JSONDecoder().decode(AIOptionSet.self, from: d)
        }.sorted { $0.created > $1.created }
    }

    public var openRevisions: [String] {
        (crmRaw?["revisions"]?.arrayValue ?? []).compactMap { rev in
            guard rev["done"]?.boolValue != true else { return nil }
            return rev["title"]?.stringValue ?? rev["text"]?.stringValue
        }
    }

    public var proposalAddOns: [ProposalAddOnItem] {
        let list = crmRaw?["optionalAddOns"]?.arrayValue ?? crmRaw?["proposal"]?["addOns"]?.arrayValue ?? []
        return list.compactMap { item in
            guard let label = item["label"]?.stringValue, !label.isEmpty else { return nil }
            return ProposalAddOnItem(
                id: item["id"]?.stringValue ?? UUID().uuidString,
                label: label,
                description: item["description"]?.stringValue ?? "",
                price: item["price"]?.doubleValue ?? 0,
                included: item["selected"]?.boolValue ?? item["included"]?.boolValue ?? false
            )
        }
    }
}

public struct ProposalAddOnItem: Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var description: String
    public var price: Double
    public var included: Bool

    public init(id: String, label: String, description: String = "", price: Double, included: Bool = false) {
        self.id = id
        self.label = label
        self.description = description
        self.price = price
        self.included = included
    }
}

/// Groups a "before" design with its Good / Better / Best options (`ProjectStacks.swift`).
public enum ProjectStacks: Sendable {
    public struct Member: Equatable, Sendable {
        public var id: String
        public var name: String
        public var stackOf: String?
        public var tier: String?

        public init(id: String, name: String, stackOf: String? = nil, tier: String? = nil) {
            self.id = id
            self.name = name
            self.stackOf = stackOf
            self.tier = tier
        }
    }

    public enum Item: Equatable, Sendable {
        case single(String)
        case stack(root: String, options: [String])
    }

    public static func tierRank(_ tier: String?) -> Int {
        switch (tier ?? "").lowercased() {
        case "good": 0
        case "better": 1
        case "best": 2
        default: 3
        }
    }

    public static func group(_ sorted: [Member]) -> [Item] {
        var byID: [String: Member] = [:]
        for m in sorted where byID[m.id] == nil { byID[m.id] = m }

        func root(_ m: Member) -> String {
            var seen: Set<String> = [m.id]
            var at = m
            while let up = at.stackOf, let parent = byID[up] {
                if !seen.insert(up).inserted { return m.id }
                at = parent
            }
            return at.id
        }

        var roots: [String: String] = [:]
        var options: [String: [Member]] = [:]
        for m in sorted {
            let r = root(m)
            roots[m.id] = r
            if r != m.id { options[r, default: []].append(m) }
        }

        var out: [Item] = []
        var placed = Set<String>()
        for m in sorted {
            let r = roots[m.id] ?? m.id
            guard let opts = options[r] else {
                out.append(.single(m.id))
                continue
            }
            guard placed.insert(r).inserted else { continue }
            let ordered = opts.sorted {
                let a = tierRank($0.tier)
                let b = tierRank($1.tier)
                return a != b ? a < b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            out.append(.stack(root: r, options: ordered.map(\.id)))
        }
        return out
    }
}
