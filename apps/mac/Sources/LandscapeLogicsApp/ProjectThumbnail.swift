// The small picture on the web app's Home and pipeline cards: a 320×200 JPEG data URL in the project's summary
// (ProjectMeta.thumb), as the web app makes when it saves (src/ui/Editor.tsx there). The web app captures its 3D view;
// here it's the standard three-quarter view over the site.

import AppKit
import LandscapeLogicsCore

@MainActor
enum ProjectThumbnail {
    static let size = CGSize(width: 320, height: 200)

    static func dataURL(for project: Project) async -> String? {
        guard let scene = try? await OffscreenScene(project, size: size) else { return nil }
        scene.setCamera(.overview(project))
        guard let image = try? await scene.render(settle: 3),
              let jpeg = Renderers.jpeg(NSImage(cgImage: image, size: size), quality: 0.75) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }
}
