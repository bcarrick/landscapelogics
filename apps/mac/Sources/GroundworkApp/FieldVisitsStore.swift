// The Field visits inbox on the Mac: the visits Landscape Logics Field synced to the signed-in account, checked again
// every 30 seconds, and imported with the web app's rules (src/app/fieldVisitImport.ts):
//  - one project per visit revision, with the same id as the web app's import, so importing a revision again (here,
//    on another computer or on the web) opens the first import instead of making a copy;
//  - existing projects are never overwritten; a linked CRM project only gains one activity entry;
//  - a newer revision is a new project, so edits to the earlier import are kept.

import AppKit
import GroundworkCore
import Observation

@MainActor
@Observable
final class FieldVisitsStore {
    static let shared = FieldVisitsStore()

    enum State: Equatable { case idle, loading, ready, failed(String) }

    private(set) var state: State = .idle
    private(set) var visits: [FieldVisitRecord] = []
    /// The account that owns `state`, `visits` and the rest of the visible inbox.
    private(set) var ownerUID: String?
    /// The last check failed, so `visits` are from an earlier one.
    private(set) var offline = false
    private(set) var lastChecked: Date?
    /// Imports in progress, by imported project id.
    private(set) var busy: Set<String> = []
    /// The last import error, by imported project id.
    private(set) var errors: [String: String] = [:]
    @ObservationIgnored private var packageLoads: [String: Task<Data, Error>] = [:]

