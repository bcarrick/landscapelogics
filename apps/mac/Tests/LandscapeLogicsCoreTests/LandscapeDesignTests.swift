import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct LandscapeDesignTests {
    @Test func waterOutlineAndIrrigationSurviveSaveAndExport() throws {
        var project = Project.new()
        var basin = Factory.water(Factory.rect(cx: 0, cy: 0, width: 8, depth: 4), kind: .pool)
        basin.water?.entryEdge = 2
        let split = PathEdit.insertPoint(.hardscape(basin), onEdge: 0, at: Vec2(0, -2))
        if case .hardscape(let splitBasin) = split { #expect(splitBasin.water?.entryEdge == 3) }
        project.objects = [
            .hardscape(basin),
            Markup.make(.irrigationPipe, layer: "irr", points: [Vec2(0, 5), Vec2(3, 5), Vec2(3, 9)]),
            Markup.make(.sprinkler, layer: "irr", points: [Vec2(3, 9)]),
            Markup.make(.irrigationValve, layer: "irr", points: [Vec2(0, 5)])
        ]
        let reopened = try Project.decode(project.encoded())
        #expect(reopened == project)
        let site = SiteModel(reopened)
        let categories = SmartData.compute(reopened, site: site)
        #expect(categories.first { $0.id == "water" }?.rows.first?.values["area"]?.number == 32)
        #expect(categories.first { $0.id == "irrigation" }?.rows.first { $0.id == "irrigationPipe" }?.values["length"]?.number == 7)
        let estimate = SmartData.estimate(reopened, site: site)
        #expect(estimate.contains { $0.key == "water:pool" })
        #expect(estimate.contains { $0.key == "irrigation:sprinkler" })
    }

    @Test func coverageUsesTrueNorthAndSupportsFullCircle() throws {
        let object = Markup.make(.sprinkler, layer: "irr", points: [Vec2(0, 0)])
        guard case .other(_, let raw) = object else { Issue.record("Missing sprinkler"); return }
        let sector = Markup.sprinklerCoverage(raw, north: 90)
        #expect(sector.first == Vec2(0, 0))
        #expect(sector.dropFirst().allSatisfy { $0.x < 0 })
        let circle = Markup.sprinklerCoverage(raw.setting("sweep", .number(360)))
        #expect(circle.count == 72)
        #expect(abs(Polygon.area(circle) - .pi * 9) < 0.1)
    }

    @Test func plantingPreviewPreservesExistingSurveyTreesAndPlacedSize() throws {
        var project = Project.new()
        var plant = Factory.plant("red-maple", x: 1, y: 1)
        plant.scale = 0.25
        #expect(project.plantScale(plant) == 0.25)
        project.env.plantGrowthYears = 12
        #expect(project.plantScale(plant) > 0.5 && project.plantScale(plant) < 1)
        #expect(plant.scale == 0.25)
        plant.estimatedExisting = true
        #expect(project.plantScale(plant) == 0.25)
    }

    @Test func threePointArcAndTangentAreExact() throws {
        let start = Vec2(0, 0), end = Vec2(10, 0), m = Vec2(2, 3)
        let bulge = try #require(PathMath.arcBulge(from: start, through: m, to: end))
        let arc = try #require(PathMath.arcInfo(start, end, bulge))
        #expect(abs(hypot(m.x - arc.center.x, m.y - arc.center.y) - arc.r) < 1e-8)
        let tangent = try #require(PathMath.tangentBulge(from: Vec2(0, 0), to: Vec2(4, 4), tangent: Vec2(1, 0)))
        let quarter = try #require(PathMath.arcInfo(Vec2(0, 0), Vec2(4, 4), tangent))
        #expect(abs(quarter.sweep - .pi / 2) < 1e-8)
        #expect(abs(quarter.center.x) < 1e-8 && abs(quarter.center.y - 4) < 1e-8)
    }

    @Test func surveyReadsNamedColumnsAndFitsSiteWithoutChangingDatum() throws {
        let points = try SurveyPoints.parse("""
            Elevation,Northing,Easting
            100,3010,6010
            102,3010,6020
            104,3020,6020
            102,3020,6010
            """, metersPerUnit: 1)
        var project = Project.new()
        points.apply(to: &project, fitSite: true, centerSurvey: true, normalize: true)
        #expect(project.site.width == 10)
        #expect(project.site.depth == 10)
        let field = SiteModel(project).terrain
        #expect(abs(field.heightAt(project.site.x + 5, project.site.y + 5) - 2) < 0.1)
        #expect(abs(field.heightAt(project.site.x, project.site.y)) < 0.15)
        #expect(throws: ToolError.self) { try SurveyPoints.parse("1,2,bad", metersPerUnit: 1) }
    }
}
