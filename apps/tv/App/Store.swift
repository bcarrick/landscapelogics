import Foundation
import SwiftUI

@MainActor
final class TVStore: ObservableObject {
    @Published private(set) var session: FirebaseSession?
    @Published private(set) var projects: [TVProject] = []
    @Published private(set) var clients: [Client] = []
    @Published private(set) var leads: [Lead] = []
    @Published private(set) var fieldVisits: [FieldVisit] = []
    @Published private(set) var proposals: [Proposal] = []
    @Published private(set) var catalog: [CatalogItem] = []
    @Published var presentationMode = false
    @Published var ambientEnabled = false
    @Published var searchText = ""
    @Published var statusFilter: PipelineStage?
    @Published var sortNewestFirst = true
    @Published var deviceCode: DeviceCode?
    @Published var isSigningIn = false
    @Published private(set) var isLoading = false
    @Published var error: String?
    @Published private(set) var aiRoute = "Gemini"
    @Published private(set) var aiEndpoint = "Checking…"
    @Published private(set) var connectionHealthy = false
    @Published private(set) var designProgress: String?

    private let keychain = SessionKeychain()
    private var refreshTask: Task<Void, Never>?

    var filteredProjects: [TVProject] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return projects.filter { project in
            (statusFilter == nil || project.stage == statusFilter)
            && (query.isEmpty || "\(project.name) \(project.clientName) \(project.address)".lowercased().contains(query))
        }.sorted {
            sortNewestFirst ? $0.modified > $1.modified : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func mapImageURL(project: TVProject) async -> URL? {
        guard let session else { return nil }
        do {
            let result = try await FirebaseREST.callable(
                "mapsKey", data: ["purpose": "browser"], token: session.idToken
            )
            guard let key = result["key"] as? String, !key.isEmpty else { return nil }
            var components = URLComponents(string: "https://maps.googleapis.com/maps/api/staticmap")!
            components.queryItems = [
                URLQueryItem(name: "center", value: project.address),
                URLQueryItem(name: "zoom", value: "20"),
                URLQueryItem(name: "size", value: "640x640"),
                URLQueryItem(name: "scale", value: "2"),
                URLQueryItem(name: "maptype", value: "satellite"),
                URLQueryItem(name: "key", value: key),
            ]
            return components.url
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func start() {
        catalog = CatalogLoader.load()
        presentationMode = UserDefaults.standard.bool(forKey: "tv.presentationMode")
        if let saved = keychain.load() {
            session = saved
            Task { await refresh() }
        }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await self?.refresh()
            }
        }
    }

    func signIn() {
        guard !isSigningIn else { return }
        isSigningIn = true
        error = nil
        Task {
            do {
                let code = try await FirebaseAuth.requestDeviceCode()
                deviceCode = code
                let googleToken = try await FirebaseAuth.waitForGoogleToken(code)
                let firebase = try await FirebaseAuth.firebaseSession(googleIDToken: googleToken)
                try keychain.save(firebase)
                session = firebase
                deviceCode = nil
                isSigningIn = false
                await refresh()
            } catch {
                self.error = error.localizedDescription
                isSigningIn = false
            }
        }
    }

    func cancelSignIn() {
        isSigningIn = false
        deviceCode = nil
    }

    func signOut() {
        keychain.delete()
        session = nil
        projects = []
        clients = []
        leads = []
        fieldVisits = []
        proposals = []
        connectionHealthy = false
    }

    func togglePresentation(_ enabled: Bool) {
        presentationMode = enabled
        UserDefaults.standard.set(enabled, forKey: "tv.presentationMode")
    }

    func refresh() async {
        guard var session else { return }
        if session.expiresSoon() {
            do {
                session = try await FirebaseAuth.refresh(session)
                self.session = session
                try keychain.save(session)
            } catch {
                self.error = error.localizedDescription
                return
            }
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let uid = session.uid
            let token = session.idToken
            async let projectRows = FirebaseREST.collection("users/\(uid)/projects", token: token)
            async let clientRows = FirebaseREST.collection("users/\(uid)/clients", token: token)
            async let leadRows = FirebaseREST.collection("users/\(uid)/leads", token: token)
            async let visitRows = FirebaseREST.collection("users/\(uid)/fieldVisits", token: token)
            let (pRows, cRows, lRows, vRows) = try await (projectRows, clientRows, leadRows, visitRows)
            clients = cRows.compactMap(parseClient)
            leads = lRows.compactMap(parseLead)
            fieldVisits = vRows.compactMap(parseVisit)
            var decodedProjects = pRows.compactMap(parseProject)
                .filter { !$0.notes.hasPrefix("__deleted") }
            for index in decodedProjects.indices {
                decodedProjects[index].media = (try? await loadMedia(project: decodedProjects[index], uid: uid, token: token)) ?? []
                decodedProjects[index].isUnread = fieldVisits.contains { $0.projectID == decodedProjects[index].id && $0.unread }
            }
            projects = decodedProjects
            proposals = await loadShares(session: session)
            await loadAIRouting(session: session)
            connectionHealthy = true
            error = nil
            updateTopShelf()
        } catch {
            connectionHealthy = false
            self.error = error.localizedDescription
        }
    }

    func loadDetails(for project: TVProject) async -> TVProject {
        guard let session else { return project }
        var value = project
        if let data = try? await FirebaseREST.downloadProject(uid: session.uid, project: project, token: session.idToken),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let info = json["info"] as? [String: Any] ?? [:]
            value.notes = info["notes"] as? String ?? project.notes
            value.address = info["address"] as? String ?? project.address
            let crm = json["crm"] as? [String: Any] ?? [:]
            value.requirements = crm["requirements"] as? String ?? project.requirements
            if let field = json["fieldVisit"] as? [String: Any] {
                value.fieldPhotoIDs = field["photoIds"] as? [String] ?? []
            }
            if let background = json["background"] as? [String: Any],
               let image = background["image"] as? String,
               let comma = image.firstIndex(of: ","),
               image.hasPrefix("data:image/") {
                value.sitePlanImage = Data(base64Encoded: String(image[image.index(after: comma)...]))
            }
            value.projectJSON = data
        }
        if let rows = try? await FirebaseREST.collection("users/\(session.uid)/projects/\(project.id)/fieldSummaries", token: session.idToken) {
            value.fieldBriefs = rows.compactMap { $0.1["text"]?.string }.filter { !$0.isEmpty }
        }
        return value
    }

