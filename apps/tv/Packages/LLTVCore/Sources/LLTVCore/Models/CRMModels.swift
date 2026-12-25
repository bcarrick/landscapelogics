import Foundation

// MARK: - Clients

public struct ClientRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var phone: String
    public var email: String
    public var address: String
    public var leadSource: String
    public var budgetRange: String
    public var notes: String
    public var requirements: String?
    public var captureFolder: String?
    public var created: Double
    public var modified: Double

    public init(
        id: String,
        name: String = "",
        phone: String = "",
        email: String = "",
        address: String = "",
        leadSource: String = "Referral",
        budgetRange: String = "",
        notes: String = "",
        requirements: String? = nil,
        captureFolder: String? = nil,
        created: Double = 0,
        modified: Double = 0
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
        self.captureFolder = captureFolder
        self.created = created
        self.modified = modified
    }

    public static func parse(id: String, fields: [String: JSONValue]) -> ClientRecord? {
        guard fields["deleted"]?.boolValue != true, let rec = fields["rec"]?.objectValue else { return nil }
        return ClientRecord(
            id: rec["id"]?.stringValue ?? id,
            name: rec["name"]?.stringValue ?? "",
            phone: rec["phone"]?.stringValue ?? "",
            email: rec["email"]?.stringValue ?? "",
            address: rec["address"]?.stringValue ?? "",
            leadSource: rec["leadSource"]?.stringValue ?? "",
            budgetRange: rec["budgetRange"]?.stringValue ?? "",
            notes: rec["notes"]?.stringValue ?? "",
            requirements: rec["requirements"]?.stringValue,
            captureFolder: rec["captureFolder"]?.stringValue,
            created: rec["created"]?.doubleValue ?? 0,
            modified: rec["modified"]?.doubleValue ?? fields["modified"]?.doubleValue ?? 0
        )
    }
}

// MARK: - Website Leads (users/{uid}/leads/{leadId})

public struct WebsiteLead: Equatable, Hashable, Identifiable, Sendable {
    public enum Status: String, Sendable, Hashable, CaseIterable {
        case new, accepted, rejected
    }

    public struct Photo: Equatable, Hashable, Sendable {
        public let path: String
        public let contentType: String

        public init(path: String, contentType: String) {
            self.path = path
            self.contentType = contentType
        }
    }

    public struct PhotoReading: Equatable, Hashable, Sendable {
        public let index: Int
        public let kind: String
        public let description: String

        public init(index: Int, kind: String, description: String) {
            self.index = index
            self.kind = kind
            self.description = description
        }
    }

    public struct Concept: Equatable, Hashable, Sendable, Identifiable {
        public var id: String { "\(tier)-\(name)" }
        public let tier: String
        public let name: String
        public let summary: String
        public let scope: [String]
        public let budget: Int
        public let low: Int
        public let high: Int

        public init(tier: String, name: String, summary: String, scope: [String], budget: Int, low: Int, high: Int) {
            self.tier = tier
            self.name = name
            self.summary = summary
            self.scope = scope
            self.budget = budget
            self.low = low
            self.high = high
        }

        public var rangeText: String {
            func k(_ n: Int) -> String {
                guard n >= 1000 else { return "$\(n)" }
                let tenths = Int((Double(n) / 100).rounded())
                return tenths % 10 == 0 ? "$\(tenths / 10)k" : "$\(tenths / 10).\(tenths % 10)k"
            }
            if low > 0, high > 0 { return "\(k(low)) to \(k(high))" }
            return budget > 0 ? "about \(k(budget))" : ""
        }
    }

    public struct Draft: Equatable, Hashable, Sendable {
        public let status: String
        public let error: String
        public let style: String
        public let brief: String
        public let options: [Concept]
        public let ownPrices: Bool
        public let aerialPath: String
        public let streetPath: String
        public let note: String

        public init(
            status: String,
            error: String = "",
            style: String = "ideas",
            brief: String = "",
            options: [Concept] = [],
            ownPrices: Bool = false,
            aerialPath: String = "",
            streetPath: String = "",
            note: String = ""
        ) {
            self.status = status
            self.error = error
            self.style = style
            self.brief = brief
            self.options = options
            self.ownPrices = ownPrices
            self.aerialPath = aerialPath
            self.streetPath = streetPath
            self.note = note
        }
    }

