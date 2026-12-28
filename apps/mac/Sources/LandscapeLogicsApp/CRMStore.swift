// Central CRM store: persists Client Directory, Company Brand Profile, and watched project folders
// to ~/Library/Application Support/Landscape Logics for Mac/crm.json, and scans .landscapelogics/.landscapelogics.json (and older .gwnative/.groundwork.json)
// files + open Editor windows into live ProjectSummary cards for the Pipeline & Client views.

import AppKit
import Foundation
import LandscapeLogicsCore

struct ProjectSummary: Identifiable, Equatable, Sendable {
    var id: String
    var projectID: String
    var url: URL?
    var name: String
    var clientName: String
    var clientEmail: String
    var clientPhone: String
    var clientID: String?
    var address: String
    var optionLabel: String?
    /// good, better or best, for ordering a stack of AI options
    var optionTier: String?
    /// the design Design with AI built this one from (ProjectStacks)
    var stackOf: String?
    /// the designs built from this one's saved AI option sets, for options that don't name their before themselves
    var builtDesignIDs: [String] = []
    var stage: ProjectStage
    var estimateTotal: Double
    var hardscapeTotal: Double
    var plantTotal: Double
    var structuresTotal: Double
    var waterTotal: Double
    var otherTotal: Double
    var objectCount: Int
    var plantCount: Int
    var openRevisions: Int
    var totalRevisions: Int
    var nextFollowUpDate: String?
    var nextFollowUpNote: String?
    var quoteNumber: String?
    var modified: Double
    var isOpenInEditor: Bool

    var followUpStatus: FollowUpStatus? {
        var crm = ProjectCRM(stage: stage)
        crm.nextFollowUpDate = nextFollowUpDate
        return crm.followUpStatus()
    }

    var displayClient: String {
        clientName.isEmpty ? "Unassigned Client" : clientName
    }
}

@MainActor
@Observable
final class CRMStore {
    static let shared = CRMStore()

    private(set) var clients: [ClientRecord] = []
    var brand: CompanyBrandProfile = CompanyBrandProfile()
    private(set) var watchedFolders: [String] = []
    private(set) var projects: [ProjectSummary] = []
    private(set) var isScanning = false
    private(set) var lastScanDate: Date?

    private var scanTask: Task<Void, Never>?
    private var database = CRMDatabase()
    private var activeAccountUID: String?
    private var clientsHidden = false

