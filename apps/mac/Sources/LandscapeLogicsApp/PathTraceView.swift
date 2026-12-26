import AppKit
import LandscapeLogicsCore
import RealityKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum PathTraceExport {
    static let standardBlender = ExternalRenderProcess.blender

    struct VideoFrame {
        let camera: Renderers.Camera
        let hour: Double
        let seconds: Double
    }

    private struct Motion: Encodable {
        let name: String
        let kind: String
        let phase: Float
        let values: [Float]
    }

    private struct Job: Encodable {
        struct Pose: Encodable {
            var eye: [Double]
            var target: [Double]
            var fov: Float
            var sun: [Double]
            var sunColor: [Double]
            var night: Double
            var lightsOn: Bool
            var seconds: Double
        }

        struct Fixture: Encodable {
            var position: [Double]
            var color: [Double]
            var power: Double
        }

        var eye: [Double]
        var target: [Double]
        var fov: Float
        var ground: Double
        var groundColor: [Double]
        var grassDetail: Bool
        var sky: String
        var sun: [Double]
        var sunColor: [Double]
        var night: Double
        var lightsOn: Bool
        var exposure: Double
        var fixtures: [Fixture]
        var width: Int
        var height: Int
        var samples: Int
        var panorama: Bool
        var frames: [Pose]?
        var motion: [Motion]?
    }

    static func write(_ project: Project, camera: Renderers.Camera, size: CGSize, samples: Int, panorama: Bool, blender: URL,
                      to destination: URL, status: (String) -> Void) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LandscapeLogics-Render-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await render(project, camera: camera, size: size, samples: samples, panorama: panorama, blender: blender,
                         directory: dir, frames: [], status: status)
        let result = dir.appendingPathComponent("render.png")
        guard FileManager.default.fileExists(atPath: result.path) else { throw ToolError("Blender didn’t write the render.") }
        try Data(contentsOf: result).write(to: destination, options: .atomic)
    }

    static func writeFrames(_ project: Project, frames: [VideoFrame], size: CGSize, samples: Int, blender: URL,
                            directory: URL, status: (String) -> Void) async throws {
        guard let first = frames.first else { throw ToolError("Add a camera view before rendering.") }
        var initial = project
        initial.env.time = first.hour
        try await render(initial, camera: first.camera, size: size, samples: samples, panorama: false, blender: blender,
                         directory: directory, frames: frames, status: status)
    }

    static func frameURL(_ index: Int, in directory: URL) -> URL {
        directory.appendingPathComponent(String(format: "frame-%06d.png", index))
    }

    private static func render(_ project: Project, camera: Renderers.Camera, size: CGSize, samples: Int, panorama: Bool,
                               blender: URL, directory dir: URL, frames: [VideoFrame], status: (String) -> Void) async throws {
        guard FileManager.default.isExecutableFile(atPath: blender.path) else { throw ToolError("Choose the Blender application to render with.") }
        guard let script = LandscapeLogicsResources.pathTraceScript else { throw ToolError("Landscape Logics’s Blender render script is missing.") }
        status("Preparing terrain, materials and plants…")
        let state = LightingState(project)
        let terrain = SiteModel(project)
        let s = project.site
        let cx = s.x + s.width / 2, cy = s.y + s.depth / 2
        let origin = terrain.terrain.heightAt(cx, cy)
        func position(_ v: SIMD3<Float>) -> [Double] { [Double(v.x) - cx, -Double(v.z) - cy, Double(v.y) - origin] }
        func linear(_ color: NSColor) -> [Double] {
            let c = color.usingColorSpace(.sRGB) ?? .white
            func convert(_ value: CGFloat) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return [convert(c.redComponent), convert(c.greenComponent), convert(c.blueComponent)]
        }
        let fixtures: [Job.Fixture] = (state.lightsOn || !frames.isEmpty) ? project.objects.compactMap { object in
            guard case .item(let item) = object, !object.isHidden, item.light?.on != false,
                  let light = Catalog.shared.item(item.item)?.light else { return nil }
            let z = item.elevation + (item.autoElevate ? terrain.surfaceAt(item.x, item.y, excluding: item.id) : 0)
            let h: Double
            if case .array(let values)? = light["pos"], values.count > 1 { h = values[1].doubleValue ?? 0.8 }
            else { h = 0.8 }
            let color = NSColor(hex: item.light?.color ?? light["color"]?.stringValue ?? "#ffd8a8")
            return Job.Fixture(position: [item.x - cx, item.y - cy, z + h * item.scale - origin],
                               color: linear(color), power: (item.light?.intensity ?? light["intensity"]?.doubleValue ?? 4) * 9)
        } : []
        let sun = state.sunDirection
        let poses = frames.map { frame -> Job.Pose in
            var timed = project
            timed.env.time = frame.hour
            let light = LightingState(timed)
            let direction = light.sunDirection
            return Job.Pose(eye: position(frame.camera.eye), target: position(frame.camera.target), fov: frame.camera.fov,
                            sun: [Double(direction.x), -Double(direction.z), Double(direction.y)], sunColor: linear(light.sunColor),
                            night: light.night, lightsOn: light.lightsOn, seconds: frame.seconds)
        }
        var job = Job(eye: position(camera.eye), target: position(camera.target), fov: camera.fov,
                      ground: terrain.terrain.minMax().0 - origin - 0.12,
                      groundColor: linear(NSColor(hex: Catalog.shared.color(of: project.terrain.material))),
                      grassDetail: (Catalog.shared.material(project.terrain.material.id)?.category == "grass")
                          && project.background?.show3d != true && (project.env.season != "winter" || (project.env.snowCover ?? 0) < 0.3),
                      sky: project.env.sky, sun: [Double(sun.x), -Double(sun.z), Double(sun.y)], sunColor: linear(state.sunColor),
                      night: state.night, lightsOn: state.lightsOn, exposure: log2(max(0.05, project.env.exposure)), fixtures: fixtures,
                      width: Int(size.width), height: Int(size.height), samples: samples, panorama: panorama, frames: poses.isEmpty ? nil : poses)
        var options = ARExportOptions()
        options.includeSurroundings = true
        var motion: [Motion] = []
        try await ARExport.write(project, to: dir.appendingPathComponent("scene.glb"), options: options, format: .glb) { root in
            if !frames.isEmpty { collectMotion(in: root, into: &motion) }
            else {
                let snapshot = SceneMotion()
                snapshot.bind(root)
                snapshot.apply(seconds: 0, lightsOn: state.lightsOn)
            }
        }
        if !motion.isEmpty { job.motion = motion }
        let jobURL = dir.appendingPathComponent("job.json")
        try JSONEncoder().encode(job).write(to: jobURL)
        try Task.checkCancellation()

        status(frames.isEmpty ? "Rendering with Blender Cycles…" : "Rendering \(frames.count) frames in Blender Cycles…")
        try await ExternalRenderProcess.runBlender(blender, script: script, arguments: [jobURL.path], directory: dir)
    }

    private static func collectMotion(in entity: Entity, into motions: inout [Motion]) {
        if let motion = entity.components[LandscapeLogicsMotion.self] {
            let name = "LandscapeLogicsMotion\(motions.count)"
            let kind: String, values: [Float]
            switch motion.effect {
            case .texture(let speed): kind = "texture"; values = [speed.x, speed.y]
            case .jet(let center, let direction): kind = "jet"; values = [center.x, center.y, center.z, direction.x, direction.y]
            case .steam: kind = "steam"; values = []
            case .snowfall: kind = "snowfall"; values = []
            case .holiday(let program):
                kind = program
                values = []
                SceneMotion.setEmission(entity, intensity: 1)
            case .flight(let radius, let speed): kind = "flight"; values = [radius, speed]
            case .wing(let side, let speed): kind = "wing"; values = [side, speed]
            }
            entity.name = name
            motions.append(Motion(name: name, kind: kind, phase: motion.phase, values: values))
        }
        for child in entity.children { collectMotion(in: child, into: &motions) }
    }
}

