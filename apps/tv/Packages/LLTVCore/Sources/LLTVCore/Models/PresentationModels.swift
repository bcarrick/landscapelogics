import Foundation

// MARK: - Client Presentation Mode Filtering

public struct PresentationPreferences: Codable, Equatable, Sendable {
    public var defaultPresentationMode: Bool
    public var hidePricesInPresentation: Bool
    public var units: UnitsSystem
    public var ambientSlideSeconds: Double
    public var ambientShowCaptions: Bool

    public init(
        defaultPresentationMode: Bool = false,
        hidePricesInPresentation: Bool = false,
        units: UnitsSystem = .imperial,
        ambientSlideSeconds: Double = 9,
        ambientShowCaptions: Bool = true
    ) {
        self.defaultPresentationMode = defaultPresentationMode
        self.hidePricesInPresentation = hidePricesInPresentation
        self.units = units
        self.ambientSlideSeconds = ambientSlideSeconds
        self.ambientShowCaptions = ambientShowCaptions
    }

    public static let storageKey = "lltv.presentationPreferences"
}

/// Pure, testable filter ensuring internal margins, private notes, follow-ups, and lead pipeline chrome
/// never leak onto a 4K TV while Client Presentation Mode is active.
public struct PresentationFilter: Equatable, Sendable {
    public let isClientPresentationMode: Bool
    public let hidePrices: Bool

    public init(isClientPresentationMode: Bool, hidePrices: Bool = false) {
        self.isClientPresentationMode = isClientPresentationMode
        self.hidePrices = hidePrices
    }

    public var showsLeadPipelineChrome: Bool { !isClientPresentationMode }
    public var showsInternalMarginsAndUnitRates: Bool { !isClientPresentationMode }
    public var showsPrivateNotes: Bool { !isClientPresentationMode }
    public var showsFollowUpReminders: Bool { !isClientPresentationMode }
    public var showsUnreadBadges: Bool { !isClientPresentationMode }
    public var showsClientFacingTotals: Bool { !hidePrices }

    public func visibleProjectMeta(_ meta: ProjectMeta) -> ProjectMeta {
        guard isClientPresentationMode else { return meta }
        var copy = meta
        copy.followUpDate = nil
        copy.followUpNote = nil
        copy.pendingRevisions = nil
        copy.clientPhone = nil
        copy.clientEmail = nil
        if hidePrices {
            copy.estimateTotal = nil
        }
        return copy
    }

    public func visibleNotes(projectNotes: String, clientNotes: String) -> String? {
        guard showsPrivateNotes else { return nil }
        let combined = [projectNotes, clientNotes]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return combined.isEmpty ? nil : combined.joined(separator: "\n\n")
    }

    public func visibleEstimateLine(_ line: EstimateLine) -> VisibleEstimateLine {
        VisibleEstimateLine(
            id: line.id,
            label: line.label,
            category: line.category,
            qty: line.qty,
            unit: line.unit,
            unitPrice: showsInternalMarginsAndUnitRates ? line.unitPrice : nil,
            total: showsClientFacingTotals ? line.total : nil
        )
    }
}

public struct VisibleEstimateLine: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let category: String
    public let qty: Double
    public let unit: String
    public let unitPrice: Double?
    public let total: Double?
}

// MARK: - Smart Data & Proposal Calculations (ported from GroundworkCore/Data/SmartData.swift)

public struct PriceDef: Equatable, Sendable {
    public let key: String
    public let label: String
    public let unit: String
    public let price: Double
}

public struct EstimateLine: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { key }
    public let key: String
    public let label: String
    public let qty: Double
    public let unit: String
    public let unitPrice: Double
    public let total: Double
    public let category: String

    public init(key: String, label: String, qty: Double, unit: String, unitPrice: Double, total: Double, category: String) {
        self.key = key
        self.label = label
        self.qty = qty
        self.unit = unit
        self.unitPrice = unitPrice
        self.total = total
        self.category = category
    }
}

public struct CategoryBreakdown: Equatable, Identifiable, Sendable {
    public var id: String { category }
    public let category: String
    public let displayName: String
    public let lines: [EstimateLine]
    public let subtotal: Double
}

public struct PlantScheduleEntry: Equatable, Identifiable, Sendable {
    public var id: String { "\(speciesID)|\(container)" }
    public let speciesID: String
    public let commonName: String
    public let botanicalName: String
    public let container: String
    public let count: Int
    public let foliageHex: String
    public let sunLabel: String
    public let zoneLabel: String
}

