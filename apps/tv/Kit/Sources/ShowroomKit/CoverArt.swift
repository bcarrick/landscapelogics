// The picture on a project's card: a rendered hero view kept on disk by version, with the saved thumbnail until it's drawn.

import CoreGraphics
import Foundation
import GroundworkCore
import ShowroomScene

@MainActor
public enum CoverArt {
    public static func key(_ card: ProjectCard, uid: String?) -> String { "\(uid ?? "-")|cover|\(card.id)|\(Int64(card.version))" }

    public static func has(_ card: ProjectCard, uid: String?, images: ImageStore = .shared) -> Bool { images.has(key(card, uid: uid)) }

    /// The cover if there is one, else the thumbnail the other apps saved.
    public static func picture(_ card: ProjectCard, uid: String?, maxPixels: Int, images: ImageStore = .shared) async -> Picture? {
        let name = key(card, uid: uid), thumb = card.thumb
        if images.has(name) { return try? await images.picture(name, maxPixels: maxPixels) { nil } }
        return await Task.detached { thumb.flatMap { ImageCoding.bytes(dataURL: $0) }.flatMap { ImageCoding.downsample($0, maxPixels: maxPixels) } }.value
    }

    /// Draws the cover. Returns false when the design is empty or couldn't be opened.
    @discardableResult
    public static func make(_ card: ProjectCard, store: StudioStore, images: ImageStore = .shared) async -> Bool {
        let name = key(card, uid: store.accounts.uid)
        if images.has(name) { return true }
        guard let p = try? await store.design(card.id), !p.objects.isEmpty,
              let data = try? await RenderQueue.shared.jpeg(p, camera: ViewRef.hero.camera(in: p, root: p), size: CGSize(width: 1920, height: 1080)) else { return false }
        images.keep(data, for: name)
        return true
    }
}
