// Runs assistant tool calls. Design edits go through LandscapeLogicsCore's AgentTools as one undoable
// step; rendering, new windows, saving and undo are handled here.

import AppKit
import LandscapeLogicsCore

@MainActor
enum AgentHost {
    private static var openingProject = false

    static func run(_ tool: String, args: JSONValue, client: AssistantClient, sharedEditor: EditorHandle?,
                    didCreateProject: (EditorHandle) -> Void) async throws -> AgentResult {
        try Task.checkCancellation()
        if client == .chatGPT && sharedEditor?.window == nil {
            throw ToolError("Open Assistants > ChatGPT in Landscape Logics and choose Share This Project.")
        }
        let a = args.objectValue ?? [:]
        if tool == "new_project" {
            return try await newProject(a, client: client, didCreateProject: didCreateProject)
        }
        if tool == "search_catalog", EditorRegistry.shared.current == nil, client != .chatGPT {
            // The catalog doesn't depend on a design; answer in feet like a new project would.
            var p = Project.new()
            return try AgentTools.run(tool, args: args, project: &p)
        }
        guard let editor = client == .chatGPT ? sharedEditor : EditorRegistry.shared.current else {
            throw ToolError("No project is open. Call new_project first (template \"empty\" or \"sample\").")
        }
        if tool == "load_lot_from_address" { return try await loadLot(editor, a, client: client) }
        return try await perform(tool, args: args, on: editor, actor: client.name)
    }

    /// Runs a design tool on one particular project window. `actor` names the undo step ("Claude: Add Object").
    static func perform(_ tool: String, args: JSONValue, on editor: EditorHandle, actor: String) async throws -> AgentResult {
        try Task.checkCancellation()
        let a = args.objectValue ?? [:]
        switch tool {
        case "render_plan": return try renderPlan(editor.project(), a)
        case "render_3d": return try await render3D(editor.project(), a)
        case "compare_view": return try await PhotoCheck.compareView(editor, a)
        case "ground_point": return try PhotoCheck.groundPoint(editor, a)
        case "save_project": return try save(editor)
        case "export_ar": return try await exportAR(editor, a)
        case "load_lot_from_address": throw ToolError("load_lot_from_address isn't available here.")
        case "undo":
            let n = max(1, min(20, Int(a["steps"]?.doubleValue ?? 1)))
            var done = 0
            for _ in 0..<n where editor.undoManager?.canUndo == true { editor.undoManager?.undo(); done += 1 }
            return AgentResult(text: JSONValue.object(["undone": .number(Double(done)), "object_count": .number(Double(editor.project().objects.count))]).prettyJSON)
        default:
            guard AgentTools.names.contains(tool) else { throw ToolError("Unknown tool \(tool)") }
            let before = editor.project()
            var p = before
            let result = try AgentTools.run(tool, args: args, project: &p)
            if p != before {
                let action = tool.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
                editor.apply("\(actor): \(action)") { $0 = p }
            }
            return result
        }
    }

    // MARK: - New project

