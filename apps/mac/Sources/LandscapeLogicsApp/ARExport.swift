// Exports the design as a 3D model: USDZ for AR Quick Look on iPhone, iPad and Apple Vision Pro
// (previewed on the Mac with Quick Look), GLB for Blender, Unity (with glTFast), Android and the
// web, or OBJ (a folder with the .obj, .mtl and textures) for Unity and other apps without add-ons.

import AppKit
import ImageIO
import Metal
import LandscapeLogicsCore
import QuickLook
import RealityKit
import SwiftUI
import UniformTypeIdentifiers

enum ModelFormat: String, CaseIterable, Identifiable {
    case glb, obj, usdz
    var id: String { rawValue }
    var fileExtension: String { rawValue }
    var contentType: UTType {
        switch self {
        case .usdz: .usdz
        case .glb: UTType(filenameExtension: "glb") ?? .data
        case .obj: .folder
        }
    }
    var label: String {
        switch self {
        case .glb: "GLB (glTF)"
        case .obj: "OBJ"
        case .usdz: "USDZ"
        }
    }
    var useFor: String {
        switch self {
        case .glb: "Blender: File > Import > glTF 2.0. Unity: add the free glTFast package (Window > Package Manager > Unity Registry), then drag the file into Assets. Also web viewers and Android AR. Keeps materials, leaf cutouts and shared plant meshes, so files stay small."
        case .obj: "Saves a folder with the .obj, .mtl and textures. Unity: drag the folder into Assets, no packages needed. Blender: File > Import > Wavefront (.obj). Most other 3D apps open it too. Larger files, since every plant is written out in full; in Unity, set leaf materials to Cutout."
        case .usdz: "AR Quick Look on iPhone, iPad and Apple Vision Pro, Reality Composer, and Blender's USD importer (File > Import > Universal Scene Description)."
        }
    }
}

struct ARExportOptions: Equatable {
    enum Scale: String, CaseIterable, Identifiable {
        case fullSize = "Full size"
        case tabletop = "Tabletop"
        var id: String { rawValue }
    }

    var scale: Scale = .fullSize
    /// Widest side of the site at tabletop scale, in meters.
    var tabletopWidth = 0.9
    var includeHouse = true
    /// Neighboring houses, trees and fences beyond the lot.
    var includeSurroundings = false
}

@MainActor
enum ARExport {
    /// The design as one entity: the site centered on the origin with the ground at the
    /// center of the site at height 0, scaled for the chosen size. No lights, sky or horizon.
    static func entity(_ project: Project, options: ARExportOptions) -> Entity {
        var p = project
        if !options.includeHouse { p.objects.removeAll { $0.type == "house" } }
        let builder = SceneBuilder()
        let design = builder.build(p)
        design.children.first { $0.name == "lights" }?.removeFromParent()
        func strip(_ e: Entity) {
            for c in Array(e.children) {
                if c.name == "apron" || (c.name == "surroundings" && !options.includeSurroundings) { c.removeFromParent() } else { strip(c) }
            }
        }
        strip(design)
        let s = p.site
        let cx = s.x + s.width / 2, cy = s.y + s.depth / 2
        let ground = builder.site.terrain.heightAt(cx, cy)
        design.position = SIMD3(Float(-cx), Float(-ground), Float(cy))
        let root = Entity()
        root.name = sanitized(p.name)
        root.addChild(design)
        if options.scale == .tabletop {
            root.scale = SIMD3(repeating: Float(scaleFactor(p, options)))
        }
        return root
    }

    /// Model units per meter: 1 at full size.
    static func scaleFactor(_ p: Project, _ options: ARExportOptions) -> Double {
        options.scale == .fullSize ? 1 : options.tabletopWidth / max(1, max(p.site.width, p.site.depth))
    }

