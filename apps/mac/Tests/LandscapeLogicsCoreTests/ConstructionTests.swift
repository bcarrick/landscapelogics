import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct ConstructionTests {
    func sample() throws -> Project {
        try Project.decode(try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/Sample-Backyard.landscapelogics.json", withExtension: nil)!))
    }

    @Test func pagesRoundTripAndDefaultsAreStable() throws {
        var p = Project.new()
        #expect(p.pageList.map(\.id) == p.pageList.map(\.id))
        var pages = p.pageList
        pages.append(Project.sectionPage())
        p.pageList = pages
        #expect(p.pageList.count == 3)
        #expect(p.pageList[2].blocks.count == 2)
        #expect(p.pageList[2].blocks[1].props["index"] == .number(1))
    }

    @Test func pageResizeScalesBlocks() {
        var pg = Project.sitePlanPage()
        let before = pg.blocks[0]
        pg.resize(size: "arch-d")
        #expect(abs(pg.blocks[0].w - before.w * 36 / 17) < 1e-9)
        #expect(abs(pg.blocks[0].h - before.h * 24 / 11) < 1e-9)
        pg.resize(orientation: "portrait")
        #expect(pg.inches == (24, 36))
    }

    @Test func markupMovesWithTranslate() {
        let m = Markup.make(.dimension, layer: "dim", points: [Vec2(0, 0), Vec2(3, 4)])
        let moved = m.translated(dx: 1, dy: 2)
        guard case .other(_, let raw) = moved else { Issue.record("not markup"); return }
        #expect(Markup.points(raw) == [Vec2(1, 2), Vec2(4, 6)])
        #expect(moved.bounds == Rect2(minX: 1, minY: 2, maxX: 4, maxY: 6))
        let sec = SectionLine(a: Vec2(0, 0), b: Vec2(10, 0), label: "A").object.translated(dx: 0, dy: 5)
        #expect(SectionLine(sec)?.a == Vec2(0, 5))
    }

    @Test func sectionCutsTheDeckAndHouse() throws {
        var p = try sample()
        // A north-south line through the deck and the house.
        p.objects.append(SectionLine(a: Vec2(2, 14), b: Vec2(2, -15), label: "B").object)
        let site = SiteModel(p)
        let prof = try #require(SectionProfile.compute(p.sectionLines.last!, project: p, site: site))
        #expect(abs(prof.length - 29) < 1e-9)
        let labels = Set(prof.spans.compactMap(\.label))
        #expect(labels.contains("deck"))
        #expect(labels.contains("house"))
        #expect(prof.zMax > prof.zMin)
        for s in prof.spans { #expect(s.top.count == s.bottom.count) }
    }

    @Test func dxfExportParsesBack() throws {
        var p = try sample()
        p.objects.append(Markup.make(.text, layer: "text", points: [Vec2(1, 1)], text: "NEW SOD"))
        let text = DXF.export(p)
        #expect(text.hasPrefix("0\nSECTION"))
        #expect(text.hasSuffix("EOF\n"))
        let d = try DXF.parse(text)
        #expect(d.units == .feet)
        #expect(d.texts.contains { $0.text == "NEW SOD" })
        // The property line comes back at the site's size, in feet.
        let prop = try #require(d.shapes.first { $0.layer == "PROPERTY" })
        let b = try #require(Rect2(prop.points.map(\.vec)))
        #expect(abs(b.width - 80) < 0.01)
        #expect(d.shapes.contains { $0.layer == "PLANTS" && $0.closed })
    }

    @Test func dxfImportsLwpolylineArcAndText() throws {
        let dxf = """
        0
        SECTION
        2
        HEADER
        9
        $INSUNITS
        70
        6
        0
        ENDSEC
        0
        SECTION
        2
        ENTITIES
        0
        LWPOLYLINE
        8
        LOT
        70
        1
        10
        0
        20
        0
        10
        20
        20
        0
        10
        20
        20
        10
        10
        0
        20
        10
        0
        ARC
        8
        0
        10
        5
        20
        5
        40
        2
        50
        0
        51
        270
        0
        MTEXT
        10
        1
        20
        1
        40
        0.5
        1
        {\\fArial;LOT 12}\\PBLOCK 3
        0
        ENDSEC
        0
        EOF
        """
        let d = try DXF.parse(dxf)
        #expect(d.units == .meters)
        #expect(d.shapes.count == 2)
        #expect(d.shapes[0].closed && d.shapes[0].points.count == 4)
        #expect(d.shapes[1].points.count == 4) // 270° split into three arcs
        #expect(d.texts.first?.text == "LOT 12\nBLOCK 3")
        let objs = DXF.objects(d, units: .meters, center: Vec2(0, 0), asHardscape: true)
        #expect(objs.filter { $0.type == "hardscape" }.count == 1)
        #expect(objs.filter { $0.type == "markup" }.count == 2)
        let lot = try #require(objs.first { $0.type == "hardscape" }?.bounds)
        #expect(abs(lot.width - 20) < 1e-9 && abs(lot.center.x) < 3)
    }

    @Test func dxfRejectsGarbage() {
        #expect(throws: DXF.ParseError.self) { try DXF.parse("not a dxf") }
    }
}