    func generateDesign(project: TVProject, brief: String, style: String) async {
        guard let session else { return }
        designProgress = "Preparing the site photo and requirements…"
        do {
            let image = project.media.first { $0.kind == "photo" && $0.isImage }
            var content: [[String: Any]] = [["text": """
                Create a clear landscape design proposal for a LandscapeLogics project.
                Style: \(style)
                Client requirements:
                \(brief)
                Return a concise JSON object with brief, options, and a build plan.
                """]]
            if let image, let url = image.url {
                var request = URLRequest(url: url)
                request.setValue("Firebase \(session.idToken)", forHTTPHeaderField: "Authorization")
                let (data, response) = try await HTTPClient.shared.send(request)
                if (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 12 * 1024 * 1024 {
                    content[0] = ["text": brief]
                    content.append(["inlineData": ["mimeType": image.contentType, "data": data.base64EncodedString()]])
                }
            }
            designProgress = "Routing the design request to \(aiRoute)…"
            _ = try await FirebaseREST.callable("designGenerate", data: [
                "model": "gemini-3.5-flash-lite",
                "systemInstruction": "You are the LandscapeLogics AI landscape designer. Return valid JSON for the LandscapeLogics proposal workflow.",
                "responseSchema": ["type": "OBJECT"],
                "contents": [["role": "user", "parts": content]],
            ], token: session.idToken, timeout: 300)
            designProgress = "Design generated. Syncing the project…"
            await refresh()
            designProgress = nil
        } catch {
            designProgress = nil
            self.error = error.localizedDescription
        }
    }

    func markVisitSeen(_ visit: FieldVisit) async {
        guard let session else { return }
        // Direct update is deliberately limited to the web app's seenRevision field.
        var request = URLRequest(url: URL(string: "https://firestore.googleapis.com/v1/projects/\(TVConfig.projectID)/databases/(default)/documents/users/\(session.uid)/fieldVisits/\(visit.id)?updateMask.fieldPaths=seenRevision")!)
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(session.idToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "fields": ["seenRevision": ["integerValue": String(visit.revision)]],
        ])
        _ = try? await HTTPClient.shared.json(request)
        await refresh()
    }

