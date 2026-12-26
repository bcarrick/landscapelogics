// Saved versions of a design, kept in the account while signed in: taken when a client proposal PDF is made or a
// homeowner link is published, and whenever the designer saves one from Version History. The same versions show on
// the web and in Landscape Logics for Windows, so "the version I showed the client on Tuesday" can be brought back on
// any device. Undo still covers this session; versions outlive it.

import AppKit
import LandscapeLogicsCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class DesignVersionsStore {
    static let shared = DesignVersionsStore()

    /// Bumped whenever a version is added or deleted, so open lists reload.
    private(set) var revision = 0
    private(set) var lastError: String?

    private init() {}

    private static func clientName(_ project: Project) -> String {
        project.info.client.isEmpty ? (CRMStore.shared.client(id: project.crm?.clientID)?.name ?? "") : project.info.client
    }

    /// Saves a version of `project` in the account. Throws when signed out or when saving fails.
    @discardableResult
    func save(_ project: Project, reason: DesignVersionReason, label: String = "", quoteNumber: String? = nil) async throws -> DesignVersion {
        guard let uid = AccountStore.shared.uid else { throw CloudError.network("Sign in to keep versions in your account.") }
        guard ProjectMedia.isSafeID(project.id) else { throw CloudError.server(400, "This design’s id can’t be used for versions.") }
        let shared = try project.encoded()
        let webJSON = try await Task.detached { try WebInterop.shared.webProject(fromSharedFile: shared) }.value
        let record = DesignVersions.record(id: DesignVersions.newID(), project: project, client: Self.clientName(project),
                                           reason: reason, label: label, quoteNumber: quoteNumber, bytes: webJSON.count)
        let session = try await AccountStore.shared.validSession()
        guard AccountStore.shared.uid == uid else { throw CloudError.network("The account changed while saving.") }
        try await CloudDesignVersions.save(uid: uid, record: record, webJSON: webJSON, idToken: session.idToken, http: AccountStore.shared.http)
        revision &+= 1
        return record
    }

    /// Keeps a version in the background (after a proposal or a homeowner link). Does nothing while signed out.
    func keep(_ project: Project, reason: DesignVersionReason, quoteNumber: String? = nil) {
        guard AccountStore.shared.isSignedIn else { return }
        Task { [weak self] in
            do {
                try await self?.save(project, reason: reason, quoteNumber: quoteNumber)
                self?.lastError = nil
            } catch {
                self?.lastError = "A version of \(project.name) couldn’t be kept in your account. \(error.localizedDescription)"
            }
        }
    }

    func list(projectId: String) async throws -> [DesignVersion] {
        guard let uid = AccountStore.shared.uid else { return [] }
        let session = try await AccountStore.shared.validSession()
        return try await CloudDesignVersions.list(uid: uid, projectId: projectId, idToken: session.idToken, http: AccountStore.shared.http)
    }

    /// The saved design, read back into this app's shape.
    func project(_ v: DesignVersion) async throws -> Project {
        guard let uid = AccountStore.shared.uid else { throw CloudError.network("Sign in to open saved versions.") }
        let session = try await AccountStore.shared.validSession()
        let json = try await CloudDesignVersions.download(uid: uid, version: v, idToken: session.idToken, http: AccountStore.shared.http)
        let shared = try await Task.detached { try WebInterop.shared.sharedFile(fromWebProject: json) }.value
        return try Project.decode(shared)
    }

    /// Deletes a version. `quietly` (change history thinning itself out) leaves the error line and open lists alone.
    func delete(_ v: DesignVersion, quietly: Bool = false) async {
        guard let uid = AccountStore.shared.uid else { return }
        do {
            let session = try await AccountStore.shared.validSession()
            try await CloudDesignVersions.remove(uid: uid, version: v, idToken: session.idToken, http: AccountStore.shared.http)
            if !quietly { lastError = nil }
        } catch {
            if !quietly { lastError = "Couldn’t delete the version. \(error.localizedDescription)" }
        }
        if !quietly { revision &+= 1 }
    }
}

