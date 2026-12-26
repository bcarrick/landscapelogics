// Built-in landscape CRM models: pipeline stages, central client records, activity log,
// follow-up reminders, client revision checklist, proposal configuration, and company branding.
// All fields on Project are optional so existing .landscapelogics / .landscapelogics.json files stay 100% compatible.

import Foundation

public enum ProjectStage: String, CaseIterable, Codable, Identifiable, Sendable {
    case lead
    case siteVisit
    case designing
    case proposalSent
    case approved
    case inConstruction
    case completed

    public var id: Self { self }

    public var label: String {
        switch self {
        case .lead: "Lead"
        case .siteVisit: "Site Visit"
        case .designing: "Designing"
        case .proposalSent: "Proposal Sent"
        case .approved: "Approved"
        case .inConstruction: "In Construction"
        case .completed: "Completed"
        }
    }

    public var shortLabel: String {
        switch self {
        case .lead: "Lead"
        case .siteVisit: "Visit"
        case .designing: "Design"
        case .proposalSent: "Proposal"
        case .approved: "Approved"
        case .inConstruction: "Build"
        case .completed: "Done"
        }
    }

    public var symbol: String {
        switch self {
        case .lead: "person.badge.plus"
        case .siteVisit: "mappin.and.ellipse"
        case .designing: "pencil.and.ruler"
        case .proposalSent: "paperplane"
        case .approved: "checkmark.seal"
        case .inConstruction: "hammer"
        case .completed: "flag.checkered"
        }
    }

    public var hexColor: String {
        switch self {
        case .lead: "#748FFC"
        case .siteVisit: "#3BC9DB"
        case .designing: "#A6CBB0"
        case .proposalSent: "#FAB005"
        case .approved: "#51CF66"
        case .inConstruction: "#FF922B"
        case .completed: "#868E96"
        }
    }

    /// True while the project counts toward active pipeline value.
    public var isActivePipeline: Bool { self != .completed }
}

public struct ClientRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var phone: String
    public var email: String
    public var address: String
    public var leadSource: String
    public var budgetRange: String
    public var notes: String
    /// What the client asked for; Design with AI fills it in and starts from it (ClientRequirements). Optional, as
    /// in the web app: clients saved before it existed have none.
    public var requirements: String?
    public var created: Double
    public var modified: Double

    public init(
        id: String = uid("cli"),
        name: String = "",
        phone: String = "",
        email: String = "",
        address: String = "",
        leadSource: String = "Referral",
        budgetRange: String = "",
        notes: String = "",
        requirements: String? = nil,
        created: Double = Date().timeIntervalSince1970 * 1000,
        modified: Double = Date().timeIntervalSince1970 * 1000
    ) {
        self.id = id
        self.name = name
        self.phone = phone
        self.email = email
        self.address = address
        self.leadSource = leadSource
        self.budgetRange = budgetRange
        self.notes = notes
        self.requirements = requirements
        self.created = created
        self.modified = modified
    }

    public static let commonLeadSources = [
        "Referral", "Website", "Google Search", "Instagram / Social", "Houzz", "Repeat Client", "Yard Sign", "Other"
    ]

    public static let commonBudgetRanges = [
        "Under $15,000", "$15,000 – $30,000", "$30,000 – $60,000", "$60,000 – $120,000", "$120,000+"
    ]
}

public enum ActivityKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case note, call, visit, email, proposal, stage

    public var id: Self { self }

    public var label: String {
        switch self {
        case .note: "Note"
        case .call: "Call"
        case .visit: "Site Visit"
        case .email: "Email"
        case .proposal: "Proposal"
        case .stage: "Stage"
        }
    }

    public var symbol: String {
        switch self {
        case .note: "note.text"
        case .call: "phone"
        case .visit: "figure.walk"
        case .email: "envelope"
        case .proposal: "doc.richtext"
        case .stage: "arrow.right.circle"
        }
    }
}

