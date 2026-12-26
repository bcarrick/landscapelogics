// Wavefront OBJ + MTL from the export scene, for apps that import OBJ without add-ons (Unity,
// Blender, SketchUp, Rhino and most others). OBJ has no instancing or scene graph, so every
// node's transform is applied and shared meshes are written once per use. Units are meters,
// Y up, like the scene. Materials use the common MTL fields plus the PBR extension (Pr, Pm,
// map_Pr) that Blender reads; tiling is baked into the texture coordinates.

import Foundation
import simd

public enum OBJ {
    public struct File: Equatable {
        public var path: String
        public var data: Data
    }

    /// The files for an export: `<name>.obj`, `<name>.mtl` and the textures they use.
    /// `bakeTint` returns a copy of a color texture multiplied by a material's tint (linear RGB)
    /// in the same format, so importers that ignore the MTL color still show the right color;
    /// without it the original texture is used. `alphaMask` returns a grayscale PNG of a
    /// texture's alpha (gray and alpha both carry it) for cutout maps: importers differ on which
    /// channel of `map_d` they read, and some read green, which a red leaf texture barely has.
    public static func export(_ scene: USDZ.Scene, name: String,
                              bakeTint: ((USDZ.Texture, SIMD3<Float>) -> Data?)? = nil,
                              alphaMask: ((USDZ.Texture) -> Data?)? = nil) -> [File] {
        var w = Writer(scene: scene, bakeTint: bakeTint, alphaMask: alphaMask)
        let base = fileName(name)
        w.obj.append("# Landscape Logics for Mac export: \(scene.name)\n# Units: meters. Up: +Y. North: -Z.\nmtllib \(base).mtl\n")
        w.walk(scene.root, matrix_identity_float4x4)
        return [File(path: "\(base).obj", data: Data(w.obj.utf8)), File(path: "\(base).mtl", data: Data(w.mtl().utf8))] + w.textureFiles
    }

    /// A file-system-safe base name.
    static func fileName(_ s: String) -> String {
        let cleaned = s.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        let out = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return out.isEmpty ? "Design" : out
    }

