import Foundation
import simd
import Testing
@testable import LandscapeLogicsCore

@Suite struct USDZTests {
    func quad(material: Int) -> USDZ.Mesh {
        USDZ.Mesh(points: [[0, 0, 0], [1, 0, 0], [1, 0, -1], [0, 0, -1]], normals: Array(repeating: [0, 1, 0], count: 4),
                  uvs: [[0, 0], [1, 0], [1, 1], [0, 1]], indices: [0, 1, 2, 0, 2, 3], material: material)
    }

    func sampleScene() -> USDZ.Scene {
        let root = USDZ.Node(name: "Design")
        let ground = USDZ.Node(name: "ground")
        ground.meshes = [quad(material: 0)]
        root.children.append(ground)
        for i in 0..<3 {
            let tree = USDZ.Node(name: "1 tree", transform: simd_float4x4(translation: [Float(i), 0, 0]))
            let geo = USDZ.Node(name: "geo")
            geo.prototype = 0
            tree.children.append(geo)
            root.children.append(tree)
        }
        var scene = USDZ.Scene(name: "Back \"Yard\"", root: root)
        var grass = USDZ.Material()
        grass.colorTexture = 0
        grass.normalTexture = 1
        grass.uvScale = [0.5, 0.5]
        var leaf = USDZ.Material()
        leaf.colorTexture = 2
        leaf.textureAlpha = true
        leaf.opacityThreshold = 0.15
        leaf.doubleSided = true
        scene.materials = [grass, leaf]
        scene.textures = [USDZ.Texture(path: "textures/t0.jpg", data: Data(repeating: 1, count: 100)),
                          USDZ.Texture(path: "textures/t1.jpg", data: Data(repeating: 2, count: 77)),
                          USDZ.Texture(path: "textures/t2.png", data: Data(repeating: 3, count: 5))]
        scene.prototypes = [USDZ.Prototype(meshes: [quad(material: 1)])]
        return scene
    }

    @Test func layerHasStageMetadataMaterialsAndInstances() throws {
        let text = try #require(String(data: USDZ.usda(sampleScene()), encoding: .utf8))
        #expect(text.hasPrefix("#usda 1.0\n"))
        #expect(text.contains("defaultPrim = \"Root\""))
        #expect(text.contains("metersPerUnit = 1"))
        #expect(text.contains("upAxis = \"Y\""))
        #expect(text.contains("string name = \"Back \\\"Yard\\\"\""))
        // Inline meshes bind root materials; prototype meshes bind their own copies.
        #expect(text.contains("rel material:binding = </Root/Materials/M0>"))
        #expect(text.contains("rel material:binding = </Root/Prototypes/P0/Looks/M1>"))
        #expect(!text.contains("def Material \"M1\"\n        {\n            token outputs:surface.connect = </Root/Materials/M1"))
        #expect(text.components(separatedBy: "prepend references = </Root/Prototypes/P0>").count == 4)
        #expect(text.contains("instanceable = true"))
        // Duplicate child names get suffixes and digits can't lead.
        #expect(text.contains("def Xform \"_1_tree\""))
        #expect(text.contains("def Xform \"_1_tree_1\""))
        #expect(text.contains("def Xform \"_1_tree_2\""))
        #expect(text.contains("float inputs:opacity.connect = </Root/Prototypes/P0/Looks/M1/Color.outputs:a>"))
        #expect(text.contains("float inputs:opacityThreshold = 0.15"))
        #expect(text.contains("uniform bool doubleSided = 1"))
        #expect(text.contains("float4 inputs:bias = (-1, -1, -1, 0)"))
        #expect(text.contains("float2 inputs:scale = (0.5, 0.5)"))
        #expect(text.contains("matrix4d xformOp:transform = ((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (2, 0, 0, 1))"))
        #expect(text.contains("int[] faceVertexIndices = [0, 1, 2, 0, 2, 3]"))
        // Braces balance.
        #expect(text.filter { $0 == "{" }.count == text.filter { $0 == "}" }.count)
    }

    @Test func packageIsAnAlignedStoredZip() throws {
        let scene = sampleScene()
        let data = USDZ.package(scene)
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> UInt32 { UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24 }
        var offset = 0
        var names: [String] = []
        while u32(offset) == 0x0403_4B50 {
            #expect(u16(offset + 8) == 0) // stored, not compressed
            let size = Int(u32(offset + 18))
            let nameLen = u16(offset + 26), extraLen = u16(offset + 28)
            let name = String(decoding: bytes[(offset + 30)..<(offset + 30 + nameLen)], as: UTF8.self)
            let start = offset + 30 + nameLen + extraLen
            #expect(start % 64 == 0, "\(name) starts at \(start)")
            #expect(USDZ.crc32(Data(bytes[start..<(start + size)])) == u32(offset + 14))
            names.append(name)
            offset = start + size
        }
        #expect(names == ["scene.usda", "textures/t0.jpg", "textures/t1.jpg", "textures/t2.png"])
        #expect(u32(offset) == 0x0201_4B50) // central directory follows
        #expect(u32(bytes.count - 22) == 0x0605_4B50)
        #expect(u16(bytes.count - 22 + 10) == 4)
    }

    @Test func crcMatchesKnownValue() {
        #expect(USDZ.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test func numbersAreCompact() {
        #expect(USDZ.num(1) == "1")
        #expect(USDZ.num(-0.000001) == "0")
        #expect(USDZ.num(0.123456, scale: 1000) == "0.123")
        #expect(USDZ.num(.nan) == "0")
        #expect(USDZ.primName("plant:red-maple") == "plant_red_maple")
        #expect(USDZ.primName("") == "_")
    }
}

private extension simd_float4x4 {
    init(translation t: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4(t.x, t.y, t.z, 1)
    }
}