    /// Writes the USDZ file and returns its size in bytes.
    @discardableResult
    static func write(_ project: Project, to url: URL, options: ARExportOptions = .init(), format: ModelFormat = .usdz,
                      prepare: ((Entity) -> Void)? = nil) async throws -> Int {
        let e = entity(project, options: options)
        prepare?(e)
        let scene = await USDExtractor().scene(from: e, name: project.name.isEmpty ? "Design" : project.name)
        try Task.checkCancellation()
        switch format {
        case .usdz, .glb:
            let data = format == .usdz ? USDZ.package(scene) : GLB.package(scene)
            try data.write(to: url, options: .atomic)
            return data.count
        case .obj:
            // A folder: <name>.obj, <name>.mtl and textures/.
            let files = OBJ.export(scene, name: project.name.isEmpty ? "Design" : project.name, bakeTint: bakeTint, alphaMask: alphaMask)
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.createDirectory(at: url.appendingPathComponent("textures"), withIntermediateDirectories: true)
            var total = 0
            for f in files {
                try f.data.write(to: url.appendingPathComponent(f.path), options: .atomic)
                total += f.data.count
            }
            return total
        }
    }

    /// A grayscale PNG whose gray and alpha both hold the texture's alpha (a cutout mask).
    nonisolated static func alphaMask(_ t: USDZ.Texture) -> Data? {
        guard let src = CGImageSourceCreateWithData(t.data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let buf = ctx.data else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = buf.bindMemory(to: UInt8.self, capacity: w * h * 4)
        // The buffer is premultiplied: gray a at alpha a is stored as a * a / 255, so the saved
        // PNG has both its gray and its alpha equal to the texture's alpha.
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let a = Int(p[i + 3])
            let v = UInt8(a * a / 255)
            p[i] = v; p[i + 1] = v; p[i + 2] = v
        }
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])
    }

    /// A color texture multiplied by a material tint, in the texture's own format. Tints are
    /// linear; the image is sRGB-encoded, so the tint is encoded the same way before multiplying.
    nonisolated static func bakeTint(_ t: USDZ.Texture, _ tint: SIMD3<Float>) -> Data? {
        guard let src = CGImageSourceCreateWithData(t.data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let buf = ctx.data else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        func enc(_ v: Float) -> Float {
            let x = max(0, min(1, v))
            return x <= 0.0031308 ? x * 12.92 : 1.055 * powf(x, 1 / 2.4) - 0.055
        }
        let k = (enc(tint.x), enc(tint.y), enc(tint.z))
        let p = buf.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            p[i] = UInt8(Float(p[i]) * k.0)
            p[i + 1] = UInt8(Float(p[i + 1]) * k.1)
            p[i + 2] = UInt8(Float(p[i + 2]) * k.2)
        }
        guard let out = ctx.makeImage() else { return nil }
        let png = t.path.lowercased().hasSuffix(".png")
        return NSBitmapImageRep(cgImage: out).representation(using: png ? .png : .jpeg, properties: png ? [:] : [.compressionFactor: 0.85])
    }

    /// A temporary file named after the project, for previews and sharing.
    static func temporaryURL(_ project: Project) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Landscape Logics AR", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(fileName(project))
    }

    static func fileName(_ project: Project, format: ModelFormat = .usdz) -> String {
        let n = project.name.trimmingCharacters(in: .whitespaces)
        let base = n.isEmpty ? "Design" : n.replacingOccurrences(of: "/", with: "-")
        return format == .obj ? base + " OBJ" : base + "." + format.fileExtension
    }

    /// USD prim names allow letters, digits and underscores, and can't start with a digit.
    private static func sanitized(_ s: String) -> String {
        var out = String(s.map { $0.isLetter || $0.isNumber ? $0 : "_" })
        if out.isEmpty || out.first!.isNumber { out = "Design_" + out }
        return out
    }
}

