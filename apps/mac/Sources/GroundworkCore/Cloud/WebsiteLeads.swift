// Website leads on the Mac, matching the web app (packages/studio src/cloud/leadModel.ts and src/cloud/leads.ts):
// estimate requests from the designer's own website form, written by the leadIntake and leadRead Cloud Functions at
// users/{uid}/leads/{leadId}. The Mac lists them, accepts one into a client (with the request as its requirements)
// or sets it aside as not a lead. Accepting goes through the same rules as the web app, so a lead accepted on either
// app reads the same.

import Foundation

public struct WebsiteLead: Equatable, Sendable, Identifiable {
    public enum Status: String, Sendable { case new, accepted, rejected }

    public struct Photo: Equatable, Sendable {
        public let path: String
        public let contentType: String
    }

    public struct PhotoReading: Equatable, Sendable {
        public let index: Int
        /// yard, inspiration, plan or other
        public let kind: String
        public let description: String
    }

    public let id: String
    public var status: Status
    public let site: String
    /// nil until the server stamps it.
    public let receivedAt: Date?
    public let name: String
    public let phone: String
    public let email: String
    public let address: String
    public let service: String
    public let message: String
    public let photosAttached: Int
    public let photos: [Photo]
    /// pending, done, failed or skipped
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

    /// The form's address box, else one AI found in the message.
    public var bestAddress: (address: String, fromMessage: Bool) {
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return (typed, false) }
        let found = aiStatus == "done" ? addressFromMessage.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return (found, !found.isEmpty)
    }
}

public enum WebsiteLeads {
    public static let schemaVersion = 1