/// Change history: after account sync saves a design, keep it as a `.change` version, at most one per design every
/// DesignVersions.changeIntervalMS (the first save at once; if more come inside the window, the design as it is when the
/// window ends). Then aged-out changes are removed. Only this Mac's own edits are kept here; a design that arrives from
/// another device was kept there. The same rules as packages/studio src/cloud/changeHistory.ts.
@MainActor
final class ChangeHistoryRecorder {
    static let shared = ChangeHistoryRecorder()
    private struct State { var last: Double?; var pending: Task<Void, Never>? }
    private var designs: [String: State] = [:]
    /// At most this many aged-out changes go after each one kept.
    private let pruneBatch = 40

    private init() {}

    private static func nowMS() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    /// Account sync just uploaded this design. `load` reads this Mac's copy as it is now.
    func synced(projectID: String, uid: String, load: @escaping @MainActor () -> Project?, isCurrent: @escaping @MainActor () -> Bool) {
        let key = "\(uid)\n\(projectID)"
        var state = designs[key] ?? State()
        let now = Self.nowMS()
        switch DesignVersions.changeDecision(lastRecordedAt: state.last, now: now) {
        case .now:
            state.pending?.cancel()
            state.pending = nil
            state.last = now
            designs[key] = state
            Task { await self.keep(projectID: projectID, uid: uid, load: load, isCurrent: isCurrent) }
        case .later(let at):
            guard state.pending == nil else { designs[key] = state; return }
            state.pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(max(0, at - now))))
                guard !Task.isCancelled, let self else { return }
                self.designs[key]?.pending = nil
                self.designs[key]?.last = Self.nowMS()
                await self.keep(projectID: projectID, uid: uid, load: load, isCurrent: isCurrent)
            }
            designs[key] = state
        }
    }

    /// Signed out or the account changed: pending changes are dropped.
    func stop() {
        designs.values.forEach { $0.pending?.cancel() }
        designs = [:]
    }

    private func keep(projectID: String, uid: String, load: @MainActor () -> Project?, isCurrent: @MainActor () -> Bool) async {
        let store = DesignVersionsStore.shared
        guard isCurrent(), AccountStore.shared.uid == uid, let project = load(), project.id == projectID else { return }
        do {
            try await store.save(project, reason: .change)
            guard isCurrent(), AccountStore.shared.uid == uid else { return }
            let list = try await store.list(projectId: projectID)
            let stale = DesignVersions.changesToPrune(list, now: Self.nowMS()).prefix(pruneBatch)
            for v in stale {
                guard isCurrent(), AccountStore.shared.uid == uid else { return }
                await store.delete(v, quietly: true)
            }
        } catch {
            // History is a convenience: a failed save here never interrupts the designer (the sync itself succeeded).
            NSLog("Change history: couldn’t keep a change. %@", error.localizedDescription)
        }
    }
}