    public let id: String
    public var status: Status
    public let site: String
    public let receivedAt: Date?
    public let name: String
    public let phone: String
    public let email: String
    public let address: String
    public let service: String
    public let message: String
    public let photosAttached: Int
    public let photos: [Photo]
    public let aiStatus: String
    public let aiError: String
    public let isLead: Bool?
    public let leadReason: String
    public let summary: String
    public let requestedWork: [String]
    public let addressFromMessage: String
    public let budget: String
    public let timeline: String
    public let photoReadings: [PhotoReading]
    public let requirements: String
    public let openQuestions: [String]
    public var clientId: String
    public var draft: Draft?
    public var replyDraft: String
    public var seenAt: Date?

    public init(
        id: String,
        status: Status = .new,
        site: String = "",
        receivedAt: Date? = nil,
        name: String,
        phone: String = "",
        email: String = "",
        address: String = "",
        service: String = "",
        message: String = "",
        photosAttached: Int = 0,
        photos: [Photo] = [],
        aiStatus: String = "done",
        aiError: String = "",
        isLead: Bool? = true,
        leadReason: String = "",
        summary: String = "",
        requestedWork: [String] = [],
        addressFromMessage: String = "",
        budget: String = "",
        timeline: String = "",
        photoReadings: [PhotoReading] = [],
        requirements: String = "",
        openQuestions: [String] = [],
        clientId: String = "",
        draft: Draft? = nil,
        replyDraft: String = "",
        seenAt: Date? = nil
    ) {
        self.id = id
        self.status = status
        self.site = site
        self.receivedAt = receivedAt
        self.name = name
        self.phone = phone
        self.email = email
        self.address = address
        self.service = service
        self.message = message
        self.photosAttached = photosAttached
        self.photos = photos
        self.aiStatus = aiStatus
        self.aiError = aiError
        self.isLead = isLead
        self.leadReason = leadReason
        self.summary = summary
        self.requestedWork = requestedWork
        self.addressFromMessage = addressFromMessage
        self.budget = budget
        self.timeline = timeline
        self.photoReadings = photoReadings
        self.requirements = requirements
        self.openQuestions = openQuestions
        self.clientId = clientId
        self.draft = draft
        self.replyDraft = replyDraft
        self.seenAt = seenAt
    }

    /// Blue unread badge rule matching `apps/mac` and `apps/web` (`leadIsUnread`).
    public var isUnread: Bool {
        status == .new && seenAt == nil
    }