public struct ActivityEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// Milliseconds since Unix epoch.
    public var timestamp: Double
    public var kind: ActivityKind
    public var text: String
    /// Fields the web and Windows apps store that this app doesn't use (such as their own activity kind), kept
    /// as they are so saving here never drops them.
    public var otherFields: [String: JSONValue] = [:]

    public init(id: String = uid("act"), timestamp: Double = Date().timeIntervalSince1970 * 1000, kind: ActivityKind = .note, text: String) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.text = text
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, timestamp, kind, text }
    /// The web app's name for `timestamp`; this app's value is the one that counts, so the copy isn't kept.
    private static let replacedFields: Set<String> = ["date"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        timestamp = try c.decode(Double.self, forKey: .timestamp)
        kind = try c.decode(ActivityKind.self, forKey: .kind)
        text = try c.decode(String.self, forKey: .text)
        otherFields = try OtherAppFields.decode(from: decoder, skipping: Set(CodingKeys.allCases.map(\.rawValue)).union(Self.replacedFields))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(timestamp, forKey: .timestamp)
        try c.encode(kind, forKey: .kind)
        try c.encode(text, forKey: .text)
        try OtherAppFields.encode(otherFields, to: encoder)
    }
}

public struct RevisionItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var done: Bool
    /// Optional estimated price impact (USD, positive or negative).
    public var costDelta: Double?
    public var notes: String?
    public var created: Double
    public var completedAt: Double?
    /// Fields the web and Windows apps store that this app doesn't use, kept so saving here never drops them.
    public var otherFields: [String: JSONValue] = [:]

    public init(
        id: String = uid("rev"),
        title: String,
        done: Bool = false,
        costDelta: Double? = nil,
        notes: String? = nil,
        created: Double = Date().timeIntervalSince1970 * 1000,
        completedAt: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.done = done
        self.costDelta = costDelta
        self.notes = notes
        self.created = created
        self.completedAt = completedAt
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, title, done, costDelta, notes, created, completedAt }
    /// The web app's names for `title` and `created`; this app's values are the ones that count.
    private static let replacedFields: Set<String> = ["text", "createdAt"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        done = try c.decode(Bool.self, forKey: .done)
        costDelta = try c.decodeIfPresent(Double.self, forKey: .costDelta)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        created = try c.decode(Double.self, forKey: .created)
        completedAt = try c.decodeIfPresent(Double.self, forKey: .completedAt)
        otherFields = try OtherAppFields.decode(from: decoder, skipping: Set(CodingKeys.allCases.map(\.rawValue)).union(Self.replacedFields))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(done, forKey: .done)
        try c.encodeIfPresent(costDelta, forKey: .costDelta)
        try c.encodeIfPresent(notes, forKey: .notes)
        try c.encode(created, forKey: .created)
        try c.encodeIfPresent(completedAt, forKey: .completedAt)
        try OtherAppFields.encode(otherFields, to: encoder)
    }
}

public struct ProposalAddOn: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var description: String
    public var price: Double
    public var included: Bool

    public init(id: String = uid("opt"), label: String = "", description: String = "", price: Double = 0, included: Bool = false) {
        self.id = id
        self.label = label
        self.description = description
        self.price = price
        self.included = included
    }
}

public struct ProposalSettings: Codable, Equatable, Sendable {
    public var quoteNumber: String
    /// ISO date string YYYY-MM-DD.
    public var issueDate: String
    /// ISO date string YYYY-MM-DD.
    public var expirationDate: String
    /// Deposit percentage (0...100), e.g. 30 for 30%.
    public var depositPercent: Double
    public var paymentSchedule: String
    public var terms: String
    public var scopeSummary: String
    public var addOns: [ProposalAddOn]
    public var includePlan: Bool
    public var includeHeroRenders: Bool
    public var includePlantSchedule: Bool
    public var includeBloomCalendar: Bool
    public var includeEstimate: Bool
    public var includeSignatureBlock: Bool
    /// Optional monthly financing offer line on cover & investment pages.
    public var showFinancing: Bool
    public var financingAPR: Double
    public var financingTermMonths: Int
    public var financingPromoNote: String

