import Foundation

/// Direct Firestore REST client matching every path, schema, and security rule in `apps/web/firestore.rules`.
public enum FirestoreREST: Sendable {
    public static func documentURL(_ path: String) -> URL {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        let encoded = path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0)
        }
        return URL(string: CloudConfig.firestoreBaseURL + "/" + encoded.joined(separator: "/"))!
    }

    public static func documentName(_ path: String) -> String {
        "projects/\(CloudConfig.projectID)/databases/(default)/documents/\(path)"
    }

    public static func decodeFields(_ raw: JSONValue?) -> [String: JSONValue] {
        guard let map = raw?.objectValue else { return [:] }
        return map.compactMapValues { decodeTypedValue($0) }
    }

    public static func decodeTypedValue(_ raw: JSONValue) -> JSONValue? {
        guard let dict = raw.objectValue, let (kind, val) = dict.first else { return nil }
        switch kind {
        case "nullValue":
            return .null
        case "booleanValue":
            return val.boolValue.map(JSONValue.bool)
        case "integerValue":
            if let s = val.stringValue, let d = Double(s) { return .number(d) }
            if let d = val.doubleValue { return .number(d) }
            return nil
        case "doubleValue":
            if let d = val.doubleValue { return .number(d) }
            if let s = val.stringValue, let d = Double(s) { return .number(d) }
            return nil
        case "stringValue", "timestampValue", "referenceValue", "bytesValue":
            return val.stringValue.map(JSONValue.string)
        case "mapValue":
            return .object(decodeFields(val["fields"]))
        case "arrayValue":
            let values = val["values"]?.arrayValue ?? []
            return .array(values.compactMap { decodeTypedValue($0) })
        case "geoPointValue":
            let lat = val["latitude"]?.doubleValue ?? 0
            let lon = val["longitude"]?.doubleValue ?? 0
            return .object(["latitude": .number(lat), "longitude": .number(lon)])
        default:
            return nil
        }
    }

    public static func encodeTypedValue(_ value: Any) -> [String: Any] {
        switch value {
        case is NSNull:
            return ["nullValue": NSNull()]
        case let s as String:
            return ["stringValue": s]
        case let b as Bool:
            return ["booleanValue": b]
        case let i as Int:
            return ["integerValue": String(i)]
        case let d as Double:
            return d.rounded() == d && abs(d) < 9e15
                ? ["integerValue": String(Int64(d))]
                : ["doubleValue": d]
        case let a as [Any]:
            return ["arrayValue": ["values": a.map(encodeTypedValue)]]
        case let o as [String: Any]:
            return ["mapValue": ["fields": o.mapValues(encodeTypedValue)]]
        default:
            return ["nullValue": NSNull()]
        }
    }

    public static func getDocument(_ path: String, idToken: String, http: any CloudHTTP) async throws -> [String: JSONValue]? {
        var request = URLRequest(url: documentURL(path))
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        do {
            let obj = try await http.jsonObject(request)
            return decodeFields(obj["fields"])
        } catch CloudError.server(404, _) {
            return nil
        }
    }

    public static func listDocuments(_ path: String, idToken: String, http: any CloudHTTP) async throws -> [(id: String, fields: [String: JSONValue])] {
        var out: [(String, [String: JSONValue])] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(url: documentURL(path), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "pageSize", value: "300")]
                + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: c.url!)
            request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
            let obj = try await http.jsonObject(request)
            for doc in obj["documents"]?.arrayValue ?? [] {
                guard let name = doc["name"]?.stringValue,
                      let id = name.split(separator: "/").last.map(String.init) else { continue }
                out.append((id, decodeFields(doc["fields"])))
            }
            pageToken = obj["nextPageToken"]?.stringValue
        } while pageToken != nil
        return out
    }

    public static func commit(_ writes: [[String: Any]], idToken: String, http: any CloudHTTP) async throws {
        guard !writes.isEmpty else { return }
        var request = URLRequest(url: URL(string: CloudConfig.firestoreBaseURL + ":commit")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["writes": writes])
        _ = try await http.jsonObject(request)
    }

    public static func updateWrite(_ path: String, fields: [String: Any], mask: [String]? = nil, mustExist: Bool = false) -> [String: Any] {
        var write: [String: Any] = [
            "update": [
                "name": documentName(path),
                "fields": fields.mapValues(encodeTypedValue),
            ]
        ]
        if let mask { write["updateMask"] = ["fieldPaths": mask] }
        if mustExist { write["currentDocument"] = ["exists": true] }
        return write
    }

    // MARK: - Domain Queries

    public static func listProjects(uid: String, idToken: String, http: any CloudHTTP) async throws -> [CloudProjectRecord] {
        guard PathSafety.isSafeSegment(uid) else { return [] }
        let docs = try await listDocuments("users/\(uid)/projects", idToken: idToken, http: http)
        return docs
            .compactMap { CloudProjectRecord.parse(id: $0.id, fields: $0.fields) }
            .filter { !$0.deleted }
            .sorted { $0.modified > $1.modified }
    }

    public static func downloadProjectDocument(
        uid: String,
        record: CloudProjectRecord,
        idToken: String,
        http: any CloudHTTP
    ) async throws -> ProjectDocument? {
        guard record.chunks > 0 else { return nil }
        let versionStr = String(Int64(record.version))
        var assembled = ""
        for idx in 0..<record.chunks {
            let path = "users/\(uid)/projects/\(record.id)/chunks/\(versionStr)_\(idx)"
            guard let fields = try await getDocument(path, idToken: idToken, http: http),
                  let part = fields["d"]?.stringValue else {
                return nil
            }
            assembled += part
        }
        return try ProjectDocument.decode(from: Data(assembled.utf8))
    }

    public static func listClients(uid: String, idToken: String, http: any CloudHTTP) async throws -> [ClientRecord] {
        guard PathSafety.isSafeSegment(uid) else { return [] }
        let docs = try await listDocuments("users/\(uid)/clients", idToken: idToken, http: http)
        return docs.compactMap { ClientRecord.parse(id: $0.id, fields: $0.fields) }
            .sorted { $0.modified > $1.modified }
    }

    public static func listLeads(uid: String, idToken: String, http: any CloudHTTP) async throws -> [WebsiteLead] {
        guard PathSafety.isSafeSegment(uid) else { return [] }
        let docs = try await listDocuments("users/\(uid)/leads", idToken: idToken, http: http)
        return WebsiteLead.sorted(docs.compactMap { WebsiteLead.parse(id: $0.id, fields: $0.fields) })
    }

    public static func markLeadSeen(uid: String, leadID: String, idToken: String, http: any CloudHTTP, now: Date = Date()) async throws {
        guard PathSafety.isSafeSegment(uid), PathSafety.isSafeSegment(leadID) else { return }
        let ms = (now.timeIntervalSince1970 * 1000).rounded()
        let write = updateWrite("users/\(uid)/leads/\(leadID)", fields: ["seenAt": ms], mask: ["seenAt"], mustExist: true)
        try await commit([write], idToken: idToken, http: http)
    }

    public static func decideLead(
        uid: String,
        leadID: String,
        status: WebsiteLead.Status,
        clientID: String = "",
        idToken: String,
        http: any CloudHTTP,
        now: Date = Date()
    ) async throws {
        guard PathSafety.isSafeSegment(uid), PathSafety.isSafeSegment(leadID) else { return }
        let ms = (now.timeIntervalSince1970 * 1000).rounded()
        let write = updateWrite(
            "users/\(uid)/leads/\(leadID)",
            fields: ["status": status.rawValue, "decidedAt": ms, "clientId": status == .accepted ? clientID : ""],
            mask: ["status", "decidedAt", "clientId"],
            mustExist: true
        )
        try await commit([write], idToken: idToken, http: http)
    }

    public static func listFieldVisits(uid: String, idToken: String, http: any CloudHTTP) async throws -> [FieldVisitRecord] {
        guard PathSafety.isSafeSegment(uid) else { return [] }
        let docs = try await listDocuments("users/\(uid)/fieldVisits", idToken: idToken, http: http)
        return FieldVisitRecord.sorted(docs.compactMap { FieldVisitRecord.parse(id: $0.id, fields: $0.fields) })
    }

    public static func markFieldVisitSeen(uid: String, visit: FieldVisitRecord, idToken: String, http: any CloudHTTP) async throws {
        guard PathSafety.isSafeSegment(uid), PathSafety.isSafeSegment(visit.id), visit.revision >= 1 else { return }
        let write = updateWrite(
            "users/\(uid)/fieldVisits/\(visit.id)",
            fields: ["seenRevision": visit.revision],
            mask: ["seenRevision"],
            mustExist: true
        )
        try await commit([write], idToken: idToken, http: http)
    }

    public static func listFieldSummaries(
        uid: String,
        projectID: String,
        fieldVisit: FieldVisitOrigin?,
        idToken: String,
        http: any CloudHTTP
    ) async throws -> [FieldSummary] {
        let sources = VisitNotes.sources(projectID: projectID, fieldVisit: fieldVisit)
        var collected: [(source: VisitNotes.Source, items: [FieldSummary])] = []
        for (idx, src) in sources.enumerated() {
            do {
                let docs = try await listDocuments("users/\(uid)/projects/\(src.projectID)/fieldSummaries", idToken: idToken, http: http)
                let items = docs.map { id, fields in
                    FieldSummary(
                        id: id,
                        text: fields["text"]?.stringValue ?? "",
                        visitId: fields["visitId"]?.stringValue ?? "",
                        reviewedAt: FirestoreDate.parse(fields["reviewedAt"])
                    )
                }
                collected.append((src, items))
            } catch where idx > 0 {
                collected.append((src, []))
            }
        }
        return VisitNotes.merge(collected)
    }

    public static func listCaptures(uid: String, idToken: String, http: any CloudHTTP) async throws -> [CaptureRecord] {
        guard PathSafety.isSafeSegment(uid) else { return [] }
        let docs = try await listDocuments("users/\(uid)/captures", idToken: idToken, http: http)
        return docs.compactMap { CaptureRecord.parse(id: $0.id, fields: $0.fields) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public static func listShares(ownerUID: String, idToken: String, http: any CloudHTTP) async throws -> [HomeownerShare] {
        let filter: [String: Any] = [
            "fieldFilter": [
                "field": ["fieldPath": "ownerUid"],
                "op": "EQUAL",
                "value": ["stringValue": ownerUID],
            ]
        ]
        let query: [String: Any] = [
            "structuredQuery": [
                "from": [["collectionId": "shares"]],
                "where": filter,
                "limit": 100,
            ]
        ]
        var request = URLRequest(url: URL(string: CloudConfig.firestoreBaseURL + ":runQuery")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: query)
        let rows = try await http.jsonArray(request)
        var shares: [HomeownerShare] = []
        for row in rows {
            guard let doc = row["document"]?.objectValue,
                  let name = doc["name"]?.stringValue,
                  let id = name.split(separator: "/").last.map(String.init) else { continue }
            if let share = HomeownerShare.parse(id: id, fields: decodeFields(doc["fields"])) {
                shares.append(share)
            }
        }
        return shares.sorted { $0.updatedAt > $1.updatedAt }
    }

    public static func listShareFeedback(shareID: String, idToken: String, http: any CloudHTTP) async throws -> [ShareFeedback] {
        guard HomeownerShare.isValidShareID(shareID) else { return [] }
        let docs = try await listDocuments("shares/\(shareID)/feedback", idToken: idToken, http: http)
        return docs.compactMap { ShareFeedback.parse(id: $0.id, fields: $0.fields) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public static func readAIRouting(uid: String, idToken: String, http: any CloudHTTP) async throws -> AIRoutingPreferences {
        guard PathSafety.isSafeSegment(uid) else { return .defaults }
        let fields = try await getDocument("users/\(uid)/preferences/aiRouting", idToken: idToken, http: http)
        return AIRoutingPreferences.parse(fields)
    }

    public static func readAccountFeatures(uid: String, idToken: String, http: any CloudHTTP) async throws -> StudioFeatureFlags? {
        guard PathSafety.isSafeSegment(uid) else { return nil }
        guard let fields = try await getDocument("users/\(uid)/preferences/settings", idToken: idToken, http: http),
              let featObj = fields["config"]?["features"]?.objectValue else {
            return nil
        }
        var flags = StudioFeatureFlags()
        for (k, v) in featObj {
            if let f = StudioFeature(rawValue: k), let b = v.boolValue {
                flags.set(f, b)
            }
        }
        return flags
    }

    /// Ping Firestore connectivity and measure round-trip latency in milliseconds.
    public static func healthPing(uid: String, idToken: String, http: any CloudHTTP) async -> (ok: Bool, latencyMs: Int, message: String) {
        let start = Date()
        do {
            _ = try await getDocument("users/\(uid)/preferences/studio", idToken: idToken, http: http)
            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
            return (true, ms, "Connected to landscape-logics")
        } catch {
            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
            return (false, ms, error.localizedDescription)
        }
    }
}
