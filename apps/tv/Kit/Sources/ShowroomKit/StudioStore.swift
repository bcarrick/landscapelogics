// The live studio: projects, clients, leads, Field visits and homeowner approvals for the signed-in account, read from
// the same Firestore records the web and Mac apps use. The apps talk to Firestore over REST, which has no push
// channel, so the TV asks again on a short timer while it's on screen.

import Foundation
import GroundworkCore
import Observation

@MainActor
@Observable
public final class StudioStore {
    public let accounts: AccountStore
    public private(set) var projects: [ProjectCard] = []
    public private(set) var clients: [String: ClientRecord] = [:]
    public private(set) var leads: [WebsiteLead] = []
    public private(set) var visits: [FieldVisitRecord] = []
    public private(set) var approvals: [Approval] = []
    public private(set) var shares: [HomeownerShare] = []
    public private(set) var lastSync: Date?
    public private(set) var isSyncing = false
    /// What couldn't be read last time, in words; the rest of the screen stays up to date.
    public private(set) var problems: [String] = []

    @ObservationIgnored private var records: [String: CloudProjectRecord] = [:]
    @ObservationIgnored private var loadedUID: String?
    @ObservationIgnored private var feedbackRead: [String: Double] = [:]
    @ObservationIgnored private var approvalsByShare: [String: Approval] = [:]
    @ObservationIgnored private var tick = 0
    @ObservationIgnored let files: ProjectFiles
    @ObservationIgnored public var onChange: (@MainActor (StudioStore) -> Void)?

    public init(accounts: AccountStore, files: ProjectFiles = ProjectFiles()) {
        self.accounts = accounts
        self.files = files
    }

    public var http: any CloudHTTP { accounts.http }
    public var hasLoaded: Bool { lastSync != nil }
    public func record(_ id: String) -> CloudProjectRecord? { records[id] }
    public func card(_ id: String) -> ProjectCard? { projects.first { $0.id == id } }

    // MARK: Unread

    public var projectIDs: Set<String> { Set(projects.map(\.id)) }
    public var unreadProjectIDs: Set<String> { FieldVisits.unreadProjectIDs(visits, in: projectIDs) }
    public var unreadVisits: [FieldVisitRecord] { visits.filter(FieldVisits.isUnread) }
    public var unreadLeads: [WebsiteLead] { leads.filter(\.isUnread) }
    public var unreadCount: Int { unreadVisits.count + unreadLeads.count }
    public var openLeads: [WebsiteLead] { WebsiteLeads.sorted(leads.filter { $0.status == .new }) }
    public var kpis: StudioKPIs { StudioKPIs(projects: projects, leads: leads, visits: visits, approvals: approvals) }

    /// The project a visit became, when it's been imported.
    public func project(for visit: FieldVisitRecord) -> ProjectCard? { FieldVisits.projectID(for: visit, in: projectIDs).flatMap(card) }

    // MARK: Sync

