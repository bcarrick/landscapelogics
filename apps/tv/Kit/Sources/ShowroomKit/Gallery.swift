// The pictures of a property and where each comes from: 3D views of a design, photos from the site visit, saved renders
// and media in the account, the design photo and the aerial.

import CoreGraphics
import Foundation
import GroundworkCore
import ShowroomScene

/// A viewpoint in a design. Options copy the "before" design's cameras, so one reference frames all of them alike.
public enum ViewRef: Hashable, Sendable {
    case hero, overview, saved(String), standard(Int)
    var key: String {
        switch self {
        case .hero: "hero"
        case .overview: "overview"
        case .saved(let id): "saved-\(id)"
        case .standard(let n): "standard-\(n)"
        }
    }

    /// `root` is the design the options were built from; its cameras stand in when a copy has lost one.
    func camera(in p: Project, root: Project) -> StageCamera {
        func saved(_ id: String) -> StageCamera? { (p.savedCameras.first { $0.id == id } ?? root.savedCameras.first { $0.id == id }).flatMap(StageCamera.init) }
        switch self {
        case .hero: return (root.initialCameraID ?? p.initialCameraID).flatMap(saved) ?? .overview(root)
        case .overview: return .overview(root)
        case .saved(let id): return saved(id) ?? .overview(root)
        case .standard(let n):
            let views = StageCamera.standardViews(root)
            return views.indices.contains(n) ? views[n].camera : .overview(root)
        }
    }
}

public enum PictureSource: Hashable, Sendable {
    case view(project: String, ViewRef)
    case fieldPhoto(project: String, id: String)
    case media(project: String, id: String)
    case photoDesign(project: String)
    case aerial(project: String)
    case plan(project: String)
}

public struct GalleryItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case render, sitePhoto, plan
        public var label: String {
            switch self {
            case .render: "Designs"
            case .sitePhoto: "Site photos"
            case .plan: "Plans & aerials"
            }
        }
    }
    public var kind: Kind
    public var title: String
    public var caption: String
    /// The option (project) it shows.
    public var projectID: String
    public var source: PictureSource
    public var tier = ""
    public var id: PictureSource { source }

    public init(kind: Kind, title: String, caption: String, projectID: String, source: PictureSource, tier: String = "") {
        self.kind = kind; self.title = title; self.caption = caption
        self.projectID = projectID; self.source = source; self.tier = tier
    }
}

/// A before and after pair. `isMatched` when both are from the same spot, so the wipe lines up.
public struct Comparison: Identifiable, Hashable, Sendable {
    public var before: GalleryItem
    public var after: GalleryItem
    public var isMatched: Bool
    public var id: String { "\(before.id)|\(after.id)" }
}

public enum Gallery {
    /// Where a photo was taken from, when Field recorded it as a saved view.
    static func cameraID(photo: String, in p: Project) -> String? {
        guard let origin = p.fieldVisit else { return nil }
        return p.savedCameras.first { FieldVisits.photoID(fromCameraID: $0.id, origin: origin) == photo }?.id
    }

