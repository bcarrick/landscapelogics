// Homeowner proposal links, over Firestore REST in exactly the web app's layout (packages/studio src/share/ there), so a
// link made here opens on the same homeowner page and the web app and Landscape Logics for Windows see it too:
//
//   shares/{shareId}                            the proposal: who owns it, the client, the options and their totals
//   shares/{shareId}/designs/{optId}_{v}_{i}    { d }  a trimmed design's JSON (web app shape) in pieces
//   shares/{shareId}/feedback/{autoId}          history; comments are public writes, decisions go through the callable
//
// A link can also carry a proposal PDF to download (the share's `pdf` field and Storage shares/{shareId}/proposal.pdf).
// Only the web app attaches one for now; publishing from here keeps whatever PDF the link already has.
//
// shareId is a random 24-character id, so the link is the key. The rules (apps/web/firestore.rules) let anyone with the
// link read a share that isn't turned off, and only its owner list, change or read feedback.
// What leaves the account is trimmed with the web app's own code (WebInterop: trimProjectForShare), so a link made
// here never carries more than one made in the browser.

import Foundation
import Security

public struct ShareHighlight: Equatable, Sendable {
    public var label: String
    public var qty: Double
    public var unit: String

    public init(label: String, qty: Double, unit: String) {
        self.label = label
        self.qty = qty
        self.unit = unit
    }
}

public struct ShareOption: Equatable, Sendable {
    /// The contractor's project id.
    public var id: String
    public var label: String
    public var tier: String
    /// Estimated total in USD, or nil when the contractor hides prices.
    public var total: Double?
    public var highlights: [ShareHighlight]
    public var version: Double
    public var chunks: Int
}

/// The proposal PDF attached to a link (SharePdf in shareModel.ts).
public struct SharePDF: Equatable, Sendable {
    public var fileName: String
    public var bytes: Double
    public var sourceId: String
    public var madeAt: Double

    var fields: [String: Any] { ["fileName": fileName, "bytes": bytes, "sourceId": sourceId, "madeAt": madeAt] }
}

/// The public, server-owned summary of the homeowner's current decision.
public struct ShareDecision: Equatable, Sendable {
    public enum Kind: String, Sendable { case favorite, approve }
    public var kind: Kind
    public var optionId: String
    /// Milliseconds since 1970.
    public var updatedAt: Double

    var fields: [String: Any] { ["kind": kind.rawValue, "optionId": optionId, "updatedAt": updatedAt] }
}

public struct HomeownerShare: Equatable, Identifiable, Sendable {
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
    /// The proposal PDF the homeowner can download, if one is attached.
    public var pdf: SharePDF? = nil
    /// The authoritative decision shared across homeowner devices.
    public var decision: ShareDecision? = nil

    /// The public address of the link, the same one the web app gives desktop copies (shareUrl in shareCloud.ts).
    public var url: URL { HomeownerShares.url(for: id) }
}

public struct ShareFeedback: Equatable, Identifiable, Sendable {
    /// approve: the homeowner approved an option with their typed full name (a record, not a signature).
    public enum Kind: String, Sendable { case comment, favorite, approve }
    public var id: String
    public var kind: Kind
    /// The option the feedback is about ("" = the proposal as a whole).
    public var optionId: String
    public var name: String
    public var text: String
    /// Milliseconds since 1970.
    public var createdAt: Double

    public init(id: String, kind: Kind, optionId: String, name: String, text: String, createdAt: Double) {
        self.id = id
        self.kind = kind
        self.optionId = optionId
        self.name = name
        self.text = text
        self.createdAt = createdAt
    }
}

/// One design option ready to publish: its trimmed design and what the homeowner's card shows.
public struct PreparedShareOption: Sendable {
    public var projectID: String
    /// The trimmed design, as JSON text in the web app's shape.
    public var designJSON: String
    public var label: String
    public var tier: String
    public var total: Double
    public var highlights: [ShareHighlight]

    public init(projectID: String, designJSON: String, label: String, tier: String, total: Double, highlights: [ShareHighlight]) {
        self.projectID = projectID
        self.designJSON = designJSON
        self.label = label
        self.tier = tier
        self.total = total
        self.highlights = highlights
    }
}