    private static var storeURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Landscape Logics for Mac", isDirectory: true).appendingPathComponent("crm.json")
    }

    static var defaultProjectsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
    }

    static var capturesFolder: URL {
        defaultProjectsFolder.appendingPathComponent("Landscape Logics Property Captures", isDirectory: true)
    }

    /// The default Property Captures folder, plus a folder chosen in the capture window.
    static var captureRoots: [URL] {
        var roots = [capturesFolder]
        let chosen = PropertyCaptureModel.savedFolder()
        if chosen.standardizedFileURL.path != capturesFolder.standardizedFileURL.path {
            roots.append(chosen)
        }
        return roots
    }

    private init() {
        load()
        if watchedFolders.isEmpty {
            let docs = Self.defaultProjectsFolder.path
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
            watchedFolders = [docs, Self.capturesFolder.path] + (desktop.map { [$0] } ?? [])
            save()
        }
        refreshProjects()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: Self.storeURL),
              let db = try? JSONDecoder().decode(CRMDatabase.self, from: data) else { return }
        database = db
        let purged = database.purgeAccountProjectFolders()
        clients = database.clients.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        brand = database.brand
        watchedFolders = database.watchedFolders
        if purged { save() }
    }

    func save() {
        if !clientsHidden {
            database.setClients(clients, forAccount: activeAccountUID)
        }
        database.brand = brand
        database.watchedFolders = watchedFolders
        let url = Self.storeURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(database).write(to: url, options: .atomic)
        } catch {
            NSLog("Landscape Logics CRM save failed: \(error)")
        }
    }

    /// Hides the prior account immediately. Account clients are loaded only after access has been verified.
    func switchToLocalClients() {
        if activeAccountUID != nil, !clientsHidden { save() }
        activeAccountUID = nil
        clientsHidden = false
        clients = database.clients.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        projects = []
        refreshProjects()
    }

    func switchToAccount(uid: String) {
        guard FieldVisits.isSafeSegment(uid), AccountStore.shared.uid == uid else { return }
        if activeAccountUID != nil, !clientsHidden { save() }
        activeAccountUID = uid
        clientsHidden = false
        clients = database.activateAccount(uid).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        projects = []
        save()
        refreshProjects()
    }

    /// Temporarily hides clients while an account identity is being verified.
    func prepareForAccountVerification() {
        if activeAccountUID != nil, !clientsHidden { save() }
        activeAccountUID = nil
        clientsHidden = true
        clients = []
        projects = []
        refreshProjects()
    }

    // MARK: - Brand & Quotes

    func updateBrand(_ change: (inout CompanyBrandProfile) -> Void) {
        change(&brand)
        save()
    }

    func allocateQuoteNumber() -> String {
        let num = ProposalSettings.defaultQuoteNumber(sequence: brand.nextQuoteSequence)
        brand.nextQuoteSequence += 1
        save()
        return num
    }

    // MARK: - Client Directory

    func client(id: String?) -> ClientRecord? {
        guard let id else { return nil }
        return clients.first { $0.id == id }
    }

    @discardableResult
    func upsertClient(_ record: ClientRecord) -> ClientRecord {
        var r = record
        r.modified = Date().timeIntervalSince1970 * 1000
        if let idx = clients.firstIndex(where: { $0.id == r.id }) {
            clients[idx] = r
        } else {
            clients.append(r)
        }
        clients.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save()
        AccountSync.shared.clientChanged(r)
        return r
    }

    func deleteClient(id: String) {
        clients.removeAll { $0.id == id }
        save()
        AccountSync.shared.clientDeleted(id)
    }

    /// A client downloaded from the account: kept as it is (its own modified time), without syncing it back.
    func putClientFromCloud(_ record: ClientRecord, accountUID: String) {
        guard activeAccountUID == accountUID else { return }
        if let idx = clients.firstIndex(where: { $0.id == record.id }) {
            clients[idx] = record
        } else {
            clients.append(record)
        }
        clients.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save()
    }

    /// A client deleted in the account.
    func removeClientFromCloud(id: String, accountUID: String) {
        guard activeAccountUID == accountUID else { return }
        clients.removeAll { $0.id == id }
        save()
    }

    func projects(for client: ClientRecord) -> [ProjectSummary] {
        let nameLower = client.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let emailLower = client.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return projects.filter { p in
            if p.clientID == client.id { return true }
            if !emailLower.isEmpty && p.clientEmail.lowercased() == emailLower { return true }
            if !nameLower.isEmpty && p.clientName.lowercased() == nameLower { return true }
            return false
        }.sorted { ($0.optionLabel ?? $0.name).localizedCaseInsensitiveCompare($1.optionLabel ?? $1.name) == .orderedAscending }
    }

    func captureFolders(matching client: ClientRecord) -> [URL] {
        let fm = FileManager.default
        let base = Self.capturesFolder
        guard let entries = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        let tokens = [client.address, client.name]
            .flatMap { $0.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
            .filter { $0.count >= 3 }
        guard !tokens.isEmpty else { return [] }
        return entries.filter { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
            let n = url.lastPathComponent.lowercased()
            return tokens.contains { n.contains($0) }
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: - Watched Folders & Scanning

    func addWatchedFolder(_ url: URL) {
        let path = url.path
        guard !CRMDatabase.isAccountProjectsFolder(path) else { return }
        guard !watchedFolders.contains(path) else { return }
        watchedFolders.append(path)
        save()
        refreshProjects()
    }

    func removeWatchedFolder(_ path: String) {
        watchedFolders.removeAll { $0 == path }
        save()
        refreshProjects()
    }

    func refreshProjects() {
        scanTask?.cancel()
        isScanning = true
        adoptCaptureProjects()
        let accountFolder = activeAccountUID.flatMap { uid -> String? in
            guard AccountStore.shared.uid == uid, let folder = AccountStore.shared.projectsFolder else { return nil }
            return folder.path
        }
        let folders = database.projectScanFolders(accountProjectsFolder: accountFolder)
        let openHandles: [(Project, URL?)] = EditorRegistry.shared.all.compactMap { h in
            let fileURL = (h.window?.windowController?.document as? NSDocument)?.fileURL
            let accountUID = AccountProjectOwnership.accountUID(in: fileURL)
            if accountUID != nil, accountUID != activeAccountUID { return nil }
            return (h.project(), fileURL)
        }
        let deleted = activeAccountUID == nil ? Set<String>() : AccountSync.shared.deletedCloudProjectIDs.union(AccountPendingDeletes.ids(uid: activeAccountUID ?? "", kind: .project))
        scanTask = Task { [weak self] in
            let scanned = await Task.detached(priority: .userInitiated) {
                Self.scanDiskProjects(folders: folders, openProjects: openHandles, accountFolder: accountFolder, deletedIDs: deleted)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.projects = scanned
            self.isScanning = false
            self.lastScanDate = Date()
        }
    }

    /// Signed in: copy finished capture designs into the account Projects folder so AccountSync can upload them.
    /// Signed out: captures stay in their local folders.
    @discardableResult
    func adoptCaptureProjects() -> [CaptureAccountKeep.KeepResult] {
        guard let uid = activeAccountUID, AccountStore.shared.uid == uid, let folder = AccountStore.shared.projectsFolder else { return [] }
        let deleted = AccountSync.shared.deletedCloudProjectIDs.union(AccountPendingDeletes.ids(uid: uid, kind: .project))
        return CaptureAccountKeep.adoptAll(
            captureRoots: Self.captureRoots,
            accountFolder: folder,
            deletedIDs: deleted,
            skipWriting: Self.openDocumentPaths()
        )
    }

    /// After a capture finishes, keep its design in the account (when signed in) and queue the upload.
    func keepFinishedCapture(in folder: URL) {
        if let accountFolder = AccountStore.shared.projectsFolder, AccountStore.shared.isSignedIn,
           let design = Self.designFile(inCapture: folder),
           let kept = try? CaptureAccountKeep.keep(
            captureDesign: design,
            accountFolder: accountFolder,
            deletedIDs: deletedAccountIDs(),
            skipWriting: Self.openDocumentPaths()
           ) {
            AccountSync.shared.scheduleUpload(kept.projectID)
        }
        refreshProjects()
    }

    /// The file Open in Landscape Logics should use: the account copy when signed in, otherwise the capture file.
    func urlForOpeningCapture(in folder: URL) -> URL? {
        guard let design = Self.designFile(inCapture: folder) else { return nil }
        guard AccountStore.shared.isSignedIn, let accountFolder = AccountStore.shared.projectsFolder,
              let head = CaptureAccountKeep.head(of: design) else { return design }
        if deletedAccountIDs().contains(head.id) { return design }
        if let kept = try? CaptureAccountKeep.keep(
            captureDesign: design,
            accountFolder: accountFolder,
            deletedIDs: deletedAccountIDs(),
            skipWriting: Self.openDocumentPaths()
        ) {
            AccountSync.shared.scheduleUpload(kept.projectID)
            return kept.accountURL
        }
        return design
    }

    /// Brings the account copy and the capture file level after a save, then the caller uploads.
    func syncSavedProject(_ projectID: String, savedURL: URL?) {
        guard let folder = AccountStore.shared.projectsFolder, AccountStore.shared.isSignedIn else { return }
        _ = try? CaptureAccountKeep.syncSaved(
            projectID: projectID,
            savedURL: savedURL,
            accountFolder: folder,
            captureRoots: Self.captureRoots,
            deletedIDs: deletedAccountIDs(),
            skipWriting: Self.openDocumentPaths()
        )
    }

    private func deletedAccountIDs() -> Set<String> {
        guard let uid = AccountStore.shared.uid else { return [] }
        return AccountSync.shared.deletedCloudProjectIDs.union(AccountPendingDeletes.ids(uid: uid, kind: .project))
    }

    private static func openDocumentPaths() -> Set<String> {
        Set(EditorRegistry.shared.all.compactMap { $0.fileURL?.standardizedFileURL.path })
    }

    static func designFile(inCapture folder: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return files.first { url in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            return !isDir && CaptureImport.isDesignFileName(url.lastPathComponent)
        }
    }

    private nonisolated static func scanDiskProjects(folders: [String], openProjects: [(Project, URL?)], accountFolder: String?, deletedIDs: Set<String>) -> [ProjectSummary] {
        let fm = FileManager.default
        var urls: [URL] = []
        var seenPaths = Set<String>()
        let skipDirs: Set<String> = [".git", ".build", "node_modules", "build", "DerivedData", "Library"]

        for folderPath in folders {
            let root = URL(fileURLWithPath: folderPath, isDirectory: true)
            guard fm.fileExists(atPath: root.path) else { continue }
            // Scan up to 3 levels deep so ~/Documents/Landscape Logics Property Captures/<addr>/<file>.landscapelogics is included cleanly.
            collectProjectURLs(in: root, depth: 0, maxDepth: 3, skipDirs: skipDirs, seen: &seenPaths, into: &urls)
        }

        var byKey: [String: ProjectSummary] = [:]
        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let project = try? Project.decode(data) else { continue }
            let summary = summarize(project, url: url, isOpen: false)
            byKey[url.standardizedFileURL.path] = summary
        }

        // Overlay open editor windows (live unsaved state takes precedence over disk snapshot).
        for (proj, fileURL) in openProjects {
            let summary = summarize(proj, url: fileURL, isOpen: true)
            let key = fileURL?.standardizedFileURL.path ?? "open:\(proj.id)"
            byKey[key] = summary
        }

        let accountPath = accountFolder.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL.path }
        let listings = byKey.values.map { summary in
            CaptureAccountKeep.Listing(
                projectID: summary.projectID,
                path: summary.id,
                modified: summary.modified,
                isOpen: summary.isOpenInEditor,
                isAccountCopy: summary.url.map { $0.standardizedFileURL.deletingLastPathComponent().path == accountPath } ?? false
            )
        }
        let kept = Set(CaptureAccountKeep.deduplicated(listings).map(\.path))
        return byKey.values
            .filter { kept.contains($0.id) && !deletedIDs.contains($0.projectID) }
            .sorted { $0.modified > $1.modified }
    }

    private nonisolated static func collectProjectURLs(
        in dir: URL,
        depth: Int,
        maxDepth: Int,
        skipDirs: Set<String>,
        seen: inout Set<String>,
        into out: inout [URL]
    ) {
        guard depth <= maxDepth else { return }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles]) else { return }
        for item in items {
            let name = item.lastPathComponent
            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            // Capture folders end in .landscapelogics like the designs inside them, so only files count as designs.
            if vals?.isDirectory != true, CaptureImport.isDesignFileName(name) {
                let canon = item.standardizedFileURL.path
                if seen.insert(canon).inserted { out.append(item) }
                continue
            }
            if depth < maxDepth, !skipDirs.contains(name) {
                if vals?.isDirectory == true && vals?.isPackage != true {
                    collectProjectURLs(in: item, depth: depth + 1, maxDepth: maxDepth, skipDirs: skipDirs, seen: &seen, into: &out)
                }
            }
        }
    }

    nonisolated static func summarize(_ project: Project, url: URL?, isOpen: Bool) -> ProjectSummary {
        let site = SiteModel(project)
        let lines = SmartData.estimate(project, site: site)
        var hardscape = 0.0, plants = 0.0, structures = 0.0, water = 0.0, other = 0.0
        for l in lines {
            switch l.category {
            case "hardscape", "wall", "fence", "planter", "stairs", "grading": hardscape += l.total
            case "plant": plants += l.total
            case "deck", "pergola", "kitchen": structures += l.total
            case "water": water += l.total
            default: other += l.total
            }
        }
        let crm = project.crm ?? ProjectCRM()
        // The estimate alone, as the web app's pipeline shows it (ProjectMeta.estimateTotal); the proposal adds any
        // included add-ons on top.
        let total = lines.reduce(0) { $0 + $1.total }
        let plantCount = project.objects.filter { if case .plant = $0 { return !$0.isHidden }; return false }.count
        let key = url?.standardizedFileURL.path ?? "open:\(project.id)"

        return ProjectSummary(
            id: key,
            projectID: project.id,
            url: url,
            name: project.name.isEmpty ? (url?.deletingPathExtension().lastPathComponent ?? "Untitled") : project.name,
            clientName: project.info.client,
            clientEmail: project.info.clientEmail,
            clientPhone: project.info.clientPhone,
            clientID: crm.clientID,
            address: project.info.address.isEmpty ? project.site.address : project.info.address,
            optionLabel: crm.optionLabel,
            optionTier: ClientRequirements.savedBrief(in: project.crm)?.option.tier.rawValue ?? crm.otherFields["optionTier"]?.stringValue,
            stackOf: ProjectStacks.source(of: project),
            builtDesignIDs: AIHistory.sets(in: project.crm).flatMap { $0.options.compactMap(\.designId) }.filter { !$0.isEmpty && $0 != project.id },
            stage: crm.stage,
            estimateTotal: total,
            hardscapeTotal: hardscape,
            plantTotal: plants,
            structuresTotal: structures,
            waterTotal: water,
            otherTotal: other,
            objectCount: project.objects.filter { !$0.isHidden }.count,
            plantCount: plantCount,
            openRevisions: crm.openRevisionCount,
            totalRevisions: crm.revisions.count,
            nextFollowUpDate: crm.nextFollowUpDate,
            nextFollowUpNote: crm.nextFollowUpNote,
            quoteNumber: crm.proposal?.quoteNumber,
            modified: project.modified,
            isOpenInEditor: isOpen
        )
    }

    // MARK: - Live Pipeline Actions

    var activePipelineTotal: Double {
        projects.filter { $0.stage.isActivePipeline }.reduce(0) { $0 + $1.estimateTotal }
    }

    var urgentFollowUps: [ProjectSummary] {
        projects
            .filter { $0.followUpStatus?.isUrgent == true && $0.stage != .completed }
            .sorted { ($0.nextFollowUpDate ?? "9999") < ($1.nextFollowUpDate ?? "9999") }
    }

    /// Whether a project is one of the signed-in account's (synced with the web app and Landscape Logics for Windows).
    func isAccountProject(_ summary: ProjectSummary) -> Bool {
        guard let url = summary.url, let folder = AccountStore.shared.projectsFolder else { return false }
        return url.standardizedFileURL.deletingLastPathComponent().path == folder.standardizedFileURL.path
    }

    /// Moves a project's file to the Trash; an account project is also deleted from the account.
    func deleteProject(_ summary: ProjectSummary) {
        guard let url = summary.url, !summary.isOpenInEditor else { return }
        let inAccount = isAccountProject(summary)
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            NSLog("Landscape Logics: couldn't move \(url.path) to the Trash: \(error)")
            return
        }
        if inAccount { AccountSync.shared.projectDeleted(summary.projectID) }
        // The capture folder keeps its photos; drop the design file so the project does not come back as a local card.
        for capture in CaptureAccountKeep.captureDesigns(for: summary.projectID, in: Self.captureRoots) where capture.standardizedFileURL.path != url.standardizedFileURL.path {
            try? FileManager.default.trashItem(at: capture, resultingItemURL: nil)
        }
        refreshProjects()
    }

    func openProject(_ summary: ProjectSummary) {
        // Focus already-open window if present.
        if let handle = EditorRegistry.shared.all.first(where: {
            let u = ($0.window?.windowController?.document as? NSDocument)?.fileURL?.standardizedFileURL.path
            return (summary.url != nil && u == summary.url?.standardizedFileURL.path) || $0.project().id == summary.projectID
        }) {
            handle.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let url = summary.url else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
    }

    func updateProjectStage(_ summary: ProjectSummary, to stage: ProjectStage) {
        mutateProject(summary, actionName: "Change Stage to \(stage.label)") { p in
            var crm = p.crm ?? ProjectCRM()
            guard crm.stage != stage else { return }
            crm.stage = stage
            crm.addActivity("Moved stage to \(stage.label)", kind: .stage)
            p.crm = crm
        }
    }

    func snoozeFollowUp(_ summary: ProjectSummary, days: Int) {
        let nextDate = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        let iso = CRMDate.isoString(nextDate)
        mutateProject(summary, actionName: "Snooze Follow-Up") { p in
            var crm = p.crm ?? ProjectCRM()
            crm.nextFollowUpDate = iso
            crm.addActivity("Follow-up rescheduled to \(CRMDate.displayShort(iso))", kind: .note)
            p.crm = crm
        }
    }

    func clearFollowUp(_ summary: ProjectSummary) {
        mutateProject(summary, actionName: "Complete Follow-Up") { p in
            var crm = p.crm ?? ProjectCRM()
            if let note = crm.nextFollowUpNote, !note.isEmpty {
                crm.addActivity("Completed follow-up: \(note)", kind: .call)
            } else {
                crm.addActivity("Completed follow-up", kind: .call)
            }
            crm.nextFollowUpDate = nil
            crm.nextFollowUpNote = nil
            p.crm = crm
        }
    }

    /// A project as it is now: its open window's copy, or the file on disk.
    func loadProject(_ summary: ProjectSummary) -> Project? {
        if let handle = editorHandle(for: summary) { return handle.project() }
        guard let url = summary.url, let data = try? Data(contentsOf: url) else { return nil }
        return try? Project.decode(data)
    }

    /// Adds homeowner-link feedback to each option's activity log, once per entry (addProjectActivityOnce on the web):
    /// entries already there change nothing, so the project isn't marked changed again.
    func logShareFeedback(_ entries: [(projectID: String, activity: ActivityEntry)]) {
        for (projectID, group) in Dictionary(grouping: entries, by: { $0.projectID }) {
            guard let summary = projects.first(where: { $0.projectID == projectID }), let current = loadProject(summary) else { continue }
            let have = Set(current.crm?.activities.map(\.id) ?? [])
            let missing = group.map { $0.activity }.filter { !have.contains($0.id) }
            guard !missing.isEmpty else { continue }
            mutateProject(summary, actionName: "Homeowner Feedback") { p in
                var crm = p.crm ?? ProjectCRM()
                let present = Set(crm.activities.map(\.id))
                for entry in missing where !present.contains(entry.id) { crm.activities.append(entry) }
                crm.activities.sort { $0.timestamp > $1.timestamp }
                p.crm = crm
            }
        }
    }

    private func editorHandle(for summary: ProjectSummary) -> EditorHandle? {
        EditorRegistry.shared.all.first(where: {
            let u = ($0.window?.windowController?.document as? NSDocument)?.fileURL?.standardizedFileURL.path
            return (summary.url != nil && u == summary.url?.standardizedFileURL.path) || $0.project().id == summary.projectID
        })
    }

    /// Updates either the open Editor window or the `.landscapelogics` file on disk, then refreshes summaries.
    private func mutateProject(_ summary: ProjectSummary, actionName: String, change: @escaping (inout Project) -> Void) {
        if let handle = EditorRegistry.shared.all.first(where: {
            let u = ($0.window?.windowController?.document as? NSDocument)?.fileURL?.standardizedFileURL.path
            return (summary.url != nil && u == summary.url?.standardizedFileURL.path) || $0.project().id == summary.projectID
        }) {
            handle.apply(actionName, change)
            refreshProjects()
            return
        }
        guard let url = summary.url, let data = try? Data(contentsOf: url), var proj = try? Project.decode(data) else { return }
        change(&proj)
        proj.modified = Date().timeIntervalSince1970 * 1000
        if let encoded = try? proj.encoded() {
            try? encoded.write(to: url, options: .atomic)
            syncSavedProject(proj.id, savedURL: url)
            AccountSync.shared.scheduleUpload(proj.id)
            refreshProjects()
        }
    }

    /// Creates a new `.landscapelogics` project (optionally cloned from an existing design as a Good/Better/Best option),
    /// saves it to the account's projects (Documents when signed out), and opens it immediately.
    @discardableResult
    func createProject(
        name: String,
        client: ClientRecord?,
        optionLabel: String?,
        stage: ProjectStage = .designing,
        basedOn sourceURL: URL? = nil,
        copying source: Project? = nil
    ) -> URL? {
        var proj: Project
        if let source {
            // An open design, as it is in its window (the AI designer builds options on copies of the "before").
            proj = source
            proj.id = uid("prj")
            proj.created = Date().timeIntervalSince1970 * 1000
        } else if let sourceURL, let data = try? Data(contentsOf: sourceURL), let loaded = try? Project.decode(data) {
            proj = loaded
            proj.id = uid("prj")
            proj.created = Date().timeIntervalSince1970 * 1000
        } else {
            proj = Project.new(name: name)
        }
        proj.name = name
        proj.modified = Date().timeIntervalSince1970 * 1000
        if let client {
            proj.info.client = client.name
            proj.info.clientPhone = client.phone
            proj.info.clientEmail = client.email
            proj.info.address = client.address
        }
        if !brand.companyName.isEmpty { proj.info.company = brand.companyName }
        var crm = proj.crm ?? ProjectCRM()
        // AI history (option sets, edits) stays with the design it was made on, not its copies.
        if source != nil || sourceURL != nil { AIHistory.dropFromCopy(&crm) }
        crm.stage = stage
        crm.clientID = client?.id
        crm.optionLabel = optionLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? optionLabel : nil
        if crm.proposal == nil {
            crm.proposal = ProposalSettings(
                quoteNumber: allocateQuoteNumber(),
                depositPercent: brand.defaultDepositPercent,
                paymentSchedule: brand.defaultPaymentSchedule,
                terms: brand.defaultTerms
            )
        } else {
            crm.proposal?.quoteNumber = allocateQuoteNumber()
        }
        crm.addActivity(source != nil ? "Created design option from \(source!.name)" : sourceURL != nil ? "Created design option from \(sourceURL!.deletingPathExtension().lastPathComponent)" : "Project created", kind: .stage)
        proj.crm = crm

        // Signed in, new projects belong to the account (synced with the web app and Landscape Logics for Windows).
        let folder = AccountStore.shared.projectsFolder ?? Self.defaultProjectsFolder
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = safe.isEmpty ? "New Backyard" : safe
        var dest = folder.appendingPathComponent("\(baseName).landscapelogics")
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = folder.appendingPathComponent("\(baseName) \(n).landscapelogics")
            n += 1
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try proj.encoded().write(to: dest, options: .atomic)
            AccountSync.shared.scheduleUpload(proj.id)
            refreshProjects()
            NSDocumentController.shared.openDocument(withContentsOf: dest, display: true) { _, _, _ in }
            return dest
        } catch {
            NSLog("Landscape Logics: failed to create project at \(dest): \(error)")
            return nil
        }
    }
}
