// Offscreen rendering of the plan and the 3D scene to images. Used by Claude's render tools and
// by debug snapshots.

import AppKit
import LandscapeLogicsCore
import Metal
import PDFKit
import RealityKit

enum RenderError: Error { case noDevice, noTexture, renderFailed }

@MainActor
enum Renderers {
    /// Renders the 2D plan at 1x. Fits `fit` (or the site); with `ruler`, labels plan coordinates
    /// in project units along the bottom and left edges; with `dimensions`, labels edge lengths.
    static func plan(_ project: Project, size: CGSize, selection: String? = nil, fit: Rect2? = nil, ruler: Bool = false, dimensions: Bool = false) -> NSImage? {
        let canvas = PlanCanvas(frame: CGRect(origin: .zero, size: size))
        canvas.showDims = dimensions
        canvas.update(project: project, selection: selection, tool: .select, fitRequest: 0)
        if let fit { canvas.fit(to: fit) }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        if ruler {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            drawRuler(project, canvas: canvas, size: size)
            NSGraphicsContext.restoreGraphicsState()
        }
        let img = NSImage(size: size)
        img.addRepresentation(rep)
        return img
    }

    private static func drawRuler(_ p: Project, canvas: PlanCanvas, size: CGSize) {
        let unit = p.units == .metric ? 1.0 : FT
        let u = p.units == .metric ? "m" : "ft"
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.black]
        func label(_ text: String, at pt: CGPoint, centered: Bool) {
            let s = NSAttributedString(string: text, attributes: attrs)
            let w = s.size().width + 6
            let r = CGRect(x: centered ? pt.x - w / 2 : pt.x, y: pt.y, width: w, height: 16)
            NSColor.white.withAlphaComponent(0.9).setFill()
            r.fill()
            s.draw(at: CGPoint(x: r.minX + 3, y: r.minY + 1))
        }
        func num(_ m: Double) -> String {
            let v = ((m / unit) * 100).rounded() / 100
            return v == v.rounded() ? String(Int(v)) : String(v)
        }
        let lo = canvas.viewPoint(Vec2(0, 0))
        let minPlanX = -Double(lo.x) / Double(canvas.viewPoint(Vec2(1, 0)).x - lo.x)
        let pxPerM = Double(canvas.viewPoint(Vec2(1, 0)).x - lo.x)
        let step = rulerStep(pxPerMeter: pxPerM, unit: unit)
        let maxPlanX = minPlanX + Double(size.width) / pxPerM
        let minPlanY = -Double(lo.y) / pxPerM
        let maxPlanY = minPlanY + Double(size.height) / pxPerM
        var x = (minPlanX / step).rounded(.up) * step
        while x <= maxPlanX { label(num(x), at: CGPoint(x: canvas.viewPoint(Vec2(x, 0)).x, y: 4), centered: true); x += step }
        var y = (minPlanY / step).rounded(.up) * step
        while y <= maxPlanY { label(num(y), at: CGPoint(x: 2, y: canvas.viewPoint(Vec2(0, y)).y - 8), centered: false); y += step }
        let note = NSAttributedString(string: "North is up. Edge labels = x (bottom) and y (left) in \(u). Origin = site center.",
                                      attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.black])
        let r = CGRect(x: 8, y: size.height - 30, width: note.size().width + 12, height: 22)
        NSColor.white.withAlphaComponent(0.85).setFill()
        r.fill()
        note.draw(at: CGPoint(x: r.minX + 6, y: r.minY + 3))
    }

    /// Spacing between ruler labels (meters): the smallest round number of project units that
    /// keeps labels at least 70 px apart, so large sites stay readable.
    static func rulerStep(pxPerMeter: Double, unit: Double, minPixels: Double = 70) -> Double {
        let steps: [Double] = [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 5000]
        for s in steps where s * unit * pxPerMeter >= minPixels { return s * unit }
        return steps.last! * unit
    }

    /// Camera presets for 3D renders.
    struct Camera {
        var eye: SIMD3<Float>
        var target: SIMD3<Float>
        var fov: Float = 50

        /// A three-quarter view over the whole site from the south-west.
        static func overview(_ p: Project) -> Camera {
            let s = p.site
            let c = SIMD3<Float>(Float(s.x + s.width / 2), 0, Float(-(s.y + s.depth / 2)))
            let d = Float(max(s.width, s.depth))
            return Camera(eye: c + SIMD3(-0.55 * d, 0.62 * d, 0.85 * d), target: c + SIMD3(0, -1, 0))
        }
    }

    /// Renders the 3D scene with RealityKit's offscreen renderer.
    static func scene(_ project: Project, size: CGSize, camera: Camera? = nil) async throws -> NSImage {
        let scene = try await OffscreenScene(project, size: size)
        scene.setCamera(camera ?? .overview(project))
        return NSImage(cgImage: try await scene.render(settle: 3), size: size)
    }

    static func cgImage(from texture: MTLTexture) throws -> CGImage {
        guard let cg = try image(from: texture).cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw RenderError.renderFailed }
        return cg
    }

    private static func image(from texture: MTLTexture) throws -> NSImage {
        let w = texture.width, h = texture.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let cg = ctx.makeImage() else { throw RenderError.renderFailed }
        return NSImage(cgImage: cg, size: CGSize(width: w, height: h))
    }

    static func png(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func jpeg(_ image: NSImage, quality: Double = 0.85) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}