public struct ShareDetails: Sendable {
    public var clientId: String
    public var title: String
    public var clientName: String
    public var company: String
    public var designer: String
    /// A data: URL, or "".
    public var logo: String
    public var message: String
    public var showPrices: Bool

    public init(clientId: String, title: String, clientName: String, company: String, designer: String, logo: String, message: String, showPrices: Bool) {
        self.clientId = clientId
        self.title = title
        self.clientName = clientName
        self.company = company
        self.designer = designer
        self.logo = logo
        self.message = message
        self.showPrices = showPrices
    }
}

public enum ShareError: LocalizedError, Equatable {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let m): m }
    }
}

public enum HomeownerShares {
    public static let schemaVersion = 1
    /// A link shows at most this many options (the rules allow 12).
    public static let maxOptions = 12
    /// Logos are kept as data URLs; a very large one is left off the public page (LOGO_MAX in shareCloud.ts).
    public static let logoMax = 200_000
    /// Where the hosted web app serves homeowner pages for links made outside a browser.
    public static let publicOrigin = "https://landscape-logics.web.app"

    public static func url(for id: String) -> URL {
        URL(string: "\(publicOrigin)/p/\(id)")!
    }

    /// An unguessable link id: 24 characters from a 62-letter alphabet (newShareId in shareModel.ts).
    public static func newShareID(random: (Int) -> [UInt8] = HomeownerShares.secureRandom) -> String {
        let abc = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var out = ""
        while out.count < 24 {
            for b in random(32) where b < 248 && out.count < 24 {
                out.append(abc[Int(b) % 62])
            }
        }
        return out
    }

