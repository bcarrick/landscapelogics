import Foundation

enum TVConfig {
    static let apiKey = "AIzaSyBEScI1v5FL1dj4bnzBAa6Z1iMUIt2DUGg"
    static let projectID = "landscape-logics"
    static let storageBucket = "landscape-logics.firebasestorage.app"
    static let googleClientID = "604835957340-duj7dean02o98b4oldabsbt021hib1j3.apps.googleusercontent.com"
    static let publicShareOrigin = "https://landscape-logics.web.app"
    static let appGroup = "group.com.brettcarrick.landscapelogics.tv.mai"
}

enum FirestoreValue: Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([FirestoreValue]), object([String: FirestoreValue])

    var string: String? { if case .string(let value) = self { value } else { nil } }
    var number: Double? { if case .number(let value) = self { value } else { nil } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    subscript(key: String) -> FirestoreValue? {
        if case .object(let value) = self { return value[key] }
        return nil
    }

    static func decode(_ raw: Any) -> FirestoreValue? {
        guard let typed = raw as? [String: Any], let kind = typed.keys.first else { return nil }
        switch kind {
        case "nullValue": return .null
        case "booleanValue": return (typed[kind] as? Bool).map(Self.bool)
        case "integerValue":
            return (typed[kind] as? String).flatMap(Double.init).map(Self.number)
        case "doubleValue":
            if let value = typed[kind] as? Double { return .number(value) }
            return (typed[kind] as? String).flatMap(Double.init).map(Self.number)
        case "stringValue", "timestampValue", "referenceValue", "bytesValue":
            return (typed[kind] as? String).map(Self.string)
        case "mapValue":
            let fields = (typed[kind] as? [String: Any])?["fields"]
            return .object(decodeFields(fields))
        case "arrayValue":
            let values = (typed[kind] as? [String: Any])?["values"] as? [Any] ?? []
            return .array(values.compactMap(decode))
        default: return nil
        }
    }

    static func decodeFields(_ raw: Any?) -> [String: FirestoreValue] {
        (raw as? [String: Any] ?? [:]).compactMapValues(decode)
    }

    static func plain(_ value: FirestoreValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value): return value
        case .string(let value): return value
        case .array(let values): return values.map(Self.plain)
        case .object(let fields): return fields.mapValues(Self.plain)
        }
    }

    static func date(_ value: FirestoreValue?) -> Date? {
        guard let string = value?.string else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string) ?? {
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: string)
        }()
    }
}

struct FirebaseSession: Codable, Equatable, Sendable {
    var uid: String
    var email: String
    var displayName: String
    var idToken: String
    var refreshToken: String
    var expiresAt: Date

    func expiresSoon(now: Date = Date(), margin: TimeInterval = 300) -> Bool {
        expiresAt.timeIntervalSince(now) < margin
    }
}

struct TVProject: Identifiable, Hashable {
    let id: String
    var name: String
    var modified: Date
    var stage: PipelineStage
    var clientID: String
    var clientName: String
    var address: String
    var notes: String
    var requirements: String
    var version: Double
    var chunks: Int
    var projectJSON: Data?
    var sitePlanImage: Data? = nil
    var media: [MediaAsset] = []
    var fieldBriefs: [String] = []
    var fieldPhotoIDs: [String] = []
    var isUnread = false

    var firstImage: MediaAsset? { media.first { $0.isImage } }
}

struct Client: Identifiable, Hashable {
    let id: String
    var name: String
    var email: String
    var phone: String
    var address: String
    var notes: String
    var requirements: String
}

struct Lead: Identifiable, Hashable {
    let id: String
    var name: String
    var address: String
    var summary: String
    var service: String
    var message: String
    var receivedAt: Date?
    var status: String
    var unread: Bool
    var photos: [String]
}

struct FieldVisit: Identifiable, Hashable {
    let id: String
    var title: String
    var projectID: String
    var revision: Int
    var seenRevision: Int
    var updatedAt: Date?
    var packageID: String
    var bytes: Int
    var unread: Bool
}

struct MediaAsset: Identifiable, Hashable {
    let id: String
    var projectID: String
    var name: String
    var kind: String
    var contentType: String
    var created: Date
    var width: Int?
    var height: Int?
    var url: URL?
    var isBefore = false

    var isImage: Bool { contentType.hasPrefix("image/") }
    var isRender: Bool { kind == "image" && !isBefore }
}

struct ProposalOption: Identifiable, Hashable {
    let id: String
    var label: String
    var tier: String
    var total: Double?
    var categories: [EstimateLine]
    var highlights: [String]

