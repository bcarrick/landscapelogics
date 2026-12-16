// Keeps this Mac's copy of the account's projects and clients level with the cloud, with the web app's rules
// (src/cloud/sync.ts there): at sign-in and then every 30 seconds while the app is open (any window, or none), newest `modified`
// wins each way; a project saved here uploads two seconds after the save; deletes leave tombstones.
//
// The account's projects are .gwnative files in AccountStore.projectsFolder. The cloud stores them in the web app's
// shape, converted with the web app's own code (WebInterop). A project open in a window here is never replaced
// under the person: when the account has a newer copy, it's listed in `newerInCloud` and the window offers Reload.

import AppKit
import GroundworkCore
import Observation

@MainActor
@Observable
final class AccountSync {
    static let shared = AccountSync()

    enum Status: Equatable { case off, syncing, synced, offline, failed(String) }

    private(set) var status: Status = .off
    private(set) var lastSynced: Date?
    /// Projects open here whose account copy is newer (changed on another computer), by project id.
    private(set) var newerInCloud: Set<String> = []
    /// The most recently listed account project ids. Field visit imports use these to honor account tombstones and
    /// avoid recreating an active project whose chunks were temporarily unavailable on this Mac.
    private(set) var activeCloudProjectIDs: Set<String> = []
    private(set) var deletedCloudProjectIDs: Set<String> = []

    @ObservationIgnored private var uploads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var clientUploads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var clientUploadGenerations: [String: UInt64] = [:]
    @ObservationIgnored private var clientDeletionGenerations: [String: UInt64] = [:]
    @ObservationIgnored private var preferenceUpload: Task<Void, Never>?
    @ObservationIgnored private var preferenceUploadGeneration: UInt64 = 0
    @ObservationIgnored private var preferenceSyncing: AccountSessionLease?
    /// The background loop: syncs and checks for new Field visits every 30 seconds while signed in.
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var syncing: AccountSessionLease?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var leases = AccountSessionLeases()
    /// The last client records the account had, so uploading keeps fields this app doesn't use (captureFolder).
    @ObservationIgnored private var cloudClientRecs: [String: [String: Any]] = [:]
    /// The account's last pictures of its projects (ProjectMeta.thumb), kept on upload if a new one can't be rendered.
    @ObservationIgnored private var cloudThumbs: [String: String] = [:]

    private init() {
        observer = NotificationCenter.default.addObserver(forName: .groundworkDidSaveDocument, object: nil, queue: .main) { note in
            guard let id = note.object as? String else { return }
            MainActor.assumeIsolated { AccountSync.shared.scheduleUpload(id) }
        }
    }

    // MARK: - Full merge

    /// Merges the account and this Mac (projects, then clients). Safe to call often; overlapping calls are skipped.
    func syncNow() async {
        guard let lease = currentLease else { return }
        await syncNow(lease)
    }

    private func syncNow(_ lease: AccountSessionLease) async {
        let account = AccountStore.shared
        guard isCurrent(lease), account.uid == lease.uid, let folder = account.projectsFolder,
              syncing != lease else { return }
        syncing = lease
        defer {
            if syncing == lease { syncing = nil }
        }
        status = .syncing
        do {
            let session = try await account.validSession()
            guard isCurrent(lease) else { return }
            try await sendPendingClientDeletes(lease: lease, idToken: session.idToken, http: account.http)
            guard isCurrent(lease) else { return }
            try await sendPendingDeletes(lease: lease, idToken: session.idToken, http: account.http)
            guard isCurrent(lease) else { return }
            try await syncProjects(lease: lease, folder: folder, idToken: session.idToken, http: account.http)
            guard isCurrent(lease) else { return }
            try await syncClients(lease: lease, idToken: session.idToken, http: account.http)
            guard isCurrent(lease) else { return }
            try await syncAppearancePreference(lease: lease, idToken: session.idToken, http: account.http)
            guard isCurrent(lease) else { return }
            status = .synced
            lastSynced = Date()
        } catch let error as CloudError {
            guard isCurrent(lease) else { return }
            if case .network = error { status = .offline } else { status = .failed(error.localizedDescription) }
        } catch {
            guard isCurrent(lease) else { return }
            status = .failed(error.localizedDescription)
        }
        guard isCurrent(lease) else { return }
        CRMStore.shared.refreshProjects()
    }