    public var bestAddress: String {
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        return aiStatus == "done" ? addressFromMessage.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    public static func parse(id: String, fields f: [String: JSONValue]) -> WebsiteLead? {
        guard PathSafety.isSafeSegment(id), f["schemaVersion"] == .number(1) else { return nil }
        let name = f["name"]?.stringValue ?? ""
        let email = f["email"]?.stringValue ?? ""
        guard !name.isEmpty || !email.isEmpty else { return nil }

        func strings(_ v: JSONValue?) -> [String] {
            (v?.arrayValue ?? []).compactMap { $0.stringValue }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }

        var photos: [Photo] = []
        for p in f["photos"]?.arrayValue ?? [] {
            guard let path = p["path"]?.stringValue, !path.isEmpty else { continue }
            photos.append(Photo(path: path, contentType: p["contentType"]?.stringValue ?? ""))
        }

        let ai = f["ai"]
        var readings: [PhotoReading] = []
        for p in ai?["photos"]?.arrayValue ?? [] {
            guard let idx = p["index"]?.doubleValue, idx >= 0, idx.rounded() == idx else { continue }
            let kind = p["kind"]?.stringValue ?? "other"
            readings.append(PhotoReading(
                index: Int(idx),
                kind: ["yard", "inspiration", "plan"].contains(kind) ? kind : "other",
                description: p["description"]?.stringValue ?? ""
            ))
        }

        let draft: Draft? = {
            guard let d = f["draft"], case .object = d else { return nil }
            let tiers = ["good", "better", "best"]
            var opts: [Concept] = []
            for (i, o) in (d["options"]?.arrayValue ?? []).enumerated() {
                guard let oName = o["name"]?.stringValue, !oName.isEmpty else { continue }
                let tier = o["tier"]?.stringValue.flatMap { tiers.contains($0) ? $0 : nil } ?? tiers[min(i, 2)]
                func whole(_ x: JSONValue?) -> Int { Int(max(0, (x?.doubleValue ?? 0).rounded())) }
                opts.append(Concept(
                    tier: tier,
                    name: oName,
                    summary: o["summary"]?.stringValue ?? "",
                    scope: strings(o["scope"]),
                    budget: whole(o["budget"]),
                    low: whole(o["low"]),
                    high: whole(o["high"])
                ))
            }
            let look = d["look"]
            let st = d["status"]?.stringValue ?? "pending"
            return Draft(
                status: ["done", "failed", "skipped"].contains(st) ? st : "pending",
                error: d["error"]?.stringValue ?? "",
                style: d["style"]?.stringValue == "sizes" ? "sizes" : "ideas",
                brief: d["brief"]?.stringValue ?? "",
                options: opts,
                ownPrices: d["ownPrices"]?.boolValue ?? false,
                aerialPath: look?["aerialPath"]?.stringValue ?? "",
                streetPath: look?["streetPath"]?.stringValue ?? "",
                note: look?["note"]?.stringValue ?? look?["streetNote"]?.stringValue ?? ""
            )
        }()

        return WebsiteLead(
            id: id,
            status: Status(rawValue: f["status"]?.stringValue ?? "") ?? .new,
            site: f["site"]?.stringValue ?? "",
            receivedAt: FirestoreDate.parse(f["receivedAt"]),
            name: name,
            phone: f["phone"]?.stringValue ?? "",
            email: email,
            address: f["address"]?.stringValue ?? "",
            service: f["service"]?.stringValue ?? "",
            message: f["message"]?.stringValue ?? "",
            photosAttached: f["photosAttached"]?.intValue ?? photos.count,
            photos: photos,
            aiStatus: ai?["status"]?.stringValue ?? "pending",
            aiError: ai?["error"]?.stringValue ?? "",
            isLead: ai?["isLead"]?.boolValue,
            leadReason: ai?["leadReason"]?.stringValue ?? "",
            summary: ai?["summary"]?.stringValue ?? "",
            requestedWork: strings(ai?["requestedWork"]),
            addressFromMessage: ai?["addressFromMessage"]?.stringValue ?? "",
            budget: ai?["budget"]?.stringValue ?? "",
            timeline: ai?["timeline"]?.stringValue ?? "",
            photoReadings: readings,
            requirements: ai?["requirements"]?.stringValue ?? "",
            openQuestions: Array(strings(ai?["openQuestions"]).prefix(3)),
            clientId: f["clientId"]?.stringValue ?? "",
            draft: draft,
            replyDraft: f["replyDraft"]?["text"]?.stringValue ?? "",
            seenAt: f["seenAt"]?.doubleValue.flatMap { $0 >= 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        )
    }

    public static func sorted(_ leads: [WebsiteLead]) -> [WebsiteLead] {
        leads.sorted { a, b in
            let ka = a.receivedAt?.timeIntervalSince1970 ?? .infinity
            let kb = b.receivedAt?.timeIntervalSince1970 ?? .infinity
            return ka != kb ? ka > kb : a.id < b.id
        }
    }
}

// MARK: - Field Visits & Summaries (users/{uid}/fieldVisits, fieldSummaries)

public struct FieldVisitRecord: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let revision: Int
    public let projectId: String
    public let updatedAt: Date?
    public let bytes: Int
    public let packageId: String
    public var seenRevision: Int

    public init(
        id: String,
        title: String,
        revision: Int,
        projectId: String = "",
        updatedAt: Date? = nil,
        bytes: Int = 0,
        packageId: String = "package.zip",
        seenRevision: Int = 0
    ) {
        self.id = id
        self.title = title
        self.revision = revision
        self.projectId = projectId
        self.updatedAt = updatedAt
        self.bytes = bytes
        self.packageId = packageId
        self.seenRevision = seenRevision
    }

    /// Unread cutoff matching `FieldVisits.unreadSince` (Dec 20, 2026 UTC).
    public static let unreadSince = Date(timeIntervalSince1970: 1_797_724_800)

    /// Blue unread badge matching `apps/mac` and `apps/web`.
    public var isUnread: Bool {
        seenRevision < revision && (updatedAt.map { $0 >= Self.unreadSince } ?? true)
    }

    public static func hash36(_ s: String) -> String {
        var h: UInt32 = 2_166_136_261
        for unit in s.utf16 { h = (h ^ UInt32(unit)) &* 16_777_619 }
        return String(h, radix: 36)
    }

    public static func importedProjectID(visitID: String, revision: Int) -> String {
        let safe = String(visitID.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }.prefix(40))
        return "prj_fv_\(safe)_\(hash36(visitID))_r\(revision)"
    }

    public static func fieldProjectID(visitID: String) -> String {
        importedProjectID(visitID: visitID, revision: 1)
    }

    public func candidateProjectIDs() -> [String] {
        let home = Self.fieldProjectID(visitID: id)
        let legacy = Self.importedProjectID(visitID: id, revision: revision)
        var result = [home]
        if legacy != home { result.append(legacy) }
        if !projectId.isEmpty && !result.contains(projectId) { result.append(projectId) }
        return result
    }

