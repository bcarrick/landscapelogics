// Presentation: saved views, high-resolution photos with effects, and the video storyboard.

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LandscapeLogicsCore
import SwiftUI
import UniformTypeIdentifiers

extension OrbitCamera {
    var positionArray: [Double] { [Double(eye.x), Double(eye.y), Double(eye.z)] }
    var targetArray: [Double] { [Double(target.x), Double(target.y), Double(target.z)] }
    func go(_ position: [Double], _ target: [Double], fov: Double, animated: Bool) {
        guard position.count == 3, target.count == 3 else { return }
        if mode != .orbit { setMode(.orbit) }
        let eye = SIMD3(position.map(Float.init))
        let destination = SIMD3(target.map(Float.init))
        if animated {
            animate(to: eye, target: destination, fov: Float(fov))
        } else {
            set(eye: eye, target: destination, fov: Float(fov))
        }
    }
}

/// Toolbar menu: saved views, photos, video.
struct PresentMenu: View {
    let project: Project
    let model: EditorModel
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var showPhoto: Bool
    @Binding var showPhotoDesign: Bool
    @Binding var showPanorama: Bool
    @Binding var showPathTrace: Bool
    @Binding var showVideo: Bool
    @Binding var showAR: Bool
    @Binding var showProposal: Bool
    @Binding var showMedia: Bool

    var body: some View {
        Menu {
            Button { saveView() } label: { Label("Save Current View…", systemImage: "bookmark") }
            if !project.savedCameras.isEmpty {
                Section("Saved Views") {
                    ForEach(project.savedCameras) { c in
                        Button(c.name) {
                            model.camera.frame(project)
                            model.viewMode = model.viewMode == .plan ? .split : model.viewMode
                            model.camera.go(c.position, c.target, fov: c.fov, animated: !reduceMotion)
                            edit("Restore View Lighting") { project in
                                if let time = c.time { project.env.time = time }
                                if let date = c.sunDate { project.env.date = date }
                                if let real = c.realSun { project.env.realSun = real }
                            }
                        }
                    }
                }
                Menu("Delete View") {
                    ForEach(project.savedCameras) { c in
                        Button(c.name) { edit("Delete View") { $0.savedCameras.removeAll { $0.id == c.id } } }
                    }
                }
            }
            Divider()
            Button { showProposal = true } label: { Label("Branded Client Proposal PDF…", systemImage: "doc.text.image") }
            Divider()
            Button { showPhotoDesign = true } label: { Label("Design Over a Photo…", systemImage: "photo.on.rectangle.angled") }
            Button { showPanorama = true } label: { Label("Export 360° Panorama…", systemImage: "pano") }
            Button { showPathTrace = true } label: { Label("Path-Traced Render…", systemImage: "sun.max") }
            Button { showPhoto = true } label: { Label("Take Photo…", systemImage: "camera") }
            Button { showVideo = true } label: { Label("Video Storyboard…", systemImage: "film") }
            Button { showAR = true } label: { Label("View in AR…", systemImage: "arkit") }
            Divider()
            Button { showMedia = true } label: { Label("Project Media…", systemImage: "photo.stack") }
                .help("Photos, renders and videos for this project, shared with the web app and Landscape Logics for Windows")
            Button { BlenderExport.run(project) } label: { Label("Export for Blender…", systemImage: "cube.transparent") }
                .help("A ZIP with the design, cameras, sun, lights and aerial, plus a script that builds an organized .blend file")
        } label: {
            Label("Present", systemImage: "camera")
        }
        .accessibilityLabel("Present")
        .help("Saved views, photos, video and AR")
    }

    private func saveView() {
        model.camera.frame(project)
        let alert = NSAlert()
        alert.messageText = "Save Current View"
        alert.informativeText = "Name this camera view. You can return to it, use it in photos and video, and Claude can render it by name."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = "View \(project.savedCameras.count + 1)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        let cam = SavedCamera(id: uid("cam"), name: name.isEmpty ? "View" : name, position: model.camera.positionArray, target: model.camera.targetArray,
                              fov: Double(model.camera.fov), time: project.env.time, sunDate: project.env.date, realSun: project.env.realSun)
        edit("Save View") { $0.savedCameras.append(cam) }
    }
}