    /// Keeps reading while a screen is up; cancel the task to stop.
    public func live(every seconds: Double = 45) async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(seconds))
        }
    }

    public func clear() {
        projects = []; clients = [:]; leads = []; visits = []; approvals = []; shares = []
        records = [:]; feedbackRead = [:]; approvalsByShare = [:]
        lastSync = nil; problems = []; loadedUID = nil
    }

    public func refresh() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let s: FirebaseSession
        do { s = try await accounts.session() } catch {
            problems = [error.localizedDescription]
            return
        }
        if loadedUID != s.uid { clear(); loadedUID = s.uid }
        let uid = s.uid, token = s.idToken, http = self.http
        async let projectsRead = attempt { try await CloudProjects.listProjects(uid: uid, idToken: token, http: http) }
        async let clientsRead = attempt { try await CloudProjects.listClients(uid: uid, idToken: token, http: http) }
        async let leadsRead = attempt { try await WebsiteLeads.list(uid: uid, idToken: token, http: http) }
        async let visitsRead = attempt { try await FieldVisits.list(uid: uid, idToken: token, http: http) }
        async let sharesRead = attempt { try await HomeownerShares.list(ownerUID: uid, idToken: token, http: http) }
        let (p, c, l, v, h) = await (projectsRead, clientsRead, leadsRead, visitsRead, sharesRead)
        // Another account was picked while these were on their way.
        guard accounts.uid == uid, !Task.isCancelled else { return }
        var trouble: [String] = []
        func take<T>(_ r: Result<T, Error>, _ what: String, _ use: (T) -> Void) {
            switch r {
            case .success(let t): use(t)
            case .failure(let e): trouble.append("\(what): \(e.localizedDescription)")
            }
        }
        take(p, "Projects") { list in
            records = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let cards = list.compactMap(ProjectCard.init).sorted { $0.modified != $1.modified ? $0.modified > $1.modified : $0.id < $1.id }
            if cards != projects { projects = cards }
        }
        take(c, "Clients") { list in
            clients = Dictionary(list.compactMap { r in r.deleted ? nil : r.rec.flatMap(Self.client).map { (r.id, $0) } }, uniquingKeysWith: { a, _ in a })
        }
        take(l, "Leads") { if $0 != leads { leads = $0 } }
        take(v, "Field visits") { list in let sorted = FieldVisits.sorted(list); if sorted != visits { visits = sorted } }
        var openShares: [HomeownerShare] = []
        take(h, "Proposal links") { list in
            openShares = list.filter { !$0.revoked }
            shares = list
        }
        await readApprovals(openShares, uid: uid, token: token)
        guard accounts.uid == uid else { return }
        problems = trouble
        if trouble.count < 5 { lastSync = Date() }
        tick += 1
        onChange?(self)
    }

    private nonisolated func attempt<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    /// Reads feedback for the newest links. Every link is read once, then the ten most recent each time and the rest
    /// every tenth time, so a long client list doesn't mean hundreds of reads a minute.
    private func readApprovals(_ list: [HomeownerShare], uid: String, token: String) async {
        let sorted = list.sorted { $0.updatedAt > $1.updatedAt }
        let due = sorted.enumerated().filter { $0.offset < 10 || feedbackRead[$0.element.id] == nil || tick % 10 == 0 }.map(\.element)
        let http = self.http
        var got: [(HomeownerShare, [ShareFeedback])] = []
        await withTaskGroup(of: (HomeownerShare, [ShareFeedback])?.self) { group in
            var next = due.makeIterator()
            func add() {
                guard let s = next.next() else { return }
                group.addTask { (try? await HomeownerShares.feedback(shareID: s.id, idToken: token, http: http)).map { (s, $0) } }
            }
            for _ in 0..<6 { add() }
            for await r in group { if let r { got.append(r) }; add() }
        }
        guard accounts.uid == uid else { return }
        for (share, feedback) in got {
            feedbackRead[share.id] = share.updatedAt
            approvalsByShare[share.id] = HomeownerShares.currentApproval(feedback).map { Approval(share: share, entry: $0) }
        }
        let live = Set(list.map(\.id))
        let all = approvalsByShare.values.filter { live.contains($0.share.id) }.sorted { $0.entry.createdAt > $1.entry.createdAt }
        if all != approvals { approvals = all }
    }

    nonisolated static func client(_ rec: [String: Any]) -> ClientRecord? {
        guard JSONSerialization.isValidJSONObject(rec), let data = try? JSONSerialization.data(withJSONObject: rec) else { return nil }
        return try? JSONDecoder().decode(ClientRecord.self, from: data)
    }

    // MARK: Marking as seen (the same fields the web and Mac apps write)

    public func markSeen(project id: String) async {
        for v in unreadVisits where FieldVisits.projectID(for: v, in: projectIDs) == id { await markSeen(visit: v) }
    }

    public func markSeen(visit: FieldVisitRecord) async {
        guard FieldVisits.isUnread(visit), let s = try? await accounts.session() else { return }
        do {
            try await FieldVisits.markSeen(uid: s.uid, visit: visit, idToken: s.idToken, http: http)
            visits = FieldVisits.sorted(visits.map { v in
                v.id == visit.id ? FieldVisitRecord(id: v.id, title: v.title, revision: v.revision, projectId: v.projectId, updatedAt: v.updatedAt,
                                                    bytes: v.bytes, packageId: v.packageId, seenRevision: v.revision) : v
            })
        } catch { problems = ["Couldn’t mark the visit as seen: \(error.localizedDescription)"] }
    }

    public func markSeen(lead: WebsiteLead) async {
        guard lead.isUnread, let s = try? await accounts.session() else { return }
        do {
            try await WebsiteLeads.markSeen(uid: s.uid, leadID: lead.id, idToken: s.idToken, http: http)
            if let i = leads.firstIndex(where: { $0.id == lead.id }) { leads[i].seenAt = Date() }
        } catch { problems = ["Couldn’t mark the lead as seen: \(error.localizedDescription)"] }
    }

    // MARK: Designs

    /// Opens a design, from disk when this version was opened before.
    public func design(_ id: String) async throws -> Project {
        let s = try await accounts.session()
        var record = records[id]
        if record == nil {
            record = try await CloudProjects.project(uid: s.uid, projectID: id, idToken: s.idToken, http: http)
            records[id] = record
        }
        guard let record, !record.deleted else { throw StudioError.missing }
        return try await files.open(record, uid: s.uid, idToken: s.idToken, http: http)
    }

    /// Saves a design as a new version, the way the other apps do, then shows it in the lists.
    public func save(_ p: Project, thumb: String?) async throws {
        let s = try await accounts.session()
        // Never write over a change made on another device since this copy was read.
        let now = try await CloudProjects.project(uid: s.uid, projectID: p.id, idToken: s.idToken, http: http)
        if let now, now.deleted { throw StudioError.missing }
        if let now, let known = records[p.id], now.version != known.version { throw StudioError.changedElsewhere }
        let encoded = try p.encoded()
        let web = try WebInterop.shared.webProject(fromSharedFile: encoded)
        var meta = try WebInterop.shared.meta(ofWebProject: web)
        if let thumb = thumb ?? now?.meta["thumb"] as? String { meta["thumb"] = thumb }
        try await CloudProjects.upload(uid: s.uid, projectID: p.id, json: web, meta: meta, modified: p.modified, idToken: s.idToken, http: http)
        if let saved = try await CloudProjects.project(uid: s.uid, projectID: p.id, idToken: s.idToken, http: http), accounts.uid == s.uid {
            records[p.id] = saved
            files.keep(encoded, record: saved, uid: s.uid)
            if let card = ProjectCard(saved) { projects = ([card] + projects.filter { $0.id != card.id }).sorted { $0.modified > $1.modified } }
        }
    }

    #if DEBUG
    /// Fills the store without a network, for screenshots and tests.
    public func seed(projects: [ProjectCard], clients: [String: ClientRecord] = [:], leads: [WebsiteLead] = [], visits: [FieldVisitRecord] = [],
                     approvals: [Approval] = [], shares: [HomeownerShare] = []) {
        self.projects = projects; self.clients = clients; self.leads = leads; self.visits = visits
        self.approvals = approvals; self.shares = shares
        lastSync = Date(); loadedUID = accounts.uid
    }
    #endif
}

