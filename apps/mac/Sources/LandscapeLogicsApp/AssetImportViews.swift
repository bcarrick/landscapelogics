import AppKit
import LandscapeLogicsCore
import ImageIO
import RealityKit
import SwiftUI
import UniformTypeIdentifiers

struct ModelImportSheet: View {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var loading = false
    @State private var blender = ExternalRenderProcess.blender
    @State private var task: Task<Void, Never>?
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import 3D Model").font(.title2.bold())
            Text("Import a model into the Objects library. Landscape Logics opens USDZ and COLLADA directly. OBJ, FBX, glTF, 3DS and SketchUp use the importers available in your Blender installation.").fixedSize(horizontal: false, vertical: true)
            if loading { ProgressView("Reading model…") }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Choose Blender…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.applicationBundle]
                    if panel.runModal() == .OK, let url = panel.url, let executable = Bundle(url: url)?.executableURL { blender = executable }
                }.disabled(loading)
                Button("Cancel") { task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose Model…", action: choose).keyboardShortcut(.defaultAction).disabled(loading)
            }
        }
        .padding(20)
        .frame(width: 490)
        .onDisappear { task?.cancel() }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ModelConversion.extensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loading = true
        error = ""
        task = Task { @MainActor in
            defer { loading = false; task = nil }
            do {
                let asset = try await ModelConversion.load(url, blender: blender)
                try Task.checkCancellation()
                edit("Import 3D Model") { $0.importedModels = ($0.importedModels ?? [:]).merging([asset.id: asset]) { _, new in new } }
                model.tool = .item(asset.id)
                if model.viewMode == .scene { model.viewMode = .split }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct MaterialImportSheet: View {
    let units: Units
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var color: CGImage?
    @State private var normal: CGImage?
    @State private var roughness: CGImage?
    @State private var height: CGImage?
    @State private var relief = 0.03
    @State private var name = ""
    @State private var tile = 1.0
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Import Surface Material").font(.title2.bold())
            Text("Add a repeating surface texture. Imported materials appear in the material picker.").foregroundStyle(.secondary)
            HStack {
                Button("Color Image…") { chooseMap(.color) }
                Button("Normal Map…") { chooseMap(.normal) }
                Button("Roughness Map…") { chooseMap(.roughness) }
                Button("Height Map…") { chooseMap(.height) }
            }
            HStack(spacing: 12) {
                preview(color, "Color")
                preview(normal, "Normal")
                preview(roughness, "Roughness")
                preview(height, "Height")
            }
            Form {
                TextField("Material name", text: $name)
                LengthField(label: "Repeats every", value: tile, units: units) { tile = min(100, max(0.01, $0)) }
                if height != nil { LengthField(label: "Surface relief", value: relief, units: units) { relief = min(0.25, max(0.001, $0)) } }
            }.formStyle(.grouped)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import", action: save).keyboardShortcut(.defaultAction)
                    .disabled(color == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 455)
    }

    private enum Map { case color, normal, roughness, height }

    @ViewBuilder private func preview(_ img: CGImage?, _ title: String) -> some View {
        VStack {
            if let img {
                Image(decorative: img, scale: 1).resizable().scaledToFit().frame(width: 100, height: 64)
            } else {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 100, height: 64)
            }
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func chooseMap(_ map: Map) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048
              ] as CFDictionary) else {
            error = "Landscape Logics couldn’t read that map."
            return
        }
        error = ""
        switch map {
        case .color:
            color = image
            if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
        case .normal: normal = image
        case .roughness: roughness = image
        case .height: height = image
        }
    }

    private func save() {
        func png(_ image: CGImage?) -> Data? {
            image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
        guard let color, let bytes = png(color) else { error = "Couldn’t encode the color map."; return }
        var pixels: [UInt8] = [0, 0, 0, 255]
        if let ctx = CGContext(data: &pixels, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            ctx.interpolationQuality = .high
            ctx.draw(color, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let swatch = String(format: "#%02x%02x%02x", pixels[0], pixels[1], pixels[2])
        var asset = ImportedMaterial(name: name.trimmingCharacters(in: .whitespacesAndNewlines), albedo: bytes,
                                     normal: png(normal), roughness: png(roughness), tileSize: tile, swatch: swatch)
        asset.displacement = png(height)
        asset.displacementHeight = height == nil ? nil : relief
        edit("Import Surface Material") { $0.importedMaterials = ($0.importedMaterials ?? [:]).merging([asset.id: asset]) { _, new in new } }
        dismiss()
    }
}

struct DecalImportSheet: View {
    let project: Project
    let model: EditorModel?
    let edit: (String, (inout Project) -> Void) -> Void
    @State private var width = 2.0
    @State private var decal: (name: String, pixels: CGImage)?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Import Surface Decal").font(.title2.bold())
            Text("Place an image on terrain, hardscape or decking. Use a transparent PNG for markings or irregular edges.")
            Button("Choose Image…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.image]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let pixels = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2048,
                        kCGImageSourceCreateThumbnailWithTransform: true
                      ] as CFDictionary) else { error = "Landscape Logics couldn’t read that image."; return }
                decal = (url.deletingPathExtension().lastPathComponent, pixels)
                error = nil
            }
            if let decal {
                Image(decorative: decal.pixels, scale: 1).resizable().scaledToFit().frame(maxHeight: 120)
                LengthField(label: "Width on site", value: width, units: project.units) { width = max(0.05, min(80, $0)) }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Place", action: place).keyboardShortcut(.defaultAction).disabled(decal == nil)
            }
        }.padding(20).frame(width: 440)
    }

    private func place() {
        guard let decal, let png = NSBitmapImageRep(cgImage: decal.pixels).representation(using: .png, properties: [:]) else { return }
        let site = project.site
        let height = width * Double(decal.pixels.height) / Double(decal.pixels.width)
        var shape = Factory.custom(Factory.rect(cx: site.x+site.width/2, cy: site.y+site.depth/2, width: width, depth: height))
        shape.decal = SurfaceDecal(image: png)
        shape.name = decal.name
        edit("Add Surface Decal") { $0.objects.append(.custom(shape)) }
        model?.selection = shape.id
        dismiss()
    }
}

