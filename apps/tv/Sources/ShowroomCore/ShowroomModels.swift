import Foundation

public indirect enum FirestoreValue: Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: FirestoreValue])
    case array([FirestoreValue])
    case null

    public static func decode(_ raw: Any) -> FirestoreValue? {
        guard let typed = raw as? [String: Any], let (kind, value) = typed.first else { return nil }
        switch kind {
        case "nullValue": return .null
        case "stringValue", "timestampValue", "referenceValue", "bytesValue":
            return (value as? String).map(FirestoreValue.string)
        case "booleanValue": return (value as? Bool).map(FirestoreValue.bool)
        case "integerValue", "doubleValue":
            if let text = value as? String, let number = Double(text) { return .number(number) }
            return (value as? NSNumber).map { .number($0.doubleValue) }
        case "mapValue":
            let fields = (value as? [String: Any])?["fields"] as? [String: Any] ?? [:]
            return .object(fields.compactMapValues(decode))
        case "arrayValue":
            let values = (value as? [String: Any])?["values"] as? [Any] ?? []
            return .array(values.compactMap(decode))
        default: return nil
        }
    }

    public var string: String? { if case .string(let value) = self { value } else { nil } }
    public var number: Double? { if case .number(let value) = self { value } else { nil } }
    public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var object: [String: FirestoreValue]? { if case .object(let value) = self { value } else { nil } }
    public var array: [FirestoreValue]? { if case .array(let value) = self { value } else { nil } }

    public var date: Date? {
        guard let string else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = formatter.date(from: string) { return value }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}

public struct FirestoreDocument: Equatable, Sendable, Identifiable {
    public let id: String
    public let fields: [String: FirestoreValue]
    public init(id: String, fields: [String: FirestoreValue]) { self.id = id; self.fields = fields }
}

public struct ProjectCard: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let address: String
    public let clientName: String
    public let stage: String
    public let estimate: Double?
    public let objectCount: Int
    public let modified: Date?

    public init(document: FirestoreDocument) {
        let meta = document.fields["meta"]?.object ?? [:]
        id = document.id
        name = meta["name"]?.string?.nilIfEmpty ?? "Untitled project"
        address = meta["address"]?.string ?? ""
        clientName = meta["client"]?.string ?? meta["clientName"]?.string ?? ""
        stage = meta["stage"]?.string ?? "Designing"
        estimate = meta["estimate"]?.number ?? meta["total"]?.number
        objectCount = Int(meta["objects"]?.number ?? 0)
        modified = document.fields["modified"]?.number.map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

public struct ClientCard: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let email: String
    public let address: String
    public let requirements: String
    public let notes: String

    public init(document: FirestoreDocument) {
        let record = document.fields["rec"]?.object ?? [:]
        id = document.id
        name = record["name"]?.string?.nilIfEmpty ?? "Unnamed client"
        email = record["email"]?.string ?? ""
        address = record["address"]?.string ?? ""
        requirements = record["requirements"]?.string ?? ""
        notes = record["notes"]?.string ?? ""
    }
}

public struct LeadCard: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let email: String
    public let address: String
    public let status: String
    public let summary: String
    public let request: String
    public let createdAt: Date?

    public init(document: FirestoreDocument) {
        let ai = document.fields["ai"]?.object ?? [:]
        id = document.id
        name = document.fields["name"]?.string ?? document.fields["fullName"]?.string ?? "New lead"
        email = document.fields["email"]?.string ?? ""
        address = ai["address"]?.string ?? document.fields["address"]?.string ?? ""
        status = document.fields["status"]?.string ?? "new"
        summary = ai["summary"]?.string ?? ""
        request = document.fields["message"]?.string ?? document.fields["request"]?.string ?? ""
        createdAt = document.fields["createdAt"]?.date ?? document.fields["created"]?.number.map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

public struct FieldVisitCard: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let revision: Int
    public let projectID: String
    public let packageID: String
    public let updatedAt: Date?
    public let unread: Bool
    public var linkedProjectID: String? { projectID.isEmpty ? nil : projectID }

    public init?(document: FirestoreDocument, unreadSince: Date = Date(timeIntervalSince1970: 1_797_724_800)) {
        let fields = document.fields
        guard fields["schemaVersion"]?.number == 1,
              let title = fields["title"]?.string,
              let revision = fields["revision"]?.number.map(Int.init), revision > 0,
              let projectID = fields["projectId"]?.string,
              let packageID = fields["packageId"]?.string,
              Self.safeSegment(document.id), Self.safeSegment(packageID),
              projectID.isEmpty || Self.safeSegment(projectID) else { return nil }
        self.id = document.id
        self.title = title.isEmpty ? "Field visit" : title
        self.revision = revision
        self.projectID = projectID
        self.packageID = packageID
        self.updatedAt = fields["updatedAt"]?.date
        let seen = Int(fields["seenRevision"]?.number ?? 0)
        unread = seen < revision && (updatedAt.map { $0 >= unreadSince } ?? true)
    }

    public static func safeSegment(_ value: String) -> Bool {
        (1...200).contains(value.count) && value != "." && value != ".." && value.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0))
        }
    }
}

