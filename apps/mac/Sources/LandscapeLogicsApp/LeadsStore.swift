// The Leads inbox on the Mac: estimate requests from the designer's own website form (users/{uid}/leads), checked
// when the inbox is open, and accepted into a client or set aside with the web app's rules (LandscapeLogicsCore
// WebsiteLeads, and src/cloud/leads.ts in the web app).

import AppKit
import LandscapeLogicsCore
import Observation

@MainActor
@Observable
final class LeadsStore {
    static let shared = LeadsStore()

    enum State: Equatable { case idle, loading, ready, failed(String) }

    private(set) var state: State = .idle
    private(set) var leads: [WebsiteLead] = []
    private(set) var ownerUID: String?
    private(set) var offline = false
    private(set) var busy: Set<String> = []
    private(set) var errors: [String: String] = [:]
    /// Loaded photos, by "leadID:index".
    private(set) var photos: [String: NSImage] = [:]
    @ObservationIgnored private var photoLoads: Set<String> = []

    var newCount: Int {
        guard state == .ready, ownerUID == AccountStore.shared.uid else { return 0 }
        return leads.filter { $0.status == .new }.count
    }

    /// Leads nobody has looked at yet (the blue count on the Leads tab).
    var unreadCount: Int {
        guard state == .ready, ownerUID == AccountStore.shared.uid else { return 0 }
        return leads.filter(\.isUnread).count
    }

    /// An unread lead was on screen: mark it read here and, through the account, everywhere else.
    func markSeen(_ lead: WebsiteLead) {
        let account = AccountStore.shared
        guard lead.isUnread, let uid = account.uid, ownerUID == uid,
              let index = leads.firstIndex(where: { $0.id == lead.id }) else { return }
        leads[index].seenAt = Date()
        Task {
            guard let session = try? await account.validSession(), account.uid == uid else { return }
            try? await WebsiteLeads.markSeen(uid: uid, leadID: lead.id, idToken: session.idToken, http: account.http)
        }
    }

    private func accountDidChange(to uid: String?) {
        guard ownerUID != uid else { return }
        ownerUID = uid
        leads = []
        state = uid == nil ? .idle : .loading
        offline = false
        busy = []
        errors = [:]
        photos = [:]
        photoLoads = []
    }

    func refresh() async {
        let account = AccountStore.shared
        guard account.isSignedIn, let uid = account.uid else {
            accountDidChange(to: nil)
            return
        }
        accountDidChange(to: uid)
        if state != .ready { state = .loading }
        do {
            let session = try await account.validSession()
            let fetched = try await WebsiteLeads.list(uid: uid, idToken: session.idToken, http: account.http)
            guard AccountStore.shared.uid == uid else { return }
            leads = fetched
            state = .ready
            offline = false
        } catch {
            guard AccountStore.shared.uid == uid else { return }
            if state == .ready { offline = true } else { state = .failed(error.localizedDescription) }
        }
    }

    /// Checks for new leads until the task is cancelled (the inbox leaves the screen).
    func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// Saves the client (new, or the matched one with the request added), then marks the lead accepted.
    func accept(_ lead: WebsiteLead, match: ClientRecord?) async {
        await run(lead) { uid, token, http in
            let saved = CRMStore.shared.upsertClient(WebsiteLeads.client(from: lead, match: match))
            try await WebsiteLeads.decide(uid: uid, leadID: lead.id, status: .accepted, clientID: saved.id, idToken: token, http: http)
        }
    }

    func decide(_ lead: WebsiteLead, _ status: WebsiteLead.Status) async {
        await run(lead) { uid, token, http in
            try await WebsiteLeads.decide(uid: uid, leadID: lead.id, status: status, idToken: token, http: http)
        }
    }

    private func run(_ lead: WebsiteLead, _ job: (String, String, CloudHTTP) async throws -> Void) async {
        let account = AccountStore.shared
        guard let uid = account.uid, uid == ownerUID, !busy.contains(lead.id) else { return }
        busy.insert(lead.id)
        errors[lead.id] = nil
        defer { busy.remove(lead.id) }
        do {
            let session = try await account.validSession()
            try await job(uid, session.idToken, account.http)
            await refresh()
        } catch {
            errors[lead.id] = error.localizedDescription
        }
    }

    /// Work on the server for a lead besides accept/decide: "redraft" or "reply".
    private(set) var working: [String: String] = [:]

    func redraft(_ lead: WebsiteLead, style: String) async {
        await serverJob(lead, "redraft") { token, appCheck, http in
            try await WebsiteLeads.redraft(leadID: lead.id, style: style, idToken: token, appCheckToken: appCheck, http: http)
        }
    }

    func draftReply(_ lead: WebsiteLead) async {
        await serverJob(lead, "reply") { token, appCheck, http in
            _ = try await WebsiteLeads.draftReply(leadID: lead.id, idToken: token, appCheckToken: appCheck, http: http)
        }
    }

    private func serverJob(_ lead: WebsiteLead, _ what: String, _ job: (String, String?, CloudHTTP) async throws -> Void) async {
        let account = AccountStore.shared
        guard account.uid == ownerUID, working[lead.id] == nil else { return }
        working[lead.id] = what
        errors[lead.id] = nil
        defer { working[lead.id] = nil }
        do {
            let session = try await account.validSession()
            try await job(session.idToken, await AppCheck.limitedUseToken(http: account.http), account.http)
            await refresh()
        } catch {
            errors[lead.id] = error.localizedDescription
        }
    }

    /// Loads a quick-look image (aerial or street view) once, keyed by its path.
    func loadFile(_ lead: WebsiteLead, path: String) {
        guard let uid = ownerUID, let url = WebsiteLeads.fileURL(uid: uid, lead: lead, path: path) else { return }
        load(key: path, url: url, uid: uid)
    }

    /// Loads a photo once, with the account's sign-in (Storage needs it).
    func loadPhoto(_ lead: WebsiteLead, index: Int) {
        let key = "\(lead.id):\(index)"
        guard let uid = ownerUID, let url = WebsiteLeads.photoURL(uid: uid, lead: lead, index: index) else { return }
        load(key: key, url: url, uid: uid)
    }

    private func load(key: String, url: URL, uid: String) {
        guard photos[key] == nil, !photoLoads.contains(key) else { return }
        photoLoads.insert(key)
        Task {
            let account = AccountStore.shared
            do {
                let session = try await account.validSession()
                var request = URLRequest(url: url)
                request.setValue("Firebase \(session.idToken)", forHTTPHeaderField: "Authorization")
                let (data, response) = try await account.http.send(request)
                guard response.statusCode == 200, AccountStore.shared.uid == uid, let image = NSImage(data: data) else {
                    photoLoads.remove(key)
                    return
                }
                photos[key] = image
            } catch {
                photoLoads.remove(key)
            }
        }
    }
}
