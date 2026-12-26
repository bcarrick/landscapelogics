import Foundation
import Testing
@testable import LandscapeLogicsCore

// Fixtures/Field-Visit.landscapelogics is the design inside the iOS sample package of the Field visit package spec
// (docs/field-visit-package.md and tests/fixtures/field-visit/ios-practice.zip in the Landscape Logics Field repo). Field for
// iOS wrote it (FieldExport.exportVisitZip) for the
// fictional practice property: a lawn, a bed, an old patio, a measured edge, a tree, a spigot and a slope marker,
// two checklist items and a terrain grid. Field for Android writes the same shape.
@Suite struct FieldDesignTests {
    func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!)
    }

    @Test func fieldDesignOpens() throws {
        let p = try Project.decode(try fixture("Field-Visit.landscapelogics"))
        #expect(p.format == "groundwork")
        #expect(p.name == "Practice property")
        #expect(p.units == .imperial)
        #expect(p.terrain.gis != nil)
        let counts = Dictionary(grouping: p.objects, by: \.type).mapValues(\.count)
        #expect(counts == ["propertyLine": 1, "hardscape": 3, "guide": 2, "plant": 1, "label": 2])
    }

    @Test func fieldValuesWinAndDefaultsFillTheRest() throws {
        let raw = try JSONSerialization.jsonObject(with: try fixture("Field-Visit.landscapelogics")) as! [String: Any]
        let lawnRaw = (raw["objects"] as! [[String: Any]]).first { $0["name"] as? String == "Back lawn" }!
        let firstRaw = (lawnRaw["points"] as! [[String: Double]])[0]

        let p = try Project.decode(try fixture("Field-Visit.landscapelogics"))
        let hardscapes = p.objects.compactMap { if case .hardscape(let h) = $0 { h } else { nil } }
        let lawn = try #require(hardscapes.first { $0.name == "Back lawn" })
        #expect(lawn.kind == .lawn)
        #expect(lawn.points.count == 4)
        #expect(lawn.points[0].x == firstRaw["x"] && lawn.points[0].y == firstRaw["y"])
        #expect(lawn.surface.id == "grass-lawn")
        #expect(hardscapes.first { $0.name == "Old patio" }?.kind == .other)
        #expect(hardscapes.first { $0.name == "Entry bed" }?.surface.id == "mulch-brown")

        let labels = p.objects.compactMap { if case .label(let l) = $0 { l } else { nil } }
        #expect(Set(labels.map(\.text)) == ["Spigot", "Slope"])
        #expect(labels.allSatisfy { $0.show3d })
        let tree = p.objects.compactMap { if case .plant(let pl) = $0 { pl } else { nil } }.first
        #expect(tree?.species == "red-maple")
    }

    @Test func checklistBecomesRevisions() throws {
        let p = try Project.decode(try fixture("Field-Visit.landscapelogics"))
        let crm = try #require(p.crm)
        #expect(crm.stage == .designing)
        #expect(crm.revisions.map(\.title) == ["Back lawn · Drainage issue", "Whole property · Client wants patio"])
        #expect(crm.revisions.map(\.done) == [false, true])
        #expect(crm.revisions.allSatisfy { $0.id.hasPrefix("field-proposal-3125e8c7-ae19-419d-a3c7-2ffd08c10291-") })
    }

    @Test func savedFieldDesignReopens() throws {
        let p = try Project.decode(try fixture("Field-Visit.landscapelogics"))
        let again = try Project.decode(try p.encoded())
        #expect(again.objects.count == p.objects.count)
        #expect(again.crm?.revisions.count == 2)
    }

    @Test func otherIncompleteFilesStillFail() throws {
        // Only Field's slim design is completed; a regular project file with a missing field still fails to open.
        var sample = try JSONSerialization.jsonObject(with: try fixture("Sample-Backyard.landscapelogics.json")) as! [String: Any]
        var terrain = sample["terrain"] as! [String: Any]
        terrain.removeValue(forKey: "base")
        sample["terrain"] = terrain
        #expect(throws: (any Error).self) { try Project.decode(try JSONSerialization.data(withJSONObject: sample)) }

        // Not a Field design either: no format and no info/site.
        let stray = try JSONSerialization.data(withJSONObject: ["version": 1, "objects": []])
        #expect(throws: (any Error).self) { try Project.decode(stray) }
    }
}
