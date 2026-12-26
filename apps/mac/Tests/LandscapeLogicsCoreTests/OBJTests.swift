import Foundation
import simd
import Testing
@testable import LandscapeLogicsCore

@Suite struct OBJTests {
    @Test func flattensInstancesAndWritesMaterials() throws {
        var scene = USDZTests().sampleScene()
        // Untinted textures (white) are used as they are.
        scene.materials[0].color = [1, 1, 1]
        scene.materials[1].color = [1, 1, 1]
        var baked: [SIMD3<Float>] = []
        let files = OBJ.export(scene, name: "Back \"Yard\"!", bakeTint: { t, tint in baked.append(tint); return Data("tinted \(t.path)".utf8) })
        #expect(files.map(\.path).prefix(2) == ["Back__Yard.obj", "Back__Yard.mtl"])
        let obj = try #require(String(data: files[0].data, encoding: .utf8))
        let lines = obj.split(separator: "\n")
        // Ground quad plus three trees, each a quad: 16 vertices, 8 triangles.
        #expect(lines.filter { $0.hasPrefix("v ") }.count == 16)
        #expect(lines.filter { $0.hasPrefix("f ") }.count == 8)
        #expect(lines.filter { $0.hasPrefix("o ") }.count == 4)
        #expect(obj.contains("mtllib Back__Yard.mtl"))
        // The third tree sits 2 m east: its first vertex is at x = 2.
        let vs = lines.filter { $0.hasPrefix("v ") }.map { $0.split(separator: " ").dropFirst().compactMap { Double($0) } }
        #expect(vs[12] == [2, 0, 0])
        // Face indices are 1-based and point at the right vertex, uv and normal.
        #expect(lines.contains("f 13/13/13 14/14/14 15/15/15"))
        let mtl = try #require(String(data: files[1].data, encoding: .utf8))
        #expect(mtl.contains("newmtl M0") && mtl.contains("newmtl M1"))
        #expect(mtl.contains("map_Kd textures/t0.jpg"))
        #expect(mtl.contains("map_Bump -bm 1 textures/t1.jpg"))
        // The leaf material is a cutout: its texture is also the alpha map.
        #expect(mtl.contains("map_d textures/t2.png"))
        #expect(files.contains { $0.path == "textures/t2.png" })
        #expect(baked.isEmpty) // white tints aren't baked
        // With a mask maker, cutouts get their own grayscale alpha map.
        let masked = OBJ.export(scene, name: "m", alphaMask: { _ in Data([9]) })
        let mtl2 = try #require(String(data: masked[1].data, encoding: .utf8))
        #expect(mtl2.contains("map_d textures/t2_alpha.png"))
        #expect(masked.contains { $0.path == "textures/t2_alpha.png" && $0.data == Data([9]) })
    }

    @Test func tilingIsBakedIntoTextureCoordinates() {
        var m = USDZ.Material()
        m.uvScale = [0.5, 0.25]
        m.uvOffset = [0.1, 0]
        #expect(OBJ.uv([2, 4], m) == [1.1, 1])
    }

    @Test func tintedTexturesAreBakedOnceAndColorIsWhite() throws {
        var scene = USDZTests().sampleScene()
        scene.materials[0].color = [0.2, 0.5, 0.1]
        scene.materials[1].color = [1, 1, 1]
        var calls = 0
        let files = OBJ.export(scene, name: "x", bakeTint: { _, _ in calls += 1; return Data([1, 2, 3]) })
        let mtl = try #require(String(data: files[1].data, encoding: .utf8))
        #expect(calls == 1)
        #expect(mtl.contains("map_Kd textures/t0_0.jpg"))
        #expect(mtl.contains("Kd 1 1 1"))
        // Without a baker the tint stays in Kd.
        let plain = OBJ.export(scene, name: "x")
        #expect(String(data: plain[1].data, encoding: .utf8)!.contains("Kd 0.2 0.5 0.1"))
    }
}
