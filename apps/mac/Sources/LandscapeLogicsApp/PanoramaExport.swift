import AppKit
import LandscapeLogicsCore
import ImageIO
import simd
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum PanoramaExport {
    private struct Face: Sendable {
        let forward: SIMD3<Float>
        let up: SIMD3<Float>
        var right: SIMD3<Float> { simd_cross(forward, up) }
    }

    nonisolated private static let cube: [Face] = [
        Face(forward: [1, 0, 0], up: [0, 1, 0]), Face(forward: [-1, 0, 0], up: [0, 1, 0]),
        Face(forward: [0, 1, 0], up: [0, 0, 1]), Face(forward: [0, -1, 0], up: [0, 0, -1]),
        Face(forward: [0, 0, 1], up: [0, 1, 0]), Face(forward: [0, 0, -1], up: [0, 1, 0])
    ]

    static func write(_ project: Project, eye: SIMD3<Float>, width: Int, to url: URL, progress: (Double) -> Void) async throws {
        let size = width / 4
        let scene = try await OffscreenScene(project, size: CGSize(width: size, height: size))
        var photos: [Data] = []
        for (i, face) in cube.enumerated() {
            try Task.checkCancellation()
            // Include a one-pixel margin so faces can be sampled at their shared edges.
            let fov = 2 * atan(Float(size) / Float(size - 2)) * 180 / .pi
            scene.setCamera(.init(eye: eye, target: eye + face.forward, fov: fov), up: face.up)
            photos.append(try rgba(try await scene.render(settle: 3)))
            progress(Double(i + 1) / 7)
        }
        let captured = photos
        let job = Task.detached(priority: .userInitiated) {
            let data = try stitch(captured, faceSize: size, width: width)
            try Task.checkCancellation()
            try data.write(to: url, options: .atomic)
        }
        try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
        progress(1)
    }

    nonisolated private static func rgba(_ image: CGImage) throws -> Data {
        var raw = Data(count: image.width * image.height * 4)
        let success = raw.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard success else { throw RenderError.renderFailed }
        return raw
    }

    nonisolated private static func stitch(_ images: [Data], faceSize: Int, width: Int) throws -> Data {
        let height = width / 2
        let cube = Self.cube
        let radius = Float(faceSize - 2) / 2
        let headings = (0..<width).map { (Float($0) + 0.5) / Float(width) * 2 * Float.pi - Float.pi }
        let horizontal = headings.map { (sin($0), cos($0)) }
        let sources = images.map { [UInt8]($0) }
        var output = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            if y.isMultiple(of: 32) { try Task.checkCancellation() }
            let angle = (.pi / 2) - (Float(y) + 0.5) / Float(height) * .pi
            let latitude = sin(angle), flat = cos(angle)
            for x in 0..<width {
                let ray = SIMD3(flat * horizontal[x].0, latitude, -flat * horizontal[x].1)
                let magnitudes = abs(ray)
                let index: Int
                if magnitudes.x >= magnitudes.y && magnitudes.x >= magnitudes.z { index = ray.x >= 0 ? 0 : 1 }
                else if magnitudes.y >= magnitudes.z { index = ray.y >= 0 ? 2 : 3 }
                else { index = ray.z >= 0 ? 4 : 5 }
                let face = cube[index]
                let forward = simd_dot(face.forward, ray)
                let sx = Float(faceSize) / 2 + simd_dot(face.right, ray) / forward * radius - 0.5
                let sy = Float(faceSize) / 2 - simd_dot(face.up, ray) / forward * radius - 0.5
                let xx = min(faceSize - 2, max(0, Int(sx))), yy = min(faceSize - 2, max(0, Int(sy)))
                let ax = sx - Float(xx), ay = sy - Float(yy)
                let a = (yy * faceSize + xx) * 4, b = a + faceSize * 4
                let dst = (y * width + x) * 4
                for channel in 0..<3 {
                    let low = Float(sources[index][a + channel]) * (1 - ax) + Float(sources[index][a + 4 + channel]) * ax
                    let high = Float(sources[index][b + channel]) * (1 - ax) + Float(sources[index][b + 4 + channel]) * ax
                    output[dst + channel] = UInt8(min(255, max(0, low + (high - low) * ay)))
                }
            }
        }
        let bytes = NSMutableData()
        guard let provider = CGDataProvider(data: Data(output) as CFData),
              let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { throw RenderError.renderFailed }
        let metadata = CGImageMetadataCreateMutable()
        CGImageMetadataRegisterNamespaceForPrefix(metadata, "http://ns.google.com/photos/1.0/panorama/" as CFString, "GPano" as CFString, nil)
        let tags = [
            "ProjectionType": "equirectangular", "UsePanoramaViewer": "True",
            "FullPanoWidthPixels": String(width), "FullPanoHeightPixels": String(height),
            "CroppedAreaImageWidthPixels": String(width), "CroppedAreaImageHeightPixels": String(height),
            "CroppedAreaLeftPixels": "0", "CroppedAreaTopPixels": "0"
        ]
        for (key, value) in tags { CGImageMetadataSetValueWithPath(metadata, nil, "GPano:\(key)" as CFString, value as CFString) }
        CGImageDestinationAddImageAndMetadata(dest, img, metadata, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw RenderError.renderFailed }
        return bytes as Data
    }
}

struct PanoramaSheet: View {
    let project: Project
    let camera: OrbitCamera
    @Environment(\.dismiss) private var dismiss
    @State private var width = 4096
    @State private var progress = 0.0
    @State private var task: Task<Void, Never>?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export 360° Panorama").font(.title2.bold())
            Text("Render a spherical JPEG from the current camera position. Use Walk mode first to place the panorama at eye level.").fixedSize(horizontal: false, vertical: true)
            Picker("Size", selection: $width) {
                Text("2048 × 1024").tag(2048)
                Text("4096 × 2048").tag(4096)
                Text("8192 × 4096").tag(8192)
            }.disabled(task != nil)
            if task != nil { ProgressView(value: progress) }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button(task == nil ? "Done" : "Cancel") { if let task { task.cancel() } else { dismiss() } }
                Button("Export…", action: save).keyboardShortcut(.defaultAction).disabled(task != nil)
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        panel.nameFieldStringValue = project.name + " Panorama.jpg"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        camera.frame(project)
        let eye = camera.eye
        progress = 0
        message = ""
        task = Task {
            defer { task = nil }
            do {
                try await PanoramaExport.write(project, eye: eye, width: width, to: url) { progress = $0 }
                ProjectMediaStore.shared.add(projectId: project.id, copying: url, kind: .photo, width: width, height: width / 2)
                message = "Saved " + url.lastPathComponent
            } catch is CancellationError {
                message = "Export canceled."
            } catch {
                message = "Couldn’t export the panorama. " + error.localizedDescription
            }
        }
    }
}
