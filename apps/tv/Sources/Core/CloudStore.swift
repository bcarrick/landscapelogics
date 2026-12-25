import Foundation

actor CloudStore {
    let http: CloudHTTP

    init(http: CloudHTTP = URLSessionHTTP()) {
        self.http = http
    }

    func assertAccess(session: FirebaseSession) async throws {
        if session.email.lowercased() == CloudConfig.ownerEmail { return }
        let path = "access/\(session.email.lowercased())"
        guard let fields = try await FirestoreREST.getDocument(path, idToken: session.idToken, http: http),
              fields["role"]?.stringValue == "admin" || fields["role"]?.stringValue == "member" else {
            throw CloudError.accessDenied
        }
    }

    func listProjects(uid: String, idToken: String) async throws -> [CloudProjectRecord] {
        try await FirestoreREST.listDocuments("users/\(uid)/projects", idToken: idToken, http: http).compactMap { id, fields in
            guard let modified = fields["modified"] as? Double else { return nil }
            let deleted = fields["deleted"] as? Bool ?? false
            if deleted { return nil }
            let meta = ProjectMeta.parse(id: id, meta: fields["meta"] as? [String: Any] ?? [:], modified: modified)
            return CloudProjectRecord(
                id: id, meta: meta, modified: modified,
                version: fields["version"] as? Double ?? 0,
                chunks: Int(fields["chunks"] as? Double ?? 0),
                deleted: false
            )
        }
        .sorted { $0.modified > $1.modified }
    }

    func downloadProject(_ record: CloudProjectRecord, uid: String, idToken: String) async throws -> [String: Any] {
        var text = ""
        for i in 0..<record.chunks {
            let path = "users/\(uid)/projects/\(record.id)/chunks/\(Int64(record.version))_\(i)"
            guard let fields = try await FirestoreREST.getPlain(path, idToken: idToken, http: http),
                  let part = fields["d"] as? String else {
                throw CloudError.network("A project chunk is missing. Refresh and try again.")
            }
            text += part
        }
        return (try JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    func uploadProject(uid: String, projectID: String, json: [String: Any], meta: [String: Any], idToken: String) async throws {
        let data = try JSONSerialization.data(withJSONObject: json)
        let text = String(decoding: data, as: UTF8.self)
        let version = (Date().timeIntervalSince1970 * 1000).rounded()
        let parts = chunks(text)
        for (i, part) in parts.enumerated() {
            try await FirestoreREST.commit([
                FirestoreREST.update("users/\(uid)/projects/\(projectID)/chunks/\(Int64(version))_\(i)", ["d": part]),
            ], idToken: idToken, http: http)
        }
        let record: [String: Any] = [
            "meta": meta, "modified": version, "version": version, "chunks": parts.count, "deleted": false,
        ]
        try await FirestoreREST.commit([
            FirestoreREST.update("users/\(uid)/projects/\(projectID)", record),
        ], idToken: idToken, http: http)
    }

    func listClients(uid: String, idToken: String) async throws -> [ClientRecord] {
        try await FirestoreREST.listDocuments("users/\(uid)/clients", idToken: idToken, http: http).compactMap { id, fields in
            if fields["deleted"] as? Bool == true { return nil }
            let rec = fields["rec"] as? [String: Any] ?? [:]
            return ClientRecord(
                id: rec["id"] as? String ?? id,
                name: rec["name"] as? String ?? "",
                phone: rec["phone"] as? String ?? "",
                email: rec["email"] as? String ?? "",
                address: rec["address"] as? String ?? "",
                notes: rec["notes"] as? String ?? "",
                requirements: rec["requirements"] as? String ?? "",
                budgetRange: rec["budgetRange"] as? String ?? ""
            )
        }
    }

    func listVisits(uid: String, idToken: String) async throws -> [FieldVisitRecord] {
        let docs = try await FirestoreREST.listDocuments("users/\(uid)/fieldVisits", idToken: idToken, http: http)
        return docs.compactMap { id, plain in
            // Re-encode through JSONValue for the strict parser.
            let data = try? JSONSerialization.data(withJSONObject: wrap(plain))
            let raw = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            return FieldVisitRules.parse(id: id, fields: FirestoreREST.fields(raw?["fields"] ?? typed(plain)))
        }
        .sorted { ($0.updatedAt ?? .distantFuture) > ($1.updatedAt ?? .distantFuture) }
    }

    func listLeads(uid: String, idToken: String) async throws -> [WebsiteLead] {
        let docs = try await FirestoreREST.listDocuments("users/\(uid)/leads", idToken: idToken, http: http)
        return docs.compactMap { id, plain in
            LeadRules.parse(id: id, fields: typedJSON(plain))
        }
        .sorted { ($0.receivedAt ?? .distantFuture) > ($1.receivedAt ?? .distantFuture) }
    }

    func markLeadSeen(uid: String, leadID: String, idToken: String) async throws {
        var write = FirestoreREST.update("users/\(uid)/leads/\(leadID)", ["seenAt": ISO8601DateFormatter().string(from: Date())])
        write["updateMask"] = ["fieldPaths": ["seenAt"]]
        write["currentDocument"] = ["exists": true]
        try await FirestoreREST.commit([write], idToken: idToken, http: http)
    }

    func markVisitSeen(uid: String, visit: FieldVisitRecord, idToken: String) async throws {
        var write = FirestoreREST.update("users/\(uid)/fieldVisits/\(visit.id)", ["seenRevision": visit.revision])
        write["updateMask"] = ["fieldPaths": ["seenRevision"]]
        write["currentDocument"] = ["exists": true]
        try await FirestoreREST.commit([write], idToken: idToken, http: http)
    }

    func fieldSummaries(uid: String, projectID: String, idToken: String) async throws -> [FieldSummary] {
        let docs = try await FirestoreREST.listDocuments("users/\(uid)/projects/\(projectID)/fieldSummaries", idToken: idToken, http: http)
        return docs.map { id, f in
            FieldSummary(
                id: id,
                text: f["text"] as? String ?? "",
                visitId: f["visitId"] as? String ?? "",
                reviewedAt: (f["reviewedAt"] as? String).flatMap { FirestoreREST.date(.string($0)) }
            )
        }
        .sorted { ($0.reviewedAt ?? .distantPast) > ($1.reviewedAt ?? .distantPast) }
    }

    func listMedia(uid: String, projectID: String, idToken: String) async throws -> [ProjectMediaItem] {
        let prefix = "users/\(uid)/media/\(projectID)/"
        var ids: [String] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(string: "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o")!
            c.queryItems = [
                URLQueryItem(name: "prefix", value: prefix),
                URLQueryItem(name: "delimiter", value: "/"),
                URLQueryItem(name: "maxResults", value: "1000"),
            ] + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: c.url!)
            request.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
            let json = try await http.json(request)
            for item in json["items"] as? [[String: Any]] ?? [] {
                guard let name = item["name"] as? String, name.hasPrefix(prefix) else { continue }
                ids.append(String(name.dropFirst(prefix.count)))
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        var items: [ProjectMediaItem] = []
        for id in ids where FieldVisitRules.isSafeSegment(id) {
            let path = prefix + id
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path
            var request = URLRequest(url: URL(string: "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o/\(encoded)")!)
            request.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
            guard let meta = try? await http.json(request) else { continue }
            let custom = meta["metadata"] as? [String: Any] ?? [:]
            items.append(ProjectMediaItem(
                id: id,
                projectId: projectID,
                kind: custom["kind"] as? String ?? "image",
                name: custom["name"] as? String ?? id,
                created: Double(custom["created"] as? String ?? "") ?? 0,
                contentType: meta["contentType"] as? String ?? "image/jpeg"
            ))
        }
        return items.sorted { $0.created > $1.created }
    }

    func downloadMedia(uid: String, projectID: String, id: String, idToken: String) async throws -> Data {
        let path = "users/\(uid)/media/\(projectID)/\(id)"
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path
        var request = URLRequest(url: URL(string: "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o/\(encoded)?alt=media")!)
        request.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await http.send(request)
        guard (200..<300).contains(response.statusCode) else { throw CloudError.server(response.statusCode, "Couldn’t download media.") }
        return data
    }

    func downloadStorage(path: String, idToken: String) async throws -> Data {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path
        var request = URLRequest(url: URL(string: "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o/\(encoded)?alt=media")!)
        request.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await http.send(request)
        guard (200..<300).contains(response.statusCode) else { throw CloudError.server(response.statusCode, "Couldn’t download a file.") }
        return data
    }

    func uploadMedia(uid: String, item: ProjectMediaItem, data: Data, idToken: String) async throws {
        let path = "users/\(uid)/media/\(item.projectId)/\(item.id)"
        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path
        var c = URLComponents(string: "https://firebasestorage.googleapis.com/v0/b/\(CloudConfig.storageBucket)/o")!
        c.queryItems = [URLQueryItem(name: "name", value: path)]
        var request = URLRequest(url: c.url!)
        request.httpMethod = "POST"
        request.setValue("Firebase \(idToken)", forHTTPHeaderField: "Authorization")
        let boundary = UUID().uuidString
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let resource: [String: Any] = [
            "name": path, "contentType": item.contentType,
            "metadata": ["kind": item.kind, "name": item.name, "created": String(Int64(item.created))],
        ]
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=utf-8\r\n\r\n".utf8))
        body.append(try JSONSerialization.data(withJSONObject: resource))
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: \(item.contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--".utf8))
        request.httpBody = body
        _ = encodedPath
        _ = try await http.json(request)
    }

    func findShare(uid: String, clientID: String, idToken: String) async throws -> HomeownerShare? {
        let structured: [String: Any] = [
            "from": [["collectionId": "shares"]],
            "where": ["compositeFilter": ["op": "AND", "filters": [
                ["fieldFilter": ["field": ["fieldPath": "ownerUid"], "op": "EQUAL", "value": ["stringValue": uid]]],
                ["fieldFilter": ["field": ["fieldPath": "clientId"], "op": "EQUAL", "value": ["stringValue": clientID]]],
            ]]],
            "limit": 1,
        ]
        var request = URLRequest(url: URL(string: FirestoreREST.base + ":runQuery")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["structuredQuery": structured])
        let rows = try await http.jsonArray(request)
        for row in rows {
            guard let doc = row["document"] as? [String: Any], let name = doc["name"] as? String,
                  let id = name.split(separator: "/").last.map(String.init) else { continue }
            if let share = parseShare(id: id, fields: FirestoreREST.plainFields(doc["fields"])) { return share }
        }
        return nil
    }

    func shareFeedback(shareID: String, idToken: String) async throws -> [ShareFeedback] {
        let docs = try await FirestoreREST.listDocuments("shares/\(shareID)/feedback", idToken: idToken, http: http)
        return docs.compactMap { id, f -> ShareFeedback? in
            guard let kind = ShareFeedback.Kind(rawValue: f["kind"] as? String ?? "") else { return nil }
            let created: Double
            if let s = f["createdAt"] as? String, let d = FirestoreREST.date(.string(s)) {
                created = d.timeIntervalSince1970 * 1000
            } else {
                created = f["createdAt"] as? Double ?? 0
            }
            return ShareFeedback(id: id, kind: kind, optionId: f["optionId"] as? String ?? "", name: f["name"] as? String ?? "", text: f["text"] as? String ?? "", createdAt: created)
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    func preferences(uid: String, idToken: String) async throws -> (features: StudioFeatureFlags, aiRouting: [String: Any], settings: [String: Any]) {
        let settings = try await FirestoreREST.getPlain("users/\(uid)/preferences/settings", idToken: idToken, http: http) ?? [:]
        let config = settings["config"] as? [String: Any] ?? [:]
        let routing = try await FirestoreREST.getPlain("users/\(uid)/preferences/aiRouting", idToken: idToken, http: http) ?? [:]
        return (StudioFeatureFlags.parse(config["features"]), routing, settings)
    }

    private func parseShare(id: String, fields f: [String: Any]) -> HomeownerShare? {
        guard let owner = f["ownerUid"] as? String, let client = f["clientId"] as? String else { return nil }
        let options: [ShareOption] = (f["options"] as? [Any] ?? []).compactMap { raw in
            guard let o = raw as? [String: Any], let oid = o["id"] as? String else { return nil }
            let hl = (o["highlights"] as? [Any] ?? []).compactMap { h -> ShareHighlight? in
                guard let h = h as? [String: Any] else { return nil }
                return ShareHighlight(label: h["label"] as? String ?? "", qty: h["qty"] as? Double ?? 0, unit: h["unit"] as? String ?? "")
            }
            return ShareOption(id: oid, label: o["label"] as? String ?? "", tier: o["tier"] as? String ?? "", total: o["total"] as? Double, highlights: hl)
        }
        return HomeownerShare(
            id: id, ownerUid: owner, clientId: client,
            title: f["title"] as? String ?? "", clientName: f["clientName"] as? String ?? "",
            company: f["company"] as? String ?? "", showPrices: f["showPrices"] as? Bool ?? true,
            revoked: f["revoked"] as? Bool ?? false, options: options,
            optionIds: (f["optionIds"] as? [Any] ?? []).compactMap { $0 as? String }
        )
    }

    private func chunks(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var bytes = 0
        for ch in text {
            let n = ch.utf8.count
            if bytes + n > 700_000 && !current.isEmpty {
                parts.append(current)
                current = ""
                bytes = 0
            }
            current.append(ch)
            bytes += n
        }
        parts.append(current)
        return parts
    }

    /// Convert plain JSON into Firestore typed values so FieldVisitRules can parse REST-shaped documents.
    private func typed(_ plain: [String: Any]) -> [String: Any] {
        plain.mapValues { typedValue($0) }
    }

    private func typedValue(_ value: Any) -> [String: Any] {
        FirestoreREST.firestoreValue(value)
    }

    private func typedJSON(_ plain: [String: Any]) -> [String: JSONValue] {
        FirestoreREST.fields(typed(plain))
    }

    private func wrap(_ plain: [String: Any]) -> [String: Any] { ["fields": typed(plain)] }
}
