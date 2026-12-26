import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct GeometryTests {
    @Test func quarterCircleArc() {
        // bulge 0.4142 (tan(22.5 deg)) is a 90 degree arc.
        let a = PathMath.arcInfo(Vec2(0, 0), Vec2(10, 0), tan(.pi / 8))!
        #expect(abs(a.r - 10 / sqrt(2)) < 1e-9)
        #expect(abs(abs(a.sweep) - .pi / 2) < 1e-9)
        let len = PathMath.segLength(Vec2(0, 0), Vec2(10, 0), tan(.pi / 8))
        #expect(abs(len - a.r * .pi / 2) < 1e-9)
    }

    @Test func tessellatesClosedRectWithoutRepeat() {
        let pts = Factory.rect(cx: 0, cy: 0, width: 4, depth: 2)
        let t = PathMath.tessellate(pts, closed: true)
        #expect(t.count == 4)
        #expect(abs(Polygon.area(t) - 8) < 1e-9)
        #expect(Polygon.contains(t, Vec2(1, 0.5)))
        #expect(!Polygon.contains(t, Vec2(3, 0)))
    }

    @Test func triangulatesConcavePolygon() {
        let l: [Vec2] = [Vec2(0, 0), Vec2(4, 0), Vec2(4, 1), Vec2(1, 1), Vec2(1, 4), Vec2(0, 4)]
        let tris = Polygon.triangulate(l)
        #expect(tris.count == 12)
        var area = 0.0
        for i in stride(from: 0, to: tris.count, by: 3) { area += Polygon.area([l[tris[i]], l[tris[i + 1]], l[tris[i + 2]]]) }
        #expect(abs(area - 7) < 1e-9)
    }

    @Test func catalogsLoad() {
        #expect(Catalog.shared.plants.count == 403)
        #expect(Catalog.shared.items.count == 220)
        #expect(Catalog.shared.materials.count == 270)
        #expect(Catalog.shared.plant("red-maple")?.height == 18)
        #expect(Catalog.shared.material("grass-lawn") != nil)
    }
}

@Suite struct LengthFormatTests {
    @Test func parsesImperialAndMetric() {
        #expect(abs(LengthFormat.parse("12'6\"", units: .imperial)! - (12 * FT + 6 * IN)) < 1e-9)
        #expect(abs(LengthFormat.parse("12' 6", units: .imperial)! - (12 * FT + 6 * IN)) < 1e-9)
        #expect(abs(LengthFormat.parse("18in", units: .imperial)! - 18 * IN) < 1e-9)
        #expect(abs(LengthFormat.parse("3.5m", units: .imperial)! - 3.5) < 1e-9)
        #expect(abs(LengthFormat.parse("10", units: .imperial)! - 10 * FT) < 1e-9)
        #expect(abs(LengthFormat.parse("10", units: .metric)! - 10) < 1e-9)
        #expect(LengthFormat.parse("abc", units: .metric) == nil)
    }
    @Test func formats() {
        #expect(LengthFormat.format(10 * FT, units: .imperial) == "10'")
        #expect(LengthFormat.format(12 * FT + 6 * IN, units: .imperial) == "12' 6\"")
        #expect(LengthFormat.format(18 * IN, units: .imperial) == "1' 6\"")
        #expect(LengthFormat.format(3.81, units: .metric) == "3.81 m")
    }
}

@Suite struct HolesTests {
    func triArea(_ r: (points: [Vec2], indices: [Int])) -> Double {
        stride(from: 0, to: r.indices.count, by: 3).reduce(0) { $0 + Polygon.signedArea([r.points[r.indices[$1]], r.points[r.indices[$1 + 1]], r.points[r.indices[$1 + 2]]]) }
    }
    @Test func squareWithHole() {
        let outer = [Vec2(0, 0), Vec2(10, 0), Vec2(10, 10), Vec2(0, 10)]
        let hole = [Vec2(3, 3), Vec2(3, 7), Vec2(7, 7), Vec2(7, 3)]
        let r = Polygon.triangulate(Shape2D(outer: outer, holes: [hole]))
        #expect(abs(triArea(r) - 84) < 1e-9)
    }
    @Test func twoHolesAndGrouping() {
        let outer = [Vec2(0, 0), Vec2(20, 0), Vec2(20, 10), Vec2(0, 10)]
        let h1 = [Vec2(2, 2), Vec2(2, 8), Vec2(8, 8), Vec2(8, 2)]
        let h2 = [Vec2(12, 2), Vec2(12, 8), Vec2(18, 8), Vec2(18, 2)]
        let shapes = Polygon.group([h1, outer, h2])
        #expect(shapes.count == 1 && shapes[0].holes.count == 2)
        let r = Polygon.triangulate(shapes[0])
        #expect(abs(triArea(r) - (200 - 72)) < 1e-9)
    }
    @Test func copingRingFromOffsets() {
        let outer = PathMath.tessellate(Factory.rect(cx: 0, cy: 0, width: 6, depth: 4), closed: true)
        let inner = Offset.polygon(outer, by: -0.3)
        let ring = Polygon.group([outer] + inner.map { Array($0.reversed()) })
        #expect(ring.count == 1 && ring[0].holes.count == 1)
        #expect(abs(triArea(Polygon.triangulate(ring[0])) - (24 - 5.4 * 3.4)) < 1e-6)
    }
}