    private func parseProject(_ row: (String, [String: FirestoreValue])) -> TVProject? {
        guard row.1["deleted"]?.bool != true, let meta = row.1["meta"], case .object = meta else { return nil }
        let crm = meta["crm"]
        return TVProject(
            id: row.0, name: meta["name"]?.string ?? "Landscape Project",
            modified: Date(timeIntervalSince1970: (row.1["modified"]?.number ?? 0) / 1000),
            stage: PipelineStage(rawValue: crm?["stage"]?.string ?? "") ?? .designing,
            clientID: crm?["clientID"]?.string ?? "", clientName: meta["client"]?.string ?? "Client",
            address: meta["address"]?.string ?? "", notes: "", requirements: "",
            version: row.1["version"]?.number ?? 0, chunks: Int(row.1["chunks"]?.number ?? 0)
        )
    }

    private func parseClient(_ row: (String, [String: FirestoreValue])) -> Client? {
        guard row.1["deleted"]?.bool != true, let rec = row.1["rec"], case .object = rec else { return nil }
        return Client(id: row.0, name: rec["name"]?.string ?? "Client", email: rec["email"]?.string ?? "",
                      phone: rec["phone"]?.string ?? "", address: rec["address"]?.string ?? "",
                      notes: rec["notes"]?.string ?? "", requirements: rec["requirements"]?.string ?? "")
    }

    private func parseLead(_ row: (String, [String: FirestoreValue])) -> Lead? {
        let fields = row.1
        let ai = fields["ai"]
        let photos = fields["photos"].flatMap { value -> [String]? in
            guard case .array(let array) = value else { return nil }
            return array.compactMap { $0["path"]?.string }
        } ?? []
        return Lead(
            id: row.0, name: fields["name"]?.string ?? "New lead",
            address: fields["address"]?.string ?? "", summary: ai?["summary"]?.string ?? fields["message"]?.string ?? "",
            service: fields["service"]?.string ?? "", message: fields["message"]?.string ?? "",
            receivedAt: FirestoreValue.date(fields["receivedAt"]), status: fields["status"]?.string ?? "new",
            unread: fields["status"]?.string == "new" && fields["seenAt"] == nil, photos: photos
        )
    }

    private func parseVisit(_ row: (String, [String: FirestoreValue])) -> FieldVisit? {
        let fields = row.1
        guard fields["schemaVersion"]?.number == 1, let revision = fields["revision"]?.number else { return nil }
        let seen = Int(fields["seenRevision"]?.number ?? 0)
        return FieldVisit(
            id: row.0, title: fields["title"]?.string ?? "Field Visit", projectID: fields["projectId"]?.string ?? "",
            revision: Int(revision), seenRevision: seen, updatedAt: FirestoreValue.date(fields["updatedAt"]),
            packageID: fields["packageId"]?.string ?? "", bytes: Int(fields["bytes"]?.number ?? 0),
            unread: seen < Int(revision)
        )
    }

    private func loadMedia(project: TVProject, uid: String, token: String) async throws -> [MediaAsset] {
        let prefix = "users/\(uid)/media/\(project.id)/"
        let assets = try await FirebaseREST.storageList(prefix: prefix, token: token).compactMap { item -> MediaAsset? in
            guard let path = item["name"] as? String, path.hasPrefix(prefix) else { return nil }
            let metadata = item["metadata"] as? [String: Any] ?? [:]
            let kind = metadata["kind"] as? String ?? "photo"
            let created = Double(metadata["created"] as? String ?? "") ?? 0
            return MediaAsset(
                id: String(path.dropFirst(prefix.count)), projectID: project.id,
                name: metadata["name"] as? String ?? "Project media", kind: kind,
                contentType: item["contentType"] as? String ?? "image/jpeg",
                created: Date(timeIntervalSince1970: created / 1000),
                width: Int(metadata["width"] as? String ?? ""), height: Int(metadata["height"] as? String ?? ""),
                url: FirebaseREST.storageMediaURL(path: path),
                isBefore: ((metadata["name"] as? String ?? "") + kind).lowercased().contains("before")
            )
        }.sorted { $0.created > $1.created }
        await cacheTopShelfImage(project: project, assets: assets, token: token)
        return assets
    }