/// Debug: with LANDSCAPELOGICS_DEBUG_SNAPSHOT_DIR set, each opened document writes plan.png and
/// scene.png there a few seconds after opening.
@MainActor
enum DebugSnapshots {
    static var directory: URL? {
        ProcessInfo.processInfo.environment["LANDSCAPELOGICS_DEBUG_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
    }

    static func write(_ project: Project) async {
        guard let dir = directory else { return }
        let env = ProcessInfo.processInfo.environment
        if env["LANDSCAPELOGICS_DEBUG_PHOTO_EFFECTS"] == "1", let scene = try? await OffscreenScene(project, size: CGSize(width: 960, height: 540)) {
            scene.setCamera(.overview(project))
            if let img = try? await scene.render(settle: 4) {
                for e in PhotoEffect.allCases {
                    try? Renderers.png(NSImage(cgImage: e.apply(img), size: CGSize(width: 960, height: 540)))?.write(to: dir.appendingPathComponent("photo-\(e.rawValue).png"))
                }
            }
        }
        if env["LANDSCAPELOGICS_DEBUG_PERF"] == "1" { await Perf.run(dir: dir) }
        if env["LANDSCAPELOGICS_DEBUG_BLENDER"] == "1", let pkg = try? await BlenderExport.package(project) {
            try? pkg.zip.write(to: dir.appendingPathComponent("\(pkg.name)-blender.zip"))
        }
        if env["LANDSCAPELOGICS_DEBUG_PATHEDIT"] == "1" { await PathEditDemo.run(dir: dir) }
        if env["LANDSCAPELOGICS_DEBUG_PROPOSAL"] == "1" {
            let brand = CompanyBrandProfile(
                companyName: "Evergreen Outdoor Living",
                tagline: "Landscape Architecture & Design-Build",
                phone: "(317) 555-0194",
                email: "hello@evergreenoutdoor.example",
                website: "evergreenoutdoor.example",
                address: "240 Main St, Carmel, IN 46032",
                licenseNumber: "IN-LA-40291"
            )
            var prop = ProposalSettings(quoteNumber: "LL-2026-042", depositPercent: 30)
            prop.addOns = [
                ProposalAddOn(label: "Architectural Low-Voltage Lighting", description: "14 solid-brass path & uplights with smart transformer", price: 4250, included: true),
                ProposalAddOn(label: "Smart 8-Zone Drip & Turf Irrigation", description: "Weather-sensing Wi-Fi controller with rain shutoff", price: 3600, included: false),
                ProposalAddOn(label: "Outdoor Audio Package", description: "4 landscape satellite speakers + buried subwoofer", price: 2850, included: false),
            ]
            var sampleProject = project
            if sampleProject.info.client.isEmpty { sampleProject.info.client = "Sarah & Mark Smith" }
            if sampleProject.info.clientPhone.isEmpty { sampleProject.info.clientPhone = "(317) 555-0142" }
            if sampleProject.info.clientEmail.isEmpty { sampleProject.info.clientEmail = "smith.family@example.com" }
            if sampleProject.info.address.isEmpty { sampleProject.info.address = "478 Aria Lane, Westfield, IN 46074" }
            if sampleProject.info.designer.isEmpty { sampleProject.info.designer = "Brett H." }
            var crm = sampleProject.crm ?? ProjectCRM(stage: .proposalSent)
            crm.optionLabel = "Option B — Better"
            crm.proposal = prop
            sampleProject.crm = crm

            let renderer = ProposalPDFRenderer(project: sampleProject, brand: brand, settings: prop)
            await renderer.prepareRenders(previewQuality: true)
            let data = renderer.renderPDF()
            try? data.write(to: dir.appendingPathComponent("proposal.pdf"))
            if let doc = PDFDocument(data: data) {
                for i in 0..<doc.pageCount {
                    if let page = doc.page(at: i) {
                        let thumb = page.thumbnail(of: NSSize(width: 1224, height: 1584), for: .mediaBox)
                        try? Renderers.png(thumb)?.write(to: dir.appendingPathComponent("proposal-page-\(i + 1).png"))
                    }
                }
            }
            // Also export Crew & Nursery Tear-Sheet PDF pages for visual verification
            let tearData = TearSheetPDFRenderer(project: sampleProject, brand: brand).renderPDF()
            try? tearData.write(to: dir.appendingPathComponent("tearsheet.pdf"))
            if let tdoc = PDFDocument(data: tearData) {
                for i in 0..<tdoc.pageCount {
                    if let page = tdoc.page(at: i) {
                        let thumb = page.thumbnail(of: NSSize(width: 1224, height: 1584), for: .mediaBox)
                        try? Renderers.png(thumb)?.write(to: dir.appendingPathComponent("tearsheet-page-\(i + 1).png"))
                    }
                }
            }
        }
        if env["LANDSCAPELOGICS_DEBUG_PAGES"] == "1" {
            var p = project
            var pages = p.pageList
            if !p.sectionLines.isEmpty, !pages.contains(where: { $0.blocks.contains { $0.kind == "section" } }) { pages.append(Project.sectionPage()) }
            pages.append(Project.plantingPlanPage())
            p.pageList = pages
            let r = PageRenderer(p)
            await r.prepare(pages)
            try? r.pdf(pages).write(to: dir.appendingPathComponent("pages.pdf"))
            for (i, pg) in pages.enumerated() {
                if let img = r.image(pg, dpi: 110) { try? Renderers.png(NSImage(cgImage: img, size: .zero))?.write(to: dir.appendingPathComponent("page-\(i + 1).png")) }
            }
        }
        if env["LANDSCAPELOGICS_DEBUG_USDZ"] == "1" {
            let start = Date()
            for (name, o) in [("design.usdz", ARExportOptions()), ("tabletop.usdz", ARExportOptions(scale: .tabletop, includeSurroundings: true))] {
                do {
                    let bytes = try await ARExport.write(project, to: dir.appendingPathComponent(name), options: o)
                    try? "\(name): \(bytes) bytes in \(Date().timeIntervalSince(start)) s\n".appendLine(to: dir.appendingPathComponent("usdz.txt"))
                } catch {
                    try? "\(name) failed: \(error)\n".appendLine(to: dir.appendingPathComponent("usdz.txt"))
                }
            }
            if let bytes = try? await ARExport.write(project, to: dir.appendingPathComponent("design-obj"), format: .obj) {
                try? "design-obj: \(bytes) bytes\n".appendLine(to: dir.appendingPathComponent("usdz.txt"))
            }
            if let bytes = try? await ARExport.write(project, to: dir.appendingPathComponent("design.glb"), format: .glb) {
                try? "design.glb: \(bytes) bytes\n".appendLine(to: dir.appendingPathComponent("usdz.txt"))
            }
            // Load the full-size file back and render it from the overview camera.
            do {
                let loaded = try await Entity(contentsOf: dir.appendingPathComponent("design.usdz"))
                let s = project.site
                let cx = s.x + s.width / 2, cy = s.y + s.depth / 2
                let holder = Entity()
                holder.addChild(loaded)
                holder.position = SIMD3(Float(cx), Float(SiteModel(project).terrain.heightAt(cx, cy)), Float(-cy))
                let scene = try await OffscreenScene(project, size: CGSize(width: 1280, height: 800), replacing: holder)
                scene.setCamera(.overview(project))
                try Renderers.png(NSImage(cgImage: try await scene.render(settle: 4), size: .zero))?.write(to: dir.appendingPathComponent("usdz-render.png"))
            } catch {
                try? "reload failed: \(error)\n".appendLine(to: dir.appendingPathComponent("usdz.txt"))
            }
        }
        if env["LANDSCAPELOGICS_DEBUG_VIDEO"] == "1" {
            let start = Date()
            do {
                try await VideoExport.render(project, to: dir.appendingPathComponent("tour.mp4"), progress: { _ in }, cancelled: { false })
                try? "rendered in \(Date().timeIntervalSince(start)) s".write(to: dir.appendingPathComponent("video.txt"), atomically: true, encoding: .utf8)
            } catch {
                try? "video failed: \(error)".write(to: dir.appendingPathComponent("video.txt"), atomically: true, encoding: .utf8)
            }
        }
        try? await Task.sleep(for: .seconds(2))
        if let img = Renderers.plan(project, size: CGSize(width: 1200, height: 900)), let data = Renderers.png(img) {
            try? data.write(to: dir.appendingPathComponent("plan.png"))
        }
        if env["LANDSCAPELOGICS_DEBUG_AGENT_PLAN"] == "1" {
            // The assistants' render_plan with each of its options.
            let cases: [(String, [String: JSONValue])] = [
                ("agent-plan.jpg", [:]),
                ("agent-plan-bw.jpg", ["style": .string("bw")]),
                ("agent-plan-color.jpg", ["style": .string("color")]),
                ("agent-plan-no-dimensions.jpg", ["dimensions": .bool(false)]),
            ]
            for (name, args) in cases {
                if let image = (try? AgentHost.renderPlan(project, args))?.image { try? image.write(to: dir.appendingPathComponent(name)) }
            }
        }
        if env["LANDSCAPELOGICS_DEBUG_CONSTRUCTION"] == "1" { try? await Task.sleep(for: .seconds(6)) }
        for (i, w) in NSApp.windows.filter({ $0.isVisible && $0.contentView != nil }).enumerated() {
            guard let view = w.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(i == 0 ? "window.png" : "window-\(i).png"))
        }
        try? await Task.sleep(for: .seconds(2))
        if let live = EditorRegistry.shared.views.allObjects.first, let img = await live.snapshotImage(), let data = Renderers.png(img) {
            try? data.write(to: dir.appendingPathComponent("live.png"))
        }
        if let amounts = env["LANDSCAPELOGICS_DEBUG_FOG"], let editor = EditorRegistry.shared.current, let live = EditorRegistry.shared.views.allObjects.first {
            // Captures the live view at each fog amount, for example "0,0.25,1".
            for a in amounts.split(separator: ",").compactMap({ Double($0) }) {
                editor.apply("Fog") { $0.env.fog = a }
                try? await Task.sleep(for: .seconds(1.5))
                if let img = await live.snapshotImage() { try? Renderers.png(img)?.write(to: dir.appendingPathComponent("fog-\(a).png")) }
            }
        }
        if env["LANDSCAPELOGICS_DEBUG_WALK"] == "1", let live = EditorRegistry.shared.views.allObjects.first, let cam = live.camera {
            // Walk north from the overview's center for 4 s, then rise up in fly mode.
            cam.setMode(.walk)
            live.simulate(keys: [LandscapeLogicsARView.debugForwardKey], frames: 240)
            try? await Task.sleep(for: .seconds(1))
            if let img = await live.snapshotImage() { try? Renderers.png(img)?.write(to: dir.appendingPathComponent("walk.png")) }
            try? "walk eye \(cam.eye) ground \(cam.ground?(cam.eye) ?? -1)\n".appendLine(to: dir.appendingPathComponent("walk.txt"))
            cam.setMode(.fly)
            live.simulate(keys: [LandscapeLogicsARView.debugUpKey], frames: 90)
            cam.look(dx: 0, dy: 120)
            try? await Task.sleep(for: .seconds(1))
            if let img = await live.snapshotImage() { try? Renderers.png(img)?.write(to: dir.appendingPathComponent("fly.png")) }
            try? "fly eye \(cam.eye)\n".appendLine(to: dir.appendingPathComponent("walk.txt"))
            cam.setMode(.orbit)
            try? "orbit eye \(cam.eye) target \(cam.target)\n".appendLine(to: dir.appendingPathComponent("walk.txt"))
        }
        do {
            let img = try await Renderers.scene(project, size: CGSize(width: 1280, height: 800))
            try Renderers.png(img)?.write(to: dir.appendingPathComponent("scene.png"))
        } catch {
            try? "scene render failed: \(error)".write(to: dir.appendingPathComponent("scene-error.txt"), atomically: true, encoding: .utf8)
        }
    }
}