struct WorkflowSheetHeader: View {
    let title: String
    let subtitle: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 42, height: 42)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Photos

enum PhotoEffect: String, CaseIterable, Identifiable {
    case none = "None", warm = "Warm", cool = "Cool", vivid = "Vivid", blackWhite = "Black & White", sketch = "Pencil Sketch", watercolor = "Watercolor"
    var id: String { rawValue }

    func apply(_ img: CGImage) -> CGImage {
        guard self != .none else { return img }
        let input = CIImage(cgImage: img)
        var out = input
        switch self {
        case .warm:
            let f = CIFilter.temperatureAndTint(); f.inputImage = input; f.neutral = CIVector(x: 6500, y: 0); f.targetNeutral = CIVector(x: 5200, y: 0); out = f.outputImage ?? input
        case .cool:
            let f = CIFilter.temperatureAndTint(); f.inputImage = input; f.neutral = CIVector(x: 6500, y: 0); f.targetNeutral = CIVector(x: 8000, y: 0); out = f.outputImage ?? input
        case .vivid:
            let f = CIFilter.colorControls(); f.inputImage = input; f.saturation = 1.35; f.contrast = 1.08; out = f.outputImage ?? input
        case .blackWhite:
            let f = CIFilter.photoEffectNoir(); f.inputImage = input; out = f.outputImage ?? input
        case .sketch:
            // Soft graphite shading plus fine edges, on warm paper.
            let mono = CIFilter.photoEffectMono(); mono.inputImage = input
            let shade = CIFilter.colorControls(); shade.inputImage = mono.outputImage; shade.brightness = 0.12; shade.contrast = 0.85
            let edges = CIFilter.edges(); edges.inputImage = mono.outputImage; edges.intensity = 9
            let inv = CIFilter.colorInvert(); inv.inputImage = edges.outputImage
            let lines = CIFilter.colorControls(); lines.inputImage = inv.outputImage; lines.saturation = 0; lines.contrast = 1.8
            let paper = CIImage(color: CIColor(red: 0.98, green: 0.96, blue: 0.92)).cropped(to: input.extent)
            let shaded = shade.outputImage?.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: paper]) ?? paper
            out = lines.outputImage?.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: shaded]) ?? shaded
        case .watercolor:
            // Smoothed color washes with soft edges and a light paper tone.
            let r = Float(max(img.width, img.height)) / 640
            let med = CIFilter.median(); med.inputImage = input
            let med2 = CIFilter.median(); med2.inputImage = med.outputImage
            let blur = CIFilter.gaussianBlur(); blur.inputImage = med2.outputImage?.clampedToExtent(); blur.radius = r * 0.45
            let c = CIFilter.colorControls(); c.inputImage = blur.outputImage?.cropped(to: input.extent); c.saturation = 1.08; c.brightness = 0.05; c.contrast = 0.92
            let bloom = CIFilter.bloom(); bloom.inputImage = c.outputImage; bloom.radius = r * 4; bloom.intensity = 0.35
            let paper = CIImage(color: CIColor(red: 1, green: 0.98, blue: 0.94)).cropped(to: input.extent)
            let washed = (bloom.outputImage?.cropped(to: input.extent) ?? input).applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: paper])
            // Soft painted outlines.
            let e = CIFilter.edges(); e.inputImage = med2.outputImage; e.intensity = 4
            let ei = CIFilter.colorInvert(); ei.inputImage = e.outputImage
            let el = CIFilter.colorControls(); el.inputImage = ei.outputImage; el.saturation = 0; el.brightness = 0.12
            out = el.outputImage?.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: washed]) ?? washed
        case .none: break
        }
        return CIContext().createCGImage(out, from: input.extent) ?? img
    }
}

struct PhotoSheet: View {
    private struct Settings: Equatable {
        var size = 1
        var effect = PhotoEffect.none
        var caption = ""
        var time: Double = 15
    }

    let project: Project
    let camera: OrbitCamera
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings = Settings()
    @State private var previewSettings: Settings?
    @State private var preview: NSImage?
    @State private var busy = false
    @State private var status = ""
    @State private var renderError: String?
    @State private var renderTask: Task<Void, Never>?