    private static func newProject(_ a: [String: JSONValue], client: AssistantClient,
                                   didCreateProject: (EditorHandle) -> Void) async throws -> AgentResult {
        guard !openingProject else { throw ToolError("A new project is already opening. Try again in a moment.") }
        openingProject = true
        defer { openingProject = false }
        let before = Set(EditorRegistry.shared.all.map(ObjectIdentifier.init))
        var p: Project
        if a["template"]?.stringValue == "sample" {
            guard let url = Bundle.main.url(forResource: "Sample Backyard", withExtension: "json"), let data = try? Data(contentsOf: url) else {
                throw ToolError("The sample project is missing from the app.")
            }
            p = try Project.decode(data)
            p.id = uid("prj")
            // Preserve the sample design while applying the requested name and display units.
            if let n = a["name"]?.stringValue?.trimmingCharacters(in: .whitespaces), !n.isEmpty { p.name = n }
            if let u = a["units"]?.stringValue, let units = Units(rawValue: u) { p.units = units }
        } else {
            p = Project.new(name: a["name"]?.stringValue ?? "\(client.name) Design")
            if let u = a["units"]?.stringValue, let units = Units(rawValue: u) { p.units = units }
            if let w = try AgentTools.length(a["width"], units: p.units, what: "width") { p.site.width = w; p.site.x = -w / 2 }
            if let d = try AgentTools.length(a["depth"], units: p.units, what: "depth") { p.site.depth = d; p.site.y = -d / 2 }
            if let w = a["width"], w != .null, p.site.width < 1 { throw ToolError("width is too small") }
        }
        NSDocumentController.shared.newDocument(nil)
        // Wait for the new window's editor to appear.
        var editor: EditorHandle?
        for _ in 0..<40 {
            editor = EditorRegistry.shared.all.first { $0.window != nil && !before.contains(ObjectIdentifier($0)) }
            if editor != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let editor else { throw ToolError("Couldn't open a new project window.") }
        try Task.checkCancellation()
        if client == .chatGPT {
            editor.window?.makeKeyAndOrderFront(nil)
            didCreateProject(editor)
        } else {
            EditorRegistry.shared.pin(editor)
        }
        let project = p
        editor.apply(client == .claude ? "New Project" : "\(client.name): New Project") { $0 = project }
        var summary = p
        let design = try AgentTools.run("get_design", args: .object([:]), project: &summary)
        let site = (try? JSONDecoder().decode(JSONValue.self, from: Data(design.text.utf8)))?["site"] ?? .null
        return AgentResult(text: JSONValue.object([
            "created": .string(p.name), "units": .string(p.units == .metric ? "m" : "ft"), "site": site,
            "objects": .number(Double(p.objects.count)),
        ]).prettyJSON)
    }

    // MARK: - GIS

    private static func loadLot(_ editor: EditorHandle, _ a: [String: JSONValue], client: AssistantClient) async throws -> AgentResult {
        guard let address = a["address"]?.stringValue, !address.isEmpty else { throw ToolError("address is required.") }
        guard let geo = try await GIS.geocode(address).first else { throw ToolError("No location found for \"\(address)\".") }
        var o = GISOptions()
        o.imagery = a["imagery"] != .bool(false)
        o.terrain = a["terrain"] != .bool(false)
        o.buildings = a["buildings"] != .bool(false)
        let r = await GIS.load(editor.project(), geo, options: o)
        try Task.checkCancellation()
        editor.apply("\(client.name): Load Lot") { GIS.apply(r, to: &$0) }
        let p = editor.project()
        return AgentResult(text: JSONValue.object([
            "location": .string(geo.label),
            "aerial": .bool(r.background != nil),
            "terrain": .bool(r.gis != nil),
            "houses_added": .array(r.houses.map { AgentTools.describe(.house($0), project: p) }),
            "notes": .array(r.notes.map { .string($0) }),
            "note": .string("Render the plan to see the aerial photo; trace hardscapes over it."),
        ]).prettyJSON)
    }

    // MARK: - Save

    static func save(_ editor: EditorHandle) throws -> AgentResult {
        guard let doc = editor.window?.windowController?.document as? NSDocument else { throw ToolError("Couldn't find the document to save.") }
        let name = editor.project().name
        if let url = doc.fileURL {
            doc.save(nil)
            return AgentResult(text: JSONValue.object(["saved": .string(name), "file": .string(url.lastPathComponent)]).prettyJSON)
        }
        doc.save(nil) // Shows the Save dialog for a new document.
        return AgentResult(text: JSONValue.object(["saving": .string(name), "note": .string("This design hasn't been saved before, so macOS is asking the user where to save it.")]).prettyJSON)
    }

    // MARK: - AR

    private static func exportAR(_ editor: EditorHandle, _ a: [String: JSONValue]) async throws -> AgentResult {
        let p = editor.project()
        var o = ARExportOptions()
        if a["scale"]?.stringValue == "tabletop" { o.scale = .tabletop }
        if let v = a["include_house"]?.boolValue { o.includeHouse = v }
        if let v = a["include_surroundings"]?.boolValue { o.includeSurroundings = v }
        let format = ModelFormat(rawValue: a["format"]?.stringValue?.lowercased() ?? "") ?? .usdz
        let docURL = (editor.window?.windowController?.document as? NSDocument)?.fileURL
        let folder = docURL?.deletingLastPathComponent() ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var name = ARExport.fileName(p, format: format)
        if o.scale == .tabletop { name = format == .obj ? name + " (tabletop)" : name.replacingOccurrences(of: "." + format.fileExtension, with: " (tabletop)." + format.fileExtension) }
        let url = folder.appendingPathComponent(name)
        let bytes = try await ARExport.write(p, to: url, options: o, format: format)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return AgentResult(text: JSONValue.object([
            "file": .string(url.path),
            "size": .string(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)),
            "scale": .string(o.scale == .fullSize ? "real-world size" : "tabletop, 1:\(Int((1 / ARExport.scaleFactor(p, o)).rounded()))"),
            "note": .string(format.useFor),
        ]).prettyJSON)
    }

    // MARK: - Renders

    private static func size(_ a: [String: JSONValue], _ w: Double, _ h: Double, maxW: Double, maxH: Double) -> CGSize {
        CGSize(width: min(maxW, max(320, (a["width"]?.doubleValue ?? w).rounded())), height: min(maxH, max(240, (a["height"]?.doubleValue ?? h).rounded())))
    }

