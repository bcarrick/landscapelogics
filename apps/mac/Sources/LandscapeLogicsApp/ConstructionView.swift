// Construction documents: a page list, a live page preview where blocks can be selected, moved and
// resized, page and block settings, and PDF, print, PNG and DXF output.

import AppKit
import LandscapeLogicsCore
import SwiftUI
import UniformTypeIdentifiers

struct ConstructionView: View {
    let project: Project
    let camera: OrbitCamera
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pageID: String?
    @State private var blockID: String?
    @State private var preview: NSImage?
    @State private var pictures: [String: CGImage] = [:]
    @State private var rendering = false
    @State private var status = ""
    @State private var drag: (id: String, offset: CGSize, resize: Bool)?

    private var pages: [Page] { project.pageList }
    private var page: Page? { pages.first { $0.id == pageID } ?? pages.first }
    private var block: PageBlock? { page?.blocks.first { $0.id == blockID } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                pageList.frame(minWidth: 180, idealWidth: 200, maxWidth: 260)
                previewPane.frame(minWidth: 500)
                settings.frame(minWidth: 260, idealWidth: 290, maxWidth: 340)
            }
        }
        .frame(minWidth: 1180, minHeight: 760)
        .onAppear {
            if pageID == nil { pageID = pages.first?.id }
            renderPreview()
            Task { await loadPictures() }
        }
        .onChange(of: project) { renderPreview(); Task { await loadPictures() } }
        .onChange(of: pageID) { blockID = nil; renderPreview(); Task { await loadPictures() } }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Text("Construction Documents").font(.headline)
            if rendering { ProgressView().controlSize(.small); Text("Rendering 3D views…").font(.caption).foregroundStyle(.secondary) }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button { pictures = [:]; Task { await loadPictures() } } label: { Label("Refresh 3D Views", systemImage: "arrow.clockwise") }
                .help("Render the 3D view blocks again")
            Button("Export PNG…") { exportPNG() }.disabled(page == nil)
            Button("Export DXF…") { exportDXF() }
            Button("Print…") { printPages() }
            Button("Export PDF…") { exportPDF() }.keyboardShortcut("e", modifiers: .command)
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }

    // MARK: - Pages

    private var pageList: some View {
        VStack(spacing: 0) {
            List(selection: $pageID) {
                ForEach(Array(pages.enumerated()), id: \.element.id) { i, p in
                    HStack {
                        Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name)
                            Text("\(Paper.sizes.first { $0.id == p.size }?.label ?? p.size), \(p.orientation)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(p.id)
                    .contextMenu {
                        Button("Duplicate") { duplicate(p) }
                        Button("Move Up") { move(p, by: -1) }.disabled(i == 0)
                        Button("Move Down") { move(p, by: 1) }.disabled(i == pages.count - 1)
                        Divider()
                        Button("Delete Page", role: .destructive) { delete(p) }.disabled(pages.count <= 1)
                    }
                }
            }
            Divider()
            HStack {
                Menu {
                    ForEach(Project.pageTemplates, id: \.name) { t in
                        Button(t.name) {
                            let p = t.make()
                            updatePages("Add Page") { $0.append(p) }
                            pageID = p.id
                        }
                    }
                } label: { Label("Add Page", systemImage: "plus") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
            }
            .padding(8)
        }
    }

    private func updatePages(_ name: String, _ change: (inout [Page]) -> Void) {
        edit(name) { p in
            var list = p.pageList
            change(&list)
            p.pageList = list
        }
    }

    private func updatePage(_ name: String, _ change: @escaping (inout Page) -> Void) {
        guard let id = page?.id else { return }
        updatePages(name) { list in if let i = list.firstIndex(where: { $0.id == id }) { change(&list[i]) } }
    }

    private func updateBlock(_ name: String, _ change: @escaping (inout PageBlock) -> Void) {
        guard let bid = blockID else { return }
        updatePage(name) { pg in if let j = pg.blocks.firstIndex(where: { $0.id == bid }) { change(&pg.blocks[j]) } }
    }

    private func duplicate(_ p: Page) {
        var c = p
        c.id = uid("pg")
        c.name = p.name + " Copy"
        c.blocks = p.blocks.map { var b = $0; b.id = uid("b"); return b }
        updatePages("Duplicate Page") { list in list.insert(c, at: (list.firstIndex { $0.id == p.id } ?? list.count - 1) + 1) }
        pageID = c.id
    }

    private func move(_ p: Page, by d: Int) {
        updatePages("Move Page") { list in
            guard let i = list.firstIndex(where: { $0.id == p.id }), list.indices.contains(i + d) else { return }
            list.swapAt(i, i + d)
        }
    }

    private func delete(_ p: Page) {
        updatePages("Delete Page") { $0.removeAll { $0.id == p.id } }
        pageID = pages.first { $0.id != p.id }?.id
    }

    // MARK: - Preview

    private func renderPreview() {
        guard let page else { preview = nil; return }
        let r = PageRenderer(project)
        for b in page.blocks { if let img = pictures[PageRenderer.pictureKey(b)] { r.images[b.id] = img } }
        if let img = r.image(page, dpi: 144) { preview = NSImage(cgImage: img, size: NSSize(width: img.width / 2, height: img.height / 2)) }
    }

    private func loadPictures() async {
        let blocks = pages.flatMap(\.blocks).filter { ($0.kind == "render" || $0.kind == "image") && pictures[PageRenderer.pictureKey($0)] == nil }
        guard !blocks.isEmpty, !rendering else { return }
        rendering = blocks.contains { $0.kind == "render" && $0.props["image"] == nil }
        let r = PageRenderer(project)
        for b in blocks {
            if let img = await r.image(for: b) { pictures[PageRenderer.pictureKey(b)] = img }
        }
        rendering = false
        renderPreview()
    }

    private var previewPane: some View {
        GeometryReader { geo in
            if let page, let preview {
                let (pw, ph) = page.inches
                let k = min((geo.size.width - 40) / pw, (geo.size.height - 40) / ph)
                let origin = CGPoint(x: (geo.size.width - pw * k) / 2, y: (geo.size.height - ph * k) / 2)
                ZStack(alignment: .topLeading) {
                    Color(nsColor: .underPageBackgroundColor)
                    Image(nsImage: preview)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: pw * k, height: ph * k)
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                        .offset(x: origin.x, y: origin.y)
                        .onTapGesture { blockID = nil }
                    ForEach(page.blocks) { b in blockOverlay(b, k: k, origin: origin) }
                }
            } else {
                ContentUnavailableView("No Pages", systemImage: "doc", description: Text("Add a page to start."))
            }
        }
    }

    @ViewBuilder private func blockOverlay(_ b: PageBlock, k: CGFloat, origin: CGPoint) -> some View {
        let selected = b.id == blockID
        let d = drag?.id == b.id ? drag : nil
        let w = max(0.3 * k, b.w * k + (d?.resize == true ? d!.offset.width : 0))
        let h = max(0.3 * k, b.h * k + (d?.resize == true ? d!.offset.height : 0))
        let x = origin.x + b.x * k + (d?.resize == false ? d!.offset.width : 0)
        let y = origin.y + b.y * k + (d?.resize == false ? d!.offset.height : 0)
        ZStack(alignment: .bottomTrailing) {
            Rectangle()
                .fill(Color.accentColor.opacity(selected ? 0.08 : 0.001))
                .overlay(Rectangle().stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2))
                .contentShape(Rectangle())
                .onTapGesture { blockID = b.id }
                .gesture(DragGesture(minimumDistance: 3)
                    .onChanged { v in blockID = b.id; drag = (b.id, v.translation, false) }
                    .onEnded { v in commitDrag(b, v.translation, k: k, resize: false) })
            if selected {
                Rectangle().fill(Color.accentColor).frame(width: 10, height: 10)
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { v in drag = (b.id, v.translation, true) }
                        .onEnded { v in commitDrag(b, v.translation, k: k, resize: true) })
                    .help("Drag to resize")
            }
        }
        .frame(width: w, height: h)
        .offset(x: x, y: y)
    }

    private func commitDrag(_ b: PageBlock, _ t: CGSize, k: CGFloat, resize: Bool) {
        drag = nil
        let snap = { (v: Double) in (v * 20).rounded() / 20 }
        let dx = Double(t.width / k), dy = Double(t.height / k)
        guard let (pw, ph) = page?.inches else { return }
        blockID = b.id
        updateBlock(resize ? "Resize Block" : "Move Block") { blk in
            if resize {
                blk.w = snap(max(0.4, min(pw - blk.x, blk.w + dx)))
                blk.h = snap(max(0.4, min(ph - blk.y, blk.h + dy)))
            } else {
                blk.x = snap(max(0, min(pw - blk.w, blk.x + dx)))
                blk.y = snap(max(0, min(ph - blk.h, blk.y + dy)))
            }
        }
    }

    // MARK: - Settings

    private var settings: some View {
        Form {
            if let page {
                Section("Page") {
                    CommitTextField(label: "Name", value: page.name) { v in updatePage("Rename Page") { $0.name = v.isEmpty ? "Page" : v } }
                    Picker("Paper", selection: Binding(get: { page.size }, set: { v in updatePage("Change Paper") { $0.resize(size: v) } })) {
                        ForEach(Paper.sizes, id: \.id) { Text($0.label).tag($0.id) }
                    }
                    Picker("Orientation", selection: Binding(get: { page.orientation }, set: { v in updatePage("Change Orientation") { $0.resize(orientation: v) } })) {
                        Text("Landscape").tag("landscape")
                        Text("Portrait").tag("portrait")
                    }
                    Menu("Add Block") {
                        ForEach(Project.blockKinds, id: \.kind) { kind in
                            Button(kind.label) {
                                let (pw, ph) = page.inches
                                let b = PageBlock(kind: kind.kind, x: max(0.5, (pw - kind.w) / 2), y: max(0.5, (ph - kind.h) / 2), w: min(kind.w, pw - 1), h: min(kind.h, ph - 1))
                                updatePage("Add Block") { $0.blocks.append(b) }
                                blockID = b.id
                            }
                        }
                    }
                }
                if let block { blockSettings(block) } else {
                    Section { Text("Click a block on the page to change it. Drag to move it; drag the corner handle to resize.").font(.callout).foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func label(_ kind: String) -> String { Project.blockKinds.first { $0.kind == kind }?.label ?? kind }

    @ViewBuilder private func blockSettings(_ b: PageBlock) -> some View {
        Section(label(b.kind)) {
            HStack {
                InchField(label: "X", value: b.x) { v in updateBlock("Move Block") { $0.x = max(0, v) } }
                InchField(label: "Y", value: b.y) { v in updateBlock("Move Block") { $0.y = max(0, v) } }
            }
            HStack {
                InchField(label: "W", value: b.w) { v in updateBlock("Resize Block") { $0.w = max(0.4, v) } }
                InchField(label: "H", value: b.h) { v in updateBlock("Resize Block") { $0.h = max(0.4, v) } }
            }
        }
        switch b.kind {
        case "plan":
            Section("Plan") {
                CommitTextField(label: "Title", value: b.props["title"]?.stringValue ?? "Site Plan") { v in setProp("Change Title", "title", .string(v)) }
                Picker("Scale", selection: Binding(get: { b.props["scale"]?.doubleValue ?? 0 }, set: { v in setProp("Change Scale", "scale", .number(v)) })) {
                    ForEach(Paper.scales, id: \.v) { Text($0.label).tag($0.v) }
                }
                Picker("Style", selection: Binding(get: { b.props["style"]?.stringValue ?? "color" }, set: { v in setProp("Change Style", "style", .string(v)) })) {
                    Text("Color").tag("color")
                    Text("Black & white").tag("bw")
                }
                toggle("Dimensions", b, "showDims", false)
                toggle("Labels", b, "showLabels", true)
                toggle("Plant key numbers", b, "plantTags", false)
                toggle("Background image", b, "background", false)
                Button("Center on Design") { setProp("Recenter Plan", "cx", nil); setProp("Recenter Plan", "cy", nil) }
            }
        case "plant-legend":
            Section("Legend") {
                Picker("Symbols", selection: Binding(get: { b.props["style"]?.stringValue ?? "color" }, set: { v in setProp("Change Style", "style", .string(v)) })) {
                    Text("Color").tag("color")
                    Text("Black & white").tag("bw")
                }
            }
        case "text":
            Section("Notes") {
                CommitTextField(label: "Title", value: b.props["title"]?.stringValue ?? "NOTES") { v in setProp("Change Title", "title", .string(v)) }
                NotesEditor(text: b.props["text"]?.stringValue ?? "") { v in setProp("Change Notes", "text", .string(v)) }
            }
        case "render":
            Section("3D View") {
                Picker("View", selection: Binding(get: { b.props["view"] != nil ? "__custom__" : (b.props["camera"]?.stringValue ?? "") }, set: { v in
                    updateBlock("Change View") { blk in
                        blk.props["view"] = nil
                        blk.props["camera"] = v.isEmpty || v == "__custom__" ? nil : .string(v)
                    }
                })) {
                    Text("Overview").tag("")
                    ForEach(project.savedCameras) { Text($0.name).tag($0.id) }
                    if b.props["view"] != nil { Text("Captured view").tag("__custom__") }
                }
                Button("Use Current 3D View") {
                    let v: JSONValue = .object([
                        "position": .array([camera.eye.x, camera.eye.y, camera.eye.z].map { .number(Double($0)) }),
                        "target": .array([camera.target.x, camera.target.y, camera.target.z].map { .number(Double($0)) }),
                        "fov": .number(Double(camera.fov)),
                    ])
                    updateBlock("Capture View") { $0.props["view"] = v; $0.props["camera"] = nil }
                }
            }
        case "image":
            Section("Image") {
                Button("Choose Image…") { chooseImage() }
                if b.props["image"] != nil { Button("Remove Image") { setProp("Remove Image", "image", nil) } }
            }
        case "section":
            Section("Cross Section") {
                let lines = project.sectionLines
                if lines.isEmpty {
                    Text("Draw a cross-section line on the plan first (sidebar > Construction Markup).").font(.callout).foregroundStyle(.secondary)
                } else {
                    Picker("Section", selection: Binding(get: { b.props["sectionId"]?.stringValue ?? lines[min(lines.count - 1, Int(b.props["index"]?.doubleValue ?? 0))].id },
                                                         set: { v in setProp("Change Section", "sectionId", .string(v)) })) {
                        ForEach(lines, id: \.id) { Text("Section \($0.label)").tag($0.id) }
                    }
                }
                Picker("Vertical exaggeration", selection: Binding(get: { b.props["exaggeration"]?.doubleValue ?? 1 }, set: { v in setProp("Change Exaggeration", "exaggeration", .number(v)) })) {
                    ForEach([1.0, 2, 3, 5], id: \.self) { Text("×\(Int($0))").tag($0) }
                }
            }
        default: EmptyView()
        }
        Section {
            Button("Delete Block", role: .destructive) {
                let id = b.id
                updatePage("Delete Block") { $0.blocks.removeAll { $0.id == id } }
                blockID = nil
            }
        }
    }

    private func toggle(_ title: String, _ b: PageBlock, _ key: String, _ def: Bool) -> some View {
        Toggle(title, isOn: Binding(get: { b.props[key].map { $0 == .bool(true) } ?? def }, set: { v in setProp("Change \(title)", key, .bool(v)) }))
    }

    private func setProp(_ name: String, _ key: String, _ value: JSONValue?) {
        updateBlock(name) { $0.props[key] = value }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url),
              let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
        // Store as JPEG to keep the project file small.
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return }
        setProp("Choose Image", "image", .string("data:image/jpeg;base64," + data.base64EncodedString()))
    }

    // MARK: - Output

    private func renderer() async -> PageRenderer {
        let r = PageRenderer(project)
        for b in pages.flatMap(\.blocks) { if let img = pictures[PageRenderer.pictureKey(b)] { r.images[b.id] = img } }
        await r.prepare(pages)
        return r
    }

    private func save(_ name: String, _ type: UTType, keepAs kind: SavedDocumentKind? = nil, _ data: @escaping () async -> Data?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        status = "Exporting…"
        Task {
            do {
                guard let d = await data() else { throw ToolError("Nothing to export.") }
                try d.write(to: url)
                if let kind { SavedDocumentsStore.shared.keep(project: project, kind: kind, data: d, fileName: url.lastPathComponent) }
                status = "Saved \(url.lastPathComponent)"
            } catch {
                status = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    private func exportPDF() {
        save("\(project.name) Plans.pdf", .pdf, keepAs: .plans) { await renderer().pdf(pages) }
    }

    private func exportPNG() {
        guard let page else { return }
        save("\(project.name) \(page.name).png", .png) {
            guard let img = await renderer().image(page, dpi: 200) else { return nil }
            return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
        }
    }

    private func exportDXF() {
        save("\(project.name).dxf", UTType(filenameExtension: "dxf") ?? .data) { DXF.export(project).data(using: .utf8) }
    }

    private func printPages() {
        let window = NSApp.keyWindow
        Task { (await renderer()).print(pages, window: window) }
    }
}

/// A number field in inches.
struct InchField: View {
    let label: String
    let value: Double
    let onCommit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            TextField(label, text: $text)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { if !focused { commit() } }
            Text("in").foregroundStyle(.secondary)
        }
        .onAppear { text = Self.fmt(value) }
        .onChange(of: value) { text = Self.fmt(value) }
    }

    static func fmt(_ v: Double) -> String { String(format: "%.2f", v) }

    private func commit() {
        guard let v = Double(text.replacingOccurrences(of: "\"", with: "")), abs(v - value) > 0.001 else { text = Self.fmt(value); return }
        onCommit(v)
    }
}

/// Multi-line notes that commit when editing ends.
struct NotesEditor: View {
    let text: String
    let onCommit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $draft)
            .font(.body)
            .frame(minHeight: 120)
            .focused($focused)
            .onAppear { draft = text }
            .onChange(of: text) { if !focused { draft = text } }
            .onChange(of: focused) { if !focused, draft != text { onCommit(draft) } }
    }
}