public enum StudioError: LocalizedError, Equatable {
    case missing, changedElsewhere, empty, message(String)
    public var errorDescription: String? {
        switch self {
        case .missing: "This project was deleted on another device."
        case .changedElsewhere: "This project changed on another device a moment ago. Open it again to get the newest version."
        case .empty: "This project hasn’t finished uploading from the device it was made on."
        case .message(let m): m
        }
    }
}

/// Opened designs, kept on disk by version so a project opens at once the next time.
public final class ProjectFiles: @unchecked Sendable {
    private let folder: URL
    public init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Designs", isDirectory: true)
    }
    private func dir(_ uid: String, _ id: String) -> URL? {
        guard FieldVisits.isSafeSegment(uid), FieldVisits.isSafeSegment(id) else { return nil }
        return folder.appendingPathComponent(uid, isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }
    private func file(_ uid: String, _ r: CloudProjectRecord) -> URL? { dir(uid, r.id)?.appendingPathComponent("\(Int64(r.version)).gwnative") }

    func keep(_ shared: Data, record: CloudProjectRecord, uid: String) {
        guard let dir = dir(uid, record.id), let url = file(uid, record) else { return }
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? shared.write(to: url, options: .atomic)
    }

    func open(_ record: CloudProjectRecord, uid: String, idToken: String, http: any CloudHTTP) async throws -> Project {
        let url = file(uid, record)
        return try await Task.detached(priority: .userInitiated) { [self] in
            if let url, let data = try? Data(contentsOf: url), let p = try? Project.decode(data) { return p }
            guard let web = try await CloudProjects.download(uid: uid, record: record, idToken: idToken, http: http) else { throw StudioError.empty }
            let shared = try WebInterop.shared.sharedFile(fromWebProject: web)
            let p = try Project.decode(shared)
            keep(shared, record: record, uid: uid)
            return p
        }.value
    }

    /// Signing out removes that account's designs from this Apple TV.
    public func remove(uid: String) {
        guard FieldVisits.isSafeSegment(uid) else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(uid, isDirectory: true))
    }
    public func clear() { try? FileManager.default.removeItem(at: folder) }
}