public struct ZoneTakeoffSummary: Equatable, Sendable {
    public let lotAreaSqFt: Double
    public let houseAreaSqFt: Double
    public let hardscapeAreaSqFt: Double
    public let plantingBedAreaSqFt: Double
    public let lawnAreaSqFt: Double
    public let waterAreaSqFt: Double
    public let deckAreaSqFt: Double
    public let wallLinearFeet: Double
    public let fenceLinearFeet: Double
    public let plantCount: Int
    public let lightFixtureCount: Int
    public let outdoorItemCount: Int
}

public enum SmartDataCalculator: Sendable {
    public static let metersPerFoot: Double = 0.3048
    public static let sqMetersPerSqFoot: Double = 0.3048 * 0.3048
    public static let cubicMetersPerCubicYard: Double = 0.764555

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
        PriceDef(key: "plant:small", label: "Plants, 1-3 gal", unit: "ea", price: 25),
        PriceDef(key: "plant:medium", label: "Plants, 5-7 gal", unit: "ea", price: 65),
        PriceDef(key: "plant:large", label: "Plants, 15 gal", unit: "ea", price: 180),
        PriceDef(key: "plant:tree", label: "Trees, box / B&B", unit: "ea", price: 650),
        PriceDef(key: "light:fixture", label: "Light fixture (installed)", unit: "ea", price: 285),
        PriceDef(key: "object:allowance", label: "Furnishings / fixtures allowance", unit: "ea", price: 0),
    ]

    public static func polygonArea(_ points: [PathPoint]) -> Double {
        guard points.count >= 3 else { return 0 }
        var sum = 0.0
        for i in points.indices {
            let a = points[i]
            let b = points[(i + 1) % points.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) * 0.5
    }

    public static func shapeArea(_ points: [PathPoint], holes: [[PathPoint]] = []) -> Double {
        let outer = polygonArea(points)
        let inner = holes.reduce(0.0) { $0 + polygonArea($1) }
        return max(0, outer - inner)
    }

    public static func pathLength(_ points: [PathPoint], closed: Bool) -> Double {
        guard points.count >= 2 else { return 0 }
        let count = closed ? points.count : points.count - 1
        var total = 0.0
        for i in 0..<count {
            let a = points[i]
            let b = points[(i + 1) % points.count]
            total += hypot(b.x - a.x, b.y - a.y)
        }
        return total
    }

    private static func hardscapePriceKey(_ obj: PlanObject, catalog: NativeCatalog) -> String {
        switch obj.kind {
        case "lawn": return "hardscape:lawn"
        case "bed": return "hardscape:mulch"
        case "gravel": return "hardscape:gravel"
        default:
            let cat = obj.materialID.flatMap { catalog.material($0)?.category }
            if cat == "concrete" { return "hardscape:concrete" }
            if cat == "natural-stone" || cat == "tile" { return "hardscape:stone" }
            return "hardscape:pavers"
        }
    }

    public static func estimate(_ project: ProjectDocument, catalog: NativeCatalog = .shared) -> [EstimateLine] {
        var qty: [String: Double] = [:]
        func add(_ k: String, _ v: Double) {
            if v > 0 { qty[k, default: 0] += v }
        }

        for obj in project.objects where !obj.hidden {
            switch obj.type {
            case "hardscape":
                let areaSqFt = shapeArea(obj.points, holes: obj.holes) / sqMetersPerSqFoot
                if let wk = obj.waterKind {
                    add("water:\(wk)", wk == "spa" ? 1 : areaSqFt)
                } else {
                    add(hardscapePriceKey(obj, catalog: catalog), areaSqFt)
                }
                if obj.copingEnabled {
                    add("hardscape:coping", pathLength(obj.points, closed: true) / metersPerFoot)
                }
            case "deck":
                add("deck:surface", shapeArea(obj.points, holes: obj.holes) / sqMetersPerSqFoot)
                if obj.railingEnabled {
                    add("deck:railing", pathLength(obj.points, closed: true) / metersPerFoot)
                }
                if obj.stepsCount > 0 {
                    add("stairs:step", Double(obj.stepsCount))
                }
            case "wall":
                let lenM = max(0, pathLength(obj.points, closed: obj.closed) - obj.gateWidthTotal)
                if obj.kind == "fence" || obj.kind == "railing" {
                    add("fence:lf", lenM / metersPerFoot)
                    add("fence:gate", Double(obj.gateCount))
                } else if obj.kind != "hedge" {
                    add("wall:face", (lenM * obj.height) / sqMetersPerSqFoot)
                    if obj.capEnabled { add("wall:cap", lenM / metersPerFoot) }
                    add("fence:gate", Double(obj.gateCount))
                }
            case "planter":
                let perimM = pathLength(obj.points, closed: true)
                let areaM2 = shapeArea(obj.points, holes: obj.holes)
                add("planter:wall", (perimM * abs(obj.height)) / sqMetersPerSqFoot)
                add("planter:fill", (areaM2 * max(0.05, abs(obj.height) - obj.fillDepth)) / cubicMetersPerCubicYard)
            case "pergola":
                add("pergola:area", shapeArea(obj.points) / sqMetersPerSqFoot)
            case "kitchen":
                add("kitchen:lf", pathLength(obj.points, closed: false) / metersPerFoot)
            case "stairs":
                add("stairs:step", Double(max(1, obj.stepsCount)))
            case "plant" where !obj.estimatedExisting:
                let c = obj.container ?? "3gal"
                if c.contains("box") || c == "bb" {
                    add("plant:tree", 1)
                } else if c == "15gal" {
                    add("plant:large", 1)
                } else if c == "5gal" || c == "7gal" {
                    add("plant:medium", 1)
                } else {
                    add("plant:small", 1)
                }
            case "item":
                let isLight = obj.itemID.flatMap { catalog.item($0)?.isLight } ?? false
                add(isLight ? "light:fixture" : "object:allowance", 1)
            case "stringLights":
                add("light:fixture", 1)
            default:
                break
            }
        }

        var lines: [EstimateLine] = []
        for def in defaultPrices {
            guard let q = qty[def.key], q > 0 else { continue }
            let price = project.prices[def.key] ?? def.price
            let rq = def.unit == "ea" ? q.rounded() : (q * 10).rounded() / 10
            let cat = String(def.key.split(separator: ":").first ?? "other")
            lines.append(EstimateLine(key: def.key, label: def.label, qty: rq, unit: def.unit, unitPrice: price, total: rq * price, category: cat))
        }
        for item in project.customEstimateItems {
            let price = project.prices[item.id] ?? item.price
            lines.append(EstimateLine(key: item.id, label: item.label, qty: item.quantity, unit: item.unit, unitPrice: price, total: price * item.quantity, category: "custom"))
        }
        return lines.sorted { ($0.category, $0.label) < ($1.category, $1.label) }
    }

    public static func groupedCategories(_ lines: [EstimateLine]) -> [CategoryBreakdown] {
        let names: [String: String] = [
            "hardscape": "Hardscape & Surfacing",
            "plant": "Plants & Trees",
            "wall": "Walls & Masonry",
            "fence": "Fences & Gates",
            "deck": "Decks & Carpentry",
            "pergola": "Pergolas & Shade",
            "kitchen": "Outdoor Kitchen",
            "water": "Water Features",
            "light": "Landscape Lighting",
            "planter": "Planters & Soil",
            "stairs": "Steps & Transitions",
            "object": "Furnishings & Accents",
            "custom": "Custom Scope & Labor",
        ]
        let grouped = Dictionary(grouping: lines, by: \.category)
        return grouped.keys.sorted().map { key in
            let catLines = grouped[key] ?? []
            let subtotal = catLines.reduce(0.0) { $0 + $1.total }
            return CategoryBreakdown(category: key, displayName: names[key] ?? key.capitalized, lines: catLines, subtotal: subtotal)
        }
    }

    public static func plantSchedule(_ project: ProjectDocument, catalog: NativeCatalog = .shared) -> [PlantScheduleEntry] {
        var counts: [String: (species: String, container: String, count: Int)] = [:]
        for obj in project.objects where !obj.hidden && obj.type == "plant" {
            let sp = obj.species ?? "unknown"
            let c = obj.container ?? "3gal"
            let key = "\(sp)|\(c)"
            if var existing = counts[key] {
                existing.count += 1
                counts[key] = existing
            } else {
                counts[key] = (sp, c, 1)
            }
        }
        return counts.values.map { item in
            let def = catalog.plant(item.species)
            return PlantScheduleEntry(
                speciesID: item.species,
                commonName: def?.common ?? item.species.replacingOccurrences(of: "-", with: " ").capitalized,
                botanicalName: def?.botanical ?? "",
                container: catalog.container(item.container)?.label ?? item.container,
                count: item.count,
                foliageHex: def?.foliage ?? "#4C7535",
                sunLabel: def?.sunLabel ?? "Full Sun",
                zoneLabel: def?.zoneRangeLabel ?? ""
            )
        }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.commonName < $1.commonName }
    }

    public static func zoneTakeoff(_ project: ProjectDocument, catalog: NativeCatalog = .shared) -> ZoneTakeoffSummary {
        let lotSqFt = max(0, (project.site.width * project.site.depth) / sqMetersPerSqFoot)
        var houseSqFt = 0.0
        var hardscapeSqFt = 0.0
        var bedSqFt = 0.0
        var lawnSqFt = 0.0
        var waterSqFt = 0.0
        var deckSqFt = 0.0
        var wallLF = 0.0
        var fenceLF = 0.0
        var plants = 0
        var lights = 0
        var items = 0

        for obj in project.objects where !obj.hidden {
            switch obj.type {
            case "house":
                houseSqFt += shapeArea(obj.points) / sqMetersPerSqFoot
            case "hardscape":
                let a = shapeArea(obj.points, holes: obj.holes) / sqMetersPerSqFoot
                if obj.waterKind != nil { waterSqFt += a }
                else if obj.kind == "bed" { bedSqFt += a }
                else if obj.kind == "lawn" { lawnSqFt += a }
                else { hardscapeSqFt += a }
            case "deck":
                deckSqFt += shapeArea(obj.points, holes: obj.holes) / sqMetersPerSqFoot
            case "wall":
                let lf = pathLength(obj.points, closed: obj.closed) / metersPerFoot
                if obj.kind == "fence" || obj.kind == "railing" { fenceLF += lf } else { wallLF += lf }
            case "plant":
                plants += 1
            case "item":
                if obj.itemID.flatMap({ catalog.item($0)?.isLight }) == true { lights += 1 } else { items += 1 }
            case "stringLights":
                lights += 1
            default:
                break
            }
        }
        return ZoneTakeoffSummary(
            lotAreaSqFt: lotSqFt,
            houseAreaSqFt: houseSqFt,
            hardscapeAreaSqFt: hardscapeSqFt,
            plantingBedAreaSqFt: bedSqFt,
            lawnAreaSqFt: lawnSqFt,
            waterAreaSqFt: waterSqFt,
            deckAreaSqFt: deckSqFt,
            wallLinearFeet: wallLF,
            fenceLinearFeet: fenceLF,
            plantCount: plants,
            lightFixtureCount: lights,
            outdoorItemCount: items
        )
    }

    /// Standard monthly loan amortization payment for proposal financing preview.
    public static func monthlyFinancingPayment(principal: Double, aprPercent: Double, months: Int) -> Double {
        guard principal > 0, months > 0 else { return 0 }
        let r = (aprPercent / 100.0) / 12.0
        if r <= 0 { return principal / Double(months) }
        let factor = pow(1 + r, Double(months))
        return principal * (r * factor) / (factor - 1)
    }

    public static func formatCurrency(_ amount: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: amount.rounded())) ?? "$\(Int(amount.rounded()))"
    }
}

