import Foundation
import Testing
@testable import LandscapeLogicsCore

/// Net area of rings (outer CCW positive, holes CW negative).
private func netArea(_ rings: [[Vec2]]) -> Double { rings.reduce(0) { $0 + Polygon.signedArea($1) } }

@Suite struct OffsetTests {
    let square = [Vec2(0, 0), Vec2(4, 0), Vec2(4, 4), Vec2(0, 4)]

    @Test func squareOutwardMiter() {
        let r = Offset.polygon(square, by: 1)
        #expect(r.count == 1)
        #expect(abs(netArea(r) - 36) < 1e-9)
        #expect(r[0].count == 4)
    }

    @Test func squareInward() {
        let r = Offset.polygon(square, by: -1)
        #expect(r.count == 1)
        #expect(abs(netArea(r) - 4) < 1e-9)
        // Clockwise input is treated the same.
        #expect(abs(netArea(Offset.polygon(square.reversed(), by: -1)) - 4) < 1e-9)
    }

    @Test func squareOutwardRoundAndSquare() {
        let round = Offset.polygon(square, by: 1, join: .round)
        // 16 + 4*4*1 + pi, minus the chord error of the arc polygon.
        #expect(abs(netArea(round) - (32 + .pi)) < 0.01)
        let sq = Offset.polygon(square, by: 1, join: .square)
        // Corners cut at distance 1 from each vertex: each corner loses (1 - (sqrt2 - 1))^2... check directly.
        let cut = 36 - 4 * pow(sqrt(2) - 1, 2) / 2 * 2
        #expect(abs(netArea(sq) - cut) < 1e-9, "square join area \(netArea(sq)) vs \(cut)")
    }

    @Test func miterLimitSquaresSharpCorners() {
        let tri = [Vec2(0, 0), Vec2(10, 0), Vec2(10, 1)] // about 5.7 degree corner at the origin
        let r = Offset.polygon(tri, by: 0.5, miterLimit: 4)
        let box = Rect2(r.flatMap { $0 })!
        #expect(box.minX > -0.5 * 4 - 1e-9)
    }

    @Test func collapsingInwardOffsetIsEmpty() {
        #expect(Offset.polygon(square, by: -2.0001).isEmpty)
        #expect(Offset.polygon(square, by: -5).isEmpty)
    }

    @Test func concaveOffsetsSplitAndMerge() {
        // Dumbbell: two 4x4 squares joined by a 1-wide bridge. Shrinking by 0.6 cuts the bridge.
        let db = [Vec2(0, 0), Vec2(4, 0), Vec2(4, 1.5), Vec2(6, 1.5), Vec2(6, 0), Vec2(10, 0), Vec2(10, 4), Vec2(6, 4),
                  Vec2(6, 2.5), Vec2(4, 2.5), Vec2(4, 4), Vec2(0, 4)]
        let shrunk = Offset.polygon(db, by: -0.6)
        #expect(shrunk.count == 2)
        #expect(abs(netArea(shrunk) - 2 * 2.8 * 2.8) < 1e-9)
        // U shape grown until the notch closes leaves one outer ring (the notch is narrower than 2d).
        let u = RoofShapes.uShape
        let grown = Offset.polygon(u, by: 2.5)
        #expect(grown.count == 1)
        #expect(abs(netArea(grown) - 17 * 15) < 1e-9)
    }

    @Test func strokeOfLPolyline() {
        let l = [Vec2(0, 0), Vec2(5, 0), Vec2(5, 3)]
        // Centered: exactly length * width. One-sided: the inner side loses w^2 at the corner,
        // the outer side gains it.
        let w = 0.3
        for (align, want) in [(Offset.StrokeAlign.center, 8 * w), (.left, 8 * w - w * w), (.right, 8 * w + w * w)] {
            let r = Offset.stroke(l, closed: false, width: w, align: align)
            #expect(r.count == 1)
            #expect(abs(netArea(r) - want) < 1e-9, "\(align): \(netArea(r))")
        }
        let round = Offset.stroke(l, closed: false, width: 0.3, join: .round)
        #expect(abs(netArea(round) - 8 * 0.3) < 0.01)
    }

    @Test func strokeLeftSideIsLeftOfTravel() {
        let r = Offset.stroke([Vec2(0, 0), Vec2(10, 0)], closed: false, width: 1, align: .left)
        let box = Rect2(r[0])!
        #expect(abs(box.minY) < 1e-12 && abs(box.maxY - 1) < 1e-12)
    }

    @Test func closedStrokeMakesARing() {
        let r = Offset.stroke(square, closed: true, width: 0.5)
        #expect(r.count == 2)
        #expect(abs(netArea(r) - (4.5 * 4.5 - 3.5 * 3.5)) < 1e-9)
        #expect(r.filter { Polygon.signedArea($0) < 0 }.count == 1)
        // Coping on the outside of a CCW pool edge: right side.
        let c = Offset.stroke(square, closed: true, width: 0.5, align: .right)
        #expect(abs(netArea(c) - (25 - 16)) < 1e-9)
    }

    @Test func zigzagStrokeOverlapsResolve() {
        // A hairpin: the two legs' strokes overlap, so the area is less than length * width.
        let r = Offset.stroke([Vec2(0, 0), Vec2(10, 0), Vec2(0, 0.2)], closed: false, width: 0.5)
        #expect(!r.isEmpty)
        #expect(netArea(r) < 20 * 0.5)
        #expect(netArea(r) > 10 * 0.5)
    }

    @Test func booleans() {
        let a = [Vec2(0, 0), Vec2(4, 0), Vec2(4, 4), Vec2(0, 4)]
        let b = [Vec2(2, 2), Vec2(6, 2), Vec2(6, 6), Vec2(2, 6)]
        #expect(abs(netArea(PolygonBoolean.union([a], [b])) - 28) < 1e-9)
        #expect(abs(netArea(PolygonBoolean.intersection([a], [b])) - 4) < 1e-9)
        #expect(abs(netArea(PolygonBoolean.difference([a], [b])) - 12) < 1e-9)
        // Shared edge merges into one ring.
        let c = [Vec2(4, 0), Vec2(8, 0), Vec2(8, 4), Vec2(4, 4)]
        let u = PolygonBoolean.union([a], [c])
        #expect(u.count == 1 && u[0].count == 4)
        // A hole.
        let inner = [Vec2(1, 1), Vec2(3, 1), Vec2(3, 3), Vec2(1, 3)]
        let d = PolygonBoolean.difference([a], [inner])
        #expect(d.count == 2 && abs(netArea(d) - 12) < 1e-9)
        // Touching at a corner stays two rings.
        let e = PolygonBoolean.union([a], [[Vec2(4, 4), Vec2(6, 4), Vec2(6, 6), Vec2(4, 6)]])
        #expect(e.count == 2)
    }
}
