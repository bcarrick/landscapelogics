// What the home screen lists: projects from their account records (without opening each design), leads and visits.

import Foundation
import GroundworkCore

public struct ProjectCard: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var client = ""
    public var clientID = ""
    public var address = ""
    public var stage: ProjectStage = .lead
    public var estimate: Double?
    public var tier = ""
    public var optionLabel = ""
    public var quoteNumber = ""
    public var openRevisions = 0
    public var followUp = ""
    public var objects = 0
    public var modified: Double
    public var version: Double = 0
    /// Small preview the web and Mac apps save with the project (a JPEG data URL).
    public var thumb: String?

    public init(id: String, name: String, modified: Double) { self.id = id; self.name = name; self.modified = modified }

    /// The account's record of a project (users/{uid}/projects/{id}, `meta`).
    public init?(_ r: CloudProjectRecord) {
        guard !r.deleted, r.chunks > 0 else { return nil }
        self.init(id: r.id, name: r.name.isEmpty ? "Untitled" : r.name, modified: r.modified)
        func text(_ k: String) -> String { (r.meta[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func number(_ k: String) -> Double? { (r.meta[k] as? NSNumber)?.doubleValue }
        client = text("client"); clientID = text("clientId"); address = text("address")
        stage = Self.stage(text("status"))
        estimate = number("estimateTotal")
        tier = text("optionTier"); optionLabel = text("optionLabel"); quoteNumber = text("quoteNumber")
        openRevisions = Int(number("pendingRevisions") ?? 0)
        followUp = text("followUpDate")
        objects = Int(number("objects") ?? 0)
        thumb = r.meta["thumb"] as? String
        version = r.version
    }

    /// The web writes "site-visit"; the Mac's stages are named siteVisit.
    public static func stage(_ status: String) -> ProjectStage {
        let parts = status.split(separator: "-").map(String.init)
        guard let first = parts.first else { return .lead }
        return ProjectStage(rawValue: first + parts.dropFirst().map(\.capitalized).joined()) ?? .lead
    }

    public var subtitle: String { [client, address].filter { !$0.isEmpty && $0 != name }.joined(separator: " · ") }
}

public enum StageFilter: String, CaseIterable, Identifiable, Sendable {
    case all, lead, siteVisit, designing, proposalSent, approved, building
    public var id: Self { self }
    public var label: String {
        switch self {
        case .all: "All"
        case .lead: "New Lead"
        case .siteVisit: "Site Visit"
        case .designing: "Designing"
        case .proposalSent: "Proposal Sent"
        case .approved: "Approved"
        case .building: "Building & Done"
        }
    }
    public func includes(_ s: ProjectStage) -> Bool {
        switch self {
        case .all: true
        case .lead: s == .lead
        case .siteVisit: s == .siteVisit
        case .designing: s == .designing
        case .proposalSent: s == .proposalSent
        case .approved: s == .approved
        case .building: s == .inConstruction || s == .completed
        }
    }
}

public enum ProjectSort: String, CaseIterable, Identifiable, Sendable {
    case recent = "Recent", name = "Name", value = "Value", stage = "Stage"
    public var id: Self { self }
}

public enum ProjectList {
    /// Every word typed or dictated has to appear somewhere in the project's name, client, address, option or quote number.
    public static func matches(_ p: ProjectCard, _ query: String) -> Bool {
        let hay = [p.name, p.client, p.address, p.optionLabel, p.quoteNumber, p.stage.label].joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace).allSatisfy { hay.contains($0) }
    }

    public static func apply(_ all: [ProjectCard], filter: StageFilter, sort: ProjectSort, query: String = "") -> [ProjectCard] {
        let list = all.filter { filter.includes($0.stage) && matches($0, query) }
        let order = ProjectStage.allCases
        return list.sorted { a, b in
            switch sort {
            case .recent: break
            case .name: if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            case .value: if a.estimate != b.estimate { return (a.estimate ?? -1) > (b.estimate ?? -1) }
            case .stage: if a.stage != b.stage { return order.firstIndex(of: a.stage)! < order.firstIndex(of: b.stage)! }
            }
            return a.modified != b.modified ? a.modified > b.modified : a.id < b.id
        }
    }
}

public struct Approval: Equatable, Sendable, Identifiable {
    public var share: HomeownerShare
    public var entry: ShareFeedback
    public var id: String { "\(share.id)|\(entry.id)" }
    public var optionLabel: String { share.options.first { $0.id == entry.optionId }?.label ?? "an option" }
}

public struct StudioKPIs: Equatable, Sendable {
    public var activeLeads = 0
    public var pendingProposals = 0
    public var pendingValue = 0.0
    public var approvals = 0
    public var recentVisits = 0

    public init() {}
    public init(projects: [ProjectCard], leads: [WebsiteLead], visits: [FieldVisitRecord], approvals: [Approval], now: Date = Date()) {
        activeLeads = leads.filter { $0.status == .new && $0.isLead != false }.count + projects.filter { $0.stage == .lead }.count
        let sent = projects.filter { $0.stage == .proposalSent }
        pendingProposals = sent.count
        pendingValue = sent.compactMap(\.estimate).reduce(0, +)
        self.approvals = approvals.count
        recentVisits = visits.filter { $0.updatedAt.map { now.timeIntervalSince($0) < 14 * 86_400 } ?? true }.count
    }
}

public enum Money {
    public static func whole(_ n: Double) -> String { n.formatted(.currency(code: "USD").precision(.fractionLength(0)).locale(Locale(identifier: "en_US"))) }
    public static func exact(_ n: Double) -> String { n.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))) }
    public static func short(_ n: Double) -> String {
        n >= 1_000_000 ? "$" + (n / 1_000_000).formatted(.number.precision(.fractionLength(1))) + "M" : n >= 10_000 ? "$" + (n / 1000).formatted(.number.precision(.fractionLength(0))) + "K" : whole(n)
    }
}