    private static func strings(_ v: JSONValue?) -> [String] {
        guard case .array(let a)? = v else { return [] }
        return a.compactMap { $0.stringValue }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// A lead document, or nil when this version can't read it (newer schema or malformed).
    public static func parse(id: String, fields f: [String: JSONValue]) -> WebsiteLead? {
        guard FieldVisits.isSafeSegment(id), f["schemaVersion"] == .number(Double(schemaVersion)) else { return nil }
        let name = f["name"]?.stringValue ?? ""
        let email = f["email"]?.stringValue ?? ""
        guard !name.isEmpty || !email.isEmpty else { return nil }
        var photos: [WebsiteLead.Photo] = []
        if case .array(let list)? = f["photos"] {
            for p in list {
                guard let path = p["path"]?.stringValue, !path.isEmpty else { continue }
                photos.append(.init(path: path, contentType: p["contentType"]?.stringValue ?? ""))
            }
        }
        let ai = f["ai"]
        var readings: [WebsiteLead.PhotoReading] = []
        if case .array(let list)? = ai?["photos"] {
            for p in list {
                guard let i = p["index"]?.doubleValue, i >= 0, i.rounded() == i else { continue }
                let kind = p["kind"]?.stringValue ?? "other"
                readings.append(.init(index: Int(i), kind: ["yard", "inspiration", "plan"].contains(kind) ? kind : "other",
                                      description: p["description"]?.stringValue ?? ""))
            }
        }
        var received: Date?
        if let stamp = f["receivedAt"], stamp != .null { received = FirestoreREST.date(stamp) }
        return WebsiteLead(
            id: id,
            status: WebsiteLead.Status(rawValue: f["status"]?.stringValue ?? "") ?? .new,
            site: f["site"]?.stringValue ?? "",
            receivedAt: received,
            name: name,
            phone: f["phone"]?.stringValue ?? "",
            email: email,
            address: f["address"]?.stringValue ?? "",
            service: f["service"]?.stringValue ?? "",
            message: f["message"]?.stringValue ?? "",
            photosAttached: Int(f["photosAttached"]?.doubleValue ?? Double(photos.count)),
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
            clientId: f["clientId"]?.stringValue ?? ""
        )
    }

    /// Newest first; a lead the server hasn't stamped yet is the newest of all.
    public static func sorted(_ leads: [WebsiteLead]) -> [WebsiteLead] {
        leads.sorted { a, b in
            let ka = a.receivedAt?.timeIntervalSince1970 ?? .infinity
            let kb = b.receivedAt?.timeIntervalSince1970 ?? .infinity
            return ka != kb ? ka > kb : a.id < b.id
        }
    }

    /// Digits only, without a leading US country code.
    public static func phoneKey(_ phone: String) -> String {
        let digits = phone.filter { $0.isASCII && $0.isNumber }
        return digits.count == 11 && digits.hasPrefix("1") ? String(digits.dropFirst()) : digits
    }

    /// An existing client with the same email, else the same phone (7 digits or more). Never matched by name alone.
    public static func matchClient(_ lead: WebsiteLead, in clients: [ClientRecord]) -> ClientRecord? {
        let email = lead.email.trimmingCharacters(in: .whitespaces).lowercased()
        if !email.isEmpty, let c = clients.first(where: { $0.email.trimmingCharacters(in: .whitespaces).lowercased() == email }) {
            return c
        }
        let phone = phoneKey(lead.phone)
        guard phone.count >= 7 else { return nil }
        return clients.first { phoneKey($0.phone) == phone }
    }

    static func dateText(_ d: Date?) -> String {
        guard let d else { return "today" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: d)
    }

    /// The requirements text accepting a lead adds (the web app's leadRequirements).
    public static func requirements(for lead: WebsiteLead) -> String {
        var lines = ["Website request, \(dateText(lead.receivedAt))\(lead.service.isEmpty ? "" : " (\(lead.service))")"]
        let draft = lead.requirements.trimmingCharacters(in: .whitespacesAndNewlines)
        if lead.aiStatus == "done", !draft.isEmpty { lines += ["", draft] }
        let inspiration = lead.photoReadings.filter { $0.kind == "inspiration" && !$0.description.trimmingCharacters(in: .whitespaces).isEmpty }
        if !inspiration.isEmpty { lines += ["", "Inspiration photo:"] + inspiration.map { "- \($0.description.trimmingCharacters(in: .whitespaces))" } }
        let message = lead.message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty { lines += ["", "In their words:", message] }
        return lines.joined(separator: "\n")
    }

    /// The note accepting a lead adds (the web app's leadNote).
    public static func note(for lead: WebsiteLead) -> String {
        var parts = ["From \(lead.site.isEmpty ? "the website form" : lead.site) on \(dateText(lead.receivedAt))."]
        if !lead.service.isEmpty { parts.append("Service: \(lead.service).") }
        if lead.photosAttached > 0 { parts.append("\(lead.photosAttached == 1 ? "1 photo" : "\(lead.photosAttached) photos") sent (in the lead and the email).") }
        if !lead.budget.isEmpty { parts.append("Budget: \(lead.budget).") }
        if !lead.timeline.isEmpty { parts.append("Timeline: \(lead.timeline).") }
        return parts.joined(separator: " ")
    }

    private static func append(_ existing: String?, _ add: String, max: Int) -> String {
        let base = (existing ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let joined = base.isEmpty ? add : "\(base)\n\n\(add)"
        return String(joined.prefix(max))
    }

    /// The client accepting a lead saves: a new one, or the matched one with the request added (the web app's clientFromLead).
    public static func client(from lead: WebsiteLead, match: ClientRecord?) -> ClientRecord {
        let address = lead.bestAddress.address
        if var c = match {
            if c.phone.isEmpty { c.phone = lead.phone }
            if c.email.isEmpty { c.email = lead.email }
            if c.address.isEmpty { c.address = address }
            c.requirements = append(c.requirements, requirements(for: lead), max: ClientRequirements.maxLength)
            c.notes = append(c.notes, note(for: lead), max: 100_000)
            return c
        }
        return ClientRecord(name: lead.name.isEmpty ? lead.email : lead.name, phone: lead.phone, email: lead.email,
                            address: address, leadSource: "Website", budgetRange: "", notes: note(for: lead),
                            requirements: String(requirements(for: lead).prefix(ClientRequirements.maxLength)))
    }

    // MARK: - Account

    public static func list(uid: String, idToken: String, http: CloudHTTP) async throws -> [WebsiteLead] {
        guard FieldVisits.isSafeSegment(uid) else { throw FieldVisitError.message("Invalid account.") }
        var leads: [WebsiteLead] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(url: FirestoreREST.url("users/\(uid)/leads"), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "pageSize", value: "300")] + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: c.url!)
            request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
            let json = try await http.json(request)
            for doc in json["documents"] as? [[String: Any]] ?? [] {
                guard let name = doc["name"] as? String, let id = name.split(separator: "/").last.map(String.init) else { continue }
                if let lead = parse(id: id, fields: FirestoreREST.fields(doc["fields"])) { leads.append(lead) }
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return sorted(leads)
    }

    /// Marks a lead accepted (with the client it went to), not a lead, or back to new. Only these fields change.
    public static func decide(uid: String, leadID: String, status: WebsiteLead.Status, clientID: String = "",
                              idToken: String, http: CloudHTTP, now: Date = Date()) async throws {
        guard FieldVisits.isSafeSegment(uid), FieldVisits.isSafeSegment(leadID) else { return }
        let client = status == .accepted && FieldVisits.isSafeSegment(clientID) ? clientID : ""
        var write = CloudProjects.update("users/\(uid)/leads/\(leadID)", [
            "status": status.rawValue, "decidedAt": (now.timeIntervalSince1970 * 1000).rounded(), "clientId": client,
        ])
        write["updateMask"] = ["fieldPaths": ["status", "decidedAt", "clientId"]]
        write["currentDocument"] = ["exists": true]
        try await CloudProjects.commit([write], idToken: idToken, http: http)
    }

    /// A photo's Cloud Storage URL, always under the lead's own folder in the signed-in account.
    public static func photoURL(uid: String, lead: WebsiteLead, index: Int) -> URL? {
        guard lead.photos.indices.contains(index) else { return nil }
        let path = lead.photos[index].path
        guard path.hasPrefix("users/\(uid)/leads/\(lead.id)/") else { return nil }
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path
        return URL(string: "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o/\(encoded)?alt=media")
    }
}
