import Foundation
import Testing
@testable import LandscapeLogicsCore

/// The landscape-first capture: plant IDs, walls as numbered edges, the context.md order and prompt
/// (from the shared engine), and importing structured plant and facade evidence. The camera model, line of sight
/// and yard zones moved to the shared engine with their tests (packages/studio tests/unit/captureExtras.test.ts).
@Suite struct CaptureRealismTests {
    func report() -> PropertyReport {
        var r = PropertyReport(address: "1 Test Lane", resolvedAddress: "1 Test Lane", lat: 43.2, lon: -77.5, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        r.footprint = [[-10, -6], [10, -6], [10, 6], [-10, 6]]
        r.stats = FootprintStats.compute([Vec2(-10, -6), Vec2(10, -6), Vec2(10, 6), Vec2(-10, 6)])
        r.street = SiteFeature(kind: "street", name: "Test Lane", distanceM: 20, bearingDeg: 180)
        var l = LidarSummary(survey: "T", tiles: [], radiusM: 60, pointCount: 1, classes: [:], groundZ: 100, terrainRangeM: 2, building: nil,
                             trees: [LidarTree(x: 0, y: 25, heightM: 20, crownRadiusM: 6, onLot: false),
                                     LidarTree(x: 8, y: -14, heightM: 12, crownRadiusM: 4, onLot: true),
                                     LidarTree(x: -3, y: -12, heightM: 5, crownRadiusM: 2, onLot: true)],
                             shrubs: [LidarShrub(x: 0, y: 9, areaM2: 4, heightM: 1.5, lengthM: 2), LidarShrub(x: 4, y: -7, areaM2: 3, heightM: 1, lengthM: 2)],
                             files: [])
        l.assignPlantIDs()
        r.lidar = l
        return r
    }

    @Test func plantIDsPutTheLotFirstThenNearest() {
        let l = report().lidar!
        #expect(l.trees.map(\.id) == ["T1", "T2", "T3"])
        #expect(l.trees[0].x == -3 && l.trees[1].x == 8 && l.trees[2].onLot == false)
        #expect(l.shrubs?.map(\.id) == ["S1", "S2"])
        #expect(l.shrubs?[0].x == 4)
    }

    @Test func wallsFollowTheFootprintEdgesAndFaceOutward() {
        let walls = report().walls()
        #expect(walls.count == 4)
        // Edge 0 runs west to east along the south side, which faces the street to the south.
        #expect(walls[0].name == "E0" && abs(walls[0].length - 20) < 1e-9)
        #expect(abs(walls[0].facesDeg - 180) < 1e-6 && walls[0].side == "front")
        #expect(abs(walls[1].facesDeg - 90) < 1e-6 && walls[1].side == "side")
        #expect(walls[2].side == "back")
    }

    @Test func contextPutsTheLandscapeFirst() {
        var r = report()
        var tree = CapturedImage(file: "street-level/trees/T2_whole.jpg", source: "Google Street View", kind: "street", description: "T2: the whole tree")
        tree.plantID = "T2"
        var ruler = CapturedImage(file: "street-level/closeups/pano1_front_ruler.jpg", source: "Google Street View", kind: "street", description: "ruler", key: true)
        ruler.walls = [0]
        r.images = [
            CapturedImage(file: "3d-orbit/a.jpg", source: "Apple Maps 3D Flyover", kind: "orbit", description: "orbit", key: true),
            CapturedImage(file: "aerial/esri_top_down_annotated.jpg", source: "Esri", kind: "aerial", description: "annotated", key: true),
            tree, ruler,
            CapturedImage(file: "aerial/plants_numbered.jpg", source: "Landscape Logics", kind: "aerial", description: "plants", key: true),
        ]
        let md = r.contextMarkdown()
        func at(_ s: String) -> Int { md.range(of: s).map { md.distance(from: md.startIndex, to: $0.lowerBound) } ?? Int.max }
        #expect(at("## MCP instructions") < at("## How to build this property"))
        #expect(at("## How to build this property") < at("## Images to attach"))
        #expect(at("## Images to attach") < at("## Landscape"))
        #expect(at("## Landscape") < at("## Yard"))
        #expect(at("## Yard") < at("## House"))
        #expect(md.contains("| T2 | front yard"))
        #expect(md.contains("`street-level/trees/T2_whole.jpg`"))
        #expect(md.contains("| E0 | (-10.0, -6.0) | (10.0, -6.0) | 20.0 m | 180° south | front | `street-level/closeups/pano1_front_ruler.jpg` |"))
        #expect(md.contains("those walls' `_ruler` photos"))
        #expect(md.contains("Walls E0 start with no windows or doors"))
        #expect(md.contains("`place_plants`") && !md.contains("Blender"))
        #expect(md.contains("## MCP instructions"))
        #expect(md.contains("call `get_design` and verify the project"))
        #expect(md.contains("Never edit the project JSON"))
        // The companion prompt is short; the build steps live in context.md.
        #expect(r.capturePrompt() == "Follow context.md and build this property through MCP")
        #expect(md.contains("Build this property in Landscape Logics now"))
        #expect(md.contains("Landscape Logics tools"))
        #expect(md.contains("`place_plants`"))
        #expect(!md.contains("Don't change the design yet"))
        #expect(!r.capturePrompt().contains("Claude"))
        #expect(!md.contains("Claude prompt"))
        #expect(!md.contains("## Image index") && !md.contains("Google Earth"))
        let start = r.startImages().map(\.file)
        #expect(start.prefix(3) == ["aerial/plants_numbered.jpg", "street-level/trees/T2_whole.jpg", "street-level/closeups/pano1_front_ruler.jpg"])
        #expect(start.contains("3d-orbit/a.jpg"))
    }

    @Test func ruledWallsStartBareForTheAssistant() throws {
        var r = report()
        var ruler = CapturedImage(file: "street-level/closeups/pano1_front_ruler.jpg", source: "Google Street View", kind: "street", description: "ruler")
        ruler.walls = [0]
        r.images = [ruler]
        let p = try CaptureImport.project(from: r)
        guard case .house(let h)? = p.objects.first(where: { if case .house = $0 { return true } else { return false } }) else { Issue.record("No house"); return }
        #expect(!h.openings.contains { $0.edge == 0 })
        #expect(h.openings.contains { $0.edge == 2 })
    }

    @Test func surveyMatchesSpeciesByNameAndKeepsUnsurveyedWalls() throws {
        var project = try CaptureImport.project(from: report())
        guard let hi = project.objects.firstIndex(where: { if case .house = $0 { return true } else { return false } }),
              case .house(let before) = project.objects[hi] else { Issue.record("No house"); return }
        let backWindows = before.openings.filter { $0.edge == 2 }
        #expect(!backWindows.isEmpty)
        #expect(project.objects.contains { if case .plant(let p) = $0 { return p.name == "T1 (species to confirm)" } else { return false } })
        let json = """
        {"source": "assistant from the capture photos", "replaceEstimatedPlants": true,
         "plants": [{"id": "T1", "species": "Acer rubrum 'October Glory'", "location": {"x": -3, "y": -12}, "height": 5, "spread": 4}],
         "facade": {"edges": [0], "openings": [{"id": "E0-door", "edge": 0, "offset": 6, "width": 0.95, "height": 2.05, "sill": 0, "kind": "door"},
                                               {"id": "E0-garage", "edge": 0, "offset": 15, "width": 4.9, "height": 2.1, "sill": 0, "kind": "garage"}]}}
        """
        let survey = try JSONDecoder().decode(PropertyEvidence.self, from: Data(json.utf8))
        try survey.apply(to: &project)
        guard case .house(let after) = project.objects[hi] else { Issue.record("No house"); return }
        #expect(after.openings.filter { $0.edge == 0 }.map(\.kind).sorted() == ["door", "garage"])
        #expect(after.openings.filter { $0.edge == 2 } == backWindows)
        let plants = project.objects.compactMap { if case .plant(let p) = $0 { return p } else { return nil } }
        #expect(plants.count == 1)
        #expect(plants.first?.species == "red-maple" && plants.first?.name == "T1 Red Maple")
        #expect(PropertyEvidence.species("Sugar Maple")?.id == "sugar-maple")
        #expect(PropertyEvidence.species("not a plant") == nil)
    }
}
