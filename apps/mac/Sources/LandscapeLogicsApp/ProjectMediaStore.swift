// A project's renders, videos and field photos on this Mac, kept level with the account's copy in Firebase Storage
// (users/{uid}/media/{projectId}/...), the same place the web app and Landscape Logics for Windows keep them. Photos,
// panoramas, path-traced renders and videos saved from the Present menu are added here too, and upload in the
// background while signed in. Signed out, media stays in a folder on this Mac.

import AppKit
import LandscapeLogicsCore
import Observation

@MainActor
@Observable
final class ProjectMediaStore {
    static let shared = ProjectMediaStore()

    /// Projects whose media is syncing right now.
    private(set) var syncing: Set<String> = []
    /// Bumped whenever a project's media list changes, so open sheets reload.
    private(set) var revision = 0
    private(set) var lastError: String?

    @ObservationIgnored private var uploads: [String: Task<Void, Never>] = [:]

    private init() {}

    /// This account's media folder while signed in, otherwise this Mac's own.
    var library: ProjectMediaLibrary {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Logics for Mac", isDirectory: true)
        if let uid = AccountStore.shared.uid, FieldVisits.isSafeSegment(uid) {
            return ProjectMediaLibrary(root: support.appendingPathComponent("Account/\(uid)/Media", isDirectory: true))
        }
        return ProjectMediaLibrary(root: support.appendingPathComponent("Media", isDirectory: true))
    }

    func items(_ projectId: String) -> [ProjectMediaItem] {
        _ = revision
        return library.list(projectId)
    }

    func fileURL(_ item: ProjectMediaItem) -> URL? { library.fileURL(item) }

    // MARK: - Adding

    /// Adds a file that was just saved (a photo, render or video) to the project's media and uploads it.
    @discardableResult
    func add(projectId: String, copying url: URL, kind: ProjectMediaKind, width: Int? = nil, height: Int? = nil) -> ProjectMediaItem? {
        guard ProjectMedia.isSafeID(projectId) else { return nil }
        let name = url.lastPathComponent
        let item = ProjectMediaItem(id: ProjectMedia.newID(), projectId: projectId, kind: kind, name: name,
                                    created: (Date().timeIntervalSince1970 * 1000).rounded(), width: width, height: height,
                                    contentType: ProjectMedia.contentType(forName: name, kind: kind))
        do {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= ProjectMedia.maxBytes else {
                lastError = "\(name) is over 500 MB, so it wasn’t added to the project’s media."
                return nil
            }
            try library.save(item, copying: url)
        } catch {
            lastError = "Couldn’t add \(name) to the project’s media. \(error.localizedDescription)"
            return nil
        }
        revision &+= 1
        upload(item)
        return item
    }

    /// Adds files the person picked (photos, videos, sound).
    func addFiles(_ urls: [URL], projectId: String) {
        for url in urls {
            let ext = url.pathExtension.lowercased()
            let kind: ProjectMediaKind = ["mp4", "m4v", "mov", "webm"].contains(ext) ? .video
                : ["m4a", "mp3", "wav", "aiff", "aif"].contains(ext) ? .audio : .photo
            var w: Int?, h: Int?
            if kind == .photo, let rep = NSImageRep(contentsOf: url) {
                w = rep.pixelsWide > 0 ? rep.pixelsWide : nil
                h = rep.pixelsHigh > 0 ? rep.pixelsHigh : nil
            }
            add(projectId: projectId, copying: url, kind: kind, width: w, height: h)
        }
    }

    private func upload(_ item: ProjectMediaItem) {
        guard let uid = AccountStore.shared.uid else { return }
        let library = self.library
        let key = "\(item.projectId)/\(item.id)"
        uploads[key] = Task { [weak self] in
            defer { self?.uploads[key] = nil }
            do {
                let session = try await AccountStore.shared.validSession()
                guard AccountStore.shared.uid == uid, let data = library.data(item) else { return }
                try await CloudMedia.upload(uid: uid, item: item, data: data, idToken: session.idToken, http: AccountStore.shared.http)
                guard AccountStore.shared.uid == uid else { return }
                library.setUploaded(projectId: item.projectId, id: item.id)
                self?.revision &+= 1
            } catch {
                // Stays marked not uploaded; the next sync tries again.
            }
        }
    }

    // MARK: - Sync and delete

    /// Downloads what another device added, uploads what never made it up, and drops what was deleted elsewhere.
    func sync(_ projectId: String) async {
        guard let uid = AccountStore.shared.uid, ProjectMedia.isSafeID(projectId), !syncing.contains(projectId) else { return }
        syncing.insert(projectId)
        defer { syncing.remove(projectId) }
        let library = self.library
        do {
            let session = try await AccountStore.shared.validSession()
            guard AccountStore.shared.uid == uid else { return }
            _ = try await library.sync(projectId: projectId, uid: uid, idToken: session.idToken, http: AccountStore.shared.http) {
                await MainActor.run { AccountStore.shared.uid == uid }
            }
            lastError = nil
        } catch {
            lastError = "Couldn’t sync this project’s media. \(error.localizedDescription)"
        }
        revision &+= 1
    }

    /// Deletes one item here and from the account.
    func delete(_ item: ProjectMediaItem) {
        library.remove(projectId: item.projectId, id: item.id)
        uploads["\(item.projectId)/\(item.id)"]?.cancel()
        revision &+= 1
        guard let uid = AccountStore.shared.uid else { return }
        Task {
            do {
                let session = try await AccountStore.shared.validSession()
                try await CloudMedia.remove(uid: uid, projectId: item.projectId, id: item.id, idToken: session.idToken, http: AccountStore.shared.http)
            } catch {
                await MainActor.run { self.lastError = "Couldn’t delete \(item.name) from your account. \(error.localizedDescription)" }
            }
        }
    }

    /// An account project was deleted: its media goes too, here and in the account (as on the web).
    func projectDeleted(_ projectId: String, uid: String) {
        guard ProjectMedia.isSafeID(projectId) else { return }
        library.removeProject(projectId)
        revision &+= 1
        Task {
            guard let session = try? await AccountStore.shared.validSession(), session.uid == uid else { return }
            try? await CloudMedia.removeProject(uid: uid, projectId: projectId, idToken: session.idToken, http: AccountStore.shared.http)
        }
    }
}