struct DesignLibrarySheet: View {
    let project: Project
    let model: EditorModel?
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    private var center: Vec2 { Vec2(project.site.x + project.site.width/2, project.site.y + project.site.depth/2) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Design Library").font(.title2.bold())
            Button("Import Library Pack…") { importPack() }
            List {
                Section("Installed libraries") {
                    ForEach((project.designLibraries ?? [:]).values.sorted(by: { $0.title < $1.title }), id: \.title) { library in
                        LabeledContent(library.title, value: library.attribution)
                    }
                }
                Section("Presets") {
                    let presets = DesignPreset.original + (project.designLibraries ?? [:]).values.sorted { $0.title < $1.title }.flatMap { $0.presets ?? [] }
                    ForEach(Array(presets.enumerated()), id: \.offset) { entry in
                        Button(entry.element.name) { place(entry.element) }
                    }
                }
                Section("CAD symbols") {
                    ForEach(project.planSymbols) { symbol in
                        Button(symbol.name) { place(symbol) }
                    }
                }
            }
            .frame(minHeight: 260)
            if let error { Text(error).foregroundStyle(.red) }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(20).frame(width: 480)
    }

    private func importPack() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let library = try JSONDecoder().decode(DesignLibrary.self, from: Data(contentsOf: url))
            var draft = project
            try library.importInto(&draft)
            edit("Import Design Library") { $0 = draft }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func place(_ preset: DesignPreset) {
        do {
            let objects = try preset.placed(at: center)
            edit("Add Design Preset") { $0.objects += objects }
            model?.selection = objects.first?.id
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func place(_ symbol: PlanSymbol) {
        guard case .other(let type, let raw) = Markup.make(.symbol, layer: "notes", points: [center]) else { return }
        let object = DesignObject.other(type: type, raw: raw.setting("symbolID", .string(symbol.id)).setting("name", .string(symbol.name)))
        edit("Add CAD Symbol") { $0.objects.append(object) }
        model?.selection = object.id
        dismiss()
    }
}