/// File → Version History…: the design's change history and saved versions by day, newest first, each day collapsed
/// to a count with Restore End of Day, and each entry with Restore, Open a Copy, Save As… and Delete; plus Save Version.
/// Every restore keeps the current design as a version first, so history stays one line and a restore can be undone.
struct VersionHistorySheet: View {
    let project: Project
    let edit: (String, (inout Project) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var store = DesignVersionsStore.shared
    @State private var account = AccountStore.shared
    @State private var versions: [DesignVersion] = []
    @State private var label = ""
    @State private var busy = ""
    @State private var loading = false
    @State private var message: String?
    @State private var expanded: Set<String> = []

    private var days: [DesignHistoryDay] { DesignVersions.historyByDay(versions) }
    private var deltas: [String: Int] { DesignVersions.objectDeltas(versions) }

    private var key: String { "\(account.uid ?? "")|\(project.id)|\(store.revision)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkflowSheetHeader(title: "Version History", subtitle: project.name, systemImage: "clock.arrow.circlepath")
            if !account.isSignedIn {
                Text("Sign in to keep this design’s change history in your account. Your changes are kept as you work, and a version is saved each time you make a client proposal or publish a homeowner link, and whenever you save one here.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    TextField("Name this version (optional)", text: $label)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await saveNow() } }
                    Button("Save Version") { Task { await saveNow() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(!busy.isEmpty)
                }
                Text("Your changes are kept here by themselves as you work, at most one every \(Int(DesignVersions.changeIntervalMS / 60000)) minutes, and a version is saved each time you make a client proposal or publish a homeowner link. Every change stays for \(Int(DesignVersions.keepEveryChangeDays)) days, then the last one of each day stays for a year. The same history shows on the web and in Landscape Logics for Windows.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if loading && versions.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                } else if versions.isEmpty {
                    ContentUnavailableView("No history yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("Changes show here once you start editing. You can also save a version now."))
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    List {
                        ForEach(days) { day in
                            DisclosureGroup(isExpanded: isExpanded(day.key)) {
                                ForEach(day.entries) { v in row(v) }
                            } label: {
                                dayHeader(day)
                            }
                        }
                    }
                    .frame(minHeight: 300)
                }
            }
            if let text = message ?? store.lastError {
                Text(text).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !busy.isEmpty {
                    ProgressView().controlSize(.small)
                    Text(busy).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600)
        .frame(minHeight: 380)
        .task(id: key) { await load() }
    }

    private func isExpanded(_ key: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(key) }, set: { if $0 { expanded.insert(key) } else { expanded.remove(key) } })
    }

    private func dayHeader(_ day: DesignHistoryDay) -> some View {
        HStack(spacing: 8) {
            Text(dayTitle(day.key)).font(.callout.weight(.semibold))
            Text(day.summary).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let point = day.restorePoint {
                Button("Restore End of Day") { Task { await restore(point, day: day) } }
                    .controlSize(.small)
                    .disabled(!busy.isEmpty)
            }
        }
    }

    /// "Today", "Yesterday" or "Tue, Dec 16, 2026" for a YYYY-MM-DD day key.
    private func dayTitle(_ key: String) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: key) else { return key }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
    }

    private func entryTitle(_ v: DesignVersion) -> String {
        v.reason == .change ? "Changes at \(date(v.createdAt).formatted(date: .omitted, time: .shortened))" : v.title
    }

    private func row(_ v: DesignVersion) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon(v.reason)).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(entryTitle(v)).font(.callout).lineLimit(1)
                Text(detail(v)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Restore") { Task { await restore(v) } }
                .disabled(!busy.isEmpty)
            Menu {
                Button("Open a Copy") { Task { await openCopy(v) } }
                Button("Save As…") { Task { await saveAs(v) } }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete(v) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(!busy.isEmpty)
        }
        .padding(.vertical, 2)
    }

    private func icon(_ r: DesignVersionReason) -> String {
        switch r {
        case .manual: "bookmark"
        case .proposal: "doc.text.image"
        case .share: "link"
        case .restore: "arrow.uturn.backward"
        case .conflict: "arrow.triangle.branch"
        case .change: "pencil"
        }
    }

