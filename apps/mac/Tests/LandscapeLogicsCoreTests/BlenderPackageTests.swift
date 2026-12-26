import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct ZipWriterTests {
    @Test func archivesReadBackAndKeepTheExecutableBit() throws {
        let text = Data(String(repeating: "Landscape Logics ", count: 500).utf8)     // compresses
        let tiny = Data("hi".utf8)                                               // doesn't
        let zip = ZipWriter.archive([.init(path: "pkg/notes.txt", data: text), .init(path: "pkg/run.command", data: tiny, executable: true)])
        let r = try ZipReader(zip)
        let notes = try #require(r.entries.first { $0.name == "pkg/notes.txt" })
        #expect(notes.method == 8 && notes.compressedSize < text.count)
        #expect(try r.contents(of: notes) == text)
        let run = try #require(r.entries.first { $0.name == "pkg/run.command" })
        let runData = try r.contents(of: run)
        #expect(run.method == 0 && runData == tiny)
        // Unix mode 755 in the central directory's external attributes: the name's second appearance is in its
        // central record, which starts 46 bytes before the name.
        let marker = Data("pkg/run.command".utf8)
        let first = try #require(zip.range(of: marker))
        let second = try #require(zip.range(of: marker, options: [], in: first.upperBound..<zip.count))
        let record = second.lowerBound - 46
        let attrs = zip[(record + 38)..<(record + 42)].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(attrs >> 16 == 0o100755)
    }
}

@Suite struct BlenderPackageTests {
    @Test func namesFollowTheWebApp() {
        #expect(BlenderPackage.safeName("480 Aria Ln (rev 2)") == "480-Aria-Ln-rev-2")
        #expect(BlenderPackage.safeName("  ") == "project")
        #expect(BlenderPackage.safeName("Café / Yard") == "Caf-Yard")
    }

    @Test func objectsGoInTheWebAppsCollections() {
        #expect(BlenderPackage.collection(for: .house(Factory.house(Factory.rect(cx: 0, cy: 0, width: 10, depth: 8)))) == "House")
        #expect(BlenderPackage.collection(for: .plant(Factory.plant("acer-rubrum", x: 0, y: 0))) == "Plants")
        #expect(BlenderPackage.collection(for: .item(Factory.item("path-light", x: 0, y: 0))) == "Lighting")
        #expect(BlenderPackage.collection(for: Guides.make(Vec2(0, 0), Vec2(1, 0))) == nil, "plan-only objects stay out")
        let x = BlenderPackage.extras(for: .plant(Factory.plant("acer-rubrum", x: 0, y: 0)), category: "Plants")
        #expect(x["gw_category"] == "Plants" && x["gw_type"] == "plant" && x["gw_species"] == "acer-rubrum")
    }

    @Test func fixtureLightsFollowTheItem() throws {
        var p = Project.new()
        var light = Factory.item("path-light", x: 3, y: 4)
        light.autoElevate = false
        light.elevation = 1
        light.rotation = .pi / 2
        light.scale = 2
        p.objects = [.item(light)]
        let L = try #require(BlenderPackage.fixtureLights(p).first)
        // path-light: a spot 0.47 m up, pointing down; scale 2 puts it 0.94 m above the item's 1 m base.
        #expect(L.kind == "spot" && abs(L.pos.x - 3) < 1e-9 && abs(L.pos.y - 1.94) < 1e-9 && abs(L.pos.z + 4) < 1e-9)
        #expect(L.target.map { abs($0.y - (1.94 - 3)) < 1e-9 } == true, "3 m along the light's direction")
        #expect(L.intensity == 4 && L.color == "#ffd8a8")
        light.light = ItemLight(on: false, color: nil, intensity: nil, tilt: nil)
        p.objects = [.item(light)]
        #expect(BlenderPackage.fixtureLights(p).isEmpty, "switched-off lights are left out")
    }

    @Test func thePackageHasTheWebAppsFiles() throws {
        var p = Project.new(name: "Back Yard")
        p.objects = [.item(Factory.item("path-light", x: 0, y: 0))]
        let sun = BlenderPackage.Sun(direction: SIMD3(0, 1, 0), elevationDeg: 50, azimuthDeg: 180, night: 0)
        let (name, entries) = try BlenderPackage.files(p, glb: Data([1, 2, 3]), ground: 0, sun: sun, collections: ["Lighting": 1])
        #expect(name == "Back-Yard")
        #expect(Set(entries.map(\.path)) == Set(["design.glb", "scene.json", "build_blend.py", "README.txt", "Build-Blend-File.command", "Build-Blend-File.bat"].map { "Back-Yard-blender/" + $0 }))
        #expect(entries.first { $0.path.hasSuffix(".command") }?.executable == true)
        func file(_ suffix: String) -> Data { entries.first { $0.path.hasSuffix(suffix) }?.data ?? Data() }
        let bat = String(decoding: file(".bat"), as: UTF8.self)
        #expect(bat.contains("\r\n") && !bat.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        #expect(!String(decoding: file("README.txt"), as: UTF8.self).contains("{{NAME}}"))
        let parsed = try JSONSerialization.jsonObject(with: file("scene.json"))
        let scene = try #require(parsed as? [String: Any])
        #expect(scene["format"] as? String == "landscapelogics-blender" && scene["version"] as? Int == 1 && scene["blend_name"] as? String == "Back-Yard")
        #expect((scene["sun"] as? [String: Any])?["direction"] as? [Double] == [0, 0, 1], "up in Blender is +z")
        #expect((scene["lights"] as? [[String: Any]])?.count == 1 && (scene["cameras"] as? [[String: Any]])?.count == 1)
        for key in ["project", "exported", "units", "site_center", "site", "lights_on", "aerial", "collections"] { #expect(scene[key] != nil, "\(key)") }
    }
}