    /// The imported project for a visit revision, if it's in the account's projects.
    func imported(_ visit: FieldVisitRecord, in projects: [ProjectSummary]) -> ProjectSummary? {
        guard ownerUID == AccountStore.shared.uid else { return nil }
        let id = FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision)
        return projects.first { $0.projectID == id }
    }

    /// Visits with a revision that isn't in the account's projects yet (the count on the Field Visits tab).
    func newCount(in projects: [ProjectSummary]) -> Int {
        guard state == .ready, ownerUID == AccountStore.shared.uid else { return 0 }
        return visits.filter {
            imported($0, in: projects) == nil && !wasDeleted($0)
        }.count
    }

    func wasDeleted(_ visit: FieldVisitRecord) -> Bool {
        let id = FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision)
        return AccountSync.shared.deletedCloudProjectIDs.contains(id)
    }

    /// Clears account-owned inbox state synchronously whenever the signed-in identity changes.
    func accountDidChange(to uid: String?) {
        let previousOwner = ownerUID
        ownerUID = uid
        visits = FieldVisitOwnership.visits(afterBinding: uid, previousOwnerUID: previousOwner, visits: visits)
        guard previousOwner != uid else { return }
        state = uid == nil ? .idle : .loading
        offline = false
        lastChecked = nil
        busy = []
        errors = [:]
    }

    @discardableResult
    func refresh() async -> FieldVisitInboxSnapshot? {
        let account = AccountStore.shared
        guard account.isSignedIn, let uid = account.uid else {
            accountDidChange(to: nil)
            return nil
        }
        accountDidChange(to: uid)
        if state != .ready { state = .loading }
        do {
            let session = try await account.validSession()
            guard ownsCurrentAccount(uid) else { return nil }
            let fetched = try await FieldVisits.list(uid: uid, idToken: session.idToken, http: account.http)
            guard ownsCurrentAccount(uid) else { return nil }
            visits = fetched
            state = .ready
            offline = false
            lastChecked = Date()
            return FieldVisitInboxSnapshot(ownerUID: uid, visits: fetched)
        } catch {
            guard ownsCurrentAccount(uid) else { return nil }
            if state == .ready {
                offline = true
            } else {
                visits = []
                state = .failed(error.localizedDescription)
            }
            return nil
        }
    }

    /// Checks for new visits until the task is cancelled (the inbox leaves the screen).
    func poll() async {
        while !Task.isCancelled {
            await refreshAndAutoImport()
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// Refreshes the inbox and, only when the Field visits feature is on, caches every live package before importing
    /// revisions that have no active account project yet. Existing imports are never edited just to hydrate photos.
    func refreshAndAutoImport() async {
        guard let snapshot = await refresh(),
              snapshot.isCurrent(accountUID: AccountStore.shared.uid, activeOwnerUID: ownerUID),
              state == .ready, !offline, StudioFeatureFlags.stored().isOn(.fieldVisits) else { return }
        let uid = snapshot.ownerUID
        var cached: Set<String> = []
        for visit in snapshot.visits where !wasDeleted(visit) {
            guard snapshot.isCurrent(accountUID: AccountStore.shared.uid, activeOwnerUID: ownerUID) else { return }
            let id = FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision)
            do {
                _ = try await packageData(for: visit, uid: uid)
                guard snapshot.isCurrent(accountUID: AccountStore.shared.uid, activeOwnerUID: ownerUID) else { return }
                cached.insert(id)
                errors[id] = nil
            } catch {
                guard snapshot.isCurrent(accountUID: AccountStore.shared.uid, activeOwnerUID: ownerUID) else { return }
                errors[id] = error.localizedDescription
            }
        }

        guard snapshot.isCurrent(accountUID: AccountStore.shared.uid, activeOwnerUID: ownerUID),
              AccountSync.shared.status == .synced, let folder = AccountStore.shared.projectsFolder else { return }
        let local = Set(AccountSync.localProjects(in: folder).keys)
        let existing = local.union(AccountSync.shared.activeCloudProjectIDs)
        let pending = FieldVisits.pendingImports(snapshot.visits, accountProjectIDs: existing,
                                                deletedProjectIDs: AccountSync.shared.deletedCloudProjectIDs)
        for visit in pending {
            guard snapshot.isCurrent(accountUID: AccountStore.shared.uid, activeOwnerUID: ownerUID) else { return }
            let id = FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision)
            if cached.contains(id) { await importVisit(visit, openProject: false, ownerUID: uid) }
        }
    }

    /// Imports a visit revision as a project of its own and optionally opens it; opens an earlier import when one
    /// exists. A cloud tombstone prevents a manual or automatic import from resurrecting the deleted project.
    func importVisit(_ visit: FieldVisitRecord, openProject: Bool = true) async {
        guard let uid = AccountStore.shared.uid else { return }
        accountDidChange(to: uid)
        await importVisit(visit, openProject: openProject, ownerUID: uid)
    }

    private func importVisit(_ visit: FieldVisitRecord, openProject: Bool, ownerUID uid: String) async {
        let crm = CRMStore.shared
        let account = AccountStore.shared
        let id = FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision)
        guard ownsCurrentAccount(uid) else { return }
        if let existing = imported(visit, in: crm.projects) {
            if openProject { crm.openProject(existing) }
            return
        }
        guard let folder = account.projectsFolder else { return }
        if let existing = AccountSync.localProjects(in: folder)[id] {
            if openProject { open(at: existing.url) }
            return
        }
        if AccountSync.shared.deletedCloudProjectIDs.contains(id) {
            errors[id] = "This imported design was deleted from your account."
            return
        }
        guard !busy.contains(id) else { return }
        busy.insert(id)
        errors[id] = nil
        defer {
            if ownsCurrentAccount(uid) { busy.remove(id) }
        }
        do {
            let zip = try await packageData(for: visit, uid: uid)
            guard ownsCurrentAccount(uid) else { return }
            let extracted = try FieldVisits.extractPackage(fromPackage: zip)
            let linkedSummary = visit.projectId.isEmpty ? nil : crm.projects.first { $0.projectID == visit.projectId }
            let linkedURL = linkedSummary?.url ?? AccountSync.localProjects(in: folder)[visit.projectId]?.url
            let linkedEditor = EditorRegistry.shared.all.first { $0.project().id == visit.projectId }
            let linked = linkedEditor?.project() ?? linkedURL.flatMap { try? Project.decode(Data(contentsOf: $0)) }
            let now = Date()
            let project = try FieldVisits.project(from: visit, design: extracted.design, linked: linked, now: now,
                                                  photoIds: extracted.photoIds)

            // A sync may have found a tombstone or another window may have imported this revision while this one
            // downloaded. Keep either authoritative result and never overwrite the existing file.
            guard ownsCurrentAccount(uid) else { return }
            guard !AccountSync.shared.deletedCloudProjectIDs.contains(id) else { return }
            if let existing = AccountSync.localProjects(in: folder)[id] {
                if openProject { open(at: existing.url) }
                return
            }
            crm.refreshProjects()
            if let raced = imported(visit, in: crm.projects) {
                if openProject { crm.openProject(raced) }
                return
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = Self.freeURL(in: folder, name: project.name)
            try project.encoded(pretty: true).write(to: url, options: .atomic)
            if linked != nil {
                if addActivityOnce(FieldVisits.linkedProjectActivity(visit: visit, importedName: project.name, now: now),
                                   projectID: visit.projectId, url: linkedURL) {
                    AccountSync.shared.scheduleUpload(visit.projectId)
                }
            }
            crm.refreshProjects()
            AccountSync.shared.scheduleUpload(id)
            if openProject { open(at: url) }
        } catch {
            if ownsCurrentAccount(uid) {
                errors[id] = error.localizedDescription
            }
        }
    }

    /// Returns the preserved local package when present, otherwise downloads and caches it once for concurrent callers.
    private func packageData(for visit: FieldVisitRecord, uid: String) async throws -> Data {
        guard ownsCurrentAccount(uid) else { throw CloudError.interrupted }
        if let cached = FieldVisits.cachedPackage(uid: uid, visit: visit) { return cached }
        let key = "\(uid)/\(FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision))/\(visit.packageId)"
        if let loading = packageLoads[key] { return try await loading.value }
        let account = AccountStore.shared
        let task = Task { [visit, weak self] in
            guard self?.ownsCurrentAccount(uid) == true else { throw CloudError.interrupted }
            let session = try await account.validSession()
            guard self?.ownsCurrentAccount(uid) == true else { throw CloudError.interrupted }
            let data = try await FieldVisits.download(uid: uid, visit: visit, idToken: session.idToken, http: account.http)
            guard self?.ownsCurrentAccount(uid) == true else { throw CloudError.interrupted }
            _ = try FieldVisits.cachePackage(data, uid: uid, visit: visit)
            return data
        }
        packageLoads[key] = task
        defer { packageLoads[key] = nil }
        return try await task.value
    }

    private func ownsCurrentAccount(_ uid: String) -> Bool {
        ownerUID == uid && AccountStore.shared.uid == uid
    }

    /// Adds the import's activity to the linked project unless it's already there: through its window if it's open,
    /// otherwise in its saved file, so nothing else in it changes. Returns whether the saved file was updated.
    @discardableResult
    private func addActivityOnce(_ entry: ActivityEntry, projectID: String, url: URL?) -> Bool {
        func add(_ p: inout Project) {
            var crm = p.crm ?? ProjectCRM()
            guard !crm.activities.contains(where: { $0.id == entry.id }) else { return }
            crm.activities.insert(entry, at: 0)
            p.crm = crm
            p.modified = max(p.modified, entry.timestamp).nextUp
        }
        if let editor = EditorRegistry.shared.all.first(where: { $0.project().id == projectID }) {
            editor.apply("Field Visit Imported") { add(&$0) }
            return false
        }
        guard let url else { return false }
        guard var project = try? Project.decode(Data(contentsOf: url)) else { return false }
        let before = project
        add(&project)
        guard project != before, let data = try? project.encoded(pretty: true) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func open(at url: URL) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
    }

    /// "<name>.gwnative" in the folder, or "<name> 2.gwnative" and so on if that's taken.
    static func freeURL(in folder: URL, name: String) -> URL {
        let safe = name.map { "/:\\".contains($0) ? "-" : $0 }.reduce(into: "") { $0.append($1) }.trimmingCharacters(in: .whitespaces)
        let base = safe.isEmpty ? "Field visit" : safe
        var url = folder.appendingPathComponent("\(base).gwnative")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).gwnative")
            n += 1
        }
        return url
    }
}