    private let sizes: [(String, Int, Int)] = [("HD 1920 × 1080", 1920, 1080), ("4K 3840 × 2160", 3840, 2160), ("8K 7680 × 4320", 7680, 4320), ("Square 2048", 2048, 2048), ("Portrait 1600 × 2000", 1600, 2000)]

    var body: some View {
        VStack(spacing: 0) {
            WorkflowSheetHeader(title: "Take Photo", subtitle: "Export the current 3D view as a high-resolution image.", systemImage: "camera")
                .padding(22)
            Divider()
            HStack(spacing: 0) {
                previewPanel
                    .padding(20)
                Divider()
                photoSettings
                    .frame(width: 205)
                    .padding(20)
            }
            .frame(height: 338)
            Divider()
            footer
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .background(.bar)
        }
        .frame(width: 750)
        .task {
            settings.time = project.env.time
            await render(preview: true)
        }
        .onDisappear { renderTask?.cancel() }
        .alert("Couldn’t Render Photo", isPresented: Binding(get: { renderError != nil }, set: { if !$0 { renderError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(renderError ?? "")
        }
    }

    private var previewPanel: some View {
        ZStack {
            if let preview {
                Image(nsImage: preview)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(12)
                    .accessibilityLabel("Rendered photo preview")
                    .transition(.opacity)
            } else if !busy {
                ContentUnavailableView("No Preview", systemImage: "photo", description: Text("Choose Update Preview to render this view."))
            }
            if busy {
                ProgressView(status)
                    .controlSize(.small)
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)) }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: preview != nil)
    }

    private var photoSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Photo Settings").font(.headline).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Size").foregroundStyle(.secondary).accessibilityHidden(true)
                    Picker("Size", selection: $settings.size) {
                        ForEach(sizes.indices, id: \.self) { Text(sizes[$0].0).tag($0) }
                    }
                    .labelsHidden()
                }
                GridRow {
                    Text("Effect").foregroundStyle(.secondary).accessibilityHidden(true)
                    Picker("Effect", selection: $settings.effect) {
                        ForEach(PhotoEffect.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Time of Day").foregroundStyle(.secondary)
                    Spacer()
                    Text(timeLabel(settings.time)).monospacedDigit()
                }
                .accessibilityHidden(true)
                Slider(value: $settings.time, in: 5...23, step: 0.25) { Text("Time of Day") }
                    .labelsHidden()
                    .accessibilityValue(timeLabel(settings.time))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Caption").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Caption", text: $settings.caption, prompt: Text("Optional"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .disabled(busy)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let previewSettings, previewSettings != settings {
                Label("Preview needs updating", systemImage: "arrow.clockwise")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Update Preview") { renderTask = Task { await render(preview: true) } }.disabled(busy)
            Button("Save Photo…") { renderTask = Task { await render(preview: false) } }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(busy)
        }
    }

    private func timeLabel(_ h: Double) -> String {
        let hr = Int(h), m = Int((h - Double(hr)) * 60)
        return String(format: "%d:%02d %@", hr % 12 == 0 ? 12 : hr % 12, m, hr < 12 ? "am" : "pm")
    }

    private func render(preview isPreview: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let settings = self.settings
        let renderCamera = camera.renderCamera
        var p = project
        p.env.time = settings.time
        let (_, w, h) = sizes[settings.size]
        let scale = isPreview ? min(1, 900.0 / Double(max(w, h))) : 1
        let sz = CGSize(width: (Double(w) * scale).rounded(), height: (Double(h) * scale).rounded())
        status = isPreview ? "Rendering preview…" : "Rendering \(w) × \(h)…"
        do {
            let scene = try await OffscreenScene(p, size: sz)
            scene.setCamera(renderCamera)
            var img = settings.effect.apply(try await scene.render(settle: 4))
            try Task.checkCancellation()
            if !settings.caption.isEmpty { img = captioned(img, settings.caption) }
            let ns = NSImage(cgImage: img, size: sz)
            if isPreview {
                preview = ns
                previewSettings = settings
                return
            }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(project.name).jpg"
            panel.allowedContentTypes = [.jpeg, .png]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard let data = url.pathExtension.lowercased() == "png" ? Renderers.png(ns) : Renderers.jpeg(ns, quality: 0.92) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .atomic)
            ProjectMediaStore.shared.add(projectId: project.id, copying: url, kind: .photo, width: w, height: h)
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { renderError = error.localizedDescription }
        }
    }

    private func captioned(_ img: CGImage, _ text: String) -> CGImage {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let s = CGFloat(h) / 1080
        let bar = CGRect(x: 0, y: 0, width: CGFloat(w), height: 90 * s)
        NSColor.black.withAlphaComponent(0.55).setFill()
        bar.fill()
        let a = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 38 * s, weight: .semibold), .foregroundColor: NSColor.white])
        a.draw(at: CGPoint(x: 40 * s, y: (90 * s - a.size().height) / 2))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage() ?? img
    }
}

