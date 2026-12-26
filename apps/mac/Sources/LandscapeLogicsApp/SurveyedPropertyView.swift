import AppKit
import LandscapeLogicsCore
import RealityKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum PhotoReconstruction {
    static func build(from folder: URL, progress: (Double) -> Void) async throws -> ImportedModel {
        guard PhotogrammetrySession.isSupported else { throw ToolError("This Mac doesn’t support RealityKit Object Capture.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LandscapeLogics-Reconstruction-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("reconstruction.usdz")
        var config = PhotogrammetrySession.Configuration()
        config.featureSensitivity = .high
        config.sampleOrdering = .unordered
        config.ignoreBoundingBox = true
        let session = try PhotogrammetrySession(input: folder, configuration: config)
        let updates = session.outputs
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            try session.process(requests: [.modelFile(url: destination, detail: .medium)])
            for try await update in updates {
                try Task.checkCancellation()
                switch update {
                case .requestProgress(_, let fraction): progress(fraction)
                case .requestError(_, let error): throw error
                case .processingCancelled: throw CancellationError()
                case .processingComplete:
                    return try await ModelConversion.readUSDZ(destination, name: folder.lastPathComponent)
                default: break
                }
            }
            throw ToolError("Object Capture finished without returning a model.")
        }, onCancel: { session.cancel() })
    }
}

struct SurveyedPropertySheet: View {
    let project: Project
    let model: EditorModel?
    let edit: (String, (inout Project) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var asset: ImportedModel?
    @State private var detectedWidth = 1.0
    @State private var error = ""
    @State private var reconstruction: Task<Void, Never>?
    @State private var progress = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Surveyed Property Detail").font(.title2.bold())
            Text("Apply field-measured openings and identified plants, or place a site scan calibrated to a measured width.")
            HStack {
                Button("Import Field Survey…", action: importSurvey)
                Button("Import Site Scan…", action: scan)
                Button("Reconstruct Photos…", action: reconstruct).disabled(!PhotogrammetrySession.isSupported)
            }.disabled(reconstruction != nil)
            if reconstruction != nil { ProgressView(value: progress) { Text("Reconstructing surface geometry") } }
            if let asset {
                LabeledContent("Model", value: asset.name)
                LengthField(label: "Measured model width", value: detectedWidth, units: project.units) { detectedWidth = max(0.05, $0) }
                Button("Place Measured Model") { place(asset) }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Spacer()
                Button(reconstruction == nil ? "Done" : "Cancel Reconstruction") {
                    if let reconstruction { reconstruction.cancel() } else { dismiss() }
                }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 505)
            .onDisappear { reconstruction?.cancel() }
    }

    private func importSurvey() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            let evidence = try JSONDecoder().decode(PropertyEvidence.self, from: Data(contentsOf: file))
            var result = project
            try evidence.apply(to: &result)
            edit("Apply Field Survey") { $0 = result }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func scan() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ModelConversion.extensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let file = panel.url else { return }
        reconstruction = Task {
            defer { reconstruction = nil }
            do { set(try await ModelConversion.load(file)) } catch { self.error = error.localizedDescription }
        }
    }

    private func reconstruct() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Choose overlapping photographs from the same capture session."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        progress = 0
        error = ""
        reconstruction = Task {
            defer { reconstruction = nil }
            do {
                let result = try await PhotoReconstruction.build(from: folder) { progress = $0 }
                set(result)
            } catch is CancellationError {
                error = "Reconstruction canceled."
            } catch { self.error = error.localizedDescription }
        }
    }

    private func set(_ model: ImportedModel) {
        asset = model
        detectedWidth = max(0.05, model.size[0])
        error = ""
    }

    private func place(_ asset: ImportedModel) {
        let site = project.site
        var item = Factory.item(asset.id, x: site.x+site.width/2, y: site.y+site.depth/2)
        item.name = asset.name
        item.modelAsset = asset.id
        item.modelSize = asset.size
        item.scale = detectedWidth/max(0.001, asset.size[0])
        edit("Place Surveyed Model") { p in
            p.importedModels = (p.importedModels ?? [:]).merging([asset.id: asset]) { _, new in new }
            p.objects.append(.item(item))
        }
        model?.selection = item.id
        dismiss()
    }
}
