// Source files imported into a design's site (plot plans, DXF and DWG drawings, survey files, typed-in bearings), kept
// in the account with the design while signed in, so the originals can be opened, saved or put back as the overlay
// later: on the Site tab under Site files, on the web and in Landscape Logics for Windows. Signed out, the import is
// all there is, as before.

import AppKit
import LandscapeLogicsCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class SiteFilesStore {
    static let shared = SiteFilesStore()

    /// Bumped whenever a file is added or deleted, so open lists reload.
    private(set) var revision = 0
    private(set) var lastError: String?

    private init() {}

    /// Keeps a file that was just imported in the account, in the background. Does nothing while signed out.
    func keep(project: Project, kind: SiteFileKind, data: Data, fileName: String, summary: String = "") {
        guard let uid = AccountStore.shared.uid, ProjectMedia.isSafeID(project.id) else { return }
        let record = SiteFiles.record(id: SiteFiles.newID(), projectId: project.id, projectName: project.name, kind: kind,
                                      fileName: fileName, bytes: data.count, summary: summary)
        Task { [weak self] in
            do {
                let session = try await AccountStore.shared.validSession()
                guard AccountStore.shared.uid == uid else { return }
                try await CloudSiteFiles.save(uid: uid, record: record, data: data, idToken: session.idToken, http: AccountStore.shared.http)
                self?.lastError = nil
                self?.revision &+= 1
            } catch {
                self?.lastError = "\(fileName) was imported, but it couldn’t be kept in your account. \(error.localizedDescription)"
            }
        }
    }

    /// Keeps a file read from disk (the import already has it open, so a failure to read just skips keeping it).
    func keep(project: Project, kind: SiteFileKind, url: URL, summary: String = "") {
        guard AccountStore.shared.uid != nil, let data = try? Data(contentsOf: url) else { return }
        keep(project: project, kind: kind, data: data, fileName: url.lastPathComponent, summary: summary)
    }

    /// Before a plot plan replaces the overlay: keeps the current overlay as a plot plan when it's a picture that isn't
    /// in the design's site files yet (one from before files were kept), so the second plot plan doesn't lose the first.
    func keepReplacedOverlay(project: Project) {
        guard AccountStore.shared.uid != nil, let bg = project.background, SiteFiles.overlayNeedsKeeping(bg, files: []),
              let data = SiteFiles.overlayData(bg) else { return }
        Task { [weak self] in
            guard let files = try? await self?.list(projectId: project.id), SiteFiles.overlayNeedsKeeping(bg, files: files) else { return }
            self?.keep(project: project, kind: .plotPlan, data: data, fileName: SiteFiles.overlayFileName(bg),
                       summary: "Kept when another plot plan replaced it")
        }
    }

    func list(projectId: String) async throws -> [SiteFile] {
        guard let uid = AccountStore.shared.uid else { return [] }
        let session = try await AccountStore.shared.validSession()
        return try await CloudSiteFiles.list(uid: uid, projectId: projectId, idToken: session.idToken, http: AccountStore.shared.http)
    }

    private func data(_ f: SiteFile) async throws -> Data {
        guard let uid = AccountStore.shared.uid else { throw CloudError.network("Sign in to open site files.") }
        let session = try await AccountStore.shared.validSession()
        return try await CloudSiteFiles.download(uid: uid, file: f, idToken: session.idToken, http: AccountStore.shared.http)
    }

    /// Downloads the file to a temporary folder and returns where it is.
    func temporaryCopy(_ f: SiteFile) async throws -> URL {
        let bytes = try await data(f)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Site Files/\(f.id)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(Self.safeFileName(f.fileName))
        try bytes.write(to: url, options: .atomic)
        return url
    }

    /// Downloads the file and opens it in its usual app.
    func open(_ f: SiteFile) async {
        do {
            NSWorkspace.shared.open(try await temporaryCopy(f))
        } catch {
            lastError = "Couldn’t open \(f.fileName). \(error.localizedDescription)"
        }
    }

    /// Asks where to save a copy, then downloads it there.
    func saveCopy(_ f: SiteFile) async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.safeFileName(f.fileName)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try await data(f).write(to: url, options: .atomic)
        } catch {
            lastError = "Couldn’t save \(f.fileName). \(error.localizedDescription)"
        }
    }

    /// Downloads a plot plan so it can be placed as the overlay again; nil (with the reason in lastError) when it fails.
    func overlayCopy(_ f: SiteFile) async -> URL? {
        do {
            return try await temporaryCopy(f)
        } catch {
            lastError = "Couldn’t download \(f.fileName). \(error.localizedDescription)"
            return nil
        }
    }

    func delete(_ f: SiteFile) async {
        guard let uid = AccountStore.shared.uid else { return }
        do {
            let session = try await AccountStore.shared.validSession()
            try await CloudSiteFiles.remove(uid: uid, file: f, idToken: session.idToken, http: AccountStore.shared.http)
            lastError = nil
        } catch {
            lastError = "Couldn’t delete \(f.fileName). \(error.localizedDescription)"
        }
        revision &+= 1
    }

    static func safeFileName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "site-file" : cleaned
    }
}

