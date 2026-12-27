import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct TerrainTests {
    @Test func flatByDefault() {
        let site = SiteModel(Project.new())
        #expect(site.terrain.isFlat)
        #expect(abs(site.terrain.heightAt(3, 4)) < 1e-6)
        #expect(TerrainBuilder.panelSummary(Project.new().terrain, units: .imperial) == "Flat")
    }

    @Test func panelSummaryUsesGisRelief() {
        var p = Project.new()
        let heights: [Float] = [0, 0.3, 0.6, 1.5]
        p.terrain.gis = GridData(nx: 2, ny: 2, data: TerrainEdit.encodeF32(heights))
        let summary = TerrainBuilder.panelSummary(p.terrain, units: .metric)
        #expect(summary.contains("relief"))
        #expect(summary != "Flat")
        p.terrain.slope.enabled = true
        #expect(TerrainBuilder.panelSummary(p.terrain, units: .metric) == "Sloped")
    }

    @Test func slopeDropsAcrossLot() {
        var p = Project.new()
        _ = try? AgentTools.run("set_terrain", args: .object(["slope": .object(["downhill": .string("south"), "drop": .number(4)])]), project: &p)
        let t = SiteModel(p).terrain
        let north = t.heightAt(0, p.site.y + p.site.depth), south = t.heightAt(0, p.site.y)
        #expect(abs((north - south) - 4 * FT) < 0.05)
        #expect(north > south)
    }

    @Test func elevationPointRaisesGround() {
        var p = Project.new()
        p.objects.append(.terrainPoint(Factory.terrainPoint(x: 0, y: 0, elevation: 1.5)))
        let t = SiteModel(p).terrain
        #expect(abs(t.heightAt(0, 0) - 1.5) < 0.05)
        #expect(abs(t.heightAt(10, 10)) < 0.05)
    }

    @Test func levelPatioCutsSlope() {
        var p = Project.new()
        _ = try? AgentTools.run("set_terrain", args: .object(["slope": .object(["downhill": .string("south"), "drop": .number(6)])]), project: &p)
        var patio = Factory.hardscape(Factory.rect(cx: 0, cy: 0, width: 6, depth: 6), kind: .patio)
        patio.followTerrain = false
        p.objects.append(.hardscape(patio))
        let site = SiteModel(p)
        let top = site.hardscapeTop(patio)
        // Ground under the patio is graded to just below its top, everywhere inside.
        #expect(abs(site.terrain.heightAt(0, 2.5) - (top - 0.03)) < 0.05)
        #expect(abs(site.terrain.heightAt(0, -2.5) - (top - 0.03)) < 0.05)
        // A plant on the patio sits on its surface.
        #expect(abs(site.surfaceAt(1, 1) - top) < 1e-6)
    }

    @Test func contoursAppearOnSlope() {
        var p = Project.new()
        _ = try? AgentTools.run("set_terrain", args: .object(["slope": .object(["downhill": .string("east"), "drop": .number(5)])]), project: &p)
        let c = TerrainBuilder.contours(SiteModel(p).terrain, interval: 1 * FT)
        #expect(c.count >= 4)
        #expect(c.allSatisfy { !$0.segments.isEmpty })
    }
}

@Suite struct TerrainEditTests {
    @Test func raiseAndLower() {
        var p = Project.new()
        let f0 = SiteModel(p).terrain
        TerrainEdit.sculpt(&p, mode: "raise", points: TerrainEdit.dabs([Vec2(0, 0), Vec2(2, 0)], radius: 2), radius: 2, strength: 1, field: f0, flattenTarget: 0)
        let f1 = SiteModel(p).terrain
        #expect(f1.heightAt(1, 0) > 0.1)
        #expect(abs(f1.heightAt(10, 10)) < 1e-6)
        TerrainEdit.sculpt(&p, mode: "flatten", points: Array(repeating: Vec2(1, 0), count: 30), radius: 3, strength: 1, field: f1, flattenTarget: 0)
        #expect(abs(SiteModel(p).terrain.heightAt(1, 0)) < f1.heightAt(1, 0) * 0.2)
        // The project still round-trips.
        #expect((try? Project.decode(try! p.encoded())) == p)
    }

    @Test func paintRegionsLayerAndErase() {
        var p = Project.new()
        TerrainEdit.paint(&p, material: "mulch-brown", points: [Vec2(0, 0), Vec2(4, 0)], radius: 1, strength: 1)
        TerrainEdit.paint(&p, material: "gravel-pea", points: [Vec2(2, 0)], radius: 0.8, strength: 1)
        var regions = TerrainEdit.paintRegions(p)
        #expect(regions.map(\.material) == ["mulch-brown", "gravel-pea"])
        let mulch = regions[0].rings.reduce(0) { $0 + Polygon.signedArea($1) }
        #expect(mulch < 4 * 2 + .pi - 1.5) // the gravel disc was cut out of the mulch
        TerrainEdit.paint(&p, material: "__erase__", points: [Vec2(2, 0)], radius: 0.9, strength: 1)
        regions = TerrainEdit.paintRegions(p)
        #expect(regions.map(\.material) == ["mulch-brown"])
    }
}
