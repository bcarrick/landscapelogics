import Foundation

enum ProjectStatus: String, CaseIterable, Codable, Identifiable, Sendable {
    case lead
    case siteVisit = "site-visit"
    case designing
    case proposalSent = "proposal-sent"
    case approved
    case inConstruction = "in-construction"
    case completed
    case archived

    var id: String { rawValue }

    var label: String {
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

    var filterLabel: String {
        switch self {
        case .lead: "New Lead"
        case .siteVisit: "Site Visit"
        case .designing: "Designing"
        case .proposalSent: "Proposal Sent"
        case .approved: "Approved"
        default: label
        }
    }

    static let homeFilters: [ProjectStatus] = [.lead, .siteVisit, .designing, .proposalSent, .approved]
}

struct ProjectMeta: Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var modified: Double
    var thumb: String?
    var client: String?
    var clientId: String?
    var address: String?
    var objects: Int
    var status: ProjectStatus
    var estimateTotal: Double?
    var optionTier: String?
    var optionLabel: String?
    var quoteNumber: String?
    var pendingRevisions: Int

    static func parse(id: String, meta: [String: Any], modified: Double) -> ProjectMeta {
        ProjectMeta(
            id: id,
            name: meta["name"] as? String ?? "Untitled project",
            modified: (meta["modified"] as? Double) ?? modified,
            thumb: meta["thumb"] as? String,
            client: meta["client"] as? String,
            clientId: meta["clientId"] as? String,
            address: meta["address"] as? String,
            objects: Int(meta["objects"] as? Double ?? 0),
            status: ProjectStatus(rawValue: meta["status"] as? String ?? "") ?? .designing,
            estimateTotal: meta["estimateTotal"] as? Double,
            optionTier: meta["optionTier"] as? String,
            optionLabel: meta["optionLabel"] as? String,
            quoteNumber: meta["quoteNumber"] as? String,
            pendingRevisions: Int(meta["pendingRevisions"] as? Double ?? 0)
        )
    }
}

struct CloudProjectRecord: Equatable, Identifiable, Sendable {
    var id: String
    var meta: ProjectMeta
    var modified: Double
    var version: Double
    var chunks: Int
    var deleted: Bool
}

struct ClientRecord: Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var phone: String
    var email: String
    var address: String
    var notes: String
    var requirements: String
    var budgetRange: String
}

struct FieldVisitRecord: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var revision: Int
    var projectId: String
    var updatedAt: Date?
    var bytes: Int
    var packageId: String
    var seenRevision: Int
}

struct WebsiteLead: Equatable, Identifiable, Sendable {
    enum Status: String, Sendable { case new, accepted, rejected }
    var id: String
    var status: Status
    var name: String
    var phone: String
    var email: String
    var address: String
    var message: String
    var summary: String
    var requirements: String
    var receivedAt: Date?
    var seenAt: Date?
    var photos: [String]
    var isUnread: Bool { status == .new && seenAt == nil }
}

struct FieldSummary: Equatable, Identifiable, Sendable {
    var id: String
    var text: String
    var visitId: String
    var reviewedAt: Date?
}

struct HomeownerShare: Equatable, Identifiable, Sendable {
    var id: String
    var ownerUid: String
    var clientId: String
    var title: String
    var clientName: String
    var company: String
    var showPrices: Bool
    var revoked: Bool
    var options: [ShareOption]
    var optionIds: [String]
    var url: URL { URL(string: "\(CloudConfig.publicOrigin)/p/\(id)")! }
}

struct ShareOption: Equatable, Identifiable, Sendable {
    var id: String
    var label: String
    var tier: String
    var total: Double?
    var highlights: [ShareHighlight]
}

struct ShareHighlight: Equatable, Sendable {
    var label: String
    var qty: Double
    var unit: String
}

struct ShareFeedback: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable { case comment, favorite, approve }
    var id: String
    var kind: Kind
    var optionId: String
    var name: String
    var text: String
    var createdAt: Double
}

struct ProjectMediaItem: Equatable, Identifiable, Sendable {
    var id: String
    var projectId: String
    var kind: String
    var name: String
    var created: Double
    var contentType: String
}