    private func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }

    private func detail(_ v: DesignVersion) -> String {
        var parts: [String] = []
        if v.reason != .change { parts.append(date(v.createdAt).formatted(date: .omitted, time: .shortened)) }
        var objects = v.objects == 1 ? "1 object" : "\(v.objects) objects"
        if v.reason != .conflict, let d = deltas[v.id], d != 0 { objects += d > 0 ? " (+\(d))" : " (−\(-d))" }
        parts.append(objects)
        if !v.label.isEmpty, v.reason != .manual { parts.append(v.reason.label) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard account.isSignedIn else { versions = []; return }
        loading = true
        defer { loading = false }
        do {
            versions = try await store.list(projectId: project.id)
            message = nil
        } catch {
            message = "Couldn’t load versions. \(error.localizedDescription)"
        }
    }

    private func saveNow() async {
        guard busy.isEmpty else { return }
        busy = "Saving a version…"
        defer { busy = "" }
        do {
            try await store.save(project, reason: .manual, label: label)
            label = ""
            message = nil
        } catch {
            message = "Couldn’t save a version. \(error.localizedDescription)"
        }
    }

    /// Puts the version back into this design as one undoable step, after keeping the current state as a version.
    private func restore(_ v: DesignVersion, day: DesignHistoryDay? = nil) async {
        let when = date(v.createdAt).formatted(date: .abbreviated, time: .shortened)
        let alert = NSAlert()
        if let day {
            let title = dayTitle(day.key)
            let which = title == "Today" || title == "Yesterday" ? title.lowercased() : title
            alert.messageText = "Restore the design to the end of \(which)?"
        } else {
            alert.messageText = "Restore the version from \(when)?"
        }
        alert.informativeText = "The design goes back to how it was at \(when). Its name, client and pipeline stay as they are now. What you have now is saved as a version first, and Edit → Undo also brings it back."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        busy = "Restoring…"
        defer { busy = "" }
        do {
            let old = try await store.project(v)
            try await store.save(project, reason: .restore, label: "Before restoring the \(when) version")
            let current = project
            let restored = DesignVersions.restored(current: current, version: old, takenAt: date(v.createdAt))
            edit("Restore Version") { $0 = restored }
            message = nil
            dismiss()
        } catch {
            message = "Couldn’t restore the version. \(error.localizedDescription)"
        }
    }

    /// Opens the version in a new window as a separate design, so it can be compared or reused.
    private func openCopy(_ v: DesignVersion) async {
        busy = "Opening…"
        defer { busy = "" }
        do {
            var copy = try await store.project(v)
            let when = date(v.createdAt).formatted(date: .abbreviated, time: .omitted)
            copy.id = uid("prj")
            copy.name = "\(project.name) (\(when) version)"
            copy.modified = (Date().timeIntervalSince1970 * 1000).rounded()
            if var crm = copy.crm {
                crm.optionLabel = nil
                crm.addActivity("Copied from the version saved \(date(v.createdAt).formatted(date: .abbreviated, time: .shortened))")
                copy.crm = crm
            }
            let before = Set(EditorRegistry.shared.all.map(ObjectIdentifier.init))
            NSDocumentController.shared.newDocument(nil)
            var editor: EditorHandle?
            for _ in 0..<40 {
                editor = EditorRegistry.shared.all.first { $0.window != nil && !before.contains(ObjectIdentifier($0)) }
                if editor != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard let editor else { throw CloudError.network("Couldn’t open a new window for the copy.") }
            let opened = copy
            editor.apply("Open Version Copy") { $0 = opened }
            editor.window?.makeKeyAndOrderFront(nil)
        } catch {
            message = "Couldn’t open the version. \(error.localizedDescription)"
        }
    }

    /// Asks where to save the version as its own design file.
    private func saveAs(_ v: DesignVersion) async {
        busy = "Downloading…"
        defer { busy = "" }
        do {
            let p = try await store.project(v)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.landscapeLogicsDesign]
            let day = date(v.createdAt).formatted(.iso8601.year().month().day())
            panel.nameFieldStringValue = "\(project.name) \(day).landscapelogics".replacingOccurrences(of: "/", with: "-")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try p.encoded().write(to: url, options: .atomic)
        } catch {
            message = "Couldn’t save the version. \(error.localizedDescription)"
        }
    }

    private func confirmDelete(_ v: DesignVersion) {
        let alert = NSAlert()
        alert.messageText = "Delete \(v.title)?"
        alert.informativeText = "It’s removed from your account, so it also disappears from the web app and Landscape Logics for Windows. The design itself doesn’t change."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        versions.removeAll { $0.id == v.id }
        Task { await store.delete(v) }
    }
}