    /// Options as in the web app: dimensions (edge lengths, on unless false) and style ("bw" draws the plan as CAD
    /// linework, "color" in full color; left out, the project's own plan style).
    static func renderPlan(_ project: Project, _ a: [String: JSONValue]) throws -> AgentResult {
        var p = project
        switch a["style"]?.stringValue {
        case "bw": p.planAppearance = .drafting
        case "color": p.planAppearance = .color
        default: break
        }
        let sz = size(a, 1400, 1000, maxW: 2000, maxH: 2000)
        let s = p.site
        var box = Rect2(minX: s.x, minY: s.y, maxX: s.x + s.width, maxY: s.y + s.depth)
        for o in p.objects where !o.isHidden && o.type != "markup" { if let b = o.bounds { box = box.union(b) } }
        let dimensions = a["dimensions"]?.boolValue ?? true
        guard let img = Renderers.plan(p, size: sz, fit: box, ruler: true, dimensions: dimensions), let data = Renderers.jpeg(img, quality: 0.88) else {
            throw ToolError("The plan couldn't be rendered.")
        }
        let u = p.units == .metric ? "m" : "ft"
        var r = AgentResult(text: "2D plan (\(Int(sz.width))×\(Int(sz.height))). Site \(AgentTools.out(s.width, units: p.units)) × \(AgentTools.out(s.depth, units: p.units)) \(u).")
        r.image = data
        return r
    }

    private static func render3D(_ p: Project, _ a: [String: JSONValue]) async throws -> AgentResult {
        let sz = size(a, 1280, 800, maxW: 1920, maxH: 1440)
        let s = p.site
        let cx = s.x + s.width / 2, cy = s.y + s.depth / 2
        let r = max(s.width, s.depth)
        let view = (a["view"]?.stringValue ?? "overview").lowercased()
        var cam: Renderers.Camera
        if case .array(let e)? = a["eye"], case .array(let t)? = a["target"], e.count >= 2, t.count >= 2 {
            func l(_ v: JSONValue, _ what: String) throws -> Double { try AgentTools.length(v, units: p.units, what: what) ?? 0 }
            let eh = e.count > 2 ? try l(e[2], "eye height") : try l(.number(5.5), "eye height")
            let th = t.count > 2 ? try l(t[2], "target height") : try l(.number(3), "target height")
            cam = Renderers.Camera(eye: SIMD3(Float(try l(e[0], "eye x")), Float(eh), Float(-(try l(e[1], "eye y")))),
                                   target: SIMD3(Float(try l(t[0], "target x")), Float(th), Float(-(try l(t[1], "target y")))))
        } else if case .array(let cams) = p.cameras, let c = cams.first(where: { $0["name"]?.stringValue?.lowercased() == view.replacingOccurrences(of: "saved:", with: "") }),
                  case .array(let pos)? = c["position"], case .array(let tgt)? = c["target"], pos.count == 3, tgt.count == 3 {
            cam = Renderers.Camera(eye: SIMD3(pos.map { Float($0.doubleValue ?? 0) }), target: SIMD3(tgt.map { Float($0.doubleValue ?? 0) }), fov: Float(c["fov"]?.doubleValue ?? 50))
        } else {
            let dirs: [String: (Double, Double)] = ["overview": (0.55, -0.9), "south": (0, -1), "north": (0, 1), "east": (1, 0), "west": (-1, 0),
                                                    "southeast": (0.7, -0.7), "southwest": (-0.7, -0.7), "northeast": (0.7, 0.7), "northwest": (-0.7, 0.7)]
            guard let d = dirs[view] else {
                throw ToolError("Unknown view \"\(view)\". Use overview, north, south, east, west, southeast, southwest, northeast, northwest, a saved view name, or eye + target.")
            }
            let dist = view == "overview" ? r * 1.05 : r * 0.95
            let height = view == "overview" ? r * 0.6 : r * 0.35
            cam = Renderers.Camera(eye: SIMD3(Float(cx + d.0 * dist), Float(height), Float(-(cy + d.1 * dist))), target: SIMD3(Float(cx), 1, Float(-cy)))
        }
        if let h = a["fov"]?.doubleValue {
            // The renderer's field of view is vertical; the tool takes the horizontal one, like a photo's.
            guard (5...140).contains(h) else { throw ToolError("fov must be between 5 and 140 degrees.") }
            let v = 2 * atan(tan(h / 2 * .pi / 180) * Double(sz.height) / Double(sz.width)) * 180 / .pi
            cam.fov = Float(v)
        }
        let img = try await Renderers.scene(p, size: sz, camera: cam)
        guard let data = Renderers.jpeg(img) else { throw ToolError("The 3D view couldn't be rendered.") }
        var note = ""
        if a["time"] != nil { note = " Time of day isn't shown in the native 3D view yet, so the render uses daylight." }
        var result = AgentResult(text: "3D render (\(Int(sz.width))×\(Int(sz.height)), view \(a["eye"] != nil ? "custom" : view)).\(note)")
        result.image = data
        return result
    }
}
