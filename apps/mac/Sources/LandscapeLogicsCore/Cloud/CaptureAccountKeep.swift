// Finished Property Captures stay in their local folder (photos, context.md, lidar, metadata.json).
// When the Mac is signed in, the design file is also kept in the account's Projects folder so
// AccountSync can upload it. Projects & CRM lists one card per project id.

import Foundation

public enum CaptureAccountKeep {
    /// Older capture folders used this ending; they still hold a design that should sync.
    public static let legacyFolderSuffix = ".groundwork"

    public struct Head: Equatable, Sendable {
        public var id: String
        public var modified: Double
        public var name: String
    }

    public struct Listing: Equatable, Sendable {
        public var projectID: String
        public var path: String
        public var modified: Double
        public var isOpen: Bool
        public var isAccountCopy: Bool

        public init(projectID: String, path: String, modified: Double, isOpen: Bool, isAccountCopy: Bool) {
            self.projectID = projectID
            self.path = path
            self.modified = modified
            self.isOpen = isOpen
            self.isAccountCopy = isAccountCopy
        }
    }

    public struct KeepResult: Equatable, Sendable {
        public var projectID: String
        public var accountURL: URL
        public var created: Bool
        public var updatedAccount: Bool
        public var updatedCapture: Bool
    }

    /// Whether a folder name is a Property Capture folder (`<address>.landscapelogics` or the older `.groundwork`).
    public static func isCaptureFolderName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(PropertyCapture.folderSuffix) || lower.hasSuffix(legacyFolderSuffix)
    }

    /// Design files written into capture folders under `roots`, plus a design sitting directly in a root.
    public static func captureDesigns(in roots: [URL]) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        var seen = Set<String>()
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if !isDir, CaptureImport.isDesignFileName(item.lastPathComponent) {
                    let path = item.standardizedFileURL.path
                    if seen.insert(path).inserted { out.append(item) }
                    continue
                }
                guard isDir, isCaptureFolderName(item.lastPathComponent) else { continue }
                guard let files = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
                for file in files {
                    let fileIsDir = (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    guard !fileIsDir, CaptureImport.isDesignFileName(file.lastPathComponent) else { continue }
                    let path = file.standardizedFileURL.path
                    if seen.insert(path).inserted { out.append(file) }
                }
            }
        }
        return out
    }

    public static func head(of url: URL) -> Head? {
        struct Raw: Decodable {
            let id: String
            let modified: Double
            let name: String?
        }
        guard let data = try? Data(contentsOf: url), let raw = try? JSONDecoder().decode(Raw.self, from: data), !raw.id.isEmpty else { return nil }
        return Head(id: raw.id, modified: raw.modified, name: raw.name ?? "")
    }

    /// Account project files: id → newest file with that id.
    public static func localAccountProjects(in folder: URL) -> [String: (modified: Double, url: URL)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out: [String: (modified: Double, url: URL)] = [:]
        for url in files where CaptureImport.hasDesignExtension(url.lastPathComponent) {
            guard let head = head(of: url) else { continue }
            if let existing = out[head.id], existing.modified >= head.modified { continue }
            out[head.id] = (head.modified, url)
        }
        return out
    }

    /// One listing per project id. An open editor wins, then the account copy, then the newest file.
    public static func deduplicated(_ items: [Listing]) -> [Listing] {
        var best: [String: Listing] = [:]
        for item in items {
            guard let current = best[item.projectID] else {
                best[item.projectID] = item
                continue
            }
            if preferred(item, over: current) { best[item.projectID] = item }
        }
        return Array(best.values)
    }

    public static func preferred(_ candidate: Listing, over current: Listing) -> Bool {
        if candidate.isOpen != current.isOpen { return candidate.isOpen }
        if candidate.isAccountCopy != current.isAccountCopy { return candidate.isAccountCopy }
        if candidate.modified != current.modified { return candidate.modified > current.modified }
        return candidate.path < current.path
    }

    /// Copies a capture design into the account folder, or brings the two copies to the newer `modified`.
    /// Deleted account ids are left alone so a tombstone is not undone. `skipWriting` leaves open files untouched.
    @discardableResult
    public static func keep(
        captureDesign: URL,
        accountFolder: URL,
        deletedIDs: Set<String> = [],
        skipWriting: Set<String> = []
    ) throws -> KeepResult? {
        guard let capture = head(of: captureDesign) else { return nil }
        if deletedIDs.contains(capture.id) { return nil }
        try FileManager.default.createDirectory(at: accountFolder, withIntermediateDirectories: true)
        let existing = localAccountProjects(in: accountFolder)[capture.id]
        let capturePath = captureDesign.standardizedFileURL.path
        if let existing {
            let accountPath = existing.url.standardizedFileURL.path
            if capture.modified > existing.modified {
                if !skipWriting.contains(accountPath) {
                    try copy(captureDesign, to: existing.url)
                    return KeepResult(projectID: capture.id, accountURL: existing.url, created: false, updatedAccount: true, updatedCapture: false)
                }
                return KeepResult(projectID: capture.id, accountURL: existing.url, created: false, updatedAccount: false, updatedCapture: false)
            }
            if existing.modified > capture.modified, !skipWriting.contains(capturePath) {
                try copy(existing.url, to: captureDesign)
                return KeepResult(projectID: capture.id, accountURL: existing.url, created: false, updatedAccount: false, updatedCapture: true)
            }
            return KeepResult(projectID: capture.id, accountURL: existing.url, created: false, updatedAccount: false, updatedCapture: false)
        }
        let dest = freeURL(in: accountFolder, name: capture.name.isEmpty ? captureDesign.deletingPathExtension().lastPathComponent : capture.name)
        try copy(captureDesign, to: dest)
        return KeepResult(projectID: capture.id, accountURL: dest, created: true, updatedAccount: true, updatedCapture: false)
    }

    /// After a save, keep the account copy and the capture file on the same contents when they share a project id.
    @discardableResult
    public static func syncSaved(
        projectID: String,
        savedURL: URL?,
        accountFolder: URL,
        captureRoots: [URL],
        deletedIDs: Set<String> = [],
        skipWriting: Set<String> = []
    ) throws -> KeepResult? {
        if deletedIDs.contains(projectID) { return nil }
        let captures = captureDesigns(in: captureRoots).filter { head(of: $0)?.id == projectID }
        let account = localAccountProjects(in: accountFolder)[projectID]
        if let savedURL, isInsideCapture(savedURL, roots: captureRoots) {
            return try keep(captureDesign: savedURL, accountFolder: accountFolder, deletedIDs: deletedIDs, skipWriting: skipWriting)
        }
        if let account {
            var last: KeepResult?
            for capture in captures {
                last = try keep(captureDesign: capture, accountFolder: accountFolder, deletedIDs: deletedIDs, skipWriting: skipWriting)
            }
            if last == nil {
                return KeepResult(projectID: projectID, accountURL: account.url, created: false, updatedAccount: false, updatedCapture: false)
            }
            return last
        }
        if let capture = captures.first {
            return try keep(captureDesign: capture, accountFolder: accountFolder, deletedIDs: deletedIDs, skipWriting: skipWriting)
        }
        return nil
    }

    /// Adopts every capture design that is not already deleted from the account.
    @discardableResult
    public static func adoptAll(
        captureRoots: [URL],
        accountFolder: URL,
        deletedIDs: Set<String> = [],
        skipWriting: Set<String> = []
    ) -> [KeepResult] {
        var out: [KeepResult] = []
        for design in captureDesigns(in: captureRoots) {
            if let kept = try? keep(captureDesign: design, accountFolder: accountFolder, deletedIDs: deletedIDs, skipWriting: skipWriting) {
                out.append(kept)
            }
        }
        return out
    }

    public static func isInsideCapture(_ url: URL, roots: [URL]) -> Bool {
        let path = url.standardizedFileURL.path
        for root in roots {
            let rootPath = root.standardizedFileURL.path
            if path == rootPath || path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") {
                let parent = url.deletingLastPathComponent()
                if parent.standardizedFileURL.path == rootPath { return CaptureImport.isDesignFileName(url.lastPathComponent) }
                if isCaptureFolderName(parent.lastPathComponent) { return true }
            }
        }
        return false
    }

    public static func captureDesigns(for projectID: String, in roots: [URL]) -> [URL] {
        captureDesigns(in: roots).filter { head(of: $0)?.id == projectID }
    }

    /// `"<name>.landscapelogics"` in the folder, or `"<name> 2.landscapelogics"` when that name is taken.
    public static func freeURL(in folder: URL, name: String) -> URL {
        let safe = name.map { "/:\\".contains($0) ? "-" : $0 }.reduce(into: "") { $0.append($1) }.trimmingCharacters(in: .whitespaces)
        let base = safe.isEmpty ? "Project" : safe
        var url = folder.appendingPathComponent("\(base).\(CaptureImport.fileExtension)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).\(CaptureImport.fileExtension)")
            n += 1
        }
        return url
    }

    private static func copy(_ from: URL, to: URL) throws {
        let data = try Data(contentsOf: from)
        try data.write(to: to, options: .atomic)
    }
}