    public init(
        quoteNumber: String = ProposalSettings.defaultQuoteNumber(),
        issueDate: String = CRMDate.isoString(Date()),
        expirationDate: String = CRMDate.isoString(Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()),
        depositPercent: Double = 30,
        paymentSchedule: String = "30% deposit upon proposal approval · 40% upon project mobilization · 30% upon substantial completion.",
        terms: String = ProposalSettings.defaultTerms,
        scopeSummary: String = "",
        addOns: [ProposalAddOn] = [],
        includePlan: Bool = true,
        includeHeroRenders: Bool = true,
        includePlantSchedule: Bool = true,
        includeBloomCalendar: Bool = true,
        includeEstimate: Bool = true,
        includeSignatureBlock: Bool = true,
        showFinancing: Bool = true,
        financingAPR: Double = 8.99,
        financingTermMonths: Int = 120,
        financingPromoNote: String = "12 Months Same-As-Cash Available (OAC)"
    ) {
        self.quoteNumber = quoteNumber
        self.issueDate = issueDate
        self.expirationDate = expirationDate
        self.depositPercent = depositPercent
        self.paymentSchedule = paymentSchedule
        self.terms = terms
        self.scopeSummary = scopeSummary
        self.addOns = addOns
        self.includePlan = includePlan
        self.includeHeroRenders = includeHeroRenders
        self.includePlantSchedule = includePlantSchedule
        self.includeBloomCalendar = includeBloomCalendar
        self.includeEstimate = includeEstimate
        self.includeSignatureBlock = includeSignatureBlock
        self.showFinancing = showFinancing
        self.financingAPR = financingAPR
        self.financingTermMonths = financingTermMonths
        self.financingPromoNote = financingPromoNote
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quoteNumber = try c.decodeIfPresent(String.self, forKey: .quoteNumber) ?? Self.defaultQuoteNumber()
        issueDate = try c.decodeIfPresent(String.self, forKey: .issueDate) ?? CRMDate.isoString(Date())
        expirationDate = try c.decodeIfPresent(String.self, forKey: .expirationDate) ?? CRMDate.isoString(Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date())
        depositPercent = try c.decodeIfPresent(Double.self, forKey: .depositPercent) ?? 30
        paymentSchedule = try c.decodeIfPresent(String.self, forKey: .paymentSchedule) ?? "30% deposit upon proposal approval · 40% upon project mobilization · 30% upon substantial completion."
        terms = try c.decodeIfPresent(String.self, forKey: .terms) ?? Self.defaultTerms
        scopeSummary = try c.decodeIfPresent(String.self, forKey: .scopeSummary) ?? ""
        addOns = try c.decodeIfPresent([ProposalAddOn].self, forKey: .addOns) ?? []
        includePlan = try c.decodeIfPresent(Bool.self, forKey: .includePlan) ?? true
        includeHeroRenders = try c.decodeIfPresent(Bool.self, forKey: .includeHeroRenders) ?? true
        includePlantSchedule = try c.decodeIfPresent(Bool.self, forKey: .includePlantSchedule) ?? true
        includeBloomCalendar = try c.decodeIfPresent(Bool.self, forKey: .includeBloomCalendar) ?? true
        includeEstimate = try c.decodeIfPresent(Bool.self, forKey: .includeEstimate) ?? true
        includeSignatureBlock = try c.decodeIfPresent(Bool.self, forKey: .includeSignatureBlock) ?? true
        showFinancing = try c.decodeIfPresent(Bool.self, forKey: .showFinancing) ?? true
        financingAPR = try c.decodeIfPresent(Double.self, forKey: .financingAPR) ?? 8.99
        financingTermMonths = try c.decodeIfPresent(Int.self, forKey: .financingTermMonths) ?? 120
        financingPromoNote = try c.decodeIfPresent(String.self, forKey: .financingPromoNote) ?? "12 Months Same-As-Cash Available (OAC)"
    }