    private func syncProjects(lease: AccountSessionLease, folder: URL, idToken: String, http: CloudHTTP) async throws {
        let records = try await CloudProjects.listProjects(uid: lease.uid, idToken: idToken, http: http)
        guard isCurrent(lease) else { return }
        let local = Self.localProjects(in: folder)
        activeCloudProjectIDs = Set(records.filter { !$0.deleted }.map(\.id))
        deletedCloudProjectIDs = Set(records.filter(\.deleted).map(\.id))
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for r in records { if let t = r.meta["thumb"] as? String { cloudThumbs[r.id] = t } }
        let plan = SyncPlan.plan(local: local.mapValues(\.modified), cloud: byID.mapValues { ($0.modified, $0.deleted) },
                                 pendingDeletes: pendingDeletes(uid: lease.uid))
        for action in plan {
            guard isCurrent(lease) else { return }
            switch action {
            case .download(let id):
                guard let record = byID[id] else { continue }
                var current = Self.localProjects(in: folder)[id]
                let pendingDelete = pendingDeletes(uid: lease.uid).contains(id)
                let isOpen = Self.isOpen(id)
                let currentAction = SyncPlan.action(
                    id: id,
                    localModified: current?.modified,
                    cloud: (record.modified, record.deleted),
                    isOpen: isOpen,
                    pendingDelete: pendingDelete
                )
                guard currentAction == .download(id) else { continue }
                guard let json = try await CloudProjects.download(uid: lease.uid, record: record, idToken: idToken, http: http) else { continue }
                guard isCurrent(lease) else { return }
                let shared = try WebInterop.shared.sharedFile(fromWebProject: json)
                current = Self.localProjects(in: folder)[id]
                let stillPending = pendingDeletes(uid: lease.uid).contains(id)
                let stillOpen = Self.isOpen(id)
                let applyAction = SyncPlan.action(
                    id: id,
                    localModified: current?.modified,
                    cloud: (record.modified, record.deleted),
                    isOpen: stillOpen,
                    pendingDelete: stillPending
                )
                guard applyAction == .download(id) else { continue }
                let url = current?.url ?? FieldVisitsStore.freeURL(in: folder, name: record.name.isEmpty ? "Project" : record.name)
                try shared.write(to: url, options: .atomic)
            case .upload(let id):
                let current = Self.localProjects(in: folder)[id]
                let record = byID[id]
                let cloud: (modified: Double, deleted: Bool)? = record.map { ($0.modified, $0.deleted) }
                guard SyncPlan.action(
                    id: id,
                    localModified: current?.modified,
                    cloud: cloud,
                    pendingDelete: pendingDeletes(uid: lease.uid).contains(id)
                ) == .upload(id), let file = current else { continue }
                try await upload(
                    fileAt: file.url,
                    lease: lease,
                    idToken: idToken,
                    http: http
                ) { project in
                    guard self.isCurrent(lease), project.id == id,
                          let latest = Self.localProjects(in: folder)[id],
                          latest.url == file.url, latest.modified == project.modified else { return false }
                    return SyncPlan.action(
                        id: id,
                        localModified: latest.modified,
                        cloud: cloud,
                        pendingDelete: self.pendingDeletes(uid: lease.uid).contains(id)
                    ) == .upload(id)
                }
                guard isCurrent(lease) else { return }
            case .removeLocal(let id):
                guard let record = byID[id] else { continue }
                let current = Self.localProjects(in: folder)[id]
                guard SyncPlan.action(
                    id: id,
                    localModified: current?.modified,
                    cloud: (record.modified, record.deleted),
                    isOpen: Self.isOpen(id),
                    pendingDelete: pendingDeletes(uid: lease.uid).contains(id)
                ) == .removeLocal(id), let file = current else { continue }
                try? FileManager.default.trashItem(at: file.url, resultingItemURL: nil)
            }
        }
        guard isCurrent(lease) else { return }
        let latest = Self.localProjects(in: folder)
        let pending = pendingDeletes(uid: lease.uid)
        newerInCloud = Set(byID.values.compactMap { record in
            guard !record.deleted, !pending.contains(record.id), Self.isOpen(record.id),
                  record.modified > (latest[record.id]?.modified ?? -Double.infinity) else { return nil }
            return record.id
        })
    }

