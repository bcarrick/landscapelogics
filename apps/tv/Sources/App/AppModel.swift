import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppModel: ObservableObject {
    @Published var session: FirebaseSession?
    @Published var roster: [FirebaseSession] = []
    @Published var projects: [CloudProjectRecord] = []
    @Published var clients: [ClientRecord] = []
    @Published var visits: [FieldVisitRecord] = []
    @Published var leads: [WebsiteLead] = []
    @Published var features = StudioFeatureFlags()
    @Published var aiRouting: [String: Any] = [:]
    @Published var localAI: (configured: Bool, baseUrl: String, last4: String) = (false, "", "")
    @Published var health = "Checking…"
    @Published var errorMessage: String?
    @Published var loading = false
    @Published var presentationMode = UserDefaults.standard.bool(forKey: "lltv.presentationDefault")
    @Published var selectedProject: LoadedProject?
    @Published var query = ""
    @Published var statusFilter: ProjectStatus?
    @Published var sortNewest = true
    @Published var showAmbient = false
    @Published var signIn: DeviceCodeSession?
    @Published var signInBusy = false

    let store = CloudStore()
    let http: CloudHTTP = URLSessionHTTP()
    let keychain = SessionKeychain()
    let rosterStore = AccountRoster()
    private var pollTask: Task<Void, Never>?
    private var signInTask: Task<Void, Never>?

    var unreadVisits: Int { visits.filter(FieldVisitRules.isUnread).count }
    var unreadLeads: Int { leads.filter(\.isUnread).count }

    var filteredProjects: [CloudProjectRecord] {
        var items = projects
        if let statusFilter { items = items.filter { $0.meta.status == statusFilter } }
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            let q = query.lowercased()
            items = items.filter {
                $0.meta.name.lowercased().contains(q)
                    || ($0.meta.client ?? "").lowercased().contains(q)
                    || ($0.meta.address ?? "").lowercased().contains(q)
            }
        }
        return items.sorted { sortNewest ? $0.modified > $1.modified : $0.meta.name < $1.meta.name }
    }

    var kpis: (leads: Int, proposals: Int, approvals: Int, visits: Int) {
        (
            projects.filter { $0.meta.status == .lead }.count + leads.filter { $0.status == .new }.count,
            projects.filter { $0.meta.status == .proposalSent }.count,
            projects.filter { $0.meta.status == .approved }.count,
            visits.count
        )
    }

    var heroProject: CloudProjectRecord? {
        projects.first { $0.meta.thumb != nil } ?? projects.first
    }

    func bootstrap() async {
        roster = rosterStore.load()
        if let saved = keychain.load() {
            await restore(saved)
        }
    }

    func restore(_ saved: FirebaseSession) async {
        do {
            var next = saved
            if next.expiresSoon() { next = try await FirebaseAuthREST.refresh(next, http: http) }
            try keychain.save(next)
            session = next
            try await store.assertAccess(session: next)
            await refreshAll()
            startPolling()
        } catch {
            errorMessage = error.localizedDescription
            session = nil
        }
    }

    func startSignIn() {
        signInTask?.cancel()
        signInBusy = true
        errorMessage = nil
        signInTask = Task { await runDeviceSignIn() }
    }

    func cancelSignIn() {
        signInTask?.cancel()
        signIn = nil
        signInBusy = false
    }

    private func runDeviceSignIn() async {
        do {
            let device = try await DeviceOAuth.start(clientID: CloudConfig.tvClientID, http: http)
            signIn = device
            let googleID = try await DeviceOAuth.poll(session: device, clientID: CloudConfig.tvClientID, clientSecret: CloudConfig.tvClientSecret, http: http)
            var firebase = try await FirebaseAuthREST.signIn(googleIDToken: googleID, http: http)
            try await store.assertAccess(session: firebase)
            try keychain.save(firebase)
            remember(firebase)
            session = firebase
            signIn = nil
            signInBusy = false
            await refreshAll()
            startPolling()
        } catch is CancellationError {
            signInBusy = false
        } catch {
            errorMessage = error.localizedDescription
            signInBusy = false
        }
    }

    func switchAccount(_ next: FirebaseSession) async {
        signOut(keepRoster: true)
        await restore(next)
    }

    func signOut(keepRoster: Bool = false) {
        pollTask?.cancel()
        keychain.delete()
        session = nil
        selectedProject = nil
        projects = []
        visits = []
        leads = []
        if !keepRoster { /* roster stays so the switcher can restore */ }
    }

    func refreshAll() async {
        guard var session else { return }
        loading = true
        defer { loading = false }
        do {
            if session.expiresSoon() {
                session = try await FirebaseAuthREST.refresh(session, http: http)
                try keychain.save(session)
                self.session = session
            }
            async let p = store.listProjects(uid: session.uid, idToken: session.idToken)
            async let c = store.listClients(uid: session.uid, idToken: session.idToken)
            async let v = store.listVisits(uid: session.uid, idToken: session.idToken)
            async let l = store.listLeads(uid: session.uid, idToken: session.idToken)
            async let pref = store.preferences(uid: session.uid, idToken: session.idToken)
            projects = try await p
            clients = try await c
            visits = try await v
            leads = try await l
            let prefs = try await pref
            features = prefs.features
            aiRouting = prefs.aiRouting
            if let status = try? await CloudFunctions.aiLocalConfigStatus(idToken: session.idToken, http: http) {
                localAI = status
            }
            health = "Connected to landscape-logics as \(session.email)"
            persistTopShelf()
            if let open = selectedProject {
                await openProject(open.record)
            }
        } catch {
            health = "Offline or unauthorized"
            errorMessage = error.localizedDescription
        }
    }

    func openProject(_ record: CloudProjectRecord) async {
        guard let session else { return }
        do {
            let json = try await store.downloadProject(record, uid: session.uid, idToken: session.idToken)
            let clientID = ((json["crm"] as? [String: Any])?["clientId"] as? String) ?? record.meta.clientId
            let client = clients.first { $0.id == clientID }
            let media = (try? await store.listMedia(uid: session.uid, projectID: record.id, idToken: session.idToken)) ?? []
            var photos: [GalleryImage] = []
            if let thumb = record.meta.thumb, let data = dataFromThumb(thumb) {
                photos.append(GalleryImage(id: "thumb", title: record.meta.name, caption: "Project thumbnail", before: true, data: data, url: nil))
            }
            for item in media where item.kind == "image" || item.kind == "photo" || item.contentType.hasPrefix("image/") {
                if let data = try? await store.downloadMedia(uid: session.uid, projectID: record.id, id: item.id, idToken: session.idToken) {
                    let before = item.name.lowercased().contains("before") || item.name.lowercased().contains("site")
                    photos.append(GalleryImage(id: item.id, title: item.name, caption: item.kind, before: before, data: data, url: nil))
                }
            }
            var visit = visits.first { $0.projectId == record.id || FieldVisitRules.fieldProjectID($0.id) == record.id }
            if visit == nil { visit = visits.first { $0.projectId == record.id } }
            if let visit {
                if let package = try? await store.downloadStorage(path: "users/\(session.uid)/fieldVisits/\(visit.id)/\(visit.packageId)", idToken: session.idToken) {
                    for (i, photo) in ZipReader.photos(in: package).enumerated() {
                        photos.append(GalleryImage(id: photo.id, title: "Photo \(i + 1)", caption: visit.title, before: true, data: photo.data, url: nil))
                    }
                }
                if FieldVisitRules.isUnread(visit) {
                    try? await store.markVisitSeen(uid: session.uid, visit: visit, idToken: session.idToken)
                }
            }
            var summaries = (try? await store.fieldSummaries(uid: session.uid, projectID: record.id, idToken: session.idToken)) ?? []
            if let linked = visit?.projectId, !linked.isEmpty, linked != record.id {
                summaries += (try? await store.fieldSummaries(uid: session.uid, projectID: linked, idToken: session.idToken)) ?? []
            }
            var share: HomeownerShare?
            var feedback: [ShareFeedback] = []
            if let clientID, !clientID.isEmpty {
                share = try? await store.findShare(uid: session.uid, clientID: clientID, idToken: session.idToken)
                if let share { feedback = (try? await store.shareFeedback(shareID: share.id, idToken: session.idToken)) ?? [] }
            }
            selectedProject = LoadedProject(record: record, json: json, client: client, media: media, summaries: summaries, visit: visit, photos: photos, share: share, feedback: feedback)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func runDesignWithAI(photo: GalleryImage?, brief: String, style: String) async {
        guard let session, var loaded = selectedProject else { return }
        loading = true
        defer { loading = false }
        do {
            var parts: [[String: Any]] = [["text": DesignAI.prompt(brief: brief, style: style, projectName: loaded.record.meta.name, address: loaded.record.meta.address ?? "")]]
            if let data = photo?.data {
                parts.append(["inlineData": ["mimeType": "image/jpeg", "data": data.base64EncodedString()]])
            }
            var lastError: Error?
            var text = ""
            for model in DesignAI.fallbacks {
                do {
                    text = try await CloudFunctions.designGenerate(
                        model: model,
                        system: DesignAI.system,
                        schema: DesignAI.planSchema,
                        contents: [["role": "user", "parts": parts]],
                        idToken: session.idToken,
                        http: http
                    )
                    lastError = nil
                    break
                } catch {
                    lastError = error
                }
            }
            if text.isEmpty { throw lastError ?? CloudError.server(500, "Design with AI failed.") }
            var json = loaded.json
            var crm = json["crm"] as? [String: Any] ?? [:]
            if let plan = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
                crm["aiPlan"] = plan
            } else {
                crm["aiPlan"] = ["brief": text, "options": []]
            }
            json["crm"] = crm
            json["modified"] = Date().timeIntervalSince1970 * 1000
            let meta: [String: Any] = [
                "id": loaded.record.id,
                "name": loaded.record.meta.name,
                "modified": json["modified"] as Any,
                "objects": loaded.record.meta.objects,
                "status": loaded.record.meta.status.rawValue,
            ]
            try await store.uploadProject(uid: session.uid, projectID: loaded.record.id, json: json, meta: meta, idToken: session.idToken)
            if let board = PresentationBoard.render(project: loaded.record.meta.name, planJSON: text, photo: photo?.data.flatMap { UIImage(data: $0) }) {
                let item = ProjectMediaItem(id: "md_tv_\(Int(Date().timeIntervalSince1970))", projectId: loaded.record.id, kind: "image", name: "AI Design Board", created: Date().timeIntervalSince1970 * 1000, contentType: "image/jpeg")
                try await store.uploadMedia(uid: session.uid, item: item, data: board, idToken: session.idToken)
            }
            await openProject(loaded.record)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func satelliteURL(lat: Double, lon: Double, key: String) -> URL? {
        var c = URLComponents(string: "https://maps.googleapis.com/maps/api/staticmap")
        c?.queryItems = [
            URLQueryItem(name: "center", value: "\(lat),\(lon)"),
            URLQueryItem(name: "zoom", value: "19"),
            URLQueryItem(name: "size", value: "1280x720"),
            URLQueryItem(name: "scale", value: "2"),
            URLQueryItem(name: "maptype", value: "satellite"),
            URLQueryItem(name: "key", value: key),
        ]
        return c?.url
    }

    private func remember(_ session: FirebaseSession) {
        var list = rosterStore.load().filter { $0.uid != session.uid }
        list.insert(session, at: 0)
        try? rosterStore.save(list)
        roster = list
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                await self?.refreshAll()
            }
        }
    }

    private func persistTopShelf() {
        let items = projects.prefix(8).map { ["id": $0.id, "name": $0.meta.name, "thumb": $0.meta.thumb ?? ""] }
        if let data = try? JSONSerialization.data(withJSONObject: items) {
            UserDefaults.standard.set(data, forKey: "lltv.topshelf")
            UserDefaults(suiteName: "group.com.brettcarrick.landscapelogics.tv.grok")?.set(data, forKey: "lltv.topshelf")
        }
    }

    private func dataFromThumb(_ thumb: String) -> Data? {
        if thumb.hasPrefix("data:"), let comma = thumb.firstIndex(of: ",") {
            return Data(base64Encoded: String(thumb[thumb.index(after: comma)...]))
        }
        return Data(base64Encoded: thumb)
    }
}

enum PresentationBoard {
    static func render(project: String, planJSON: String, photo: UIImage?) -> Data? {
        let size = CGSize(width: 3840, height: 2160)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor(red: 14 / 255, green: 42 / 255, blue: 34 / 255, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            if let photo {
                photo.draw(in: CGRect(x: 0, y: 0, width: 2200, height: 2160))
            }
            let title = "\(project)\nAI Design"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 72, weight: .bold),
                .foregroundColor: UIColor.white,
            ]
            (title as NSString).draw(in: CGRect(x: 2280, y: 120, width: 1440, height: 240), withAttributes: attrs)
            let body: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 36, weight: .regular),
                .foregroundColor: UIColor.white.withAlphaComponent(0.9),
            ]
            (planJSON as NSString).draw(in: CGRect(x: 2280, y: 400, width: 1440, height: 1600), withAttributes: body)
        }
        return image.jpegData(compressionQuality: 0.86)
    }
}