    var calculatedTotal: Double { categories.reduce(0) { $0 + $1.quantity * $1.unitPrice } }
}

struct EstimateLine: Identifiable, Hashable {
    let id: String
    var label: String
    var category: String
    var quantity: Double
    var unit: String
    var unitPrice: Double
}

struct Proposal: Identifiable, Hashable {
    let id: String
    var clientID: String
    var title: String
    var clientName: String
    var message: String
    var options: [ProposalOption]
    var approvedOptionID: String?
    var feedback: [String]
    var url: URL
}

enum PipelineStage: String, CaseIterable, Identifiable {
    case newLead, siteVisit, designing, proposalSent, approved, inConstruction, completed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newLead: "New Lead"
        case .siteVisit: "Site Visit"
        case .designing: "Designing"
        case .proposalSent: "Proposal Sent"
        case .approved: "Approved"
        case .inConstruction: "In Construction"
        case .completed: "Completed"
        }
    }
}

struct CatalogItem: Identifiable, Hashable {
    let id: String
    var name: String
    var botanicalName: String
    var category: String
    var description: String
    var height: Double?
    var spread: Double?
    var sun: String?
    var zones: [Int]
    var color: String?

    var sizeDescription: String {
        guard let height else { return "Sized by design" }
        if let spread { return String(format: "%.1f × %.1f m mature", height, spread) }
        return String(format: "%.1f m mature", height)
    }
}

enum CatalogLoader {
    static func load() -> [CatalogItem] {
        var items: [CatalogItem] = []
        if let url = Bundle.main.url(forResource: "plants", withExtension: "json", subdirectory: "Catalog"),
           let data = try? Data(contentsOf: url),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for raw in json["plants"] as? [[String: Any]] ?? [] {
                guard let id = raw["id"] as? String else { continue }
                items.append(CatalogItem(
                    id: "plant-\(id)", name: raw["common"] as? String ?? id,
                    botanicalName: raw["botanical"] as? String ?? "",
                    category: raw["category"] as? String ?? "Plant",
                    description: (raw["form"] as? String ?? "Landscape plant").capitalized,
                    height: raw["height"] as? Double, spread: raw["spread"] as? Double,
                    sun: raw["sun"] as? String, zones: (raw["zones"] as? [Double] ?? []).map(Int.init), color: nil
                ))
            }
        }
        for name in ["items", "materials"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Catalog"),
                  let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { continue }
            for raw in json {
                guard let id = raw["id"] as? String ?? (raw["def"] as? [String: Any])?["id"] as? String else { continue }
                let def = raw["def"] as? [String: Any] ?? raw
                items.append(CatalogItem(
                    id: "\(name)-\(id)", name: def["name"] as? String ?? id,
                    botanicalName: "", category: def["category"] as? String ?? name.capitalized,
                    description: (def["tags"] as? [String])?.joined(separator: " · ") ?? "Landscape \(name)",
                    height: nil, spread: nil, sun: nil, zones: [], color: def["color"] as? String
                ))
            }
        }
        return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

enum TVParsers {
    static func visitBriefPhotoNumbers(_ text: String) -> [Int] {
        let regex = try! NSRegularExpression(pattern: #"\bphoto(?:s)?\s*#?\s*(\d+(?:(?:\s*(?:,|&|and|to|-)\s*)#?\d+)*)"#, options: .caseInsensitive)
        var numbers: [Int] = []
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in regex.matches(in: text, range: range) {
            guard let valueRange = Range(match.range(at: 1), in: text) else { continue }
            for token in text[valueRange].split(whereSeparator: { !$0.isNumber }) {
                if let number = Int(token), !numbers.contains(number) { numbers.append(number) }
            }
        }
        return numbers
    }

    static func presentationFiltered(_ project: TVProject, enabled: Bool) -> TVProject {
        var copy = project
        if enabled {
            copy.notes = ""
            copy.isUnread = false
        }
        return copy
    }

    static func photoMapping(line: String, ids: [String]) -> [MediaAsset] {
        visitBriefPhotoNumbers(line).compactMap { number in
            guard number >= 1, number <= ids.count else { return nil }
            let id = ids[number - 1]
            return MediaAsset(id: id, projectID: "", name: "Photo \(number)", kind: "photo", contentType: "image/jpeg", created: .distantPast, width: nil, height: nil, url: nil)
        }
    }

    static func proposalTotals(_ options: [ProposalOption]) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0.total ?? $0.calculatedTotal) })
    }
}
