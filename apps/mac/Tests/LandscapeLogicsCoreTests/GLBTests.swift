import Foundation
import simd
import Testing
@testable import LandscapeLogicsCore

@Suite struct GLBTests {
    /// Splits a .glb into its JSON and binary chunks, checking the container on the way.
    func parse(_ d: Data) throws -> (json: [String: Any], bin: Data) {
        let b = [UInt8](d)
        func u32(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16 | Int(b[o + 3]) << 24 }
        #expect(u32(0) == 0x4654_6C67)
        #expect(u32(4) == 2)
        #expect(u32(8) == b.count)
        let jl = u32(12)
        #expect(u32(16) == 0x4E4F_534A)
        #expect(jl % 4 == 0)
        let json = try #require(try JSONSerialization.jsonObject(with: d.subdata(in: 20..<(20 + jl))) as? [String: Any])
        #expect(u32(24 + jl) == 0x004E_4942)
        let bl = u32(20 + jl)
        return (json, d.subdata(in: (28 + jl)..<(28 + jl + bl)))
    }

    @Test func sharesPrototypeMeshesAndEmbedsImages() throws {
        let scene = USDZTests().sampleScene()
        let (json, bin) = try parse(GLB.package(scene))
        let nodes = try #require(json["nodes"] as? [[String: Any]])
        let meshes = try #require(json["meshes"] as? [[String: Any]])
        // Ground mesh plus one shared prototype mesh, referenced by all three trees.
        #expect(meshes.count == 2)
        let refs = nodes.compactMap { $0["mesh"] as? Int }
        #expect(refs.filter { $0 == 1 }.count == 3)
        #expect(nodes.contains { ($0["matrix"] as? [Double])?[12] == 2 })
        let images = try #require(json["images"] as? [[String: Any]])
        #expect(images.map { $0["mimeType"] as? String } == ["image/jpeg", "image/jpeg", "image/png"])
        let materials = try #require(json["materials"] as? [[String: Any]])
        let leaf = try #require(materials.first { $0["alphaMode"] as? String == "MASK" })
        #expect(leaf["alphaCutoff"] as? Double == Double(Float(0.15)))
        #expect(leaf["doubleSided"] as? Bool == true)
        #expect(materials.contains { $0["normalTexture"] != nil })
        // Every buffer view fits in the binary chunk and starts 4-byte aligned.
        for v in try #require(json["bufferViews"] as? [[String: Any]]) {
            let off = try #require(v["byteOffset"] as? Int), len = try #require(v["byteLength"] as? Int)
            #expect(off % 4 == 0 && off + len <= bin.count)
        }
        // Positions carry bounds, as glTF requires.
        let accessors = try #require(json["accessors"] as? [[String: Any]])
        #expect(accessors.contains { ($0["max"] as? [Double]) == [1, 0, 0] })
    }

    @Test func uvsFollowTilingAndFlipToTopLeft() {
        var m = USDZ.Material()
        #expect(GLB.gltfUV([0.25, 0.25], m) == [0.25, 0.75])
        m.uvScale = [0.5, 0.5]
        #expect(GLB.gltfUV([2, 4], m) == [1, -1])
        m.uvScale = [1, 1]
        m.uvRotation = 90
        let r = GLB.gltfUV([1, 0], m)
        #expect(abs(r.x) < 1e-6 && abs(r.y) < 1e-6)
    }
}