/// The design's site files, newest first, with Open, Save As…, Use as Overlay and Delete.
struct SiteFilesList: View {
    let project: Project
    /// Places a downloaded plot plan as the overlay (opens the plot plan sheet on it).
    let useAsOverlay: (URL) -> Void

    @State private var store = SiteFilesStore.shared
    @State private var account = AccountStore.shared
    @State private var files: [SiteFile] = []
    @State private var loading = false
    @State private var loadError: String?

    private var key: String { "\(account.uid ?? "")|\(project.id)|\(store.revision)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !account.isSignedIn {
                Text("Sign in to keep the plot plans, DXF drawings, survey files and bearings you import with this design.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if loading && files.isEmpty {
                ProgressView().controlSize(.small)
            } else if files.isEmpty {
                Text("Plot plans, DXF drawings, survey files and bearings you bring in are kept here, so you can open, save or reuse the originals.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(files) { f in row(f) }
            }
            if let message = loadError ?? store.lastError {
                Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: key) { await load() }
    }

    private func symbol(_ kind: SiteFileKind) -> String {
        switch kind {
        case .plotPlan: "photo.on.rectangle"
        case .dxf: "doc.badge.plus"
        case .survey: "mountain.2"
        case .bearings: "safari"
        }
    }

    private func row(_ f: SiteFile) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol(f.kind)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.fileName).font(.callout).lineLimit(1).truncationMode(.middle)
                Text(detail(f)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            Menu {
                Button("Open") { Task { await store.open(f) } }
                Button("Save As…") { Task { await store.saveCopy(f) } }
                if f.canUseAsOverlay {
                    Button("Use as Overlay…") {
                        Task { if let url = await store.overlayCopy(f) { useAsOverlay(url) } }
                    }
                }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete(f) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { Task { await store.open(f) } }
    }

    private func detail(_ f: SiteFile) -> String {
        let date = Date(timeIntervalSince1970: f.createdAt / 1000).formatted(date: .abbreviated, time: .shortened)
        var parts = [f.kind.label, date, ByteCountFormatter.string(fromByteCount: Int64(f.bytes), countStyle: .file)]
        if f.kind == .plotPlan, let source = project.background?.source, source == f.fileName { parts.append("current overlay") }
        if !f.summary.isEmpty { parts.append(f.summary) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard account.isSignedIn else { files = []; return }
        loading = true
        defer { loading = false }
        do {
            files = try await store.list(projectId: project.id)
            loadError = nil
        } catch {
            loadError = "Couldn’t load site files. \(error.localizedDescription)"
        }
    }

    private func confirmDelete(_ f: SiteFile) {
        let alert = NSAlert()
        alert.messageText = "Delete \(f.fileName)?"
        alert.informativeText = "It’s removed from your account, so it also disappears from the web app and Landscape Logics for Windows. What it was imported as stays in the design."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        files.removeAll { $0.id == f.id }
        Task { await store.delete(f) }
    }
}
