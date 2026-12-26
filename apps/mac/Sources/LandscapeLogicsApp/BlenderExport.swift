// "Export for Blender…" (Present menu): the web app's Blender package (BlenderPackage in LandscapeLogicsCore), with the
// design as GLB from the same export scene as AR and GLB exports, its objects renamed and tagged so the web app's
// build_blend.py sorts them into House / Hardscape / Structures / Plants / Furniture / Lighting / Terrain.

import AppKit
import LandscapeLogicsCore
import UniformTypeIdentifiers

@MainActor
enum BlenderExport {
    /// The finished ZIP and a short summary.
    static func package(_ project: Project) async throws -> (name: String, zip: Data, summary: String) {
        var options = ARExportOptions()
        options.includeSurroundings = false              // as the web app: the design, terrain and nothing beyond
        let root = ARExport.entity(project, options: options)
        let scene = await USDExtractor().scene(from: root, name: project.name.isEmpty ? "Design" : project.name)
        scene.root.name = "landscapelogics_root"

        // Name and tag each object's node; plan-only objects go.
        let byID = Dictionary(project.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var used: [String: Int] = [:], counts: [String: Int] = [:]
        func unique(_ n: String) -> String {
            let k = (used[n] ?? 0) + 1
            used[n] = k
            return k == 1 ? n : "\(n) \(k)"
        }
        func tag(_ node: USDZ.Node) {
            node.children = node.children.compactMap { child in
                if let o = byID[child.name] {
                    guard let category = BlenderPackage.collection(for: o) else { return nil }
                    child.name = unique(BlenderPackage.label(for: o))
                    child.extras = BlenderPackage.extras(for: o, category: category)
                    counts[category, default: 0] += 1
                    return child
                }
                // The instanced lawn grass stays out, as in the web app (Blender users usually add their own).
                if child.name == "lawn-grass-tufts" { return nil }
                if child.name == "Landscape Logics terrain" {
                    child.name = unique("Terrain")
                    child.extras = ["gw_category": "Terrain"]
                    counts["Terrain", default: 0] += 1
                    return child
                }
                tag(child)
                return child
            }
        }
        tag(scene.root)
        let glb = GLB.package(scene)

        let s = project.site
        let ground = SiteModel(project).terrain.heightAt(s.x + s.width / 2, s.y + s.depth / 2)
        let light = LightingState(project)
        let (elevation, azimuth) = LightingState.sunPosition(project)
        let sun = BlenderPackage.Sun(direction: SIMD3<Double>(light.sunDirection), elevationDeg: elevation, azimuthDeg: azimuth, night: light.night)
        let (name, entries) = try BlenderPackage.files(project, glb: glb, ground: ground, sun: sun, collections: counts)
        let total = counts.values.reduce(0, +)
        return (name, ZipWriter.archive(entries), "\(total) objects, \(ByteCountFormatter.string(fromByteCount: Int64(glb.count), countStyle: .file)) GLB")
    }

    /// Asks where to save, then writes the package.
    static func run(_ project: Project) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(BlenderPackage.safeName(project.name))-blender.zip"
        panel.message = "A ZIP for Blender: unzip it and double-click Build-Blend-File to make an organized .blend file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let pkg = try await package(project)
                try pkg.zip.write(to: url, options: .atomic)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn’t export for Blender"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }
}