    public static func unreadProjectIDs(_ visits: [FieldVisitRecord], projectIDs: Set<String>) -> Set<String> {
        var out = Set<String>()
        for v in visits where v.isUnread {
            for candidate in v.candidateProjectIDs() where projectIDs.contains(candidate) {
                out.insert(candidate)
            }
        }
        return out
    }

    public static func parse(id: String, fields: [String: JSONValue]) -> FieldVisitRecord? {
        guard PathSafety.isSafeSegment(id), fields["schemaVersion"] == .number(1) else { return nil }
        guard let title = fields["title"]?.stringValue else { return nil }
        guard let rev = fields["revision"]?.intValue, rev >= 1 else { return nil }
        guard let projectId = fields["projectId"]?.stringValue, projectId.isEmpty || PathSafety.isSafeSegment(projectId) else { return nil }
        guard let bytes = fields["bytes"]?.intValue, bytes >= 0 else { return nil }
        guard let packageId = fields["packageId"]?.stringValue, PathSafety.isSafeSegment(packageId) else { return nil }
        let updatedAt = FirestoreDate.parse(fields["updatedAt"])
        let seen = min(max(fields["seenRevision"]?.intValue ?? 0, 0), rev)
        return FieldVisitRecord(
            id: id,
            title: title,
            revision: rev,
            projectId: projectId,
            updatedAt: updatedAt,
            bytes: bytes,
            packageId: packageId,
            seenRevision: seen
        )
    }

    public static func sorted(_ visits: [FieldVisitRecord]) -> [FieldVisitRecord] {
        visits.sorted { a, b in
            let ka = a.updatedAt?.timeIntervalSince1970 ?? .infinity
            let kb = b.updatedAt?.timeIntervalSince1970 ?? .infinity
            return ka != kb ? ka > kb : a.id < b.id
        }
    }
}

public struct FieldSummary: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let text: String
    public let visitId: String
    public let reviewedAt: Date?

    public init(id: String, text: String, visitId: String, reviewedAt: Date?) {
        self.id = id
        self.text = text
        self.visitId = visitId
        self.reviewedAt = reviewedAt
    }

    public static func sorted(_ items: [FieldSummary]) -> [FieldSummary] {
        items.sorted { a, b in
            switch (a.reviewedAt, b.reviewedAt) {
            case let (x?, y?): x > y
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): a.id < b.id
            }
        }
    }
}

/// Exact walk-and-talk brief parser & numbered site photo mapper matching `GroundworkCore/AI/VisitNotes.swift`
/// and `packages/studio/src/crm/visitNotes.ts`.
public enum VisitNotes: Sendable {
    public static let headings = ["Client wishes", "Problems on site", "Keep as is", "Measurements", "Open questions"]

    public struct Line: Equatable, Hashable, Identifiable, Sendable {
        public var id: String { "\(text)|\(photos.map(String.init).joined(separator: ","))" }
        public let text: String
        public let photos: [Int]

        public init(text: String, photos: [Int]) {
            self.text = text
            self.photos = photos
        }
    }

    public struct Section: Equatable, Hashable, Identifiable, Sendable {
        public var id: String { heading.isEmpty ? "__intro" : heading }
        public let heading: String
        public var lines: [Line]

        public init(heading: String, lines: [Line]) {
            self.heading = heading
            self.lines = lines
        }
    }

    public struct Source: Equatable, Sendable {
        public let projectID: String
        public let visitID: String?