private extension String {
    func appendLine(to url: URL) throws {
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            h.seekToEndOfFile()
            h.write(Data(utf8))
        } else {
            try write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// Debug: times the expensive steps on the stress-test project and writes perf.txt.
@MainActor
enum Perf {
    static func run(dir: URL) async {
        var lines: [String] = []
        func time<T>(_ label: String, repeat n: Int = 1, _ body: () throws -> T) rethrows -> T {
            var result: T?
            let start = Date()
            for _ in 0..<n { result = try body() }
            let ms = Date().timeIntervalSince(start) * 1000 / Double(n)
            lines.append(String(format: "%-34@ %9.1f ms", label as NSString, ms))
            return result!
        }
        let p = time("generate stress project") { StressProject.make() }
        lines.append("objects: \(p.objects.count)")
        let data = try! time("encode JSON") { try p.encoded() }
        lines.append("file size: \(data.count / 1024) KB")
        try? data.write(to: dir.appendingPathComponent("stress.landscapelogics.json"))
        _ = try! time("decode JSON") { try Project.decode(data) }
        let site = time("SiteModel") { SiteModel(p) }
        _ = time("Smart Data compute") { SmartData.compute(p, site: site) }
        _ = time("Smart Data estimate") { SmartData.estimate(p, site: site) }
        _ = time("WalkObstacles") { WalkObstacles(p) }
        _ = time("plan render 1200x900", repeat: 3) { Renderers.plan(p, size: CGSize(width: 1200, height: 900)) }
        var moved = p
        if let i = moved.objects.lastIndex(where: { $0.type == "plant" }), case .plant(var pl) = moved.objects[i] { pl.x += 1; moved.objects[i] = .plant(pl) }
        let live = SceneBuilder()
        _ = time("live update (first pass)") { live.update(p) }
        var passes = 1
        _ = time("live update (remaining passes)") { while live.hasPendingWork { _ = live.update(p); passes += 1 } }
        lines.append("passes to finish: \(passes)")
        _ = time("live update: move a plant") { live.update(moved) }
        var patio = moved
        if let i = patio.objects.firstIndex(where: { $0.type == "hardscape" }) { patio.objects[i] = patio.objects[i].translated(dx: 0.5, dy: 0) }
        SceneBuilder.debugTimes = [:]
        _ = time("SiteModel (stress)") { SiteModel(patio) }
        _ = time("live update: move a patio") { live.update(patio) }
        for (k, v) in SceneBuilder.debugTimes.sorted(by: { $0.value > $1.value }) { lines.append("    \(k): \(Int(v * 1000)) ms") }
        var season = patio
        season.env.season = "fall"
        _ = time("live update: change season (1st pass)") { live.update(season) }
        _ = time("live update: season (remaining)") { while live.hasPendingWork { _ = live.update(season) } }
        _ = time("live update: no change") { live.update(season) }
        // Edits that change surface heights under existing plants: raise a deck and move a
        // patio under a plant. Then compare the live scene with a fresh full build.
        var check = season
        if let i = check.objects.firstIndex(where: { $0.type == "deck" }), case .deck(var d) = check.objects[i] { d.height += 0.5; check.objects[i] = .deck(d) }
        if let pi = check.objects.firstIndex(where: { $0.type == "plant" }), case .plant(let pl) = check.objects[pi],
           let hi = check.objects.firstIndex(where: { $0.type == "hardscape" }), case .hardscape(var h) = check.objects[hi] {
            h.points = Factory.rect(cx: pl.x, cy: pl.y, width: 3, depth: 3)
            h.height = 0.4
            check.objects[hi] = .hardscape(h)
        }
        var liveRoot = live.update(check)
        while live.hasPendingWork { liveRoot = live.update(check) }
        let fresh = SceneBuilder().build(check)
        var missing = 0, wrongHeight = 0, compared = 0
        for o in check.objects where (o.type == "plant" || o.type == "item") && !o.isHidden {
            guard let f = fresh.findEntity(named: o.id) else { continue }
            guard let l = liveRoot.findEntity(named: o.id) else { missing += 1; continue }
            compared += 1
            if abs(l.position(relativeTo: nil).y - f.position(relativeTo: nil).y) > 0.001 { wrongHeight += 1 }
        }
        func count(_ e: Entity) -> Int { e.children.reduce(e.components.has(ModelComponent.self) ? 1 : 0) { $0 + count($1) } }
        lines.append("consistency: compared \(compared), missing \(missing), wrong height \(wrongHeight), models live \(count(liveRoot)) fresh \(count(fresh))")
        let builder = SceneBuilder()
        _ = time("scene build (full, after live)") { builder.build(p) }
        _ = time("scene build (warm)") { builder.build(p) }
        _ = time("scene build after 1 edit") { builder.build(moved) }
        try? (lines.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("perf.txt"), atomically: true, encoding: .utf8)
    }
}

/// Debug: drives the plan's real mouse handlers with synthesized events to curve an edge, add
/// and drag points, and draw a free polygon; writes pathedit.png and pathedit.txt.
@MainActor
enum PathEditDemo {
    static func find(_ v: NSView) -> PlanCanvas? {
        if let c = v as? PlanCanvas { return c }
        for s in v.subviews { if let c = find(s) { return c } }
        return nil
    }

    static func run(dir: URL) async {
        try? await Task.sleep(for: .seconds(2))
        guard let editor = EditorRegistry.shared.current, let window = editor.window, let root = window.contentView,
              let canvas = find(root), let model = canvas.model else { return }
        var log: [String] = []
        func event(_ type: NSEvent.EventType, _ p: Vec2, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
            let wp = canvas.convert(canvas.toView(p), to: nil)
            return NSEvent.mouseEvent(with: type, location: wp, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        func click(_ p: Vec2, clicks: Int = 1) {
            canvas.mouseDown(with: event(.leftMouseDown, p, clicks: clicks))
            canvas.mouseUp(with: event(.leftMouseUp, p, clicks: clicks))
        }
        func dragFrom(_ a: Vec2, to b: Vec2) {
            canvas.mouseDown(with: event(.leftMouseDown, a))
            canvas.mouseDragged(with: event(.leftMouseDragged, Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)))
            canvas.mouseDragged(with: event(.leftMouseDragged, b))
            canvas.mouseUp(with: event(.leftMouseUp, b))
        }
        func settle() async { try? await Task.sleep(for: .milliseconds(300)) }
        guard let patio = editor.project().objects.first(where: { if case .hardscape(let h) = $0 { return h.kind == .patio }; return false }) else { return }
        let id = patio.id
        model.tool = .select
        model.selection = id
        await settle()
        canvas.fit(to: patio.bounds!)
        await settle()
        func current() -> DesignObject { editor.project().object(id: id)! }
        log.append("start points: \(current().points!.count)")
        // 1. Curve edge 0 by dragging its middle handle outward 1 m.
        let m = PathEdit.edgeMidpoint(current(), edge: 0)!
        let c = Polygon.centroid(PathMath.tessellate(current().points!, closed: true))
        let out = Vec2(m.x + (m.x - c.x) / hypot(m.x - c.x, m.y - c.y), m.y + (m.y - c.y) / hypot(m.x - c.x, m.y - c.y))
        dragFrom(m, to: out)
        await settle()
        log.append("after curve: bulge \(current().points![0].b ?? 0)")
        // 2. Double-click edge 1 a third of the way along to add a point.
        let p = current().points!
        let e1a = p[1].vec, e1b = p[2 % p.count].vec
        let q = Vec2(e1a.x + (e1b.x - e1a.x) / 3, e1a.y + (e1b.y - e1a.y) / 3)
        click(q)
        click(q, clicks: 2)
        await settle()
        log.append("after insert: points \(current().points!.count)")
        // 3. Drag the new point 0.8 m outward.
        let np = current().points![2].vec
        dragFrom(np, to: Vec2(np.x + (np.x - c.x) * 0.15, np.y + (np.y - c.y) * 0.15))
        await settle()
        log.append("after drag: point 2 moved \(hypot(current().points![2].x - np.x, current().points![2].y - np.y)) m")
        // 4. Option-click the last point to delete it.
        let last = current().points!.count - 1
        let lp = current().points![last].vec
        canvas.mouseDown(with: event(.leftMouseDown, lp, flags: .option))
        canvas.mouseUp(with: event(.leftMouseUp, lp, flags: .option))
        await settle()
        log.append("after delete: points \(current().points!.count)")
        // 5. Draw a free polygon bed east of the patio: click points, then click the first again.
        let b = patio.bounds!
        let x0 = b.maxX + 1.5, y0 = b.minY
        model.tool = .rectangle(.bed)
        await settle()
        let poly = [Vec2(x0, y0), Vec2(x0 + 3, y0 + 0.5), Vec2(x0 + 3.5, y0 + 3), Vec2(x0 + 1, y0 + 4)]
        for v in poly { click(v) }
        click(poly[0])
        await settle()
        let beds = editor.project().objects.filter { if case .hardscape(let h) = $0 { return h.kind == .bed }; return false }
        if let bed = beds.last, let pts = bed.points { log.append("new bed: \(pts.count) points, area \(String(format: "%.2f", Polygon.area(pts.map(\.vec)))) m2") }
        log.append("tool after polygon: \(model.tool == .select ? "select" : "still drawing")")
        canvas.fit(to: Rect2(minX: b.minX - 2, minY: b.minY - 2, maxX: x0 + 5, maxY: max(b.maxY, y0 + 5) + 1))
        model.selection = id
        await settle()
        if let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) {
            canvas.cacheDisplay(in: canvas.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("pathedit.png"))
        }
        try? (log.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("pathedit.txt"), atomically: true, encoding: .utf8)
    }
}