struct GalleryImage: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var caption: String
    var before: Bool
    var data: Data?
    var url: URL?
}

struct LoadedProject: Equatable, Sendable {
    var record: CloudProjectRecord
    var json: [String: Any]
    var client: ClientRecord?
    var media: [ProjectMediaItem]
    var summaries: [FieldSummary]
    var visit: FieldVisitRecord?
    var photos: [GalleryImage]
    var share: HomeownerShare?
    var feedback: [ShareFeedback]

    static func == (lhs: LoadedProject, rhs: LoadedProject) -> Bool {
        lhs.record.id == rhs.record.id && lhs.record.modified == rhs.record.modified && lhs.feedback.map(\.id) == rhs.feedback.map(\.id)
    }
}

enum FieldVisitRules {
    static let unreadSince = Date(timeIntervalSince1970: 1_797_724_800)

    static func isSafeSegment(_ s: String) -> Bool {
        guard (1...200).contains(s.count), s != ".", s != ".." else { return false }
        return s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }

    static func parse(id: String, fields: [String: JSONValue]) -> FieldVisitRecord? {
        guard isSafeSegment(id), fields["schemaVersion"] == .number(1) else { return nil }
        guard let title = fields["title"]?.stringValue else { return nil }
        guard let revision = whole(fields["revision"]), revision >= 1 else { return nil }
        guard let projectId = fields["projectId"]?.stringValue, projectId.isEmpty || isSafeSegment(projectId) else { return nil }
        guard let bytes = whole(fields["bytes"]), bytes >= 0 else { return nil }
        guard let packageId = fields["packageId"]?.stringValue, isSafeSegment(packageId) else { return nil }
        var updatedAt: Date?
        if let stamp = fields["updatedAt"], stamp != .null {
            guard let date = FirestoreREST.date(stamp) else { return nil }
            updatedAt = date
        }
        let seen = whole(fields["seenRevision"]).map { min(max($0, 0), revision) } ?? 0
        return FieldVisitRecord(id: id, title: title, revision: revision, projectId: projectId, updatedAt: updatedAt, bytes: bytes, packageId: packageId, seenRevision: seen)
    }

    static func isUnread(_ v: FieldVisitRecord) -> Bool {
        v.seenRevision < v.revision && (v.updatedAt.map { $0 >= unreadSince } ?? true)
    }

    static func fieldProjectID(_ visitID: String) -> String {
        let safe = String(visitID.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }.prefix(40))
        return "prj_fv_\(safe)_\(hash36(visitID))_r1"
    }

    static func hash36(_ s: String) -> String {
        var h: UInt32 = 2_166_136_261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return String(h, radix: 36)
    }

    private static func whole(_ v: JSONValue?) -> Int? {
        guard let d = v?.doubleValue, d.rounded() == d, abs(d) < 1e15 else { return nil }
        return Int(d)
    }
}

enum LeadRules {
    static func parse(id: String, fields f: [String: JSONValue]) -> WebsiteLead? {
        guard FieldVisitRules.isSafeSegment(id), f["schemaVersion"] == .number(1) else { return nil }
        let name = f["name"]?.stringValue ?? ""
        let email = f["email"]?.stringValue ?? ""
        guard !name.isEmpty || !email.isEmpty else { return nil }
        var photos: [String] = []
        if case .array(let list)? = f["photos"] {
            photos = list.compactMap { $0["path"]?.stringValue }
        }
        let ai = f["ai"]
        return WebsiteLead(
            id: id,
            status: WebsiteLead.Status(rawValue: f["status"]?.stringValue ?? "") ?? .new,
            name: name,
            phone: f["phone"]?.stringValue ?? "",
            email: email,
            address: f["address"]?.stringValue ?? "",
            message: f["message"]?.stringValue ?? "",
            summary: ai?["summary"]?.stringValue ?? "",
            requirements: ai?["requirements"]?.stringValue ?? "",
            receivedAt: FirestoreREST.date(f["receivedAt"]),
            seenAt: FirestoreREST.date(f["seenAt"]),
            photos: photos
        )
    }
}