public struct FieldSummaryCard: Equatable, Sendable, Identifiable {
    public let id: String
    public let visitID: String
    public let text: String
    public let reviewedAt: Date?
    public init(document: FirestoreDocument) {
        id = document.id
        visitID = document.fields["visitId"]?.string ?? ""
        text = document.fields["text"]?.string ?? ""
        reviewedAt = document.fields["reviewedAt"]?.date
    }
}

public struct ShareOptionCard: Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let tier: String
    public let total: Double?
    public let highlights: [String]
}

public struct ProposalCard: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let clientName: String
    public let updatedAt: Date?
    public let url: URL
    public let revoked: Bool
    public let showPrices: Bool
    public let decisionKind: String?
    public let decisionOptionID: String?
    public let decisionUpdatedAt: Date?
    public let feedback: [String]
    public let options: [ShareOptionCard]

    public init?(document: FirestoreDocument, feedback: [String] = []) {
        let fields = document.fields
        guard fields["ownerUid"]?.string != nil,
              let share = URL(string: "https://landscape-logics.web.app/p/\(document.id)") else { return nil }
        id = document.id
        title = fields["title"]?.string?.nilIfEmpty ?? "Proposal"
        clientName = fields["clientName"]?.string ?? ""
        updatedAt = fields["updatedAt"]?.number.map { Date(timeIntervalSince1970: $0 / 1000) }
        url = share
        revoked = fields["revoked"]?.bool ?? false
        showPrices = fields["showPrices"]?.bool ?? true
        let decision = fields["decision"]?.object ?? [:]
        decisionKind = decision["kind"]?.string
        decisionOptionID = decision["optionId"]?.string
        decisionUpdatedAt = decision["updatedAt"]?.number.map { Date(timeIntervalSince1970: $0 / 1000) }
        options = (fields["options"]?.array ?? []).compactMap { value in
            guard let row = value.object, let optionID = row["id"]?.string else { return nil }
            let highlights = (row["highlights"]?.array ?? []).compactMap { item -> String? in
                guard let h = item.object else { return nil }
                let label = h["label"]?.string ?? ""
                let quantity = h["qty"]?.number ?? 0
                let unit = h["unit"]?.string ?? ""
                guard !label.isEmpty else { return nil }
                return "\(label) · \(quantity.formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
            }
            return ShareOptionCard(id: optionID, label: row["label"]?.string ?? "Option", tier: row["tier"]?.string ?? "custom",
                                  total: row["total"]?.number, highlights: highlights)
        }
        self.feedback = feedback
    }
}

public struct RoutingSummary: Equatable, Sendable {
    public let feature: String
    public let route: String
    public let model: String
}

public struct AccountSettingsSummary: Equatable, Sendable {
    public let featureToggles: [String: Bool]
    public let routes: [RoutingSummary]
    public let fallbackToGemini: Bool
    public let localTimeoutMilliseconds: Int

    public static let featureLabels: [(String, String)] = [
        ("propertyCapture", "Property capture"), ("presentation", "Presentation"), ("estimates", "Estimates & proposals"),
        ("construction", "Construction plans"), ("analysis", "Site analysis"), ("camera", "Advanced camera"),
        ("assistants", "AI assistants"), ("precision", "Precision drawing aids"), ("fieldVisits", "Field visits")
    ]

    public init(settings: [String: FirestoreValue], ai: [String: FirestoreValue]) {
        let config = settings["config"]?.object ?? [:]
        featureToggles = config["features"]?.object?.compactMapValues(\.bool) ?? [:]
        let features = ai["features"]?.object ?? [:]
        routes = ["designGenerate", "summarizeNotes", "leadRead", "leadDraft", "leadReplyDraft"].map { key in
            let row = features[key]?.object ?? [:]
            return RoutingSummary(feature: key, route: row["route"]?.string ?? "gemini", model: row["geminiModel"]?.string ?? "auto")
        }
        fallbackToGemini = ai["fallbackToGemini"]?.bool ?? true
        localTimeoutMilliseconds = Int(ai["localTimeoutMs"]?.number ?? 45_000)
    }
}

public struct ShowroomSnapshot: Equatable, Sendable {
    public var projects: [ProjectCard] = []
    public var clients: [ClientCard] = []
    public var leads: [LeadCard] = []
    public var visits: [FieldVisitCard] = []
    public var proposals: [ProposalCard] = []
    public var summaries: [String: [FieldSummaryCard]] = [:]
    public var settings = AccountSettingsSummary(settings: [:], ai: [:])
    public var media: [String: [ShowroomMedia]] = [:]
    public init() {}

    public var unreadVisitCount: Int { visits.filter(\.unread).count }
    public var pendingProposalCount: Int { proposals.filter { !$0.revoked && $0.decisionKind != "approve" }.count }
    public var approvalCount: Int { proposals.filter { $0.decisionKind == "approve" }.count }
}

public struct ShowroomMedia: Equatable, Sendable, Identifiable {
    public let id: String
    public let projectID: String
    public let name: String
    public let kind: String
    public let contentType: String
    public let created: Double
    public init(id: String, projectID: String, name: String, kind: String, contentType: String, created: Double) {
        self.id = id; self.projectID = projectID; self.name = name; self.kind = kind; self.contentType = contentType; self.created = created
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