// MARK: - AI Routing Preferences & Status

public enum AIRoute: String, CaseIterable, Codable, Sendable {
    case gemini, local
    public var label: String { self == .gemini ? "Vertex AI Gemini" : "Local AI Endpoint" }
}

public enum AIReasoningEffort: String, CaseIterable, Codable, Sendable {
    case low, medium, high
    public var label: String { rawValue.capitalized }
}

public enum AIFeature: String, CaseIterable, Identifiable, Codable, Sendable {
    case designGenerate, summarizeNotes, leadRead, leadDraft, leadReplyDraft
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .designGenerate: "Design & Proposals"
        case .summarizeNotes: "Field Note Summaries"
        case .leadRead: "Website Lead Reading"
        case .leadDraft: "Lead Concept Drafts"
        case .leadReplyDraft: "Homeowner Reply Drafts"
        }
    }

    public var defaultLocalModel: String {
        switch self {
        case .designGenerate, .leadDraft: "big"
        case .summarizeNotes, .leadRead, .leadReplyDraft: "fast"
        }
    }
}

public struct AIFeatureRoute: Equatable, Sendable {
    public var route: AIRoute
    public var geminiModel: String
    public var localModel: String

    public init(route: AIRoute, geminiModel: String, localModel: String) {
        self.route = route
        self.geminiModel = geminiModel
        self.localModel = localModel
    }
}

