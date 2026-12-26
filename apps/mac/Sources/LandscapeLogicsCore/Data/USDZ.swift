// A small USDZ writer: one USDA layer with UsdPreviewSurface materials, plus textures, packed
// into an uncompressed zip with 64-byte aligned files as the USDZ format requires. Meshes used
// many times (plants) are written once as prototypes and referenced by each instance.

import Foundation
import simd

public enum USDZ {
    public struct Mesh: Equatable {
        public var points: [SIMD3<Float>]
        public var normals: [SIMD3<Float>]
        /// Texture coordinates, origin bottom-left. May be empty.
        public var uvs: [SIMD2<Float>]
        /// Triangles, three indices each.
        public var indices: [UInt32]
        /// Index into the scene's materials.
        public var material: Int

        public init(points: [SIMD3<Float>], normals: [SIMD3<Float>], uvs: [SIMD2<Float>], indices: [UInt32], material: Int) {
            self.points = points
            self.normals = normals
            self.uvs = uvs
            self.indices = indices
            self.material = material
        }
    }

    public struct Material: Hashable {
        /// Linear RGB. Multiplies the color texture when there is one.
        public var color: SIMD3<Float> = [0.8, 0.8, 0.8]
        public var colorTexture: Int?
        /// Uses the color texture's alpha as opacity.
        public var textureAlpha = false
        public var opacity: Float = 1
        /// Cutout threshold for alpha-tested materials such as leaves.
        public var opacityThreshold: Float?
        public var roughness: Float = 0.8
        public var roughnessTexture: Int?
        public var metallic: Float = 0
        public var normalTexture: Int?
        /// Linear RGB.
        public var emissive: SIMD3<Float> = .zero
        public var doubleSided = false
        public var uvScale: SIMD2<Float> = [1, 1]
        /// Degrees, counter-clockwise.
        public var uvRotation: Float = 0
        public var uvOffset: SIMD2<Float> = .zero

        public init() {}

        var hasTextures: Bool { colorTexture != nil || roughnessTexture != nil || normalTexture != nil }
    }

    public struct Texture {
        /// Path inside the package, like "textures/t0.png".
        public var path: String
        public var data: Data
        public init(path: String, data: Data) {
            self.path = path
            self.data = data
        }
    }

    /// A group of meshes written once and referenced by nodes.
    public struct Prototype {
        public var meshes: [Mesh]
        public init(meshes: [Mesh]) { self.meshes = meshes }
    }

    public final class Node {
        public var name: String
        public var transform: simd_float4x4
        public var meshes: [Mesh] = []
        /// Index into the scene's prototypes.
        public var prototype: Int?
        public var children: [Node] = []
        /// Custom properties for glTF ("extras"); Blender's importer turns them into custom properties.
        public var extras: [String: String] = [:]

        public init(name: String, transform: simd_float4x4 = matrix_identity_float4x4) {
            self.name = name
            self.transform = transform
        }
    }

    public struct Scene {
        public var name: String
        public var materials: [Material] = []
        public var textures: [Texture] = []
        public var prototypes: [Prototype] = []
        public var root: Node

        public init(name: String, root: Node) {
            self.name = name
            self.root = root
        }
    }

    // MARK: - Package

    /// The finished .usdz file.
    public static func package(_ scene: Scene) -> Data {
        var files = [(path: "scene.usda", data: usda(scene))]
        files += scene.textures.map { ($0.path, $0.data) }
        return zip(files)
    }

    /// Wraps a Y-up, meter-scale binary stage and keeps its relative asset paths intact.
    public static func package(stage: Data, assets: [(path: String, data: Data)]) -> Data {
        let root = """
        #usda 1.0
        (
            defaultPrim = "Model"
            metersPerUnit = 1
            upAxis = "Y"
        )
        def Xform "Model" (
            prepend references = @scene.usdc@
        ) {}
        """
        return zip([(path: "model.usda", data: Data(root.utf8)), (path: "scene.usdc", data: stage)] + assets)
    }