        public init(projectID: String, visitID: String? = nil) {
            self.projectID = projectID
            self.visitID = visitID
        }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private static func replacing(_ re: NSRegularExpression, in s: String, with t: String = "") -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    private static func parseHeading(_ line: String) -> String? {
        let hashes = regex(#"^\s*#{1,6}\s*"#)
        let hashesMarked = regex(#"^\s*#{1,6}\s"#)
        let boldMarked = regex(#"^\s*(\*\*|__).+(\*\*|__)\s*:?\s*$"#)
        let countRe = regex(#"\s*\(\d+\)$"#)

        var bare = replacing(hashes, in: line)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespaces)
        if bare.hasSuffix(":") { bare.removeLast() }
        bare = replacing(countRe, in: bare).trimmingCharacters(in: .whitespaces)
        guard !bare.isEmpty else { return nil }
        if let known = headings.first(where: { $0.lowercased() == bare.lowercased() }) { return known }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let marked = matches(hashesMarked, line) || trimmed.hasSuffix(":") || matches(boldMarked, line)
        let sentence = bare.hasSuffix(".") || bare.hasSuffix("!") || bare.hasSuffix("?")
        return marked && bare.count <= 40 && !sentence ? bare : nil
    }

    public static func photoNumbers(_ line: String) -> [Int] {
        let photoList = regex(#"\bphotos?\s*#?\s*(\d+(?:(?:\s*(?:,|&|\band\b|\bto\b)\s*|[-–—])#?\d+)*)"#)
        let listSeparator = regex(#"\s*(?:,|&|\band\b)\s*"#)
        let rangeRe = regex(#"^#?(\d+)(?:\s*\bto\b\s*|[-–—])#?(\d+)$"#)

        var out: [Int] = []
        func add(_ n: Int) {
            if n > 0, n <= 999, !out.contains(n) { out.append(n) }
        }
        let ns = line as NSString
        for m in photoList.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let list = ns.substring(with: m.range(at: 1))
            let parts = replacing(listSeparator, in: list, with: "\u{1F}").split(separator: "\u{1F}").map(String.init)
            for part in parts {
                let p = part.trimmingCharacters(in: .whitespaces)
                let pn = p as NSString
                if let r = rangeRe.firstMatch(in: p, range: NSRange(location: 0, length: pn.length)),
                   let a = Int(pn.substring(with: r.range(at: 1))),
                   let b = Int(pn.substring(with: r.range(at: 2))) {
                    if b >= a, b - a <= 50 {
                        for n in a...b { add(n) }
                    } else {
                        add(a); add(b)
                    }
                } else if let n = Int(p.replacingOccurrences(of: "#", with: "")) {
                    add(n)
                }
            }
        }
        return out
    }

    public static func parse(_ text: String) -> [Section] {
        let bullet = regex(#"^\s*(?:[-–—•*]|\d+[.)])\s+"#)
        var sections: [Section] = []
        var current: Int?
        for raw in text.components(separatedBy: .newlines) {
            guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let isBullet = matches(bullet, raw)
            if !isBullet, let h = parseHeading(raw) {
                if let i = sections.firstIndex(where: { $0.heading == h }) {
                    current = i
                } else {
                    sections.append(Section(heading: h, lines: []))
                    current = sections.count - 1
                }
                continue
            }
            let lineText = replacing(bullet, in: raw).trimmingCharacters(in: .whitespaces)
            guard !lineText.isEmpty else { continue }
            if current == nil {
                sections.append(Section(heading: "", lines: []))
                current = sections.count - 1
            }
            sections[current!].lines.append(Line(text: lineText, photos: photoNumbers(lineText)))
        }
        return sections.filter { !$0.lines.isEmpty }
    }

    public static func photoID(forNumber n: Int, origin: FieldVisitOrigin?) -> String? {
        let ids = origin?.photoIds ?? []
        return n >= 1 && n <= ids.count ? ids[n - 1] : nil
    }

    public static func sources(projectID: String, fieldVisit: FieldVisitOrigin?) -> [Source] {
        var out = projectID.isEmpty ? [] : [Source(projectID: projectID)]
        if let fv = fieldVisit, !fv.linkedProjectId.isEmpty, fv.linkedProjectId != projectID, !fv.visitId.isEmpty {
            out.append(Source(projectID: fv.linkedProjectId, visitID: fv.visitId))
        }
        return out
    }

    public static func merge(_ lists: [(source: Source, items: [FieldSummary])]) -> [FieldSummary] {
        var seen = Set<String>()
        var all: [FieldSummary] = []
        for (source, items) in lists {
            for it in items {
                if let visit = source.visitID, it.visitId != visit { continue }
                guard seen.insert("\(source.projectID)/\(it.id)").inserted else { continue }
                all.append(it)
            }
        }
        return FieldSummary.sorted(all)
    }
}

// MARK: - Homeowner Proposal Shares (shares/{shareId})

public struct ShareHighlight: Equatable, Hashable, Sendable {
    public var label: String
    public var qty: Double
    public var unit: String

    public init(label: String, qty: Double, unit: String) {
        self.label = label
        self.qty = qty
        self.unit = unit
    }
}

public struct ShareOption: Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var tier: String
    public var total: Double?
    public var highlights: [ShareHighlight]
    public var version: Double
    public var chunks: Int

    public init(id: String, label: String, tier: String, total: Double?, highlights: [ShareHighlight] = [], version: Double = 0, chunks: Int = 0) {
        self.id = id
        self.label = label
        self.tier = tier
        self.total = total
        self.highlights = highlights
        self.version = version
        self.chunks = chunks
    }
}

public struct SharePDF: Equatable, Hashable, Sendable {
    public var fileName: String
    public var bytes: Double
    public var sourceId: String
    public var madeAt: Double

    public init(fileName: String, bytes: Double, sourceId: String, madeAt: Double) {
        self.fileName = fileName
        self.bytes = bytes
        self.sourceId = sourceId
        self.madeAt = madeAt
    }
}

public struct HomeownerShare: Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var ownerUid: String
    public var clientId: String
    public var title: String
    public var clientName: String
    public var company: String
    public var designer: String
    public var logo: String
    public var message: String
    public var showPrices: Bool
    public var revoked: Bool
    public var createdAt: Double
    public var updatedAt: Double
    public var options: [ShareOption]
    public var optionIds: [String]
    public var pdf: SharePDF?

    public init(
        id: String,
        ownerUid: String,
        clientId: String,
        title: String,
        clientName: String,
        company: String = "",
        designer: String = "",
        logo: String = "",
        message: String = "",
        showPrices: Bool = true,
        revoked: Bool = false,
        createdAt: Double = 0,
        updatedAt: Double = 0,
        options: [ShareOption] = [],
        optionIds: [String] = [],
        pdf: SharePDF? = nil
    ) {
        self.id = id
        self.ownerUid = ownerUid
        self.clientId = clientId
        self.title = title
        self.clientName = clientName
        self.company = company
        self.designer = designer
        self.logo = logo
        self.message = message
        self.showPrices = showPrices
        self.revoked = revoked
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.options = options
        self.optionIds = optionIds
        self.pdf = pdf
    }

    public var url: URL {
        URL(string: "\(CloudConfig.publicShareOrigin)/p/\(id)")!
    }

    public static func isValidShareID(_ id: String) -> Bool {
        (20...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    public static func parse(id: String, fields f: [String: JSONValue]) -> HomeownerShare? {
        guard let owner = f["ownerUid"]?.stringValue, let client = f["clientId"]?.stringValue else { return nil }
        let opts: [ShareOption] = (f["options"]?.arrayValue ?? []).compactMap { raw in
            guard let oid = raw["id"]?.stringValue else { return nil }
            let hl = (raw["highlights"]?.arrayValue ?? []).map { h in
                ShareHighlight(
                    label: h["label"]?.stringValue ?? "",
                    qty: h["qty"]?.doubleValue ?? 0,
                    unit: h["unit"]?.stringValue ?? ""
                )
            }
            return ShareOption(
                id: oid,
                label: raw["label"]?.stringValue ?? "",
                tier: raw["tier"]?.stringValue ?? "",
                total: raw["total"]?.doubleValue,
                highlights: hl,
                version: raw["version"]?.doubleValue ?? 0,
                chunks: raw["chunks"]?.intValue ?? 0
            )
        }
        var pdf: SharePDF?
        if let p = f["pdf"]?.objectValue, let name = p["fileName"]?.stringValue {
            pdf = SharePDF(
                fileName: name,
                bytes: p["bytes"]?.doubleValue ?? 0,
                sourceId: p["sourceId"]?.stringValue ?? "",
                madeAt: p["madeAt"]?.doubleValue ?? 0
            )
        }
        return HomeownerShare(
            id: id,
            ownerUid: owner,
            clientId: client,
            title: f["title"]?.stringValue ?? "",
            clientName: f["clientName"]?.stringValue ?? "",
            company: f["company"]?.stringValue ?? "",
            designer: f["designer"]?.stringValue ?? "",
            logo: f["logo"]?.stringValue ?? "",
            message: f["message"]?.stringValue ?? "",
            showPrices: f["showPrices"]?.boolValue ?? true,
            revoked: f["revoked"]?.boolValue ?? false,
            createdAt: f["createdAt"]?.doubleValue ?? 0,
            updatedAt: f["updatedAt"]?.doubleValue ?? 0,
            options: opts,
            optionIds: (f["optionIds"]?.arrayValue ?? []).compactMap { $0.stringValue },
            pdf: pdf
        )
    }
}

public struct ShareFeedback: Equatable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable, Hashable {
        case comment, favorite, approve
    }

    public var id: String
    public var kind: Kind
    public var optionId: String
    public var name: String
    public var text: String
    public var createdAt: Double

    public init(id: String, kind: Kind, optionId: String, name: String, text: String, createdAt: Double) {
        self.id = id
        self.kind = kind
        self.optionId = optionId
        self.name = name
        self.text = text
        self.createdAt = createdAt
    }

    public var createdDate: Date {
        Date(timeIntervalSince1970: createdAt / 1000.0)
    }

    public static func parse(id: String, fields f: [String: JSONValue]) -> ShareFeedback? {
        guard let kindRaw = f["kind"]?.stringValue, let kind = Kind(rawValue: kindRaw) else { return nil }
        let created: Double
        if let d = FirestoreDate.parse(f["createdAt"]) {
            created = (d.timeIntervalSince1970 * 1000).rounded()
        } else if let n = f["createdAt"]?.doubleValue {
            created = n
        } else {
            created = (Date().timeIntervalSince1970 * 1000).rounded()
        }
        return ShareFeedback(
            id: id,
            kind: kind,
            optionId: f["optionId"]?.stringValue ?? "",
            name: f["name"]?.stringValue ?? "",
            text: f["text"]?.stringValue ?? "",
            createdAt: created
        )
    }

    public static func currentApproval(_ feedback: [ShareFeedback]) -> ShareFeedback? {
        feedback.filter { $0.kind == .approve }.max { $0.createdAt < $1.createdAt }
    }

    public static func currentFavorite(_ feedback: [ShareFeedback]) -> ShareFeedback? {
        feedback.filter { $0.kind == .favorite }.max { $0.createdAt < $1.createdAt }
    }
}

// MARK: - AI Options & Plans

public enum AITier: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case good, better, best, custom
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}

public enum AIPlanStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case ideas, sizes
    public var label: String {
        self == .ideas ? "Different ideas" : "One plan, three sizes"
    }
}

public struct ProposalOption: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var tier: AITier
    public var name: String
    public var summary: String
    public var scope: [String]
    public var budget: Double
    public var group: Int?
    public var shown: Bool?

    public var id: String { "\(tier.rawValue)|\(group ?? 1)|\(name)" }

    public init(tier: AITier, name: String, summary: String, scope: [String], budget: Double, group: Int? = nil, shown: Bool? = nil) {
        self.tier = tier
        self.name = name
        self.summary = summary
        self.scope = scope
        self.budget = budget
        self.group = group
        self.shown = shown
    }
}

public struct SavedAIPlan: Codable, Equatable, Sendable {
    public var brief: String
    public var options: [ProposalOption]
    public var input: String
    public var created: Double
    public var style: AIPlanStyle?
}

public struct AISetOption: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { "\(tier.rawValue)|\(group ?? 1)|\(name)" }
    public var tier: AITier
    public var name: String
    public var summary: String
    public var scope: [String]
    public var budget: Double
    public var designId: String?
    public var designName: String?
    public var builtAt: Double?
    public var group: Int?
    public var shown: Bool?

    public init(from o: ProposalOption, designId: String? = nil, designName: String? = nil, builtAt: Double? = nil) {
        self.tier = o.tier
        self.name = o.name
        self.summary = o.summary
        self.scope = o.scope
        self.budget = o.budget
        self.designId = designId
        self.designName = designName
        self.builtAt = builtAt
        self.group = o.group
        self.shown = o.shown
    }
}

public struct AIOptionSet: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var created: Double
    public var modified: Double
    public var title: String
    public var input: String
    public var brief: String
    public var options: [AISetOption]
    public var model: String?
    public var style: AIPlanStyle?