public struct AIRoutingPreferences: Equatable, Sendable {
    public var fallbackToGemini: Bool
    public var localTimeoutMs: Int
    public var localReasoningEffort: AIReasoningEffort
    public var features: [AIFeature: AIFeatureRoute]
    public var modified: Double

    public static var defaults: AIRoutingPreferences {
        AIRoutingPreferences(
            fallbackToGemini: true,
            localTimeoutMs: 45_000,
            localReasoningEffort: .low,
            features: Dictionary(uniqueKeysWithValues: AIFeature.allCases.map {
                ($0, AIFeatureRoute(route: .gemini, geminiModel: "auto", localModel: $0.defaultLocalModel))
            }),
            modified: 0
        )
    }

    public func route(for feature: AIFeature) -> AIFeatureRoute {
        features[feature] ?? AIRoutingPreferences.defaults.features[feature]!
    }

    public static func parse(_ fields: [String: JSONValue]?) -> AIRoutingPreferences {
        var out = defaults
        guard let fields else { return out }
        if let b = fields["fallbackToGemini"]?.boolValue { out.fallbackToGemini = b }
        if let t = fields["localTimeoutMs"]?.intValue { out.localTimeoutMs = min(120_000, max(5_000, t)) }
        if let e = fields["localReasoningEffort"]?.stringValue.flatMap(AIReasoningEffort.init(rawValue:)) { out.localReasoningEffort = e }
        if let m = fields["modified"]?.doubleValue { out.modified = m }
        if let rows = fields["features"]?.objectValue {
            for feature in AIFeature.allCases {
                guard let row = rows[feature.rawValue]?.objectValue else { continue }
                var r = out.route(for: feature)
                if let route = row["route"]?.stringValue.flatMap(AIRoute.init(rawValue:)) { r.route = route }
                if let gm = row["geminiModel"]?.stringValue, !gm.isEmpty { r.geminiModel = gm }
                if let lm = row["localModel"]?.stringValue, !lm.isEmpty { r.localModel = lm }
                out.features[feature] = r
            }
        }
        return out
    }
}