    public static func defaultQuoteNumber(sequence: Int = 1, date: Date = Date()) -> String {
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        return String(format: "LL-%d-%03d", year, max(1, sequence))
    }

    public static let defaultTerms = """
    1. Pricing is valid through the expiration date listed above and reflects current material and nursery availability.
    2. Final plant substitutions of equal or greater grade may be made with client notice if nursery stock is unavailable at installation.
    3. Utility locates (811) will be completed prior to excavation; private unmarked utilities (irrigation, invisible fences, low-voltage lines) remain the homeowner's responsibility to mark.
    4. Any client-requested scope changes after approval will be documented and approved via a written Change Order prior to work proceeding.
    """
}

public struct ProjectCRM: Codable, Equatable, Sendable {
    public var stage: ProjectStage
    public var clientID: String?
    /// e.g. "Option A — Good", "Option B — Better", "Option C — Best".
    public var optionLabel: String?
    /// ISO date string YYYY-MM-DD.
    public var nextFollowUpDate: String?
    public var nextFollowUpNote: String?
    public var activities: [ActivityEntry]
    public var revisions: [RevisionItem]
    public var proposal: ProposalSettings?
    /// Fields the web and Windows apps store that this app doesn't use (option tier, setbacks, financing, quote
    /// and payment terms, add-ons, lead source, budget, the Field checklist...), kept as they are so opening and
    /// saving a project here never drops them.
    public var otherFields: [String: JSONValue] = [:]

    public init(
        stage: ProjectStage = .designing,
        clientID: String? = nil,
        optionLabel: String? = nil,
        nextFollowUpDate: String? = nil,
        nextFollowUpNote: String? = nil,
        activities: [ActivityEntry] = [],
        revisions: [RevisionItem] = [],
        proposal: ProposalSettings? = nil
    ) {
        self.stage = stage
        self.clientID = clientID
        self.optionLabel = optionLabel
        self.nextFollowUpDate = nextFollowUpDate
        self.nextFollowUpNote = nextFollowUpNote
        self.activities = activities
        self.revisions = revisions
        self.proposal = proposal
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case stage, clientID, optionLabel, nextFollowUpDate, nextFollowUpNote, activities, revisions, proposal
    }
    /// The web app's names for fields this app has its own version of (stage, client, follow-up). This app's values
    /// are the ones that count, so the copies aren't kept: a stale copy would undo a change made here.
    private static let replacedFields: Set<String> = ["status", "clientId", "followUpDate", "followUpNote"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stage = try c.decode(ProjectStage.self, forKey: .stage)
        clientID = try c.decodeIfPresent(String.self, forKey: .clientID)
        optionLabel = try c.decodeIfPresent(String.self, forKey: .optionLabel)
        nextFollowUpDate = try c.decodeIfPresent(String.self, forKey: .nextFollowUpDate)
        nextFollowUpNote = try c.decodeIfPresent(String.self, forKey: .nextFollowUpNote)
        activities = try c.decode([ActivityEntry].self, forKey: .activities)
        revisions = try c.decode([RevisionItem].self, forKey: .revisions)
        proposal = try c.decodeIfPresent(ProposalSettings.self, forKey: .proposal)
        otherFields = try OtherAppFields.decode(from: decoder, skipping: Set(CodingKeys.allCases.map(\.rawValue)).union(Self.replacedFields))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(stage, forKey: .stage)
        try c.encodeIfPresent(clientID, forKey: .clientID)
        try c.encodeIfPresent(optionLabel, forKey: .optionLabel)
        try c.encodeIfPresent(nextFollowUpDate, forKey: .nextFollowUpDate)
        try c.encodeIfPresent(nextFollowUpNote, forKey: .nextFollowUpNote)
        try c.encode(activities, forKey: .activities)
        try c.encode(revisions, forKey: .revisions)
        try c.encodeIfPresent(proposal, forKey: .proposal)
        try OtherAppFields.encode(otherFields, to: encoder)
    }

    public var openRevisionCount: Int {
        revisions.filter { !$0.done }.count
    }