    public init(
        id: String,
        created: Double,
        modified: Double,
        title: String,
        input: String,
        brief: String,
        options: [AISetOption],
        model: String? = nil,
        style: AIPlanStyle? = nil
    ) {
        self.id = id
        self.created = created
        self.modified = modified
        self.title = title
        self.input = input
        self.brief = brief
        self.options = options
        self.model = model
        self.style = style
    }
}

// MARK: - Media & Property Captures

public enum ProjectMediaKind: String, Codable, CaseIterable, Hashable, Sendable {
    case photo, video, audio, image
}

public struct ProjectMediaItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var projectId: String
    public var kind: ProjectMediaKind
    public var name: String
    public var created: Double
    public var width: Int?
    public var height: Int?
    public var contentType: String

    public init(
        id: String,
        projectId: String,
        kind: ProjectMediaKind,
        name: String,
        created: Double,
        width: Int? = nil,
        height: Int? = nil,
        contentType: String
    ) {
        self.id = id
        self.projectId = projectId
        self.kind = kind
        self.name = name
        self.created = created
        self.width = width
        self.height = height
        self.contentType = contentType
    }

    public var isVisual: Bool {
        kind == .photo || kind == .image || contentType.hasPrefix("image/")
    }
}

public struct CaptureRecord: Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var propertyId: String
    public var propertyIds: [String]
    public var address: String
    public var addressKey: String
    public var createdAt: Double
    public var status: String
    public var fileCount: Int
    public var uploadedCount: Int
    public var totalBytes: Int
    public var coverFile: String
    public var modified: Double

    public static func parse(id: String, fields f: [String: JSONValue]) -> CaptureRecord? {
        guard PathSafety.isSafeSegment(id), f["schemaVersion"] == .number(1) else { return nil }
        guard let propertyId = f["propertyId"]?.stringValue, PathSafety.isSafeSegment(propertyId) else { return nil }
        return CaptureRecord(
            id: id,
            propertyId: propertyId,
            propertyIds: (f["propertyIds"]?.arrayValue ?? []).compactMap { $0.stringValue },
            address: f["address"]?.stringValue ?? "",
            addressKey: f["addressKey"]?.stringValue ?? "",
            createdAt: f["createdAt"]?.doubleValue ?? 0,
            status: f["status"]?.stringValue ?? "complete",
            fileCount: f["fileCount"]?.intValue ?? 0,
            uploadedCount: f["uploadedCount"]?.intValue ?? 0,
            totalBytes: f["totalBytes"]?.intValue ?? 0,
            coverFile: f["coverFile"]?.stringValue ?? "",
            modified: f["modified"]?.doubleValue ?? 0
        )
    }
}