/// Export options, Quick Look preview, sharing and saving.
struct ARSheet: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var options = ARExportOptions()
    @State private var file: URL?
    @State private var fileOptions: ARExportOptions?
    @State private var preview: URL?
    @State private var working = false
    @State private var status = ""

    private var fresh: Bool { file != nil && fileOptions == options }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("View in AR").font(.title2.bold())
            Text("Exports the design as a USDZ file. Open it on an iPhone, iPad or Apple Vision Pro to place the design in the real world with AR Quick Look. Send it with AirDrop, Messages or Mail. For Android, the web, Blender and other 3D apps, save a GLB instead.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                Picker("Size", selection: $options.scale) {
                    ForEach(ARExportOptions.Scale.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(sizeNote).font(.caption).foregroundStyle(.secondary)
                Toggle("Include the house", isOn: $options.includeHouse)
                Toggle("Include neighboring houses and trees", isOn: $options.includeSurroundings)
            }
            .formStyle(.grouped)
            .frame(height: 190)
            HStack(spacing: 8) {
                if working { ProgressView().controlSize(.small) }
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            .frame(height: 18)
            HStack {
                Button("Preview") { Task { if let u = await export() { preview = u } } }
                    .disabled(working)
                    .help("Open the exported model in Quick Look on this Mac")
                if fresh, let file {
                    ShareLink(item: file) { Label("Share…", systemImage: "square.and.arrow.up") }
                        .help("Send the USDZ file with AirDrop, Messages or Mail")
                } else {
                    Button { Task { await export() } } label: { Label("Prepare to Share", systemImage: "square.and.arrow.up") }
                        .disabled(working)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save GLB…") { Task { await saveGLB() } }
                    .disabled(working)
                    .help("glTF binary for Android AR (Scene Viewer), the web, Blender and other 3D apps")
                Button("Save USDZ…") { Task { await save() } }.keyboardShortcut(.defaultAction).disabled(working)
            }
        }
        .padding(20)
        .frame(width: 500)
        .quickLookPreview($preview)
    }

    private var sizeNote: String {
        let s = project.site
        if options.scale == .fullSize {
            return "Real-world size: \(LengthFormat.format(s.width, units: project.units)) × \(LengthFormat.format(s.depth, units: project.units)). Best outdoors on the site itself. You can pinch to resize in AR."
        }
        let k = ARExport.scaleFactor(project, options)
        let w = s.width * k, d = s.depth * k
        let fmt = project.units == .imperial ? String(format: "%.0f × %.0f in", w / 0.0254, d / 0.0254) : String(format: "%.0f × %.0f cm", w * 100, d * 100)
        return "About \(fmt) on a table (1:\(Int((1 / k).rounded())))."
    }

    /// Exports to a temporary file unless the current one matches the options.
    @discardableResult
    private func export() async -> URL? {
        if fresh, let file { return file }
        working = true
        status = "Exporting…"
        defer { working = false }
        let url = ARExport.temporaryURL(project)
        do {
            let bytes = try await ARExport.write(project, to: url, options: options)
            file = url
            fileOptions = options
            status = "Ready: \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
            return url
        } catch {
            status = "Export failed: \(error.localizedDescription)"
            return nil
        }
    }

    private func saveGLB() async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [ModelFormat.glb.contentType]
        panel.nameFieldStringValue = ARExport.fileName(project, format: .glb)
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        working = true
        status = "Exporting…"
        defer { working = false }
        do {
            let bytes = try await ARExport.write(project, to: dest, options: options, format: .glb)
            status = "Saved \(dest.lastPathComponent) (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)))"
        } catch {
            status = "Export failed: \(error.localizedDescription)"
        }
    }

    private func save() async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.usdz]
        panel.nameFieldStringValue = ARExport.fileName(project)
        guard panel.runModal() == .OK, let dest = panel.url, let src = await export() else { return }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: src, to: dest)
            status = "Saved \(dest.lastPathComponent)"
        } catch {
            status = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

// MARK: - RealityKit to USD

/// Converts a RealityKit entity tree into a `USDZ.Scene`: meshes, PBR materials and textures
/// read back from the GPU. Meshes shared by several entities (plants, posts) become prototypes.
@MainActor
final class USDExtractor {
    private var scene = USDZ.Scene(name: "Design", root: USDZ.Node(name: "Design"))
    private var materialIndex: [USDZ.Material: Int] = [:]
    private var textureIndex: [String: Int?] = [:]
    private var prototypeIndex: [String: Int] = [:]
    private var meshUses: [ObjectIdentifier: Int] = [:]
    private var textureData: [Data: Int] = [:]
    /// RealityKit can hand out a new wrapper object each time a resource is read, so every
    /// wrapper seen is kept alive until the export ends. That keeps ObjectIdentifiers unique.
    private var retained: [AnyObject] = []
    private let device = MTLCreateSystemDefaultDevice()
    /// Longest side for exported textures.
    var maxTextureSize = 2048
    /// Alpha cutoff for leaf and petal cards.
    var cutoutThreshold: Float = 0.15

    func scene(from root: Entity, name: String) async -> USDZ.Scene {
        scene = USDZ.Scene(name: name, root: USDZ.Node(name: "Design"))
        count(root)
        if let n = await node(root) { scene.root = n }
        scene.root.name = "Design"
        return scene
    }

    private func count(_ e: Entity) {
        if let m = e.components[ModelComponent.self] {
            retained.append(m.mesh)
            meshUses[ObjectIdentifier(m.mesh), default: 0] += 1
        }
        e.children.forEach(count)
    }

    private func node(_ e: Entity) async -> USDZ.Node? {
        guard e.isEnabled else { return nil }
        let n = USDZ.Node(name: e.name.isEmpty ? "node" : e.name, transform: e.transform.matrix)
        if let model = e.components[ModelComponent.self] {
            var mats: [Int] = []
            for m in model.materials { mats.append(await material(m)) }
            if mats.isEmpty { mats = [index(USDZ.Material())] }
            retained.append(model.mesh)
            let id = ObjectIdentifier(model.mesh)
            if meshUses[id, default: 0] > 1 {
                let key = "\(id.hashValue)|\(mats)"
                let p: Int
                if let existing = prototypeIndex[key] {
                    p = existing
                } else {
                    p = scene.prototypes.count
                    scene.prototypes.append(USDZ.Prototype(meshes: meshes(model.mesh, materials: mats)))
                    prototypeIndex[key] = p
                }
                // An instanced prim can't have children of its own, so it gets its own node.
                let geo = USDZ.Node(name: "geo")
                geo.prototype = p
                n.children.append(geo)
            } else {
                n.meshes = meshes(model.mesh, materials: mats)
            }
        }
        for c in e.children {
            if let cn = await node(c) { n.children.append(cn) }
        }
        return n.meshes.isEmpty && n.children.isEmpty ? nil : n
    }

    private func meshes(_ resource: MeshResource, materials: [Int]) -> [USDZ.Mesh] {
        let contents = resource.contents
        var models: [String: MeshResource.Model] = [:]
        for m in contents.models { models[m.id] = m }
        var out: [USDZ.Mesh] = []
        for inst in contents.instances {
            guard let model = models[inst.model] else { continue }
            let t = inst.transform
            let identity = t == matrix_identity_float4x4
            let nt = simd_float3x3(SIMD3(t.columns.0.x, t.columns.0.y, t.columns.0.z), SIMD3(t.columns.1.x, t.columns.1.y, t.columns.1.z), SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z)).inverse.transpose
            for part in model.parts {
                guard let idx = part.triangleIndices?.elements, !idx.isEmpty else { continue }
                var pts = part.positions.elements
                var normals = part.normals?.elements ?? []
                if !identity {
                    pts = pts.map { let v = t * SIMD4($0, 1); return SIMD3(v.x, v.y, v.z) }
                    normals = normals.map { simd_normalize(nt * $0) }
                }
                let mat = materials[min(max(0, part.materialIndex), materials.count - 1)]
                out.append(USDZ.Mesh(points: pts, normals: normals, uvs: part.textureCoordinates?.elements ?? [], indices: idx, material: mat))
            }
        }
        return out
    }

    // MARK: Materials

    private func index(_ m: USDZ.Material) -> Int {
        if let i = materialIndex[m] { return i }
        scene.materials.append(m)
        materialIndex[m] = scene.materials.count - 1
        return scene.materials.count - 1
    }

    private func material(_ any: any RealityKit.Material) async -> Int {
        var m = USDZ.Material()
        if let pb = any as? PhysicallyBasedMaterial {
            m.color = linear(pb.baseColor.tint)
            if let t = pb.baseColor.texture?.resource { m.colorTexture = await texture(t, kind: .color) }
            m.roughness = pb.roughness.scale
            if let t = pb.roughness.texture?.resource { m.roughnessTexture = await texture(t, kind: .data) }
            m.metallic = pb.metallic.scale
            if let t = pb.normal.texture?.resource { m.normalTexture = await texture(t, kind: .data) }
            if case .transparent(let o) = pb.blending { m.opacity = o.scale }
            if let th = pb.opacityThreshold {
                // Viewers build their own averaged mipmaps, which thin cutouts (grass blades,
                // lavender spikes) fade through at a distance. A lower cutoff keeps them.
                m.opacityThreshold = min(th, cutoutThreshold)
                m.textureAlpha = m.colorTexture != nil
                if m.textureAlpha, let t = pb.baseColor.texture?.resource { m.colorTexture = await texture(t, kind: .colorAlpha) }
            }
            m.doubleSided = pb.faceCulling == .none
            let e = linear(pb.emissiveColor.color)
            if pb.emissiveIntensity > 0, e != .zero { m.emissive = e * min(1, pb.emissiveIntensity) }
            let tr = pb.textureCoordinateTransform
            m.uvScale = tr.scale
            m.uvRotation = tr.rotation * 180 / .pi
            m.uvOffset = tr.offset
        } else if let u = any as? UnlitMaterial {
            m.color = linear(u.color.tint)
            m.emissive = m.color
            m.roughness = 1
            if case .transparent(let o) = u.blending { m.opacity = o.scale }
        } else if let s = any as? SimpleMaterial {
            m.color = linear(s.color.tint)
            if case .float(let r) = s.roughness { m.roughness = r }
            if case .float(let v) = s.metallic { m.metallic = v }
        }
        if m.colorTexture == nil { m.textureAlpha = false }
        return index(m)
    }

    private func linear(_ c: NSColor) -> SIMD3<Float> {
        guard let s = c.usingColorSpace(.sRGB) else { return [0.8, 0.8, 0.8] }
        func l(_ v: CGFloat) -> Float {
            let x = Float(v)
            return x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4)
        }
        return [l(s.redComponent), l(s.greenComponent), l(s.blueComponent)]
    }

    // MARK: Textures

    private enum TextureKind: String { case color, colorAlpha, data }

    private func texture(_ t: TextureResource, kind: TextureKind) async -> Int? {
        retained.append(t)
        let key = "\(ObjectIdentifier(t).hashValue)|\(kind.rawValue)"
        if let i = textureIndex[key] { return i }
        var result: Int?
        // Only cutout textures need alpha; everything else is smaller as JPEG.
        let png = kind == .colorAlpha
        if let img = await readBack(t), let data = encode(img, type: png ? .png : .jpeg) {
            if let existing = textureData[data] {
                result = existing
            } else {
                result = scene.textures.count
                scene.textures.append(USDZ.Texture(path: "textures/t\(scene.textures.count).\(png ? "png" : "jpg")", data: data))
                textureData[data] = result
            }
        }
        textureIndex[key] = result
        return result
    }

    /// Copies the texture's top mip level from the GPU into a CGImage, first row in memory at
    /// the top of the image (the same orientation RealityKit samples from).
    private func readBack(_ t: TextureResource) async -> CGImage? {
        guard let device else { return nil }
        let fmt = t.pixelFormat
        let channels: Int, bgra: Bool, srgb: Bool
        switch fmt {
        case .rgba8Unorm: (channels, bgra, srgb) = (4, false, false)
        case .rgba8Unorm_srgb: (channels, bgra, srgb) = (4, false, true)
        case .bgra8Unorm: (channels, bgra, srgb) = (4, true, false)
        case .bgra8Unorm_srgb: (channels, bgra, srgb) = (4, true, true)
        case .r8Unorm: (channels, bgra, srgb) = (1, false, false)
        default: return nil
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: t.width, height: t.height, mipmapped: t.mipmapLevelCount > 1)
        desc.mipmapLevelCount = t.mipmapLevelCount
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .shared
        guard let mt = device.makeTexture(descriptor: desc) else { return nil }
        do { try await t.copy(to: mt) } catch { return nil }
        let w = t.width, h = t.height
        var bytes = [UInt8](repeating: 0, count: w * h * channels)
        mt.getBytes(&bytes, bytesPerRow: w * channels, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let space = channels == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: srgb ? CGColorSpace.sRGB : CGColorSpace.linearSRGB)!
        let info: UInt32 = channels == 1 ? CGImageAlphaInfo.none.rawValue
            : bgra ? CGImageAlphaInfo.first.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            : CGImageAlphaInfo.last.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8 * channels, bytesPerRow: w * channels, space: space,
                                bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return downscaled(img)
    }

    private func downscaled(_ img: CGImage) -> CGImage {
        let longest = max(img.width, img.height)
        guard longest > maxTextureSize else { return img }
        let k = Double(maxTextureSize) / Double(longest)
        let w = max(1, Int(Double(img.width) * k)), h = max(1, Int(Double(img.height) * k))
        let gray = img.colorSpace?.model == .monochrome
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: gray ? CGColorSpaceCreateDeviceGray() : (img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!),
                                  bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? img
    }

    private func encode(_ img: CGImage, type: NSBitmapImageRep.FileType) -> Data? {
        NSBitmapImageRep(cgImage: img).representation(using: type, properties: type == .jpeg ? [.compressionFactor: 0.85] : [:])
    }
}

