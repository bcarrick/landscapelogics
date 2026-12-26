import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct AdvancedDesignTests {
    @Test func poolProfileIsUsedForDepthAndIntegratedVolume() throws {
        let points = Factory.rect(cx: 0, cy: 0, width: 8, depth: 4)
        var water = WaterFeature(.pool)
        water.grades = [.init(fraction: 0, depth: 1), .init(fraction: 0.5, depth: 1), .init(fraction: 1, depth: 3)]
        let floor = BasinFloor(outline: points.map(\.vec), rim: 0, water: water)
        #expect(abs(floor.depth(x: 0, y: 1) - 2) < 1e-8)
        #expect(abs(floor.volume(in: Shape2D(outer: points.map(\.vec))) - 48) < 1e-6)
        water.glassEdges = [0, 1]
        water.entries = [BasinEntry(kind: .seat, edge: 1)]
        var slab = Factory.water(points, kind: .pool)
        slab.water = water
        let split = PathEdit.insertPoint(.hardscape(slab), onEdge: 0, at: Vec2(0, -2))
        guard case .hardscape(let edited) = split else { Issue.record("Missing pool"); return }
        #expect(edited.water?.glassEdges == [0, 1, 2])
        #expect(edited.water?.entries?.first?.edge == 2)
    }

    @Test func branchedIrrigationReportsFrictionElevationAndDisconnectedHeads() throws {
        func fixture(_ kind: MarkupKind, _ point: Vec2) -> DesignObject {
            Markup.make(kind, layer: "irr", points: [point])
        }
        let head = fixture(.sprinkler, Vec2(15, 0))
        let other = fixture(.sprinkler, Vec2(15, 4))
        let isolated = fixture(.sprinkler, Vec2(3, 30))
        var project = Project.new()
        project.objects = [
            fixture(.irrigationValve, Vec2(0, 0)),
            Markup.make(.irrigationPipe, layer: "irr", points: [Vec2(0, 0), Vec2(10, 0), Vec2(15, 0)]),
            Markup.make(.irrigationPipe, layer: "irr", points: [Vec2(10.025, 0), Vec2(15, 4)]),
            head, other, isolated
        ]
        let output = IrrigationHydraulics.compute(project) { $0.y }
        let low = try #require(output.first { $0.id == head.id }?.pressurePSI)
        let high = try #require(output.first { $0.id == other.id }?.pressurePSI)
        #expect(low < 55 && low - high > 5.6)
        #expect(output.first { $0.id == isolated.id }?.issue == "No supply valve connected")
        project.objects.append(Markup.make(.irrigationPipe, layer: "irr", points: [Vec2(15, 0), Vec2(15, 4)]))
        #expect(IrrigationHydraulics.compute(project) { _ in 0 }.first { $0.id == head.id }?.issue?.contains("Looped") == true)
    }

    @Test func roadAlignmentIsEditableAndRetainsPavementOnRoundTrip() throws {
        let road = try #require(Factory.road(RoadSpec(centerline: [PathPoint(x: 0, y: 0), PathPoint(x: 20, y: 0)])))
        let moved = PathEdit.movePoint(.hardscape(road), index: 1, to: Vec2(20, 5))
        guard case .hardscape(let h) = moved, let spec = h.road else { Issue.record("Missing road"); return }
        #expect(spec.centerline.last?.y == 5)
        #expect(h.points != road.points)
        #expect(spec.markings().count > 3)
        var project = Project.new()
        project.objects = [moved]
        #expect(try Project.decode(project.encoded()) == project)
    }

    @Test func fieldMeasurementsReplaceInferredTreesAndPreserveIdentifiedOnes() throws {
        var project = Project.new()
        var estimate = Factory.plant("red-maple", x: 5, y: 6)
        estimate.estimatedExisting = true
        var measured = Factory.plant("red-maple", x: 5, y: 6)
        measured.estimatedExisting = true
        measured.identifiedBy = "Field inventory"
        project.objects = [.plant(estimate), .plant(measured)]
        let evidence = PropertyEvidence(source: "Updated key", plants: [
            .init(species: "red-maple", location: Vec2(2, 3), height: 9, spread: 4)
        ], replaceEstimatedPlants: true)
        try evidence.apply(to: &project)
        #expect(project.object(id: estimate.id) == nil)
        #expect(project.object(id: measured.id) != nil)
        #expect(project.propertyEvidenceSources == ["Updated key"])
    }

    @Test func measuredFacadePreservesOpeningDimensionsAndRejectsInvalidUpdates() throws {
        var project = Project.new()
        let house = Factory.house(Factory.rect(cx: 0, cy: 0, width: 8, depth: 6))
        project.objects = [.house(house)]
        let surveyed = Factory.rect(cx: 1, cy: 1, width: 10, depth: 7)
        let opening = Factory.opening(kind: "window", edge: 0, offset: 3)
        var evidence = PropertyEvidence(source: "Measured elevations",
                                        facade: .init(houseID: house.id, outline: surveyed, wallHeight: 3, openings: [opening]))
        try evidence.apply(to: &project)
        guard case .house(let updated) = project.objects[0] else { Issue.record("Missing surveyed house"); return }
        #expect(updated.points == surveyed)
        #expect(updated.wallHeight == 3)
        #expect(updated.openings == [opening])
        let before = project
        evidence.facade?.openings?[0].width = 50
        #expect(throws: ToolError.self) { try evidence.apply(to: &project) }
        #expect(project == before)
    }

    @Test func presetsAssignFreshObjectIDsAndImportLibraryAttribution() throws {
        let preset = try #require(DesignPreset.original.first)
        let a = try preset.placed(at: Vec2(13, 20)), b = try preset.placed(at: Vec2(13, 20))
        #expect(Set(a.map(\.id)).isDisjoint(with: Set(b.map(\.id))))
        let bounds = try #require(a.compactMap(\.bounds).reduce(nil as Rect2?) { current, next in current?.union(next) ?? next })
        #expect(hypot(bounds.center.x - 13, bounds.center.y - 20) < 1e-8)
        var project = Project.new()
        let original = PlanSymbol(id: "original-symbol", name: "Test", paths: [[Vec2(0,0), Vec2(1,1)]])
        let library = DesignLibrary(title: "Field office", attribution: "Office drawings", symbols: [original], presets: [preset])
        try library.importInto(&project)
        #expect(project.planSymbols.contains(original))
        #expect(try Project.decode(project.encoded()) == project)
    }

    @Test func workbookUsesVisibleSheetAndReadsSparseCellsAndCachedValues() throws {
        let files = [
            "xl/workbook.xml": """
            <workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
              <sheets><sheet name="Hidden" state="hidden" r:id="hidden"/><sheet name="Survey" r:id="data"/></sheets>
            </workbook>
            """,
            "xl/_rels/workbook.xml.rels": """
            <Relationships><Relationship Id="data" Target="/xl/worksheets/data.xml"/></Relationships>
            """,
            "xl/sharedStrings.xml": """
            <sst><si><t>Easting</t></si><si><r><t>Elev</t></r><r><t>ation</t></r></si></sst>
            """,
            "xl/worksheets/data.xml": """
            <worksheet><sheetData>
              <row><c r="B1" t="s"><v>0</v></c><c r="D1" t="inlineStr"><is><t>Northing</t></is></c><c r="E1" t="s"><v>1</v></c></row>
              <row><c r="B2"><v>0</v></c><c r="D2"><v>0</v></c><c r="E2"><f>2+3</f><v>5</v></c></row>
              <row><c r="B3"><v>10</v></c><c r="D3"><v>6</v></c><c r="E3"><v>12</v></c></row>
              <row><c r="B4"><v>4</v></c><c r="D4"><v>3</v></c><c r="E4"><v>7</v></c></row>
            </sheetData></worksheet>
            """
        ]
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        for (path, contents) in files {
            let file = folder.appendingPathComponent(path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file, atomically: true, encoding: .utf8)
        }
        let workbook = folder.appendingPathComponent("survey.xlsx")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", workbook.path] + files.keys.sorted()
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        let rows = try SurveyWorkbook.rows(workbook)
        #expect(rows[0] == ["", "Easting", "", "Northing", "Elevation"])
        let survey = try SurveyPoints.parse(rows: rows, metersPerUnit: 1)
        #expect(survey.points.count == 3)
        #expect(survey.low == 5 && survey.high == 12)
    }
}