    public static func secureRandom(_ n: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: n)
        if SecRandomCopyBytes(kSecRandomDefault, n, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            for i in 0..<n { bytes[i] = UInt8.random(in: 0...255, using: &generator) }
        }
        return bytes
    }

    public static func isValidShareID(_ id: String) -> Bool {
        (20...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    static func chunkID(_ optionID: String, _ version: Double, _ i: Int) -> String {
        "\(optionID)_\(CloudProjects.versionString(version))_\(i)"
    }

    // MARK: - Preparing designs (the web app's code, through WebInterop)

    /// Trims each design and works out its total and highlights, exactly as the web app's Share dialog does.
    /// `projects` are designs in the web app's shape (WebInterop.webProject(fromSharedFile:)).
    public static func prepare(_ projects: [(projectID: String, webJSON: Data, label: String, tier: String)],
                               interop: WebInterop = .shared) throws -> [PreparedShareOption] {
        let lines = try projects.map { try interop.estimateLines(ofWebProject: $0.webJSON) }
        let highlights = try interop.invoke("shareHighlights", [lines]) as? [[[String: Any]]] ?? []
        return try projects.enumerated().map { n, p in
            let trimmed = String(decoding: try interop.shareDesign(ofWebProject: p.webJSON), as: UTF8.self)
            let total = lines[n].reduce(0) { $0 + (($1["total"] as? NSNumber)?.doubleValue ?? 0) }
            let hl = (n < highlights.count ? highlights[n] : []).map {
                ShareHighlight(label: $0["label"] as? String ?? "", qty: ($0["qty"] as? NSNumber)?.doubleValue ?? 0, unit: $0["unit"] as? String ?? "")
            }
            return PreparedShareOption(projectID: p.projectID, designJSON: trimmed, label: p.label, tier: p.tier, total: total, highlights: hl)
        }
    }

    /// The activity-log line for a feedback entry (feedbackActivityText in shareModel.ts).
    public static func activityText(for f: ShareFeedback, labels: [String: String], interop: WebInterop = .shared) -> String {
        let entry: [String: Any] = ["id": f.id, "schemaVersion": 1, "kind": f.kind.rawValue, "optionId": f.optionId,
                                    "name": f.name, "text": f.text, "createdAt": f.createdAt]
        if let text = try? interop.invoke("shareFeedbackText", [entry, labels]) as? String { return text }
        let who = f.name.isEmpty ? "Homeowner" : f.name
        switch f.kind {
        case .approve: return "\(who) approved \(labels[f.optionId] ?? "an option") on the proposal link"
        case .favorite: return "\(who) picked \(labels[f.optionId] ?? "an option") as their favorite on the proposal link"
        case .comment: return "\(who) commented on the proposal link: “\(f.text)”"
        }
    }

    /// The homeowner's approval: the newest one (currentApproval in shareModel.ts).
    public static func currentApproval(_ feedback: [ShareFeedback]) -> ShareFeedback? {
        feedback.filter { $0.kind == .approve }.max { $0.createdAt < $1.createdAt }
    }

    /// The homeowner's current decision: approval is final, otherwise the newest favorite is provisional.
    public static func currentDecision(_ feedback: [ShareFeedback]) -> ShareFeedback? {
        currentApproval(feedback) ?? currentFavorite(feedback)
    }

    /// The homeowner's current pick: the newest favorite.
    public static func currentFavorite(_ feedback: [ShareFeedback]) -> ShareFeedback? {
        feedback.filter { $0.kind == .favorite }.max { $0.createdAt < $1.createdAt }
    }

    // MARK: - Reading

    /// The contractor's existing link for a client, if there is one.
    public static func find(ownerUID: String, clientID: String, idToken: String, http: CloudHTTP) async throws -> HomeownerShare? {
        func equals(_ field: String, _ value: String) -> [String: Any] {
            let filter: [String: Any] = ["field": ["fieldPath": field], "op": "EQUAL", "value": ["stringValue": value]]
            return ["fieldFilter": filter]
        }
        let composite: [String: Any] = ["op": "AND", "filters": [equals("ownerUid", ownerUID), equals("clientId", clientID)]]
        let structured: [String: Any] = ["from": [["collectionId": "shares"]], "where": ["compositeFilter": composite], "limit": 1]
        let query: [String: Any] = ["structuredQuery": structured]
        var request = URLRequest(url: URL(string: FirestoreREST.base + ":runQuery")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: query)
        let rows = try await jsonArray(request, http: http)
        for row in rows {
            guard let doc = row["document"] as? [String: Any], let name = doc["name"] as? String,
                  let id = name.split(separator: "/").last.map(String.init) else { continue }
            if let share = parseShare(id: id, fields: CloudProjects.plainFields(doc["fields"])) { return share }
        }
        return nil
    }

    public static func get(_ id: String, idToken: String, http: CloudHTTP) async throws -> HomeownerShare? {
        guard isValidShareID(id) else { return nil }
        var request = URLRequest(url: FirestoreREST.url("shares/\(id)"))
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        do {
            return parseShare(id: id, fields: CloudProjects.plainFields(try await http.json(request)["fields"]))
        } catch CloudError.server(404, _) {
            return nil
        }
    }

    /// Everything homeowners have sent on a link, newest first. Owner only.
    public static func feedback(shareID: String, idToken: String, http: CloudHTTP) async throws -> [ShareFeedback] {
        guard isValidShareID(shareID) else { return [] }
        let docs = try await CloudProjects.listDocuments("shares/\(shareID)/feedback", idToken: idToken, http: http)
        return docs.compactMap { parseFeedback(id: $0.0, fields: $0.1) }.sorted { $0.createdAt > $1.createdAt }
    }

    static func parseShare(id: String, fields f: [String: Any]) -> HomeownerShare? {
        guard let owner = f["ownerUid"] as? String, let client = f["clientId"] as? String else { return nil }
        let options: [ShareOption] = (f["options"] as? [Any] ?? []).compactMap { raw in
            guard let o = raw as? [String: Any], let oid = o["id"] as? String else { return nil }
            let hl = (o["highlights"] as? [Any] ?? []).compactMap { h -> ShareHighlight? in
                guard let h = h as? [String: Any] else { return nil }
                return ShareHighlight(label: h["label"] as? String ?? "", qty: h["qty"] as? Double ?? 0, unit: h["unit"] as? String ?? "")
            }
            return ShareOption(id: oid, label: o["label"] as? String ?? "", tier: o["tier"] as? String ?? "", total: o["total"] as? Double,
                               highlights: hl, version: o["version"] as? Double ?? 0, chunks: Int(o["chunks"] as? Double ?? 0))
        }
        var pdf: SharePDF?
        if let p = f["pdf"] as? [String: Any], let name = p["fileName"] as? String {
            pdf = SharePDF(fileName: name, bytes: p["bytes"] as? Double ?? 0, sourceId: p["sourceId"] as? String ?? "", madeAt: p["madeAt"] as? Double ?? 0)
        }
        var decision: ShareDecision?
        if let d = f["decision"] as? [String: Any],
           let kind = ShareDecision.Kind(rawValue: d["kind"] as? String ?? "") {
            decision = ShareDecision(kind: kind, optionId: d["optionId"] as? String ?? "", updatedAt: d["updatedAt"] as? Double ?? 0)
        }
        return HomeownerShare(
            id: id, ownerUid: owner, clientId: client,
            title: f["title"] as? String ?? "", clientName: f["clientName"] as? String ?? "",
            company: f["company"] as? String ?? "", designer: f["designer"] as? String ?? "", logo: f["logo"] as? String ?? "",
            message: f["message"] as? String ?? "", showPrices: f["showPrices"] as? Bool ?? true, revoked: f["revoked"] as? Bool ?? false,
            createdAt: f["createdAt"] as? Double ?? 0, updatedAt: f["updatedAt"] as? Double ?? 0,
            options: options, optionIds: (f["optionIds"] as? [Any] ?? []).compactMap { $0 as? String }, pdf: pdf, decision: decision)
    }

    static func parseFeedback(id: String, fields f: [String: Any]) -> ShareFeedback? {
        guard let kindRaw = f["kind"] as? String, let kind = ShareFeedback.Kind(rawValue: kindRaw) else { return nil }
        let created: Double
        if let s = f["createdAt"] as? String, let d = FirestoreREST.date(.string(s)) {
            created = (d.timeIntervalSince1970 * 1000).rounded()
        } else if let n = f["createdAt"] as? Double {
            created = n
        } else {
            created = (Date().timeIntervalSince1970 * 1000).rounded()
        }
        return ShareFeedback(id: id, kind: kind, optionId: f["optionId"] as? String ?? "", name: f["name"] as? String ?? "",
                             text: f["text"] as? String ?? "", createdAt: created)
    }

    // MARK: - Writing

    /// Creates or refreshes a client's link with the given options and returns its id. The share record is written
    /// first (the rules check the design chunks' owner through it), then each design, then the option list; designs
    /// from earlier publishes go last. Same order as publishShare in shareCloud.ts.
    public static func publish(ownerUID: String, details: ShareDetails, options input: [PreparedShareOption], existingID: String?,
                               idToken: String, http: CloudHTTP, now: () -> Date = Date.init,
                               progress: (String) -> Void = { _ in }) async throws -> String {
        guard !input.isEmpty else { throw ShareError.message("Pick at least one design to share.") }
        guard input.count <= maxOptions else { throw ShareError.message("A link can show at most \(maxOptions) designs.") }
        guard input.allSatisfy({ FieldVisits.isSafeSegment($0.projectID) }) else { throw ShareError.message("A design has an id that can’t be shared.") }
        if let existingID, !isValidShareID(existingID) { throw ShareError.message("The existing link’s id isn’t valid.") }
        let id = existingID ?? newShareID()
        func ms() -> Double { (now().timeIntervalSince1970 * 1000).rounded() }
        let started = ms()
        var base: [String: Any] = [
            "schemaVersion": schemaVersion,
            "ownerUid": ownerUID,
            "clientId": String(details.clientId.prefix(200)),
            "title": String(details.title.prefix(200)),
            "clientName": String(details.clientName.prefix(200)),
            "company": String(details.company.prefix(200)),
            "designer": String(details.designer.prefix(200)),
            "logo": details.logo.count <= logoMax ? details.logo : "",
            "message": String(details.message.prefix(4000)),
            "showPrices": details.showPrices,
            "revoked": false,
            "createdAt": started,
            "updatedAt": started,
            "options": [Any](),
            "optionIds": [Any](),
        ]
        let path = "shares/\(id)"
        var preservedDecision: ShareDecision?
        if existingID == nil {
            try await CloudProjects.commit([CloudProjects.update(path, base)], idToken: idToken, http: http)
        } else if let prev = try await get(id, idToken: idToken, http: http) {
            if prev.createdAt > 0 { base["createdAt"] = prev.createdAt }
            // Keep a proposal PDF the web app attached (this app doesn't attach one yet).
            if let pdf = prev.pdf { base["pdf"] = pdf.fields }
            preservedDecision = prev.decision
        }

        var options: [[String: Any]] = []
        var keep = Set<String>()
        for o in input {
            progress("Uploading \(o.label)…")
            let version = ms()
            let parts = CloudProjects.chunks(o.designJSON)
            for start in stride(from: 0, to: parts.count, by: CloudProjects.chunksPerCommit) {
                let writes = (start..<min(parts.count, start + CloudProjects.chunksPerCommit)).map { i -> [String: Any] in
                    let cid = chunkID(o.projectID, version, i)
                    keep.insert(cid)
                    return CloudProjects.update("\(path)/designs/\(cid)", ["d": parts[i]])
                }
                try await CloudProjects.commit(writes, idToken: idToken, http: http)
            }
            options.append([
                "id": o.projectID,
                "label": String(o.label.prefix(200)),
                "tier": o.tier,
                "total": details.showPrices ? o.total.rounded() as Any : NSNull() as Any,
                "highlights": o.highlights.map { ["label": $0.label, "qty": $0.qty, "unit": $0.unit] as [String: Any] },
                "version": version,
                "chunks": parts.count,
            ])
        }
        progress("Publishing the link…")
        var final = base
        let optionIds = options.map { $0["id"] as? String ?? "" }
        final["options"] = options
        final["optionIds"] = optionIds
        if let preservedDecision, optionIds.contains(preservedDecision.optionId) {
            final["decision"] = preservedDecision.fields
        }
        final["updatedAt"] = ms()
        try await CloudProjects.commit([CloudProjects.update(path, final)], idToken: idToken, http: http)

        let stale = try await CloudProjects.listDocuments("\(path)/designs", idToken: idToken, http: http).map(\.0).filter { !keep.contains($0) }
        for start in stride(from: 0, to: stale.count, by: 400) {
            let writes: [[String: Any]] = stale[start..<min(stale.count, start + 400)].map {
                ["delete": CloudProjects.documentName("\(path)/designs/\($0)")]
            }
            try await CloudProjects.commit(writes, idToken: idToken, http: http)
        }
        return id
    }

    /// Turns a link off (the homeowner sees "no longer available") or back on. Only these two fields change.
    public static func setRevoked(_ id: String, revoked: Bool, idToken: String, http: CloudHTTP, now: Date = Date()) async throws {
        guard isValidShareID(id) else { return }
        var write = CloudProjects.update("shares/\(id)", ["revoked": revoked, "updatedAt": (now.timeIntervalSince1970 * 1000).rounded()])
        write["updateMask"] = ["fieldPaths": ["revoked", "updatedAt"]]
        write["currentDocument"] = ["exists": true]
        try await CloudProjects.commit([write], idToken: idToken, http: http)
    }

    /// Turns off a client's link, if it has one that's on (the web app does this when a client is deleted).
    public static func revokeLink(ownerUID: String, clientID: String, idToken: String, http: CloudHTTP) async throws {
        guard let share = try await find(ownerUID: ownerUID, clientID: clientID, idToken: idToken, http: http), !share.revoked else { return }
        try await setRevoked(share.id, revoked: true, idToken: idToken, http: http)
    }

    /// The mailto: link that sends the homeowner the message and link (the web dialog's Email button).
    public static func mailto(email: String, message: String, url: URL) -> URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = email
        c.queryItems = [URLQueryItem(name: "subject", value: "Your landscape design"),
                        URLQueryItem(name: "body", value: "\(message.trimmingCharacters(in: .whitespacesAndNewlines))\n\n\(url.absoluteString)")]
        return c.url
    }

    /// A JSON array answer (runQuery), with HTTP errors as CloudError like CloudHTTP.json.
    static func jsonArray(_ request: URLRequest, http: CloudHTTP) async throws -> [[String: Any]] {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await http.send(request)
        } catch let error as CloudError {
            throw error
        } catch {
            throw CloudError.network("Couldn’t reach the server. Check your connection and try again.")
        }
        let object = try? JSONSerialization.jsonObject(with: data)
        guard (200..<300).contains(response.statusCode) else {
            throw CloudError.server(response.statusCode, URLSessionHTTP.errorMessage(object as? [String: Any] ?? [:]))
        }
        return object as? [[String: Any]] ?? []
    }
}