    public var revisionCostDelta: Double {
        revisions.reduce(0) { $0 + ($1.costDelta ?? 0) }
    }

    public mutating func addActivity(_ text: String, kind: ActivityKind = .note, at date: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        activities.insert(ActivityEntry(timestamp: date.timeIntervalSince1970 * 1000, kind: kind, text: trimmed), at: 0)
    }

    public func followUpStatus(relativeTo today: Date = Date()) -> FollowUpStatus? {
        guard let raw = nextFollowUpDate, let due = CRMDate.parseISO(raw) else { return nil }
        let cal = Calendar(identifier: .gregorian)
        let d0 = cal.startOfDay(for: today)
        let d1 = cal.startOfDay(for: due)
        let days = cal.dateComponents([.day], from: d0, to: d1).day ?? 0
        if days < 0 { return .overdue(-days) }
        if days == 0 { return .dueToday }
        return .upcoming(days)
    }
}

public enum FollowUpStatus: Equatable, Sendable {
    case overdue(Int)
    case dueToday
    case upcoming(Int)

    public var isUrgent: Bool {
        switch self {
        case .overdue, .dueToday: true
        case .upcoming: false
        }
    }

    public var label: String {
        switch self {
        case .overdue(let d): d == 1 ? "Overdue 1d" : "Overdue \(d)d"
        case .dueToday: "Due Today"
        case .upcoming(let d): d == 1 ? "Tomorrow" : "In \(d)d"
        }
    }
}

public struct CompanyBrandProfile: Codable, Equatable, Sendable {
    public var companyName: String
    public var tagline: String
    public var phone: String
    public var email: String
    public var website: String
    public var address: String
    public var licenseNumber: String
    /// PNG or JPEG company logo bytes for branded proposals.
    public var logoData: Data?
    public var defaultDepositPercent: Double
    public var defaultPaymentSchedule: String
    public var defaultTerms: String
    public var nextQuoteSequence: Int

    public init(
        companyName: String = "",
        tagline: String = "Landscape Architecture & Outdoor Living",
        phone: String = "",
        email: String = "",
        website: String = "",
        address: String = "",
        licenseNumber: String = "",
        logoData: Data? = nil,
        defaultDepositPercent: Double = 30,
        defaultPaymentSchedule: String = "30% deposit upon proposal approval · 40% upon project mobilization · 30% upon substantial completion.",
        defaultTerms: String = ProposalSettings.defaultTerms,
        nextQuoteSequence: Int = 1
    ) {
        self.companyName = companyName
        self.tagline = tagline
        self.phone = phone
        self.email = email
        self.website = website
        self.address = address
        self.licenseNumber = licenseNumber
        self.logoData = logoData
        self.defaultDepositPercent = defaultDepositPercent
        self.defaultPaymentSchedule = defaultPaymentSchedule
        self.defaultTerms = defaultTerms
        self.nextQuoteSequence = nextQuoteSequence
    }
}

public enum CRMDate {
    public static func isoString(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    public static func parseISO(_ s: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func displayShort(_ iso: String) -> String {
        guard let d = parseISO(iso) else { return iso }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: d)
    }
}

/// Reads and writes the fields of a JSON object that a model doesn't declare, so the fields other Landscape Logics apps
/// store survive a round trip through this one.
enum OtherAppFields {
    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    static func decode(from decoder: Decoder, skipping known: Set<String>) throws -> [String: JSONValue] {
        let c = try decoder.container(keyedBy: Key.self)
        var out: [String: JSONValue] = [:]
        for key in c.allKeys where !known.contains(key.stringValue) {
            out[key.stringValue] = try c.decode(JSONValue.self, forKey: key)
        }
        return out
    }

    static func encode(_ fields: [String: JSONValue], to encoder: Encoder) throws {
        guard !fields.isEmpty else { return }
        var c = encoder.container(keyedBy: Key.self)
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) { try c.encode(value, forKey: Key(stringValue: name)) }
    }
}