    private func cacheTopShelfImage(project: TVProject, assets: [MediaAsset], token: String) async {
        guard let image = assets.first(where: \.isImage), let url = image.url,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TVConfig.appGroup) else { return }
        var request = URLRequest(url: url)
        request.setValue("Firebase \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await HTTPClient.shared.send(request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 30 * 1024 * 1024 else { return }
        let destination = container.appendingPathComponent("top-shelf-\(project.id).image")
        try? data.write(to: destination, options: .atomic)
    }

    private func loadShares(session: FirebaseSession) async -> [Proposal] {
        guard let owner = try? await FirebaseREST.collection("shares", token: session.idToken) else { return [] }
        var proposals: [Proposal] = []
        for (id, fields) in owner {
            guard fields["ownerUid"]?.string == session.uid, fields["revoked"]?.bool != true,
                  case .array(let rawOptions)? = fields["options"] else { continue }
            let options = rawOptions.compactMap { raw -> ProposalOption? in
                guard case .object(let object) = raw, let optionID = object["id"]?.string else { return nil }
                let highlights: [String]
                var categories: [EstimateLine] = []
                if case .array(let values)? = object["highlights"] {
                    highlights = values.compactMap {
                        guard case .object(let row) = $0 else { return nil }
                        let label = row["label"]?.string ?? "Design item"
                        let quantity = row["qty"]?.number ?? 0
                        let unit = row["unit"]?.string ?? ""
                        categories.append(EstimateLine(id: "\(optionID)-\(categories.count)", label: label,
                                                       category: "Shared Proposal Quantities", quantity: quantity,
                                                       unit: unit, unitPrice: 0))
                        return [NumberFormatter.localizedString(from: NSNumber(value: quantity), number: .decimal),
                                unit, label].filter { !$0.isEmpty }.joined(separator: " ")
                    }
                } else { highlights = [] }
                return ProposalOption(id: optionID, label: object["label"]?.string ?? "Option",
                                      tier: object["tier"]?.string ?? "", total: object["total"]?.number,
                                      categories: categories, highlights: highlights)
            }
            let feedbackRows = (try? await FirebaseREST.collection("shares/\(id)/feedback", token: session.idToken)) ?? []
            let feedback = feedbackRows.compactMap { _, entry -> String? in
                let name = entry["name"]?.string ?? "Homeowner"
                let text = entry["text"]?.string ?? ""
                guard !text.isEmpty else { return nil }
                return "\(name): \(text)"
            }
            proposals.append(Proposal(
                id: id, clientID: fields["clientId"]?.string ?? "", title: fields["title"]?.string ?? "Project Proposal",
                clientName: fields["clientName"]?.string ?? "Homeowner", message: fields["message"]?.string ?? "",
                options: options, approvedOptionID: fields["decision"]?["optionId"]?.string,
                feedback: feedback, url: URL(string: "\(TVConfig.publicShareOrigin)/p/\(id)")!
            ))
        }
        return proposals
    }

    private func loadAIRouting(session: FirebaseSession) async {
        if let preferences = try? await FirebaseREST.document("users/\(session.uid)/preferences/aiRouting", token: session.idToken),
           let route = preferences["features"]?["designGenerate"]?["route"]?.string {
            aiRoute = route == "local" ? "Local AI" : "Gemini"
        } else {
            aiRoute = "Gemini"
        }
        if let status = try? await FirebaseREST.callable("aiLocalConfigStatus", data: [:], token: session.idToken) {
            let configured = status["configured"] as? Bool ?? false
            aiEndpoint = configured ? (status["baseUrl"] as? String ?? "Configured") : "Gemini only"
        }
    }

    private func updateTopShelf() {
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TVConfig.appGroup)
        let values = projects.prefix(12).map {
            var row = ["id": $0.id, "name": $0.name, "client": $0.clientName, "stage": $0.stage.title]
            if let path = container?.appendingPathComponent("top-shelf-\($0.id).image").path,
               FileManager.default.fileExists(atPath: path) {
                row["image"] = path
            }
            return row
        }
        let defaults = UserDefaults(suiteName: TVConfig.appGroup)
        defaults?.set(values, forKey: "recentProjects")
        defaults?.synchronize()
    }
}