// MARK: - Export 3D Model sheet

/// File > Export 3D Model: GLB, OBJ or USDZ with the same options as View in AR.
struct Export3DSheet: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var format: ModelFormat = .glb
    @State private var options = ARExportOptions()
    @State private var working = false
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export 3D Model").font(.title2.bold())
            Text("Save the design for Blender, Unity and other 3D apps. Units are meters, Y is up and north is \u{2212}Z; the ground at the center of the site is at the origin. Lights, sky and the horizon are left out.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                Picker("Format", selection: $format) {
                    ForEach(ModelFormat.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(format.useFor).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker("Size", selection: $options.scale) {
                    ForEach(ARExportOptions.Scale.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Include the house", isOn: $options.includeHouse)
                Toggle("Include neighboring houses and trees", isOn: $options.includeSurroundings)
            }
            .formStyle(.grouped)
            .frame(height: 290)
            HStack(spacing: 8) {
                if working { ProgressView().controlSize(.small) }
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
            .frame(height: 18)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") { Task { await save() } }.keyboardShortcut(.defaultAction).disabled(working)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private func save() async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ARExport.fileName(project, format: format)
        if format == .obj {
            panel.message = "Landscape Logics saves a folder with the .obj file, its .mtl materials and the textures."
        } else {
            panel.allowedContentTypes = [format.contentType]
        }
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        working = true
        status = "Exporting…"
        defer { working = false }
        do {
            let bytes = try await ARExport.write(project, to: dest, options: options, format: format)
            status = "Saved \(dest.lastPathComponent) (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)))"
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            status = "Export failed: \(error.localizedDescription)"
        }
    }
}