    private func syncClients(lease: AccountSessionLease, idToken: String, http: CloudHTTP) async throws {
        let crm = CRMStore.shared
        let records = try await CloudProjects.listClients(uid: lease.uid, idToken: idToken, http: http)
        guard isCurrent(lease) else { return }
        for r in records { if let rec = r.rec { cloudClientRecs[r.id] = rec } }
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let local = Dictionary(crm.clients.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let plan = SyncPlan.plan(local: local.mapValues(\.modified), cloud: byID.mapValues { ($0.modified, $0.deleted) },
                                 pendingDeletes: pendingClientDeletes(uid: lease.uid))
        for action in plan {
            guard isCurrent(lease) else { return }
            let id: String
            switch action {
            case .download(let actionID), .upload(let actionID), .removeLocal(let actionID): id = actionID
            }
            let current = crm.client(id: id)
            let record = byID[id]
            let cloud: (modified: Double, deleted: Bool)? = record.map { ($0.modified, $0.deleted) }
            guard SyncPlan.action(
                id: id,
                localModified: current?.modified,
                cloud: cloud,
                pendingDelete: pendingClientDeletes(uid: lease.uid).contains(id)
            ) == action else { continue }
            switch action {
            case .download(let id):
                guard let rec = byID[id]?.rec, let client = Self.client(from: rec) else { continue }
                crm.putClientFromCloud(client, accountUID: lease.uid)
            case .upload(let id):
                guard let client = current else { continue }
                let deletionGeneration = clientDeletionGenerations[id] ?? 0
                try await CloudProjects.putClient(uid: lease.uid, rec: cloudRec(for: client), idToken: idToken, http: http)
                guard isCurrent(lease) else { return }
                if (clientDeletionGenerations[id] ?? 0) != deletionGeneration {
                    AccountPendingDeletes.add(id, uid: lease.uid, kind: .client)
                    try await sendPendingClientDeletes(lease: lease, idToken: idToken, http: http)
                    guard isCurrent(lease) else { return }
                }
            case .removeLocal(let id):
                crm.removeClientFromCloud(id: id, accountUID: lease.uid)
            }
        }
    }

    /// The account's picture of a project (ProjectMeta.thumb, a JPEG data URL), from the last sync or upload.
    func cloudThumb(_ projectID: String) -> String? { cloudThumbs[projectID] }

    /// Starts syncing in the background (signed in): now, then every 30 seconds, with new Field visits checked each
    /// time, as long as the app runs, whether or not Projects & CRM is open. The web app stays live while open too.
    func startBackground(for uid: String) {
        loop?.cancel()
        uploads.values.forEach { $0.cancel() }
        uploads = [:]
        clientUploads.values.forEach { $0.cancel() }
        clientUploads = [:]
        clientUploadGenerations = [:]
        clientDeletionGenerations = [:]
        preferenceUpload?.cancel()
        preferenceUpload = nil
        preferenceUploadGeneration &+= 1
        preferenceSyncing = nil
        syncing = nil
        newerInCloud = []
        activeCloudProjectIDs = []
        deletedCloudProjectIDs = []
        cloudClientRecs = [:]
        cloudThumbs = [:]
        lastSynced = nil
        let lease = leases.bind(uid: uid)
        loop = Task { [weak self, lease] in
            while !Task.isCancelled, self?.isCurrent(lease) == true {
                await self?.syncNow(lease)
                guard self?.isCurrent(lease) == true else { return }
                await FieldVisitsStore.shared.refreshAndAutoImport()
                guard self?.isCurrent(lease) == true else { return }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Pull immediately when the person returns to the app. The regular loop may have been suspended while the Mac
    /// was asleep; overlap is skipped and open project windows still receive a Reload offer, never a replacement.
    func refreshAfterApplicationActivation() async {
        guard let lease = currentLease else { return }
        if let lastSynced, Date().timeIntervalSince(lastSynced) < 5 { return }
        await syncNow(lease)
        guard isCurrent(lease) else { return }
        await FieldVisitsStore.shared.refreshAndAutoImport()
    }

    /// Signed out: pending uploads are dropped (they happen at the next sign-in, when this Mac's copy is newer).
    func stop() {
        loop?.cancel()
        loop = nil
        leases.invalidate()
        syncing = nil
        uploads.values.forEach { $0.cancel() }
        uploads = [:]
        clientUploads.values.forEach { $0.cancel() }
        clientUploads = [:]
        clientUploadGenerations = [:]
        clientDeletionGenerations = [:]
        preferenceUpload?.cancel()
        preferenceUpload = nil
        preferenceUploadGeneration &+= 1
        preferenceSyncing = nil
        newerInCloud = []
        cloudClientRecs = [:]
        cloudThumbs = [:]
        activeCloudProjectIDs = []
        deletedCloudProjectIDs = []
        lastSynced = nil
        status = .off
    }

    // MARK: - Changes made here

    /// Queues and immediately attempts the account's current appearance document. The durable queue remains
    /// on disk after an offline or stale-account failure and the regular loop retries it.
    func appearanceChanged(for uid: String) {
        guard let lease = currentLease, lease.uid == uid else { return }
        preferenceUpload?.cancel()
        preferenceUploadGeneration &+= 1
        let generation = preferenceUploadGeneration
        preferenceUpload = Task { [weak self, lease] in
            do {
                let session = try await AccountStore.shared.validSession()
                guard self?.isCurrent(lease) == true else { return }
                try await self?.syncAppearancePreference(
                    lease: lease,
                    idToken: session.idToken,
                    http: AccountStore.shared.http
                )
            } catch is CancellationError {
                return
            } catch let error as CloudError {
                guard self?.isCurrent(lease) == true,
                      self?.preferenceUploadGeneration == generation else { return }
                if case .network = error { self?.status = .offline } else { self?.status = .failed(error.localizedDescription) }
            } catch {
                guard self?.isCurrent(lease) == true,
                      self?.preferenceUploadGeneration == generation else { return }
                self?.status = .failed(error.localizedDescription)
            }
            if self?.preferenceUploadGeneration == generation {
                self?.preferenceUpload = nil
            }
        }
    }

    private func syncAppearancePreference(
        lease: AccountSessionLease,
        idToken: String,
        http: CloudHTTP
    ) async throws {
        guard isCurrent(lease), preferenceSyncing != lease else { return }
        preferenceSyncing = lease
        defer {
            if preferenceSyncing == lease { preferenceSyncing = nil }
        }

        let store = StudioAppearanceStore.shared
        let remote = try await CloudStudioPreferences.read(uid: lease.uid, idToken: idToken, http: http)
        guard isCurrent(lease), let local = store.localState(for: lease.uid) else { return }
        if remote == nil, !local.pendingUpload, local.preference.modified == 0 { return }

        switch StudioPreferenceSyncPlan.action(local: local.preference, remote: remote) {
        case .applyRemote(let winner):
            guard isCurrent(lease) else { return }
            _ = store.applyRemote(winner, uid: lease.uid)
        case .uploadLocal(let winner):
            guard isCurrent(lease) else { return }
            try await CloudStudioPreferences.write(
                winner,
                uid: lease.uid,
                idToken: idToken,
                http: http
            )
            guard isCurrent(lease), store.localState(for: lease.uid)?.preference == winner else { return }
            store.markUploaded(winner, uid: lease.uid)
        case .none:
            if let remote, local.pendingUpload, remote == local.preference {
                guard isCurrent(lease) else { return }
                store.markUploaded(local.preference, uid: lease.uid)
            }
        }
    }

    /// Uploads a saved project two seconds after its last save (a burst of saves uploads once).
    func scheduleUpload(_ projectID: String) {
        guard let lease = currentLease else { return }
        uploads[projectID]?.cancel()
        uploads[projectID] = Task { [weak self, lease] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, self?.isCurrent(lease) == true else { return }
            await self?.uploadSaved(projectID, lease: lease)
        }
    }

    private func uploadSaved(_ projectID: String, lease: AccountSessionLease) async {
        uploads[projectID] = nil
        let account = AccountStore.shared
        guard isCurrent(lease), account.uid == lease.uid, let folder = account.projectsFolder,
              let file = Self.localProjects(in: folder)[projectID] else { return }   // not one of the account's projects
        do {
            let session = try await account.validSession()
            guard isCurrent(lease) else { return }
            try await upload(fileAt: file.url, lease: lease, idToken: session.idToken, http: account.http)
            guard isCurrent(lease) else { return }
            newerInCloud.remove(projectID)
            status = .synced
            lastSynced = Date()
        } catch {
            guard isCurrent(lease) else { return }
            status = .failed(error.localizedDescription)
        }
    }

    /// An account project was deleted here (its file is already in the Trash): the account gets a tombstone, so the
    /// web app and Landscape Logics for Windows remove it too. Until the tombstone is sent (offline, say), the project is
    /// remembered and not downloaded again.
    func projectDeleted(_ projectID: String) {
        guard let lease = currentLease else { return }
        uploads[projectID]?.cancel()
        uploads[projectID] = nil
        newerInCloud.remove(projectID)
        AccountPendingDeletes.add(projectID, uid: lease.uid, kind: .project)
        // Its renders, videos and photos go too, here and in the account (removeProject on the web).
        ProjectMediaStore.shared.projectDeleted(projectID, uid: lease.uid)
        Task { [weak self, lease] in
            do {
                let session = try await AccountStore.shared.validSession()
                guard self?.isCurrent(lease) == true else { return }
                try await self?.sendPendingDeletes(lease: lease, idToken: session.idToken, http: AccountStore.shared.http)
                guard self?.isCurrent(lease) == true else { return }
            } catch let error as CloudError {
                guard self?.isCurrent(lease) == true else { return }
                if case .network = error { self?.status = .offline } else { self?.status = .failed(error.localizedDescription) }
            } catch {
                guard self?.isCurrent(lease) == true else { return }
                self?.status = .failed(error.localizedDescription)
            }
        }
    }

    private func sendPendingDeletes(lease: AccountSessionLease, idToken: String, http: CloudHTTP) async throws {
        try await AccountPendingDeletes.flush(uid: lease.uid, kind: .project) { id in
            guard isCurrent(lease) else { throw CloudError.interrupted }
            try await CloudProjects.delete(uid: lease.uid, projectID: id, idToken: idToken, http: http)
            guard isCurrent(lease) else { throw CloudError.interrupted }
        }
    }

    private func pendingDeletes(uid: String) -> Set<String> {
        AccountPendingDeletes.ids(uid: uid, kind: .project)
    }

    private func sendPendingClientDeletes(lease: AccountSessionLease, idToken: String, http: CloudHTTP) async throws {
        try await AccountPendingDeletes.flush(uid: lease.uid, kind: .client) { id in
            guard isCurrent(lease) else { throw CloudError.interrupted }
            try await CloudProjects.deleteClient(uid: lease.uid, clientID: id, idToken: idToken, http: http)
            guard isCurrent(lease) else { throw CloudError.interrupted }
        }
    }

    private func pendingClientDeletes(uid: String) -> Set<String> {
        AccountPendingDeletes.ids(uid: uid, kind: .client)
    }

    func clientChanged(_ client: ClientRecord) {
        guard let lease = currentLease else { return }
        clientUploads[client.id]?.cancel()
        let generation = (clientUploadGenerations[client.id] ?? 0) &+ 1
        clientUploadGenerations[client.id] = generation
        clientUploads[client.id] = Task { [weak self, lease] in
            defer {
                if self?.clientUploadGenerations[client.id] == generation {
                    self?.clientUploads[client.id] = nil
                }
            }
            do {
                let session = try await AccountStore.shared.validSession()
                guard self?.isCurrent(lease) == true,
                      self?.pendingClientDeletes(uid: lease.uid).contains(client.id) == false else { return }
                let rec = self?.cloudRec(for: client) ?? [:]
                try await CloudProjects.putClient(uid: lease.uid, rec: rec, idToken: session.idToken, http: AccountStore.shared.http)
                guard self?.isCurrent(lease) == true else { return }
            } catch is CancellationError {
                return
            } catch {
                guard self?.isCurrent(lease) == true else { return }
                self?.status = .failed(error.localizedDescription)
            }
        }
    }

    func clientDeleted(_ id: String) {
        guard let lease = currentLease else { return }
        let pendingUpload = clientUploads[id]
        pendingUpload?.cancel()
        clientUploads[id] = nil
        clientUploadGenerations[id, default: 0] &+= 1
        clientDeletionGenerations[id, default: 0] &+= 1
        AccountPendingDeletes.add(id, uid: lease.uid, kind: .client)
        // Their homeowner link stops working too, as when a client is deleted on the web.
        Task { [lease] in
            guard let session = try? await AccountStore.shared.validSession(), session.uid == lease.uid else { return }
            try? await HomeownerShares.revokeLink(ownerUID: lease.uid, clientID: id, idToken: session.idToken, http: AccountStore.shared.http)
        }
        Task { [weak self, lease] in
            if let pendingUpload { await pendingUpload.value }
            do {
                let session = try await AccountStore.shared.validSession()
                guard self?.isCurrent(lease) == true else { return }
                try await self?.sendPendingClientDeletes(lease: lease, idToken: session.idToken, http: AccountStore.shared.http)
                guard self?.isCurrent(lease) == true else { return }
            } catch {
                guard self?.isCurrent(lease) == true else { return }
                self?.status = .failed(error.localizedDescription)
            }
        }
    }

    /// Replaces an open project's window contents with the account's newer copy.
    func reloadFromCloud(_ projectID: String) async {
        guard let editor = EditorRegistry.shared.all.first(where: { $0.project().id == projectID }) else { return }
        let account = AccountStore.shared
        guard let lease = currentLease else { return }
        do {
            let session = try await account.validSession()
            guard isCurrent(lease) else { return }
            let records = try await CloudProjects.listProjects(uid: lease.uid, idToken: session.idToken, http: account.http)
            guard isCurrent(lease) else { return }
            guard let record = records.first(where: { $0.id == projectID && !$0.deleted }),
                  let json = try await CloudProjects.download(uid: lease.uid, record: record, idToken: session.idToken, http: account.http) else { return }
            guard isCurrent(lease) else { return }
            let newer = try Project.decode(try WebInterop.shared.sharedFile(fromWebProject: json))
            editor.apply("Reload from Account") { $0 = newer }
            newerInCloud.remove(projectID)
        } catch {
            guard isCurrent(lease) else { return }
            status = .failed(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private func upload(fileAt url: URL, lease: AccountSessionLease, idToken: String, http: CloudHTTP,
                        stillCurrent: ((Project) -> Bool)? = nil) async throws {
        guard isCurrent(lease) else { return }
        let data = try Data(contentsOf: url)
        let project = try Project.decode(data)
        let web = try WebInterop.shared.webProject(fromSharedFile: data)
        var meta = try WebInterop.shared.meta(ofWebProject: web)
        let thumb = await ProjectThumbnail.dataURL(for: project) ?? cloudThumbs[project.id]
        if let thumb {
            guard isCurrent(lease) else { return }
            meta["thumb"] = thumb
        }
        guard isCurrent(lease), stillCurrent?(project) ?? true else { return }
        if let thumb { cloudThumbs[project.id] = thumb }
        try await CloudProjects.upload(uid: lease.uid, projectID: project.id, json: web, meta: meta, modified: project.modified,
                                       idToken: idToken, http: http)
        guard isCurrent(lease) else { return }
    }

    /// The account's project files on this Mac: id → (modified, url). The newest file wins if an id appears twice.
    static func localProjects(in folder: URL) -> [String: (modified: Double, url: URL)] {
        struct Head: Decodable { let id: String; let modified: Double }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out: [String: (modified: Double, url: URL)] = [:]
        for url in files where url.pathExtension.lowercased() == "gwnative" {
            guard let data = try? Data(contentsOf: url), let head = try? JSONDecoder().decode(Head.self, from: data) else { continue }
            if let existing = out[head.id], existing.modified >= head.modified { continue }
            out[head.id] = (head.modified, url)
        }
        return out
    }

    static func isOpen(_ projectID: String) -> Bool {
        EditorRegistry.shared.all.contains { $0.project().id == projectID }
    }

    /// The web app's ClientRecord for a client, keeping fields this app doesn't use from the account's last copy.
    private func cloudRec(for client: ClientRecord) -> [String: Any] {
        var rec = cloudClientRecs[client.id] ?? [:]
        if let data = try? JSONEncoder().encode(client), let mine = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            rec.merge(mine) { _, new in new }
        }
        return rec
    }

    private var currentLease: AccountSessionLease? {
        guard let lease = leases.current, AccountStore.shared.uid == lease.uid else { return nil }
        return lease
    }

    private func isCurrent(_ lease: AccountSessionLease) -> Bool {
        leases.isCurrent(lease) && AccountStore.shared.uid == lease.uid
    }

    static func client(from rec: [String: Any]) -> ClientRecord? {
        guard let data = try? JSONSerialization.data(withJSONObject: rec) else { return nil }
        return try? JSONDecoder().decode(ClientRecord.self, from: data)
    }
}
