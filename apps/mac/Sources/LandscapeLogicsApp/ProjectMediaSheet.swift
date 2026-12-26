// Present → Project Media…: the project's photos, renders and videos, the same list the web app's Media panel and
// Landscape Logics for Windows show. Opening it syncs with the account while signed in.

import AppKit
import LandscapeLogicsCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct ProjectMediaSheet: View {
    let projectID: String
    let projectName: String
    @Environment(\.dismiss) private var dismiss
    @State private var store = ProjectMediaStore.shared
    @State private var account = AccountStore.shared
    @State private var selection: String?

    private var items: [ProjectMediaItem] { store.items(projectID) }
    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Project Media").font(.title2.bold())
                Spacer()
                if store.syncing.contains(projectID) {
                    ProgressView().controlSize(.small)
                    Text("Syncing…").foregroundStyle(.secondary)
                }
            }
            Text(account.isSignedIn
                 ? "Photos, renders and videos for \(projectName). They sync with your account, so they show on the web and in Landscape Logics for Windows too."
                 : "Photos, renders and videos for \(projectName). Sign in to share them with the web app and Landscape Logics for Windows.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if items.isEmpty {
                ContentUnavailableView("No media yet", systemImage: "photo.stack",
                                       description: Text("Photos, panoramas, renders and videos you save from the Present menu appear here."))
                    .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(items) { item in
                            MediaTile(item: item, url: store.fileURL(item), selected: selection == item.id)
                                .onTapGesture(count: 2) { open(item) }
                                .onTapGesture { selection = item.id }
                                .contextMenu { menu(item) }
                        }
                    }
                    .padding(2)
                }
                .frame(minHeight: 280)
            }
            if let error = store.lastError {
                Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Add Files…", action: addFiles)
                if account.isSignedIn {
                    Button("Sync Now") { Task { await store.sync(projectID) } }
                        .disabled(store.syncing.contains(projectID))
                }
                Spacer()
                if let item = items.first(where: { $0.id == selection }) {
                    Button("Open") { open(item) }
                    Button("Save As…") { saveAs(item) }
                    Button("Delete…", role: .destructive) { confirmDelete(item) }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 720, height: 560)
        .task { await store.sync(projectID) }
    }

    @ViewBuilder private func menu(_ item: ProjectMediaItem) -> some View {
        Button("Open") { open(item) }
        Button("Save As…") { saveAs(item) }
        Button("Show in Finder") { if let url = store.fileURL(item) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
        Divider()
        Button("Delete…", role: .destructive) { confirmDelete(item) }
    }

    private func open(_ item: ProjectMediaItem) {
        guard let url = store.fileURL(item) else { return }
        NSWorkspace.shared.open(url)
    }

    private func saveAs(_ item: ProjectMediaItem) {
        guard let source = store.fileURL(item) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name.contains(".") ? item.name : item.name + "." + source.pathExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            try FileManager.default.copyItem(at: source, to: url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func confirmDelete(_ item: ProjectMediaItem) {
        let alert = NSAlert()
        alert.messageText = "Delete \(item.name)?"
        alert.informativeText = account.isSignedIn
            ? "It’s removed from this Mac and from your account, so it also disappears from the web app and Landscape Logics for Windows."
            : "It’s removed from this Mac."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if selection == item.id { selection = nil }
        store.delete(item)
    }

    private func addFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .movie, .audio]
        guard panel.runModal() == .OK else { return }
        store.addFiles(panel.urls, projectId: projectID)
    }
}

private struct MediaTile: View {
    let item: ProjectMediaItem
    let url: URL?
    let selected: Bool
    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12))
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFill()
                } else {
                    Image(systemName: icon).font(.system(size: 30)).foregroundStyle(.secondary)
                }
            }
            .frame(height: 110)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : .clear, lineWidth: 3))
            HStack(spacing: 4) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if !item.uploaded && AccountStore.shared.isSignedIn {
                    Image(systemName: "icloud.and.arrow.up").foregroundStyle(.secondary).help("Not in your account yet")
                }
            }
            .font(.caption)
            Text(Date(timeIntervalSince1970: item.created / 1000), format: .dateTime.month().day().hour().minute())
                .font(.caption2).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .task(id: url) {
            guard (item.kind == .photo || item.kind == .image), let url else { return }
            if let image = await Task.detached(operation: { Self.thumbnail(url) }).value {
                thumbnail = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            }
        }
    }

    private var icon: String {
        switch item.kind {
        case .video: "film"
        case .audio: "waveform"
        case .photo, .image: "photo"
        }
    }

    nonisolated private static func thumbnail(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 400,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return image
    }
}
