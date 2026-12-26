// Binary glTF 2.0 (.glb) from the same export scene as USDZ: one buffer holding geometry and
// JPEG/PNG images, PBR metallic-roughness materials, and meshes shared by instanced nodes.
// glTF is Y-up, meters and right-handed like the scene, so positions need no conversion.

import Foundation
import simd

public enum GLB {
    /// The finished .glb file.
    public static func package(_ scene: USDZ.Scene) -> Data {
        var b = Builder(scene: scene)
        b.build()
        return b.finish()
    }

    /// Maps a scene UV through the material's tiling, then into glTF's top-left origin.
    static func gltfUV(_ uv: SIMD2<Float>, _ m: USDZ.Material) -> SIMD2<Float> {
        var t = uv * m.uvScale
        if m.uvRotation != 0 {
            let a = m.uvRotation * .pi / 180
            t = SIMD2(t.x * cos(a) - t.y * sin(a), t.x * sin(a) + t.y * cos(a))
        }
        t += m.uvOffset
        return SIMD2(t.x, 1 - t.y)
    }

    struct Builder {
        let scene: USDZ.Scene
        var bin = Data()
        var bufferViews: [[String: Any]] = []
        var accessors: [[String: Any]] = []
        var meshes: [[String: Any]] = []
        var nodes: [[String: Any]] = []
        var materials: [[String: Any]] = []
        var images: [[String: Any]] = []
        var textures: [[String: Any]] = []
        var materialIndex: [Int: Int] = [:]
        var textureIndex: [Int: Int] = [:]
        var prototypeMesh: [Int: Int] = [:]

        init(scene: USDZ.Scene) { self.scene = scene }

        mutating func build() {
            let root = node(scene.root)
            nodes[root]["name"] = scene.name
        }

        // MARK: Buffer

        private mutating func view(_ data: Data, target: Int? = nil) -> Int {
            while bin.count % 4 != 0 { bin.append(0) }
            var v: [String: Any] = ["buffer": 0, "byteOffset": bin.count, "byteLength": data.count]
            if let target { v["target"] = target }
            bin.append(data)
            bufferViews.append(v)
            return bufferViews.count - 1
        }

        /// `count` is the number of elements (vertices); `values` may be flattened components.
        private mutating func accessor<T>(_ values: [T], count: Int? = nil, type: String, componentType: Int, target: Int?, minMax: ([Float], [Float])? = nil) -> Int {
            let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
            var a: [String: Any] = ["bufferView": view(data, target: target), "componentType": componentType, "count": count ?? values.count, "type": type]
            if let (mn, mx) = minMax { a["min"] = mn; a["max"] = mx }
            accessors.append(a)
            return accessors.count - 1
        }

        // MARK: Scene graph

        private mutating func node(_ n: USDZ.Node) -> Int {
            let index = nodes.count
            nodes.append(n.extras.isEmpty ? ["name": n.name] : ["name": n.name, "extras": n.extras])
            if n.transform != matrix_identity_float4x4 {
                let c = n.transform.columns
                nodes[index]["matrix"] = [c.0, c.1, c.2, c.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }.map(Double.init)
            }
            if let p = n.prototype, p < scene.prototypes.count {
                if prototypeMesh[p] == nil, let m = mesh(scene.prototypes[p].meshes, name: "P\(p)") { prototypeMesh[p] = m }
                if let m = prototypeMesh[p] { nodes[index]["mesh"] = m }
            } else if let m = mesh(n.meshes, name: n.name) {
                nodes[index]["mesh"] = m
            }
            let children = n.children.map { node($0) }
            if !children.isEmpty { nodes[index]["children"] = children }
            return index
        }