// MARK: - Video

struct VideoSheet: View {
    let project: Project
    let camera: OrbitCamera
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rendering = false
    @State private var cycles = false
    @State private var cyclesSamples = 24
    @State private var blender = ExternalRenderProcess.blender
    @State private var renderTask: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var status = ""
    @State private var cancel = false
    @State private var previewing = false
    @State private var previewTimer: Timer?
    @State private var addingView = false

    private var sb: Storyboard { project.storyboardModel }

    var body: some View {
        VStack(spacing: 0) {
            WorkflowSheetHeader(title: "Video Storyboard", subtitle: "Arrange camera views and export them as a video tour.", systemImage: "film")
                .padding(22)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("Camera Views").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !sb.keys.isEmpty {
                        Label("\(sb.duration.formatted(.number.precision(.fractionLength(0...1)))) sec", systemImage: "clock")
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Duration, \(sb.duration.formatted()) seconds")
                    }
                    Button { addKey() } label: { Label("Add Current View", systemImage: "plus") }
                        .disabled(rendering || addingView)
                    Menu("Add Saved View") {
                        ForEach(project.savedCameras) { c in
                            Button(c.name) { addKey(c.position, c.target, c.fov, time: c.time) }
                        }
                    }
                    .disabled(project.savedCameras.isEmpty || rendering || addingView)
                    .help("Choose from the camera views already saved in this project")
                    .fixedSize()
                }
                sequence
                videoSettings
                    .disabled(rendering)
            }
            .padding(22)
            Divider()
            footer
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .background(.bar)
        }
        .frame(width: 720, height: 650)
        .onDisappear { stopPreview(); renderTask?.cancel() }
    }

    private var sequence: some View {
        ZStack {
            if sb.keys.isEmpty {
                ContentUnavailableView("No Camera Views", systemImage: "film.stack", description: Text("Add the current view or a saved view to start your tour."))
                    .transition(.opacity)
            } else {
                List {
                    ForEach(Array(sb.keys.enumerated()), id: \.element.id) { index, key in
                        keyRow(index, key)
                    }
                    .onMove { from, to in update("Reorder Views") { $0.keys.move(fromOffsets: from, toOffset: to) } }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .disabled(rendering)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 210, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)).allowsHitTesting(false) }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: sb.keys.isEmpty)
    }

    private var videoSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Video Settings").font(.headline).accessibilityAddTraits(.isHeader)
            HStack(spacing: 18) {
                Picker("Resolution", selection: Binding(get: { sb.resolution }, set: { value in update("Video Resolution") { $0.resolution = value } })) {
                    Text("720p").tag("720p")
                    Text("1080p").tag("1080p")
                    Text("1440p").tag("1440p")
                }
                .fixedSize()
                Picker("Frame Rate", selection: Binding(get: { sb.fps }, set: { value in update("Video Frame Rate") { $0.fps = value } })) {
                    Text("24 fps").tag(24)
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                .fixedSize()
                HStack(spacing: 6) {
                    Text("Title").accessibilityHidden(true)
                    CommitTextField(label: "Optional", value: sb.titleText ?? "") { value in
                        update("Video Title") { $0.titleText = value.isEmpty ? nil : value }
                    }
                    .accessibilityLabel("Video Title")
                }
            }
            HStack {
                Picker("Renderer", selection: $cycles) {
                    Text("Realtime").tag(false)
                    Text("Blender Cycles").tag(true)
                }
                if cycles {
                    Picker("Samples", selection: $cyclesSamples) {
                        Text("12").tag(12)
                        Text("24").tag(24)
                        Text("48").tag(48)
                    }
                    Button("Choose Blender…") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.applicationBundle]
                        if panel.runModal() == .OK, let url = panel.url, let executable = Bundle(url: url)?.executableURL {
                            blender = executable
                        }
                    }
                }
                Spacer()
            }
            HStack {
                Label(sb.musicName ?? "No soundtrack", systemImage: "music.note")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if sb.music != nil {
                    Button("Remove Music") {
                        update("Remove Music") {
                            $0.music = nil
                            $0.musicName = nil
                        }
                    }
                }
                Button("Choose Music…", action: chooseMusic)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if rendering {
                ProgressView(value: progress) { Text(status).font(.callout) }
            }
            HStack(spacing: 10) {
                if addingView {
                    ProgressView("Preparing camera view…").controlSize(.small).font(.callout)
                } else if !rendering && !status.isEmpty {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(previewing ? "Stop Preview" : "Preview", action: preview)
                    .help("Play the storyboard in the workspace’s 3D view")
                    .disabled(sb.keys.isEmpty || rendering)
                if rendering {
                    Button(cancel ? "Cancelling…" : "Cancel Render") { cancel = true; renderTask?.cancel() }.disabled(cancel)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(rendering)
                Button("Render MP4…", action: renderVideo)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(sb.keys.isEmpty || rendering || addingView)
            }
        }
    }

    private func keyRow(_ i: Int, _ k: VideoKey) -> some View {
        HStack(spacing: 14) {
            thumb(k)
                .frame(width: 112, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("View \(i + 1)").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        stopPreview()
                        camera.go(k.position, k.target, fov: k.fov, animated: !reduceMotion)
                    } label: {
                        Label("Show View \(i + 1)", systemImage: "eye")
                    }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Show this view in the 3D workspace")
                    Button(role: .destructive) {
                        update("Remove View") { $0.keys.removeAll { $0.id == k.id } }
                    } label: {
                        Label("Remove View \(i + 1)", systemImage: "trash")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Remove this view from the storyboard")
                }
                HStack {
                    Stepper("Hold \(Int(k.hold)) s", value: Binding(get: { k.hold }, set: { v in update("Hold") { sb in if let j = sb.keys.firstIndex(where: { $0.id == k.id }) { sb.keys[j].hold = max(0, v) } } }), in: 0...20)
                    if i < sb.keys.count - 1 {
                        Stepper("Move \(Int(k.duration)) s", value: Binding(get: { k.duration }, set: { v in update("Move") { sb in if let j = sb.keys.firstIndex(where: { $0.id == k.id }) { sb.keys[j].duration = max(1, v) } } }), in: 1...30)
                        Picker("Transition", selection: Binding(get: { k.transition }, set: { v in update("Transition") { sb in if let j = sb.keys.firstIndex(where: { $0.id == k.id }) { sb.keys[j].transition = v } } })) {
                            Text("Smooth").tag("smooth"); Text("Linear").tag("linear"); Text("Fade").tag("fade"); Text("Cut").tag("cut")
                        }
                        .labelsHidden().frame(width: 90)
                    }
                }
                .font(.callout)
                HStack(spacing: 6) {
                    Text("Caption").foregroundStyle(.secondary).accessibilityHidden(true)
                    CommitTextField(label: "Optional", value: k.text ?? "") { value in
                        update("Caption") { storyboard in
                            guard let index = storyboard.keys.firstIndex(where: { $0.id == k.id }) else { return }
                            storyboard.keys[index].text = value.isEmpty ? nil : value
                        }
                    }
                    .accessibilityLabel("Caption for View \(i + 1)")
                }
                .font(.callout)
            }
        }
        .padding(.vertical, 8)
        .contextMenu {
            Button("Move Up") { moveView(k.id, by: -1) }.disabled(i == 0)
            Button("Move Down") { moveView(k.id, by: 1) }.disabled(i == sb.keys.count - 1)
        }
    }

    @ViewBuilder private func thumb(_ k: VideoKey) -> some View {
        if let t = k.thumb, let comma = t.firstIndex(of: ","), let data = Data(base64Encoded: String(t[t.index(after: comma)...])), let img = NSImage(data: data) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
        } else {
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))
        }
    }

    private func update(_ name: String, _ change: @escaping (inout Storyboard) -> Void) {
        edit(name) { p in var s = p.storyboardModel; change(&s); p.storyboardModel = s }
    }

    private func moveView(_ id: String, by offset: Int) {
        update("Reorder Views") { storyboard in
            guard let origin = storyboard.keys.firstIndex(where: { $0.id == id }),
                  storyboard.keys.indices.contains(origin + offset) else { return }
            storyboard.keys.swapAt(origin, origin + offset)
        }
    }

    private func addKey(_ position: [Double]? = nil, _ target: [Double]? = nil, _ fov: Double? = nil, time: Double? = nil) {
        guard !addingView else { return }
        addingView = true
        let pos = position ?? camera.positionArray, tgt = target ?? camera.targetArray, f = fov ?? Double(camera.fov)
        var key = VideoKey(id: uid("vk"), position: pos, target: tgt, fov: f, time: time)
        var p = project
        if let time { p.env.time = time }
        Task {
            defer { addingView = false }
            // A small thumbnail for the list.
            if let scene = try? await OffscreenScene(p, size: CGSize(width: 320, height: 180)) {
                scene.setCamera(Renderers.Camera(eye: SIMD3(pos.map(Float.init)), target: SIMD3(tgt.map(Float.init)), fov: Float(f)))
                if let img = try? await scene.render(settle: 3), let jpg = Renderers.jpeg(NSImage(cgImage: img, size: CGSize(width: 320, height: 180)), quality: 0.7) {
                    key.thumb = "data:image/jpeg;base64," + jpg.base64EncodedString()
                }
            }
            let k = key
            update("Add View") { $0.keys.append(k) }
        }
    }

    private func chooseMusic() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mp3, .mpeg4Audio, .wav, .aiff]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let mime = url.pathExtension.lowercased() == "mp3" ? "audio/mpeg" : url.pathExtension.lowercased() == "wav" ? "audio/wav" : "audio/mp4"
        update("Add Music") { $0.music = "data:\(mime);base64," + data.base64EncodedString(); $0.musicName = url.lastPathComponent }
    }

    /// Plays the storyboard on the live camera in real time.
    private func preview() {
        if previewing {
            stopPreview()
            return
        }
        previewing = true
        let s = sb
        let start = Date()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                let t = Date().timeIntervalSince(start)
                guard t <= s.duration, let fr = s.frame(at: t) else {
                    stopPreview()
                    return
                }
                camera.set(eye: SIMD3(fr.position.map(Float.init)), target: SIMD3(fr.target.map(Float.init)), fov: Float(fr.fov))
            }
        }
    }

    private func stopPreview() {
        previewTimer?.invalidate()
        previewTimer = nil
        previewing = false
    }

    private func renderVideo() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(project.name) tour.mp4"
        panel.allowedContentTypes = [.mpeg4Movie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        stopPreview()
        rendering = true
        cancel = false
        progress = 0
        status = "Preparing the scene…"
        let p = project
        let started = Date()
        renderTask = Task {
            defer { renderTask = nil; rendering = false }
            do {
                try await VideoExport.render(p, to: url, cycles: cycles ? (blender, cyclesSamples) : nil, progress: { pr in progress = pr.fraction; status = pr.message }, cancelled: { cancel })
                status = String(format: "Saved %@ (%.0f s to render)", url.lastPathComponent, Date().timeIntervalSince(started))
                ProjectMediaStore.shared.add(projectId: p.id, copying: url, kind: .video)
            } catch is CancellationError {
                status = "Render cancelled."
            } catch {
                status = error.localizedDescription
            }
        }
    }
}