struct PathTraceSheet: View {
    let project: Project
    let camera: OrbitCamera
    @Environment(\.dismiss) private var dismiss
    @State private var blender = PathTraceExport.standardBlender
    @State private var panorama = false
    @State private var width = 1920
    @State private var samples = 48
    @State private var status = ""
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Path-Traced Render").font(.title2.bold())
            Text("Render the current view with Blender Cycles for bounced light, softer shadows and reflections.").fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(FileManager.default.isExecutableFile(atPath: blender.path) ? "Blender found" : "Choose your Blender installation")
                Spacer()
                Button("Choose Blender…", action: chooseBlender).disabled(task != nil)
            }
            Form {
                Picker("Image", selection: $panorama) {
                    Text("Perspective photo").tag(false)
                    Text("360° panorama").tag(true)
                }
                Picker("Width", selection: $width) {
                    Text("1920 px").tag(1920)
                    Text("3840 px").tag(3840)
                }
                Picker("Samples", selection: $samples) {
                    Text("24 · Draft").tag(24)
                    Text("48 · Standard").tag(48)
                    Text("96 · High").tag(96)
                }
            }
            .formStyle(.grouped)
            .disabled(task != nil)
            if task != nil { ProgressView().controlSize(.small) }
            if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Spacer()
                Button(task == nil ? "Done" : "Cancel") { if let task { task.cancel() } else { dismiss() } }
                Button("Render…", action: save).keyboardShortcut(.defaultAction)
                    .disabled(task != nil || !FileManager.default.isExecutableFile(atPath: blender.path))
            }
        }
        .padding(22)
        .frame(width: 480)
        .onDisappear { task?.cancel() }
    }

    private func chooseBlender() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let executable = Bundle(url: url)?.executableURL { blender = executable }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = project.name + (panorama ? " Panoramic Render.png" : " Cycles Render.png")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        camera.frame(project)
        let view = Renderers.Camera(eye: camera.eye, target: camera.target, fov: camera.fov)
        let size = CGSize(width: width, height: panorama ? width / 2 : width * 9 / 16)
        task = Task {
            defer { task = nil }
            do {
                try await PathTraceExport.write(project, camera: view, size: size, samples: samples, panorama: panorama, blender: blender, to: url) { status = $0 }
                ProjectMediaStore.shared.add(projectId: project.id, copying: url, kind: .photo, width: Int(size.width), height: Int(size.height))
                status = "Saved " + url.lastPathComponent
            } catch is CancellationError {
                status = "Render canceled."
            } catch {
                status = error.localizedDescription
            }
        }
    }
}
