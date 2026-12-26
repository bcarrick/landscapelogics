// The Field visits on the Mac: the visits Landscape Logics Field synced to the signed-in account, checked again every
// 30 seconds by the sync loop, and brought in by themselves with the web app's rules (src/app/fieldVisitImport.ts):
//  - one project per visit, with the same id as the web app's (FieldVisits.fieldProjectID), so the web app, another
//    computer and this one all find the same project;
//  - a newer revision updates that project: the new design if the designer hasn't changed it, otherwise their design is
//    kept and only the revision's photos are added (FieldVisits.projectWithRevision); a project open in a window waits;
//  - other projects are never overwritten; a linked CRM project only gains one activity entry;
//  - a "New from Field" banner says what arrived, and a blue dot stays on the project until it's opened on any device.

import AppKit
import LandscapeLogicsCore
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

    /// What just arrived from Field on this Mac, newest last (the "New from Field" banner in Projects & CRM).
    struct Arrival: Identifiable, Equatable {
        let id = UUID()
        let projectID: String
        let text: String
    }
    private(set) var arrivals: [Arrival] = []

    func dismissArrival(_ arrival: Arrival) {
        arrivals.removeAll { $0.id == arrival.id }
    }

    /// Projects holding a visit revision nobody has opened yet (blue dots in Projects & CRM).
    func unreadProjectIDs(in projects: [ProjectSummary]) -> Set<String> {
        guard state == .ready, ownerUID == AccountStore.shared.uid else { return [] }
        return FieldVisits.unreadProjectIDs(visits, in: Set(projects.map(\.projectID)))
    }

    /// A project window came forward: clear its visit's blue dot here and, through the account, everywhere else.
    func projectOpened(_ projectID: String) {
        guard let uid = AccountStore.shared.uid, ownerUID == uid,
              let index = visits.firstIndex(where: { FieldVisits.projectIDs(for: $0).contains(projectID) }),
              FieldVisits.isUnread(visits[index]) else { return }
        let visit = visits[index]
        visits[index] = FieldVisitRecord(id: visit.id, title: visit.title, revision: visit.revision, projectId: visit.projectId,
                                         updatedAt: visit.updatedAt, bytes: visit.bytes, packageId: visit.packageId,
                                         seenRevision: visit.revision)
        arrivals.removeAll { $0.projectID == projectID }
        let account = AccountStore.shared
        Task {
            guard let session = try? await account.validSession(), account.uid == uid else { return }
            try? await FieldVisits.markSeen(uid: uid, visit: visit, idToken: session.idToken, http: account.http)
        }
    }
    @ObservationIgnored private var packageLoads: [String: Task<Data, Error>] = [:]

    /// The visit's project, if it's in the account's projects.
    func imported(_ visit: FieldVisitRecord, in projects: [ProjectSummary]) -> ProjectSummary? {
        guard ownerUID == AccountStore.shared.uid else { return nil }
        guard let id = FieldVisits.projectID(for: visit, in: Set(projects.map(\.projectID))) else { return nil }
        return projects.first { $0.projectID == id }
    }

    /// Visit revisions nobody has opened yet (the blue count on the Field Visits tab).
    func newCount(in projects: [ProjectSummary]) -> Int {
        guard state == .ready, ownerUID == AccountStore.shared.uid else { return 0 }
        return visits.filter { FieldVisits.isUnread($0) && !wasDeleted($0) }.count
    }

    func wasDeleted(_ visit: FieldVisitRecord) -> Bool {
        FieldVisits.projectIDs(for: visit).contains { AccountSync.shared.deletedCloudProjectIDs.contains($0) }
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
        arrivals = []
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

    /// Refreshes the visits, caches every live package, and brings in what's new: visits with no project yet and newer
    /// revisions of visits that have one. This runs whether or not the Field visits list is switched on (that switch
    /// only hides the list), so a visit saved on a phone is never left waiting for a click.
    func refreshAndAutoImport() async {
        guard let snapshot = await refresh(),
              snapshot.isCurrent(accountUID: AccountStore.shared.uid, activeOwnerUID: ownerUID),
              state == .ready, !offline else { return }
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
        let localFiles = AccountSync.localProjects(in: folder)
        let existing = Set(localFiles.keys).union(AccountSync.shared.activeCloudProjectIDs)
        var applied: [String: Int] = [:]
        for visit in snapshot.visits {
            let home = FieldVisits.fieldProjectID(visitID: visit.id)
            if let url = localFiles[home]?.url, let revision = Self.appliedRevision(at: url) { applied[home] = revision }
        }
        let pending = FieldVisits.pendingImports(snapshot.visits, accountProjectIDs: existing,
                                                deletedProjectIDs: AccountSync.shared.deletedCloudProjectIDs,
                                                appliedRevisions: applied)
        for visit in pending {
            guard snapshot.isCurrent(accountUID: AccountStore.shared.uid, activeOwnerUID: ownerUID) else { return }
            let id = FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision)
            if cached.contains(id) { await importVisit(visit, openProject: false, ownerUID: uid) }
        }
    }

    /// The Field revision a saved project holds, read without decoding the whole design.
    static func appliedRevision(at url: URL) -> Int? {
        struct Head: Decodable {
            struct Origin: Decodable { let revision: Int }
            let fieldVisit: Origin?
        }
        guard let data = try? Data(contentsOf: url), let head = try? JSONDecoder().decode(Head.self, from: data) else { return nil }
        return head.fieldVisit?.revision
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
        let home = FieldVisits.fieldProjectID(visitID: visit.id)
        guard ownsCurrentAccount(uid) else { return }
        guard let folder = account.projectsFolder else { return }
        // A revision kept as a project of its own before revisions updated one project: keep using that copy.
        if id != home, let legacy = AccountSync.localProjects(in: folder)[id] {
            if openProject { open(at: legacy.url) }
            return
        }
        if let existing = AccountSync.localProjects(in: folder)[home] {
            if (Self.appliedRevision(at: existing.url) ?? visit.revision) < visit.revision {
                await applyNewerRevision(visit, at: existing.url, ownerUID: uid)
            }
            if openProject { open(at: existing.url) }
            return
        }
        if let existing = imported(visit, in: crm.projects) {
            if openProject { crm.openProject(existing) }
            return
        }
        if FieldVisits.projectIDs(for: visit).contains { AccountSync.shared.deletedCloudProjectIDs.contains($0) } {
            errors[id] = "This visit’s design was deleted from your account."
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

            // A sync may have found a tombstone or another window may have imported this visit while this one
            // downloaded. Keep either authoritative result and never overwrite the existing file.
            guard ownsCurrentAccount(uid) else { return }
            guard !AccountSync.shared.deletedCloudProjectIDs.contains(home) else { return }
            if let existing = AccountSync.localProjects(in: folder)[home] {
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
            AccountSync.shared.scheduleUpload(home)
            if openProject {
                open(at: url)
            } else {
                arrive(home, "New from Field: “\(project.name)” is in your projects")
            }
        } catch {
            if ownsCurrentAccount(uid) {
                errors[id] = error.localizedDescription
            }
        }
    }

    /// Puts a newer revision into the visit's project file (FieldVisits.projectWithRevision). Waits while the project is
    /// open in a window, and writes only if the file is still the copy it was built from; the next check tries again.
    private func applyNewerRevision(_ visit: FieldVisitRecord, at url: URL, ownerUID uid: String) async {
        let id = FieldVisits.importedProjectID(visitID: visit.id, revision: visit.revision)
        let home = FieldVisits.fieldProjectID(visitID: visit.id)
        guard !AccountSync.isOpen(home), !busy.contains(id) else { return }
        busy.insert(id)
        defer {
            if ownsCurrentAccount(uid) { busy.remove(id) }
        }
        do {
            let zip = try await packageData(for: visit, uid: uid)
            guard ownsCurrentAccount(uid), !AccountSync.isOpen(home) else { return }
            let extracted = try FieldVisits.extractPackage(fromPackage: zip)
            let existing = try Project.decode(Data(contentsOf: url))
            guard (existing.fieldVisit?.revision ?? visit.revision) < visit.revision else { return }
            let linkedURL: URL? = visit.projectId.isEmpty ? nil : AccountSync.localProjects(in: url.deletingLastPathComponent())[visit.projectId]?.url
            let linked = linkedURL.flatMap { try? Project.decode(Data(contentsOf: $0)) }
            let result = try FieldVisits.projectWithRevision(existing, visit: visit, design: extracted.design, linked: linked,
                                                             photoIds: extracted.photoIds)
            // Changed meanwhile (an edit, a sync): leave it for the next check.
            guard ownsCurrentAccount(uid), !AccountSync.isOpen(home),
                  let current = try? Project.decode(Data(contentsOf: url)), current.modified == existing.modified else { return }
            try result.project.encoded(pretty: true).write(to: url, options: .atomic)
            errors[id] = nil
            CRMStore.shared.refreshProjects()
            AccountSync.shared.scheduleUpload(home)
            let name = result.project.name
            let photos = result.addedPhotos == 0 ? "" : " with \(result.addedPhotos) new photo\(result.addedPhotos == 1 ? "" : "s")"
            arrive(home, result.designKept
                   ? "New from Field: revision \(visit.revision) of “\(name)” arrived\(photos). Your design changes were kept."
                   : "New from Field: “\(name)” was updated\(photos)")
        } catch {
            if ownsCurrentAccount(uid) { errors[id] = error.localizedDescription }
        }
    }

    private func arrive(_ projectID: String, _ text: String) {
        arrivals.removeAll { $0.projectID == projectID }
        arrivals.append(Arrival(projectID: projectID, text: text))
        if arrivals.count > 3 { arrivals.removeFirst(arrivals.count - 3) }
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

    /// "<name>.landscapelogics" in the folder, or "<name> 2.landscapelogics" and so on if that's taken.
    static func freeURL(in folder: URL, name: String) -> URL {
        let safe = name.map { "/:\\".contains($0) ? "-" : $0 }.reduce(into: "") { $0.append($1) }.trimmingCharacters(in: .whitespaces)
        let base = safe.isEmpty ? "Field visit" : safe
        var url = folder.appendingPathComponent("\(base).landscapelogics")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).landscapelogics")
            n += 1
        }
        return url
    }
}