// MARK: - Feature Toggles (Exact parity with packages/studio/src/app/features.ts)

public enum StudioFeature: String, CaseIterable, Identifiable, Codable, Sendable {
    case propertyCapture
    case presentation
    case estimates
    case construction
    case analysis
    case camera
    case assistants
    case precision
    case fieldVisits

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .propertyCapture: "Property capture"
        case .presentation: "Presentation"
        case .estimates: "Estimates & proposals"
        case .construction: "Construction plans"
        case .analysis: "Site analysis"
        case .camera: "Advanced camera"
        case .assistants: "AI assistants"
        case .precision: "Precision drawing aids"
        case .fieldVisits: "Field visits"
        }
    }

    public var tvDescription: String {
        switch self {
        case .propertyCapture: "Aerial satellite overlays and saved Property Capture imagery on the 4K site viewer."
        case .presentation: "Client Presentation Mode, 4K Before/After showcase, and Ambient Showroom screensaver."
        case .estimates: "Good / Better / Best proposals, Smart Data takeoffs, and Homeowner QR handoff."
        case .construction: "Desktop-only sheet layout & CAD export (viewable in Site Plan takeoff summary on TV)."
        case .analysis: "Zone coverage and plant/hardscape breakdown on the TV site plan."
        case .camera: "Saved 3D camera views and isometric property preview angles."
        case .assistants: "On-TV Design with AI (Gemini / Local AI routing) and AI lead concept previews."
        case .precision: "Desktop-only 2D snapping & overlapping-object cycling."
        case .fieldVisits: "Field visits inbox, blue unread badges, and walk-and-talk briefs paired with site photos."
        }
    }

    public var defaultOn: Bool {
        switch self {
        case .propertyCapture, .presentation, .estimates, .assistants, .precision: true
        case .construction, .analysis, .camera, .fieldVisits: false
        }
    }

    public var isSupportedOnTV: Bool {
        switch self {
        case .construction, .precision: false
        default: true
        }
    }
}