        private mutating func mesh(_ parts: [USDZ.Mesh], name: String) -> Int? {
            var primitives: [[String: Any]] = []
            for m in parts where !m.indices.isEmpty && !m.points.isEmpty {
                let mat = scene.materials[m.material]
                var mn = SIMD3<Float>(repeating: .infinity), mx = SIMD3<Float>(repeating: -.infinity)
                for p in m.points { mn = simd_min(mn, p); mx = simd_max(mx, p) }
                var attributes: [String: Any] = [
                    "POSITION": accessor(m.points.flatMap { [$0.x, $0.y, $0.z] }, count: m.points.count, type: "VEC3", componentType: 5126, target: 34962,
                                         minMax: ([mn.x, mn.y, mn.z], [mx.x, mx.y, mx.z])),
                ]
                if m.normals.count == m.points.count {
                    attributes["NORMAL"] = accessor(m.normals.flatMap { [$0.x, $0.y, $0.z] }, count: m.points.count, type: "VEC3", componentType: 5126, target: 34962)
                }
                if m.uvs.count == m.points.count {
                    attributes["TEXCOORD_0"] = accessor(m.uvs.flatMap { let t = GLB.gltfUV($0, mat); return [t.x, t.y] }, count: m.points.count, type: "VEC2", componentType: 5126, target: 34962)
                }
                primitives.append([
                    "attributes": attributes,
                    "indices": accessor(m.indices, type: "SCALAR", componentType: 5125, target: 34963),
                    "material": material(m.material),
                    "mode": 4,
                ])
            }
            guard !primitives.isEmpty else { return nil }
            meshes.append(["name": name, "primitives": primitives])
            return meshes.count - 1
        }

        // MARK: Materials

        private mutating func material(_ i: Int) -> Int {
            if let m = materialIndex[i] { return m }
            let m = scene.materials[i]
            var pbr: [String: Any] = [
                "baseColorFactor": [m.color.x, m.color.y, m.color.z, m.opacity].map(Double.init),
                "metallicFactor": Double(m.metallic),
                "roughnessFactor": Double(m.roughness),
            ]
            if let t = m.colorTexture.flatMap({ texture($0) }) { pbr["baseColorTexture"] = ["index": t] }
            // A grayscale roughness map carries roughness in green, as glTF expects.
            if let t = m.roughnessTexture.flatMap({ texture($0) }) { pbr["metallicRoughnessTexture"] = ["index": t] }
            var out: [String: Any] = ["name": "M\(i)", "pbrMetallicRoughness": pbr, "doubleSided": m.doubleSided]
            if let t = m.normalTexture.flatMap({ texture($0) }) { out["normalTexture"] = ["index": t] }
            if m.emissive != .zero { out["emissiveFactor"] = [m.emissive.x, m.emissive.y, m.emissive.z].map(Double.init) }
            if m.textureAlpha, let cut = m.opacityThreshold {
                out["alphaMode"] = "MASK"
                out["alphaCutoff"] = Double(cut)
            } else if m.opacity < 1 {
                out["alphaMode"] = "BLEND"
            }
            materials.append(out)
            materialIndex[i] = materials.count - 1
            return materials.count - 1
        }

        private mutating func texture(_ i: Int) -> Int? {
            if let t = textureIndex[i] { return t }
            guard i < scene.textures.count else { return nil }
            let tex = scene.textures[i]
            let png = tex.path.lowercased().hasSuffix(".png")
            images.append(["bufferView": view(tex.data), "mimeType": png ? "image/png" : "image/jpeg"])
            textures.append(["source": images.count - 1, "sampler": 0])
            textureIndex[i] = textures.count - 1
            return textures.count - 1
        }

        // MARK: Output

        mutating func finish() -> Data {
            while bin.count % 4 != 0 { bin.append(0) }
            var json: [String: Any] = [
                "asset": ["version": "2.0", "generator": "Landscape Logics for Mac"],
                "scene": 0,
                "scenes": [["name": scene.name, "nodes": nodes.isEmpty ? [] : [0]]],
                "nodes": nodes,
                "meshes": meshes,
                "accessors": accessors,
                "bufferViews": bufferViews,
                "buffers": [["byteLength": bin.count]],
            ]
            if !materials.isEmpty { json["materials"] = materials }
            if !images.isEmpty {
                json["images"] = images
                json["textures"] = textures
                json["samplers"] = [["magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497]]
            }
            var text = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data("{}".utf8)
            while text.count % 4 != 0 { text.append(0x20) }
            var out = Data()
            out.le32(0x4654_6C67) // "glTF"
            out.le32(2)
            out.le32(UInt32(12 + 8 + text.count + 8 + bin.count))
            out.le32(UInt32(text.count))
            out.le32(0x4E4F_534A) // "JSON"
            out.append(text)
            out.le32(UInt32(bin.count))
            out.le32(0x004E_4942) // "BIN\0"
            out.append(bin)
            return out
        }
    }
}

private extension Data {
    mutating func le32(_ v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}
