import Foundation
import LandscapeLogicsCore
import RealityKit
import SceneKit.ModelIO

@MainActor
enum ModelConversion {
    static let extensions = ["usdz", "obj", "fbx", "dae", "3ds", "skp", "glb", "gltf"]

    static func load(_ source: URL, blender: URL = ExternalRenderProcess.blender) async throws -> ImportedModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LandscapeLogics-Model-" + UUID().uuidString, isDirectory: true)
        var file = source
        defer { if file != source { try? FileManager.default.removeItem(at: directory) } }
        let format = source.pathExtension.lowercased()
        if format != "usdz" {
            file = directory.appendingPathComponent("model.usdz")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if format == "dae" {
                try convertCollada(source, to: file, in: directory)
            } else {
                guard let script = LandscapeLogicsResources.pathTraceScript else { throw ToolError("The model conversion script is missing.") }
                try await ExternalRenderProcess.runBlender(blender, script: script, arguments: ["convert-model", source.path, file.path],
                                                           directory: directory)
            }
        }
        return try await readUSDZ(file, name: source.deletingPathExtension().lastPathComponent)
    }

    private static func convertCollada(_ source: URL, to file: URL, in directory: URL) throws {
        let options: [SCNSceneSource.LoadingOption: Any] = [
            .convertUnitsToMeters: 1, .convertToYUp: true, .assetDirectoryURLs: [source.deletingLastPathComponent()]
        ]
        let contents = try Data(contentsOf: source)
        guard let scene = SCNSceneSource(data: contents, options: options)?.scene(options: options) else {
            throw ToolError("Landscape Logics couldn’t read the COLLADA scene.")
        }
        let asset = MDLAsset(scnScene: scene)
        let converted = directory.appendingPathComponent("stage", isDirectory: true)
        try FileManager.default.createDirectory(at: converted, withIntermediateDirectories: false)
        let stage = converted.appendingPathComponent("scene.usdc")
        try asset.export(to: stage)
        var assets: [(path: String, data: Data)] = []
        if let entries = FileManager.default.enumerator(at: converted, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) {
            for case let url as URL in entries where url != stage {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink == false else { continue }
                assets.append((String(url.path.dropFirst(converted.path.count + 1)), try Data(contentsOf: url)))
            }
        }
        try USDZ.package(stage: Data(contentsOf: stage), assets: assets).write(to: file)
    }

    static func readUSDZ(_ file: URL, name: String) async throws -> ImportedModel {
        let bytes = try Data(contentsOf: file)
        guard !bytes.isEmpty else { throw ToolError("The model file is empty.") }
        let scene = try await Entity(contentsOf: file)
        let extent = scene.visualBounds(relativeTo: nil).extents
        guard extent.x.isFinite, extent.y.isFinite, extent.z.isFinite, max(extent.x, extent.y, extent.z) > 0.0001 else {
            throw ToolError("The USDZ file has no visible geometry.")
        }
        return ImportedModel(name: name, usdz: bytes, size: [Double(extent.x), Double(extent.y), Double(extent.z)])
    }
}
