import Foundation

public struct ShowroomRepository: Sendable {
    private let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }

    public func refresh(uid: String, token: String) async throws -> ShowroomSnapshot {
        async let projectDocs = FirestoreREST.listDocuments("users/\(uid)/projects", token: token, session: session)
        async let clientDocs = FirestoreREST.listDocuments("users/\(uid)/clients", token: token, session: session)
        async let leadDocs = FirestoreREST.listDocuments("users/\(uid)/leads", token: token, session: session)
        async let visitDocs = FirestoreREST.listDocuments("users/\(uid)/fieldVisits", token: token, session: session)
        async let proposalDocs = FirestoreREST.queryOwnerShares(uid: uid, token: token, session: session)
        async let settingsDoc = FirestoreREST.getDocument("users/\(uid)/preferences/settings", token: token, session: session)
        async let routingDoc = FirestoreREST.getDocument("users/\(uid)/preferences/aiRouting", token: token, session: session)

        let docs = try await (projectDocs, clientDocs, leadDocs, visitDocs, proposalDocs, settingsDoc, routingDoc)
        let activeProjects = docs.0.filter { $0.fields["deleted"]?.bool != true }
        var snapshot = ShowroomSnapshot()
        snapshot.projects = activeProjects.map(ProjectCard.init(document:)).sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        snapshot.clients = docs.1.filter { $0.fields["deleted"]?.bool != true }.map(ClientCard.init(document:)).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        snapshot.leads = docs.2.map(LeadCard.init(document:)).sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        snapshot.visits = docs.3.compactMap { FieldVisitCard(document: $0) }.sorted { ($0.updatedAt ?? .distantFuture) > ($1.updatedAt ?? .distantFuture) }
        var proposals: [ProposalCard] = []
        for document in docs.4 {
            let feedbackDocuments = try? await FirestoreREST.listDocuments("shares/\(document.id)/feedback", token: token, session: session)
            let feedback = (feedbackDocuments ?? []).sorted {
                ($0.fields["createdAt"]?.date ?? .distantPast) < ($1.fields["createdAt"]?.date ?? .distantPast)
            }.compactMap { item in
                item.fields["text"]?.string ?? item.fields["message"]?.string ?? item.fields["comment"]?.string
            }.filter { !$0.isEmpty }
            if let proposal = ProposalCard(document: document, feedback: feedback), !proposal.revoked { proposals.append(proposal) }
        }
        snapshot.proposals = proposals.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        snapshot.settings = AccountSettingsSummary(settings: docs.5?.fields ?? [:], ai: docs.6?.fields ?? [:])

        let recentIDs = Array(activeProjects.prefix(8).map(\.id))
        var summaries: [String: [FieldSummaryCard]] = [:]
        for projectID in recentIDs {
            guard FieldVisitCard.safeSegment(projectID) else { continue }
            let briefDocs = try? await FirestoreREST.listDocuments("users/\(uid)/projects/\(projectID)/fieldSummaries", token: token, session: session)
            summaries[projectID] = briefDocs?.map(FieldSummaryCard.init(document:)).sorted { ($0.reviewedAt ?? .distantPast) > ($1.reviewedAt ?? .distantPast) } ?? []
        }
        snapshot.summaries = summaries

        var media: [String: [ShowroomMedia]] = [:]
        for projectID in recentIDs.prefix(6) {
            guard FieldVisitCard.safeSegment(projectID) else { continue }
            media[projectID] = (try? await FirebaseStorageREST.listImages(uid: uid, projectID: projectID, token: token, session: session)) ?? []
        }
        snapshot.media = media
        return snapshot
    }

    public func mediaData(_ item: ShowroomMedia, uid: String, token: String) async throws -> Data {
        try await FirebaseStorageREST.download(item, uid: uid, token: token, session: session)
    }

    public func freshSession(_ current: FirebaseSession) async throws -> FirebaseSession {
        try await FirebaseAuthREST.refresh(current, session: session)
    }
}

public indirect enum JSONValue: Sendable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    public var foundationObject: Any {
        switch self {
        case .object(let value): value.mapValues(\.foundationObject)
        case .array(let value): value.map(\.foundationObject)
        case .string(let value): value
        case .number(let value): value
        case .bool(let value): value
        case .null: NSNull()
        }
    }
}

public struct DesignGenerateRequest: Sendable {
    public let model: String
    public let systemInstruction: String
    public let responseSchema: JSONValue
    public let prompt: String
    public init(model: String = "gemini-3.1-flash-lite", systemInstruction: String, responseSchema: JSONValue, prompt: String) {
        self.model = model; self.systemInstruction = systemInstruction; self.responseSchema = responseSchema; self.prompt = prompt
    }
}

public enum DesignGenerateREST {
    public static let endpoint = URL(string: "https://us-central1-\(TVCloudConfig.projectID).cloudfunctions.net/designGenerate")!

    public static func generate(_ requestData: DesignGenerateRequest, idToken: String, appCheckToken: String,
                                session: URLSession = .shared) async throws -> String {
        let content: [String: Any] = ["role": "user", "parts": [["text": requestData.prompt]]]
        let data: [String: Any] = [
            "model": requestData.model, "systemInstruction": requestData.systemInstruction,
            "responseSchema": requestData.responseSchema.foundationObject, "thinking": false, "contents": [content]
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.setValue(appCheckToken, forHTTPHeaderField: "X-Firebase-AppCheck")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["data": data])
        let (body, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudAPIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw CloudAPIError.http(http.statusCode, String(message.prefix(600)))
        }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        guard let text = ((json["result"] as? [String: Any])?["text"] as? String), !text.isEmpty else { throw CloudAPIError.invalidResponse }
        return text
    }
}