    /// Texture coordinates after the material's tiling (same convention as the scene: v up).
    static func uv(_ t: SIMD2<Float>, _ m: USDZ.Material) -> SIMD2<Float> {
        var p = t * m.uvScale
        if m.uvRotation != 0 {
            let a = m.uvRotation * .pi / 180
            p = SIMD2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a))
        }
        return p + m.uvOffset
    }

    struct Writer {
        let scene: USDZ.Scene
        let bakeTint: ((USDZ.Texture, SIMD3<Float>) -> Data?)?
        let alphaMask: ((USDZ.Texture) -> Data?)?
        var obj = ""
        var vCount = 0, vtCount = 0, vnCount = 0
        var usedMaterials: [Int] = []
        var materialSeen: Set<Int> = []
        var textureFiles: [File] = []
        var texturePaths: [String: String] = [:]
        var names: [String: Int] = [:]

        init(scene: USDZ.Scene, bakeTint: ((USDZ.Texture, SIMD3<Float>) -> Data?)?, alphaMask: ((USDZ.Texture) -> Data?)?) {
            self.scene = scene
            self.bakeTint = bakeTint
            self.alphaMask = alphaMask
            obj.reserveCapacity(1 << 20)
        }

        mutating func walk(_ n: USDZ.Node, _ parent: simd_float4x4) {
            let m = parent * n.transform
            var meshes = n.meshes
            if let p = n.prototype, p < scene.prototypes.count { meshes += scene.prototypes[p].meshes }
            if !meshes.isEmpty {
                let base = USDZ.primName(n.name == "geo" ? "object" : n.name)
                let k = names[base, default: 0]
                names[base] = k + 1
                obj.append("o \(k == 0 ? base : "\(base)_\(k)")\n")
                for mesh in meshes { write(mesh, m) }
            }
            for c in n.children { walk(c, m) }
        }

        mutating func write(_ mesh: USDZ.Mesh, _ m: simd_float4x4) {
            guard !mesh.indices.isEmpty, !mesh.points.isEmpty else { return }
            let mat = scene.materials[mesh.material]
            if materialSeen.insert(mesh.material).inserted { usedMaterials.append(mesh.material) }
            let nm = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                   SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                   SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)).inverse.transpose
            // A mirroring transform flips the winding; swap two corners to keep faces outward.
            let flip = simd_determinant(nm) < 0
            for p in mesh.points {
                let q = m * SIMD4(p, 1)
                obj.append("v \(USDZ.num(q.x, scale: 10_000)) \(USDZ.num(q.y, scale: 10_000)) \(USDZ.num(q.z, scale: 10_000))\n")
            }
            let hasUV = mesh.uvs.count == mesh.points.count
            let hasN = mesh.normals.count == mesh.points.count
            if hasUV {
                for t in mesh.uvs {
                    let u = OBJ.uv(t, mat)
                    obj.append("vt \(USDZ.num(u.x, scale: 10_000)) \(USDZ.num(u.y, scale: 10_000))\n")
                }
            }
            if hasN {
                for n in mesh.normals {
                    let q = simd_normalize(nm * n)
                    obj.append("vn \(USDZ.num(q.x, scale: 1000)) \(USDZ.num(q.y, scale: 1000)) \(USDZ.num(q.z, scale: 1000))\n")
                }
            }
            obj.append("usemtl M\(mesh.material)\n")
            func ref(_ i: UInt32) -> String {
                let v = vCount + Int(i) + 1
                switch (hasUV, hasN) {
                case (true, true): return "\(v)/\(vtCount + Int(i) + 1)/\(vnCount + Int(i) + 1)"
                case (true, false): return "\(v)/\(vtCount + Int(i) + 1)"
                case (false, true): return "\(v)//\(vnCount + Int(i) + 1)"
                case (false, false): return "\(v)"
                }
            }
            var i = 0
            while i + 2 < mesh.indices.count {
                let a = mesh.indices[i], b = mesh.indices[i + 1], c = mesh.indices[i + 2]
                obj.append(flip ? "f \(ref(a)) \(ref(c)) \(ref(b))\n" : "f \(ref(a)) \(ref(b)) \(ref(c))\n")
                i += 3
            }
            vCount += mesh.points.count
            if hasUV { vtCount += mesh.points.count }
            if hasN { vnCount += mesh.points.count }
        }

        /// A grayscale cutout mask for a texture, once, or nil without a mask maker.
        mutating func mask(_ index: Int) -> String? {
            guard index < scene.textures.count, let alphaMask else { return nil }
            let key = "mask|\(index)"
            if let p = texturePaths[key] { return p }
            let t = scene.textures[index]
            guard let data = alphaMask(t) else { return nil }
            let stem = ((t.path as NSString).lastPathComponent as NSString).deletingPathExtension
            let path = "textures/\(stem)_alpha.png"
            textureFiles.append(File(path: path, data: data))
            texturePaths[key] = path
            return path
        }

        /// Adds a texture file once and returns its path.
        mutating func texture(_ index: Int, tint: SIMD3<Float>? = nil) -> String? {
            guard index < scene.textures.count else { return nil }
            let t = scene.textures[index]
            let ext = (t.path as NSString).pathExtension
            let stem = ((t.path as NSString).lastPathComponent as NSString).deletingPathExtension
            if let tint, tint != SIMD3(repeating: 1), let bakeTint {
                let key = "\(index)|\(Int(tint.x * 1000)),\(Int(tint.y * 1000)),\(Int(tint.z * 1000))"
                if let p = texturePaths[key] { return p }
                if let data = bakeTint(t, tint) {
                    let path = "textures/\(stem)_\(texturePaths.count).\(ext)"
                    textureFiles.append(File(path: path, data: data))
                    texturePaths[key] = path
                    return path
                }
            }
            let key = "\(index)"
            if let p = texturePaths[key] { return p }
            let path = "textures/\(stem).\(ext)"
            textureFiles.append(File(path: path, data: t.data))
            texturePaths[key] = path
            return path
        }

        mutating func mtl() -> String {
            var s = "# Landscape Logics for Mac materials\n"
            for i in usedMaterials {
                let m = scene.materials[i]
                s += "\nnewmtl M\(i)\n"
                var colorMap: String?
                if let t = m.colorTexture { colorMap = texture(t, tint: m.color) }
                // With the tint baked into the texture, the color is white so it isn't applied twice.
                let kd = colorMap != nil && bakeTint != nil ? SIMD3<Float>(1, 1, 1) : m.color
                s += "Kd \(USDZ.num(kd.x, scale: 1000)) \(USDZ.num(kd.y, scale: 1000)) \(USDZ.num(kd.z, scale: 1000))\n"
                s += "Ka 0 0 0\nKs 0.04 0.04 0.04\n"
                s += "Ns \(USDZ.num(pow(1 - m.roughness, 2) * 1000, scale: 10))\n"
                s += "Pr \(USDZ.num(m.roughness, scale: 1000))\nPm \(USDZ.num(m.metallic, scale: 1000))\n"
                if m.emissive != .zero { s += "Ke \(USDZ.num(m.emissive.x, scale: 1000)) \(USDZ.num(m.emissive.y, scale: 1000)) \(USDZ.num(m.emissive.z, scale: 1000))\n" }
                s += "d \(USDZ.num(m.opacity, scale: 1000))\nillum 2\n"
                if let c = colorMap {
                    s += "map_Kd \(c)\n"
                    if m.textureAlpha, let t = m.colorTexture { s += "map_d \(mask(t) ?? c)\n" }
                }
                if let t = m.roughnessTexture, let p = texture(t) { s += "map_Pr \(p)\n" }
                if let t = m.normalTexture, let p = texture(t) { s += "map_Bump -bm 1 \(p)\n" }
            }
            return s
        }
    }
}