public struct StudioFeatureFlags: Equatable, Sendable {
    public var flags: [StudioFeature: Bool]
    public static let storageKey = "groundwork.features"

    public init(_ flags: [StudioFeature: Bool] = [:]) {
        self.flags = flags
    }

    public init(json: String) {
        let raw = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        var map: [StudioFeature: Bool] = [:]
        for (k, v) in raw {
            if let f = StudioFeature(rawValue: k), let b = v as? Bool {
                map[f] = b
            }
        }
        self.flags = map
    }

    public var json: String {
        let raw = Dictionary(uniqueKeysWithValues: flags.map { ($0.key.rawValue, $0.value) })
        guard let d = try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    public func isOn(_ f: StudioFeature) -> Bool {
        flags[f] ?? f.defaultOn
    }

    public mutating func set(_ f: StudioFeature, _ on: Bool) {
        flags[f] = on
    }

    public static var allOn: StudioFeatureFlags {
        StudioFeatureFlags(Dictionary(uniqueKeysWithValues: StudioFeature.allCases.map { ($0, true) }))
    }
}

// MARK: - Helpers

public enum PathSafety: Sendable {
    public static func isSafeSegment(_ s: String) -> Bool {
        guard (1...200).contains(s.count), s != ".", s != ".." else { return false }
        return s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }
}

public enum FirestoreDate: Sendable {
    public static func parse(_ value: JSONValue?) -> Date? {
        guard let s = value?.stringValue else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