public struct AILocalEndpointStatus: Equatable, Sendable {
    public var configured: Bool
    public var baseUrl: String?
    public var keySet: Bool
    public var last4: String?

    public static let none = AILocalEndpointStatus(configured: false, baseUrl: nil, keySet: false, last4: nil)

    public init(configured: Bool, baseUrl: String?, keySet: Bool, last4: String?) {
        self.configured = configured
        self.baseUrl = baseUrl
        self.keySet = keySet
        self.last4 = last4
    }
}

public struct AIRoutingTestResult: Equatable, Sendable {
    public struct Probe: Equatable, Sendable {
        public var ok: Bool
        public var model: String
        public var latencyMs: Double
        public var error: String?
    }

    public var localConfigured: Bool
    public var models: [String]
    public var local: Probe?
    public var gemini: Probe?
}

// MARK: - Top Shelf Shared Payload (App Group)

public struct TopShelfSharedItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var stageLabel: String
    public var estimateLabel: String?
    public var imageFileName: String?
    public var modified: Double

    public init(
        id: String,
        title: String,
        subtitle: String,
        stageLabel: String,
        estimateLabel: String? = nil,
        imageFileName: String? = nil,
        modified: Double
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.stageLabel = stageLabel
        self.estimateLabel = estimateLabel
        self.imageFileName = imageFileName
        self.modified = modified
    }
}

public enum TopShelfSharedStore: Sendable {
    public static let manifestFileName = "topshelf-projects.json"

    public static func containerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CloudConfig.appGroupIdentifier)
    }

    public static func save(_ items: [TopShelfSharedItem], thumbnails: [String: Data] = [:]) {
        guard let root = containerURL() else { return }
        let mediaDir = root.appendingPathComponent("TopShelfImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        var updated: [TopShelfSharedItem] = []
        for var item in items.prefix(12) {
            if let imgData = thumbnails[item.id] {
                let fileName = "\(item.id).jpg"
                let fileURL = mediaDir.appendingPathComponent(fileName)
                if (try? imgData.write(to: fileURL, options: .atomic)) != nil {
                    item.imageFileName = fileName
                }
            }
            updated.append(item)
        }
        if let data = try? JSONEncoder().encode(updated) {
            try? data.write(to: root.appendingPathComponent(manifestFileName), options: .atomic)
        }
    }

    public static func load() -> [TopShelfSharedItem] {
        guard let root = containerURL(),
              let data = try? Data(contentsOf: root.appendingPathComponent(manifestFileName)),
              let items = try? JSONDecoder().decode([TopShelfSharedItem].self, from: data) else {
            return []
        }
        return items
    }

    public static func imageURL(for fileName: String) -> URL? {
        guard let root = containerURL() else { return nil }
        let url = root.appendingPathComponent("TopShelfImages", isDirectory: true).appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