    static func label(_ p: Project) -> String {
        let l = (p.crm?.optionLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return l.isEmpty ? p.name : l
    }

    public static func items(root: Project, options: [Project], photoIDs: [String], media: [ProjectMediaItem]) -> [GalleryItem] {
        var out: [GalleryItem] = []
        let designs = options.isEmpty ? [root] : options
        for p in designs {
            let tier = p.crm?.otherFields["optionTier"]?.stringValue ?? "", name = label(p)
            func add(_ title: String, _ ref: ViewRef) {
                out.append(GalleryItem(kind: .render, title: name, caption: title, projectID: p.id, source: .view(project: p.id, ref), tier: tier))
            }
            add("Whole property", .hero)
            let views = p.savedCameras.filter { $0.id != root.initialCameraID }.prefix(6)
            for c in views { add(c.name.isEmpty ? "Saved view" : c.name, .saved(c.id)) }
            if views.count < 3 {
                for (i, v) in StageCamera.standardViews(root).enumerated().dropFirst().prefix(3 - views.count) { add(v.name, .standard(i)) }
            }
        }
        // Renders saved from the other apps and from this TV, newest first.
        for m in media.sorted(by: { $0.created > $1.created }) where m.kind == .image {
            out.append(GalleryItem(kind: .render, title: m.name, caption: "Saved render", projectID: m.projectId, source: .media(project: m.projectId, id: m.id)))
        }
        for (i, id) in photoIDs.enumerated() {
            out.append(GalleryItem(kind: .sitePhoto, title: "Photo \(i + 1)", caption: "Site visit", projectID: root.id, source: .fieldPhoto(project: root.id, id: id)))
        }
        for m in media.sorted(by: { $0.created < $1.created }) where m.kind == .photo {
            out.append(GalleryItem(kind: .sitePhoto, title: m.name, caption: "Project photo", projectID: m.projectId, source: .media(project: m.projectId, id: m.id)))
        }
        if let photo = root.photoDesign {
            out.append(GalleryItem(kind: .sitePhoto, title: photo.name.isEmpty ? "Design photo" : photo.name, caption: "Project photo", projectID: root.id, source: .photoDesign(project: root.id)))
        }
        for p in designs { out.append(GalleryItem(kind: .plan, title: label(p), caption: "Site plan", projectID: p.id, source: .plan(project: p.id))) }
        if root.background?.image.hasPrefix("data:") == true {
            out.append(GalleryItem(kind: .plan, title: "Aerial", caption: root.background?.source ?? "Before", projectID: root.id, source: .aerial(project: root.id)))
        }
        return out
    }

    /// Site photo against design from the spot it was taken, then the yard today against each design from one viewpoint,
    /// then photos with no recorded spot against the first design.
    public static func comparisons(root: Project, options: [Project], photoIDs: [String], items: [GalleryItem]) -> [Comparison] {
        var out: [Comparison] = []
        let designs = options.isEmpty ? [root] : options
        func photo(_ id: String) -> GalleryItem? { items.first { $0.source == .fieldPhoto(project: root.id, id: id) } }
        for id in photoIDs {
            guard let cam = cameraID(photo: id, in: root), let before = photo(id) else { continue }
            for p in designs {
                out.append(Comparison(before: before, after: GalleryItem(kind: .render, title: label(p), caption: "From \(before.title.lowercased())’s spot", projectID: p.id,
                                                                         source: .view(project: p.id, .saved(cam)), tier: p.crm?.otherFields["optionTier"]?.stringValue ?? ""), isMatched: true))
            }
        }
        if !options.isEmpty {
            let today = GalleryItem(kind: .render, title: "Today", caption: "The yard before", projectID: root.id, source: .view(project: root.id, .hero))
            for p in options {
                if let after = items.first(where: { $0.source == .view(project: p.id, .hero) }) { out.append(Comparison(before: today, after: after, isMatched: true)) }
            }
        }
        if let design = items.first(where: { $0.kind == .render }) {
            for p in items where p.kind == .sitePhoto {
                if case .fieldPhoto(_, let id) = p.source, cameraID(photo: id, in: root) != nil { continue }
                out.append(Comparison(before: p, after: design, isMatched: false))
            }
        }
        return out
    }
}

/// 3D pictures are drawn one at a time: two properties building at once would stall the remote.
@MainActor
public final class RenderQueue {
    public static let shared = RenderQueue()
    private var last: Task<Void, Never>?

    public func jpeg(_ p: Project, camera: StageCamera, size: CGSize, quality: CGFloat = 0.9) async throws -> Data? {
        try await draw(quality: quality) { try await PropertyImages.scene(p, size: size, camera: camera) }
    }

    func catalog(_ e: CatalogEntry) async throws -> Data? {
        try await draw(quality: 0.88) {
            try await PropertyImages.catalogObject(plant: e.kind == .plants ? e.ref : nil, item: e.kind == .features ? e.ref : nil, size: CGSize(width: 1280, height: 960))
        }
    }

    private func draw(quality: CGFloat, _ make: @escaping @MainActor () async throws -> CGImage) async throws -> Data? {
        let before = last
        let task = Task { @MainActor () throws -> Picture in
            await before?.value
            try Task.checkCancellation()
            return Picture(try await make())
        }
        last = Task { _ = try? await task.value }
        let picture = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        return await Task.detached { ImageCoding.jpeg(picture.image, quality: quality) }.value
    }
}
