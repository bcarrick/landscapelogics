import AppKit
import LandscapeLogicsCore
import ImageIO
import RealityKit
import SwiftUI
import UniformTypeIdentifiers

struct PhotoDesignSheet: View {
    let project: Project
    let edit: (String, (inout Project) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var query = ""
    @State private var canvasDrag: CGSize = .zero
    @State private var error = ""
    @State private var loading = false
    @State private var showOriginal = false

    private var design: PhotoDesign? { project.photoDesign }
    private var active: PhotoOverlay? { design?.overlays.first { $0.id == selected } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Design Over a Photo").font(.headline)
                Spacer()
                Button(design == nil ? "Choose Photo…" : "Replace Photo…") { choose(background: true) }
                Button("Add Image…") { choose(background: false) }.disabled(design == nil)
                Button("Export PNG…", action: export).disabled(design == nil)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            if let design, let image = NSImage(data: design.image) {
                HSplitView {
                    GeometryReader { proxy in
                        let factor = min(proxy.size.width / max(1, image.size.width), proxy.size.height / max(1, image.size.height))
                        let size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
                        canvas(design, image: image, size: size)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    .background(.black.opacity(0.85))
                    .frame(minWidth: 460)
                    sidebar
                        .frame(minWidth: 218, idealWidth: 240, maxWidth: 290)
                }
            } else {
                ContentUnavailableView("Choose a Property Photo", systemImage: "photo", description: Text("Add plants, objects and transparent images to preview a design."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).padding(8) }
        }
        .frame(minWidth: 760, idealWidth: 945, minHeight: 450, idealHeight: 600)
    }

    private func canvas(_ design: PhotoDesign, image: NSImage, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Image(nsImage: image).resizable()
                .frame(width: size.width, height: size.height)
                .onTapGesture { selected = nil }
            if !showOriginal {
                ForEach(design.overlays) { overlay in
                    if let graphic = NSImage(data: overlay.image) {
                        let width = size.width * overlay.width
                        let height = width * graphic.size.height / max(1, graphic.size.width)
                        Image(nsImage: graphic).resizable()
                            .opacity(overlay.opacity)
                            .frame(width: width, height: height)
                            .overlay {
                                if selected == overlay.id { Rectangle().strokeBorder(.white, style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                            }
                            .rotationEffect(.degrees(overlay.angle))
                            .position(x: overlay.x * size.width + (selected == overlay.id ? canvasDrag.width : 0),
                                      y: overlay.y * size.height + (selected == overlay.id ? canvasDrag.height : 0))
                            .onTapGesture { selected = overlay.id }
                            .gesture(DragGesture(minimumDistance: 2)
                                .onChanged { value in selected = overlay.id; canvasDrag = value.translation }
                                .onEnded { value in
                                    canvasDrag = .zero
                                    change(overlay.id, "Move Photo Overlay") { item in
                                        item.x = min(1, max(0, item.x + value.translation.width / max(1, size.width)))
                                        item.y = min(1, max(0, item.y + value.translation.height / max(1, size.height)))
                                    }
                                })
                            .accessibilityLabel(overlay.name)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle("Show original photo", isOn: $showOriginal)
            if let active {
                Text(active.name).font(.headline).lineLimit(1)
                ReleaseSlider(title: "Size", format: percent, value: active.width, range: 0.02...1, step: 0.01) { v in change(active.id, "Resize Photo Overlay") { $0.width = v } }
                ReleaseSlider(title: "Opacity", format: percent, value: active.opacity, range: 0...1, step: 0.01) { v in change(active.id, "Change Photo Overlay Opacity") { $0.opacity = v } }
                ReleaseSlider(title: "Rotation", format: { "\(Int($0))°" }, value: active.angle, range: -180...180, step: 1) { v in change(active.id, "Rotate Photo Overlay") { $0.angle = v } }
                HStack {
                    Button("Bring Forward") {
                        edit("Bring Photo Overlay Forward") { project in
                            guard let index = project.photoDesign?.overlays.firstIndex(where: { $0.id == active.id }),
                                  let count = project.photoDesign?.overlays.count, index + 1 < count else { return }
                            project.photoDesign?.overlays.swapAt(index, index + 1)
                        }
                    }
                    Button("Remove", role: .destructive) {
                        edit("Remove Photo Overlay") { $0.photoDesign?.overlays.removeAll { $0.id == active.id } }
                        selected = nil
                    }
                }
            }
            Divider()
            TextField("Search plants and objects", text: $query)
            if loading { ProgressView().controlSize(.small) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Catalog.shared.plants.filter { query.isEmpty || $0.common.localizedStandardContains(query) || $0.botanical.localizedStandardContains(query) }.prefix(35)) { plant in
                        Button { addSubject(plant: plant, item: nil) } label: { Label(plant.common, systemImage: "leaf") }
                            .buttonStyle(.plain)
                    }
                    ForEach(Catalog.shared.items.filter { query.isEmpty || $0.name.localizedStandardContains(query) }.prefix(35)) { item in
                        Button { addSubject(plant: nil, item: item) } label: { Label(item.name, systemImage: "cube") }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 5)
            }
            .disabled(loading)
        }
        .padding(12)
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private func change(_ id: String, _ label: String, _ action: (inout PhotoOverlay) -> Void) {
        edit(label) { project in
            guard let index = project.photoDesign?.overlays.firstIndex(where: { $0.id == id }) else { return }
            if var item = project.photoDesign?.overlays[index] {
                action(&item)
                project.photoDesign?.overlays[index] = item
            }
        }
    }

    private func choose(background: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        error = ""
        let limit = background ? 4096 : 1600
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: limit
              ] as CFDictionary),
              let bytes = NSBitmapImageRep(cgImage: image).representation(using: background ? .jpeg : .png,
                                                                            properties: background ? [.compressionFactor: 0.9] : [:]) else {
            error = "Landscape Logics couldn’t read that image."
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        if background {
            edit("Set Property Photo") { project in
                if project.photoDesign == nil { project.photoDesign = PhotoDesign(name: name, image: bytes) }
                else { project.photoDesign?.name = name; project.photoDesign?.image = bytes }
            }
        } else {
            addOverlay(PhotoOverlay(name: name, image: bytes))
        }
    }

    private func addOverlay(_ item: PhotoOverlay) {
        edit("Add Photo Overlay") { $0.photoDesign?.overlays.append(item) }
        selected = item.id
        showOriginal = false
    }

    private func addSubject(plant: PlantDef?, item: ItemDef?) {
        if let plant, let photo = project.plantPhoto(plant.id), NSImage(data: photo) != nil {
            addOverlay(PhotoOverlay(name: plant.common, image: photo))
            return
        }
        loading = true
        error = ""
        Task { @MainActor in
            defer { loading = false }
            do {
                let entity: Entity
                let name: String
                if let plant {
                    entity = PlantModels.entity(species: plant.id, seed: 0, scale: 1, season: project.env.season, quality: .high, tint: nil)
                    name = plant.common
                } else if let item {
                    entity = ItemModels.entity(item: item.id, colors: [:], scale: 1, glow: nil)
                    name = item.name
                } else { return }
                let bounds = entity.visualBounds(relativeTo: nil)
                let center = bounds.center
                let span = max(0.1, bounds.extents.x, bounds.extents.y, bounds.extents.z)
                var lighting = Project.new()
                lighting.env.surroundings = "none"
                lighting.env.time = project.env.time
                let size = CGSize(width: 768, height: 768)
                let scene = try await OffscreenScene(lighting, size: size, replacing: entity, transparent: true)
                scene.setCamera(.init(eye: center + SIMD3(0.52, 0.28, 1.65) * span, target: center, fov: 38))
                let image = try await scene.render(settle: 3)
                guard let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw RenderError.renderFailed }
                addOverlay(PhotoOverlay(name: name, image: bytes))
            } catch {
                self.error = "Couldn’t render the catalog object. \(error.localizedDescription)"
            }
        }
    }

    private func export() {
        guard let design, let image = NSImage(data: design.image)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        let w = Double(image.width), h = Double(image.height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for overlay in design.overlays {
            guard let graphic = NSImage(data: overlay.image)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let width = w * overlay.width, height = width * Double(graphic.height) / Double(graphic.width)
            ctx.saveGState()
            ctx.translateBy(x: w * overlay.x, y: h * (1 - overlay.y))
            ctx.rotate(by: -overlay.angle * .pi / 180)
            ctx.setAlpha(overlay.opacity)
            ctx.draw(graphic, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
            ctx.restoreGState()
        }
        guard let result = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = design.name + " Design.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try png.write(to: url, options: .atomic) } catch { self.error = error.localizedDescription }
    }
}
