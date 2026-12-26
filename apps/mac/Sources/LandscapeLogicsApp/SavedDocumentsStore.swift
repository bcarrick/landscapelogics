// PDFs made for a design (the client proposal, the crew & nursery tear sheet, construction plans), kept in the account
// with the design's quote number while signed in, so they can be found again later: on the design's CRM tab, on the
// client in the Client Directory, on the web and in Landscape Logics for Windows. Signed out, the PDF is only the file
// the person saved.

import AppKit
import LandscapeLogicsCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class SavedDocumentsStore {
    static let shared = SavedDocumentsStore()

    /// Bumped whenever a document is added or deleted, so open lists reload.
    private(set) var revision = 0
    private(set) var lastError: String?

    private init() {}

    /// Keeps a PDF that was just made in the account, in the background. Does nothing while signed out.
    func keep(project: Project, kind: SavedDocumentKind, data: Data, fileName: String, total: Double = 0, quoteNumber: String? = nil) {
        guard let uid = AccountStore.shared.uid, ProjectMedia.isSafeID(project.id) else { return }
        let clientId = project.crm?.clientID
        let clientName = project.info.client.isEmpty ? (CRMStore.shared.client(id: clientId)?.name ?? "") : project.info.client
        let record = SavedDocuments.record(id: SavedDocuments.newID(), projectId: project.id, projectName: project.name,
                                           clientId: clientId, client: clientName, kind: kind,
                                           quoteNumber: quoteNumber ?? project.crm?.proposal?.quoteNumber ?? "",
                                           fileName: fileName, bytes: data.count, total: total)
        Task { [weak self] in
            do {
                let session = try await AccountStore.shared.validSession()
                guard AccountStore.shared.uid == uid else { return }
                try await CloudSavedDocuments.save(uid: uid, record: record, data: data, idToken: session.idToken, http: AccountStore.shared.http)
                self?.lastError = nil
                self?.revision &+= 1
            } catch {
                self?.lastError = "The PDF was saved on this Mac, but it couldn’t be kept in your account. \(error.localizedDescription)"
            }
        }
    }

    func list(projectIds: [String], clientId: String?) async throws -> [SavedDocument] {
        guard let uid = AccountStore.shared.uid else { return [] }
        let session = try await AccountStore.shared.validSession()
        return try await CloudSavedDocuments.list(uid: uid, projectIds: projectIds, clientId: clientId, idToken: session.idToken, http: AccountStore.shared.http)
    }

    private func data(_ d: SavedDocument) async throws -> Data {
        guard let uid = AccountStore.shared.uid else { throw CloudError.network("Sign in to open saved documents.") }
        let session = try await AccountStore.shared.validSession()
        return try await CloudSavedDocuments.download(uid: uid, document: d, idToken: session.idToken, http: AccountStore.shared.http)
    }

    /// Downloads the PDF to a temporary file and opens it.
    func open(_ d: SavedDocument) async {
        do {
            let bytes = try await data(d)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Saved Documents/\(d.id)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(Self.safeFileName(d.fileName))
            try bytes.write(to: url, options: .atomic)
            NSWorkspace.shared.open(url)
        } catch {
            lastError = "Couldn’t open \(d.fileName). \(error.localizedDescription)"
        }
    }

    /// Asks where to save a copy, then downloads it there.
    func saveCopy(_ d: SavedDocument) async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = Self.safeFileName(d.fileName)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try await data(d).write(to: url, options: .atomic)
        } catch {
            lastError = "Couldn’t save \(d.fileName). \(error.localizedDescription)"
        }
    }

    func delete(_ d: SavedDocument) async {
        guard let uid = AccountStore.shared.uid else { return }
        do {
            let session = try await AccountStore.shared.validSession()
            try await CloudSavedDocuments.remove(uid: uid, document: d, idToken: session.idToken, http: AccountStore.shared.http)
            lastError = nil
        } catch {
            lastError = "Couldn’t delete \(d.fileName). \(error.localizedDescription)"
        }
        revision &+= 1
    }

    static func safeFileName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.lowercased().hasSuffix(".pdf") ? cleaned : cleaned + ".pdf"
    }
}

/// The saved PDFs for some designs and/or a client, newest first, with Open, Save As… and Delete.
struct SavedDocumentsList: View {
    let projectIds: [String]
    let clientId: String?
    var showsProject = false

    @State private var store = SavedDocumentsStore.shared
    @State private var account = AccountStore.shared
    @State private var documents: [SavedDocument] = []
    @State private var loading = false
    @State private var loadError: String?

    private var key: String { "\(account.uid ?? "")|\(projectIds.joined(separator: ","))|\(clientId ?? "")|\(store.revision)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !account.isSignedIn {
                Text("Sign in to keep every proposal and crew sheet you make, with its quote number.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if loading && documents.isEmpty {
                ProgressView().controlSize(.small)
            } else if documents.isEmpty {
                Text("Proposals, tear sheets and plans you export are kept here, with their quote number.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(documents) { d in row(d) }
            }
            if let message = loadError ?? store.lastError {
                Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: key) { await load() }
    }

    private func row(_ d: SavedDocument) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "doc.richtext").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.title).font(.callout).lineLimit(1)
                Text(detail(d)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Menu {
                Button("Open") { Task { await store.open(d) } }
                Button("Save As…") { Task { await store.saveCopy(d) } }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete(d) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { Task { await store.open(d) } }
    }

    private func detail(_ d: SavedDocument) -> String {
        let date = Date(timeIntervalSince1970: d.createdAt / 1000).formatted(date: .abbreviated, time: .shortened)
        var parts = [date]
        if showsProject, !d.projectName.isEmpty { parts.append(d.projectName) }
        if d.total > 0 { parts.append(d.total.formatted(.currency(code: Locale.current.currency?.identifier ?? "USD"))) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard account.isSignedIn else { documents = []; return }
        loading = true
        defer { loading = false }
        do {
            documents = try await store.list(projectIds: projectIds, clientId: clientId)
            loadError = nil
        } catch {
            loadError = "Couldn’t load saved documents. \(error.localizedDescription)"
        }
    }

    private func confirmDelete(_ d: SavedDocument) {
        let alert = NSAlert()
        alert.messageText = "Delete \(d.title)?"
        alert.informativeText = "It’s removed from your account, so it also disappears from the web app and Landscape Logics for Windows. Copies you saved on this Mac stay."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        documents.removeAll { $0.id == d.id }
        Task { await store.delete(d) }
    }
}
