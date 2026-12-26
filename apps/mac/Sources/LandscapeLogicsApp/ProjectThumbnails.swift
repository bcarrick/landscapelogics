// Pictures for the Projects & CRM cards, as the web app's cards show them (ProjectMeta.thumb there). From, in order:
// the account's picture of the project (made by whichever app last saved it), a cached render on disk, or a fresh
// render of the 3D scene (ProjectThumbnail), made one at a time so the window stays responsive.

import AppKit
import LandscapeLogicsCore
import Observation

@MainActor
@Observable
final class ProjectThumbnails {
    static let shared = ProjectThumbnails()

    /// Loaded pictures by card key (the project file's path), with the version they show. Not observed: cards read
    /// it while drawing; `revision` tells them when a new render is ready.
    @ObservationIgnored private var images: [String: (version: String, image: NSImage)] = [:]
    private(set) var revision = 0
    @ObservationIgnored private var queue: [ProjectSummary] = []
    @ObservationIgnored private var queued: Set<String> = []
    @ObservationIgnored private var working = false

    private static var folder: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Landscape Logics for Mac/Thumbnails", isDirectory: true)
    }

    private static func version(_ s: ProjectSummary) -> String { "\(s.projectID)-\(Int64(s.modified))" }

    /// The card's picture if it's ready; otherwise starts getting one and returns the last one shown (or nil).
    func image(for s: ProjectSummary) -> NSImage? {
        _ = revision
        let v = Self.version(s)
        if let hit = images[s.id], hit.version == v { return hit.image }
        if let cloud = AccountSync.shared.cloudThumb(s.projectID).flatMap(Self.decode) {
            images[s.id] = (v, cloud)
            return cloud
        }
        let file = Self.folder.appendingPathComponent(v + ".jpg")
        if let cached = NSImage(contentsOf: file) {
            images[s.id] = (v, cached)
            return cached
        }
        if s.url != nil, !queued.contains(v) {
            queued.insert(v)
            queue.append(s)
            Task { await self.work() }
        }
        return images[s.id]?.image
    }

    private func work() async {
        guard !working else { return }
        working = true
        defer { working = false }
        while !queue.isEmpty {
            let s = queue.removeFirst()
            guard let url = s.url, let data = try? Data(contentsOf: url), let project = try? Project.decode(data),
                  let dataURL = await ProjectThumbnail.dataURL(for: project), let image = Self.decode(dataURL) else { continue }
            let v = Self.version(s)
            if let jpeg = Self.jpegData(dataURL) {
                try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try? jpeg.write(to: Self.folder.appendingPathComponent(v + ".jpg"), options: .atomic)
            }
            images[s.id] = (v, image)
            revision += 1
            // Let the window breathe between renders.
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    static func jpegData(_ dataURL: String) -> Data? {
        guard let comma = dataURL.firstIndex(of: ","), dataURL.hasPrefix("data:image/") else { return nil }
        return Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    }

    static func decode(_ dataURL: String) -> NSImage? { jpegData(dataURL).flatMap(NSImage.init(data:)) }
}