    /// An uncompressed zip whose file contents all start on 64-byte boundaries.
    static func zip(_ files: [(path: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        for f in files {
            let name = Array(f.path.utf8)
            let crc = crc32(f.data)
            let offset = UInt32(out.count)
            // Pad with an extra field so the data that follows lands on a 64-byte boundary.
            let headerEnd = out.count + 30 + name.count
            var pad = (64 - (headerEnd + 4) % 64) % 64
            if headerEnd % 64 == 0 { pad = -4 }
            var extra = Data()
            if pad >= 0 {
                extra.le16(0x1986)
                extra.le16(UInt16(pad))
                extra.append(Data(count: pad))
            }
            out.le32(0x0403_4B50)
            out.le16(20); out.le16(0); out.le16(0); out.le16(0); out.le16(0x21)
            out.le32(crc); out.le32(UInt32(f.data.count)); out.le32(UInt32(f.data.count))
            out.le16(UInt16(name.count)); out.le16(UInt16(extra.count))
            out.append(contentsOf: name)
            out.append(extra)
            assert(out.count % 64 == 0)
            out.append(f.data)

            central.le32(0x0201_4B50)
            central.le16(20); central.le16(20); central.le16(0); central.le16(0); central.le16(0); central.le16(0x21)
            central.le32(crc); central.le32(UInt32(f.data.count)); central.le32(UInt32(f.data.count))
            central.le16(UInt16(name.count)); central.le16(0); central.le16(0); central.le16(0); central.le16(0)
            central.le32(0); central.le32(offset)
            central.append(contentsOf: name)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        out.le32(0x0605_4B50)
        out.le16(0); out.le16(0)
        out.le16(UInt16(files.count)); out.le16(UInt16(files.count))
        out.le32(UInt32(central.count)); out.le32(cdOffset)
        out.le16(0)
        return out
    }

    private static let crcTable: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { raw in
            for b in raw.bindMemory(to: UInt8.self) { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFF_FFFF
    }

    // MARK: - USDA

    public static func usda(_ scene: Scene) -> Data {
        var w = Writer()
        w.line("#usda 1.0")
        w.line("(")
        w.line("    defaultPrim = \"Root\"")
        w.line("    metersPerUnit = 1")
        w.line("    upAxis = \"Y\"")
        w.line(")")
        w.line("")
        w.open("def Xform \"Root\" (\n    assetInfo = {\n        string name = \(quoted(scene.name))\n    }\n    kind = \"component\"\n)")
        let used = Set(scene.root.allMeshes.map(\.material))
        w.open("def Scope \"Materials\"")
        for i in used.sorted() { material(&w, scene.materials[i], name: "M\(i)", path: "/Root/Materials/M\(i)", textures: scene.textures) }
        w.close()
        if !scene.prototypes.isEmpty {
            // Hidden here; each reference brings the prototype in visible.
            w.open("def Scope \"Prototypes\"")
            w.line("token visibility = \"invisible\"")
            for (i, p) in scene.prototypes.enumerated() {
                let base = "/Root/Prototypes/P\(i)"
                w.open("def Xform \"P\(i)\"")
                let mats = Set(p.meshes.map(\.material)).sorted()
                // Materials live inside the prototype so instanced copies resolve their bindings.
                w.open("def Scope \"Looks\"")
                for m in mats { material(&w, scene.materials[m], name: "M\(m)", path: "\(base)/Looks/M\(m)", textures: scene.textures) }
                w.close()
                for (j, m) in p.meshes.enumerated() { mesh(&w, m, name: "m\(j)", binding: "\(base)/Looks/M\(m.material)", doubleSided: scene.materials[m.material].doubleSided) }
                w.close()
            }
            w.close()
        }
        node(&w, scene.root, scene: scene)
        w.close()
        return w.data
    }

    private static func node(_ w: inout Writer, _ n: Node, scene: Scene) {
        let name = primName(n.name)
        if let p = n.prototype {
            w.open("def Xform \(quoted(name)) (\n    instanceable = true\n    prepend references = </Root/Prototypes/P\(p)>\n)")
        } else {
            w.open("def Xform \(quoted(name))")
        }
        if n.transform != matrix_identity_float4x4 {
            let c = n.transform.columns
            let rows = [c.0, c.1, c.2, c.3].map { "(\(num($0.x)), \(num($0.y)), \(num($0.z)), \(num($0.w)))" }
            w.line("matrix4d xformOp:transform = (\(rows.joined(separator: ", ")))")
            w.line("uniform token[] xformOpOrder = [\"xformOp:transform\"]")
        }
        for (j, m) in n.meshes.enumerated() {
            mesh(&w, m, name: "m\(j)", binding: "/Root/Materials/M\(m.material)", doubleSided: scene.materials[m.material].doubleSided)
        }
        var seen: [String: Int] = [:]
        for c in n.children {
            let base = primName(c.name)
            let k = seen[base, default: 0]
            seen[base] = k + 1
            if k > 0 { c.name = "\(base)_\(k)" }
            node(&w, c, scene: scene)
        }
        w.close()
    }

    private static func mesh(_ w: inout Writer, _ m: Mesh, name: String, binding: String, doubleSided: Bool) {
        w.open("def Mesh \"\(name)\" (\n    prepend apiSchemas = [\"MaterialBindingAPI\"]\n)")
        if doubleSided { w.line("uniform bool doubleSided = 1") }
        w.raw("int[] faceVertexCounts = [")
        w.repeated("3", count: m.indices.count / 3)
        w.raw("]\n")
        w.raw("int[] faceVertexIndices = [")
        w.ints(m.indices)
        w.raw("]\n")
        w.raw("point3f[] points = [")
        w.vec3s(m.points)
        w.raw("]\n")
        if m.normals.count == m.points.count {
            w.raw("normal3f[] normals = [")
            w.vec3s(m.normals, scale: 1000)
            w.endVertexArray()
        }
        if m.uvs.count == m.points.count {
            w.raw("texCoord2f[] primvars:st = [")
            w.vec2s(m.uvs)
            w.endVertexArray()
        }
        w.line("uniform token subdivisionScheme = \"none\"")
        w.line("rel material:binding = <\(binding)>")
        w.close()
    }

    private static func material(_ w: inout Writer, _ m: Material, name: String, path: String, textures: [Texture]) {
        w.open("def Material \"\(name)\"")
        w.line("token outputs:surface.connect = <\(path)/Surface.outputs:surface>")
        w.open("def Shader \"Surface\"")
        w.line("uniform token info:id = \"UsdPreviewSurface\"")
        if m.colorTexture != nil { w.line("color3f inputs:diffuseColor.connect = <\(path)/Color.outputs:rgb>") }
        else { w.line("color3f inputs:diffuseColor = \(tuple(m.color))") }
        if m.roughnessTexture != nil { w.line("float inputs:roughness.connect = <\(path)/Roughness.outputs:r>") }
        else { w.line("float inputs:roughness = \(num(m.roughness))") }
        w.line("float inputs:metallic = \(num(m.metallic))")
        if m.textureAlpha, m.colorTexture != nil { w.line("float inputs:opacity.connect = <\(path)/Color.outputs:a>") }
        else if m.opacity < 1 { w.line("float inputs:opacity = \(num(m.opacity))") }
        if let t = m.opacityThreshold { w.line("float inputs:opacityThreshold = \(num(t))") }
        if m.normalTexture != nil { w.line("normal3f inputs:normal.connect = <\(path)/Normal.outputs:rgb>") }
        if m.emissive != .zero { w.line("color3f inputs:emissiveColor = \(tuple(m.emissive))") }
        w.line("token outputs:surface")
        w.close()
        if m.hasTextures {
            w.open("def Shader \"ST\"")
            w.line("uniform token info:id = \"UsdPrimvarReader_float2\"")
            w.line("string inputs:varname = \"st\"")
            w.line("float2 outputs:result")
            w.close()
            let transformed = m.uvScale != [1, 1] || m.uvRotation != 0 || m.uvOffset != .zero
            if transformed {
                w.open("def Shader \"UV\"")
                w.line("uniform token info:id = \"UsdTransform2d\"")
                w.line("float2 inputs:in.connect = <\(path)/ST.outputs:result>")
                w.line("float2 inputs:scale = (\(num(m.uvScale.x)), \(num(m.uvScale.y)))")
                if m.uvRotation != 0 { w.line("float inputs:rotation = \(num(m.uvRotation))") }
                if m.uvOffset != .zero { w.line("float2 inputs:translation = (\(num(m.uvOffset.x)), \(num(m.uvOffset.y)))") }
                w.line("float2 outputs:result")
                w.close()
            }
            let st = transformed ? "\(path)/UV.outputs:result" : "\(path)/ST.outputs:result"
            func texture(_ shader: String, _ index: Int?, colorSpace: String, scale: SIMD4<Float>? = nil, bias: SIMD4<Float>? = nil, outputs: [String]) {
                guard let index, index < textures.count else { return }
                w.open("def Shader \"\(shader)\"")
                w.line("uniform token info:id = \"UsdUVTexture\"")
                w.line("asset inputs:file = @\(textures[index].path)@")
                w.line("float2 inputs:st.connect = <\(st)>")
                w.line("token inputs:wrapS = \"repeat\"")
                w.line("token inputs:wrapT = \"repeat\"")
                w.line("token inputs:sourceColorSpace = \"\(colorSpace)\"")
                if let scale { w.line("float4 inputs:scale = \(tuple(scale))") }
                if let bias { w.line("float4 inputs:bias = \(tuple(bias))") }
                outputs.forEach { w.line($0) }
                w.close()
            }
            let tint = SIMD4<Float>(m.color.x, m.color.y, m.color.z, 1)
            texture("Color", m.colorTexture, colorSpace: "sRGB", scale: tint == [1, 1, 1, 1] ? nil : tint, outputs: ["float3 outputs:rgb", "float outputs:a"])
            texture("Roughness", m.roughnessTexture, colorSpace: "raw", scale: m.roughness == 1 ? nil : [m.roughness, m.roughness, m.roughness, 1], outputs: ["float outputs:r"])
            texture("Normal", m.normalTexture, colorSpace: "raw", scale: [2, 2, 2, 1], bias: [-1, -1, -1, 0], outputs: ["float3 outputs:rgb"])
        }
        w.close()
    }

    // MARK: - Formatting

    /// USD identifiers: letters, digits and underscores, not starting with a digit.
    static func primName(_ s: String) -> String {
        var out = String(s.unicodeScalars.map { ($0.properties.isAlphabetic && $0.isASCII) || ("0"..."9").contains(Character($0)) ? Character($0) : "_" })
        if out.isEmpty || out.first!.isNumber { out = "_" + out }
        return out
    }

    private static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: " ") + "\""
    }

    static func num(_ f: Float, scale: Double = 100_000) -> String {
        guard f.isFinite else { return "0" }
        let v = (Double(f) * scale).rounded() / scale
        if v == v.rounded(), abs(v) < 1e9 { return String(Int(v)) }
        return String(v)
    }

    private static func tuple(_ v: SIMD3<Float>) -> String { "(\(num(v.x)), \(num(v.y)), \(num(v.z)))" }
    private static func tuple(_ v: SIMD4<Float>) -> String { "(\(num(v.x)), \(num(v.y)), \(num(v.z)), \(num(v.w)))" }

    /// Appends text with indentation by nesting depth.
    struct Writer {
        var bytes: [UInt8] = []
        var depth = 0

        var data: Data { Data(bytes) }

        private mutating func indent() { bytes.append(contentsOf: repeatElement(32, count: depth * 4)) }

        mutating func line(_ s: String) {
            for (i, part) in s.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if i > 0 || !part.isEmpty { indent() }
                bytes.append(contentsOf: part.utf8)
                bytes.append(10)
            }
        }

        /// Appends text without a newline; indents first when starting an array line.
        mutating func raw(_ s: String) {
            if s.hasSuffix("[") { indent() }
            bytes.append(contentsOf: s.utf8)
        }

        /// Closes an array with per-vertex interpolation metadata.
        mutating func endVertexArray() {
            raw("] (\n")
            line("    interpolation = \"vertex\"")
            line(")")
        }

        mutating func open(_ header: String) {
            line(header)
            line("{")
            depth += 1
        }

        mutating func close() {
            depth -= 1
            line("}")
        }

        mutating func repeated(_ s: String, count: Int) {
            for i in 0..<count {
                if i > 0 { bytes.append(contentsOf: ", ".utf8) }
                bytes.append(contentsOf: s.utf8)
            }
        }

        mutating func ints(_ v: [UInt32]) {
            for (i, x) in v.enumerated() {
                if i > 0 { bytes.append(contentsOf: ", ".utf8) }
                bytes.append(contentsOf: String(x).utf8)
            }
        }

        /// `scale` sets the precision: 10_000 keeps 0.1 mm for positions in meters.
        mutating func vec3s(_ v: [SIMD3<Float>], scale: Double = 10_000) {
            for (i, p) in v.enumerated() {
                if i > 0 { bytes.append(contentsOf: ", ".utf8) }
                bytes.append(contentsOf: "(\(USDZ.num(p.x, scale: scale)), \(USDZ.num(p.y, scale: scale)), \(USDZ.num(p.z, scale: scale)))".utf8)
            }
        }

        mutating func vec2s(_ v: [SIMD2<Float>], scale: Double = 10_000) {
            for (i, p) in v.enumerated() {
                if i > 0 { bytes.append(contentsOf: ", ".utf8) }
                bytes.append(contentsOf: "(\(USDZ.num(p.x, scale: scale)), \(USDZ.num(p.y, scale: scale)))".utf8)
            }
        }
    }
}

extension USDZ.Node {
    /// Meshes written inline on this node and its descendants (not prototype meshes).
    var allMeshes: [USDZ.Mesh] { meshes + children.flatMap(\.allMeshes) }
}

private extension Data {
    mutating func le16(_ v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func le32(_ v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}
