import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct PathEditTests {
    func square() -> DesignObject { .hardscape(Factory.hardscape(Factory.rect(cx: 0, cy: 0, width: 4, depth: 4))) }

    @Test func movesInsertsAndDeletesPoints() throws {
        var o = square()
        let first = try #require(o.points?[0])
        o = PathEdit.movePoint(o, index: 0, to: Vec2(first.x - 1, first.y))
        #expect(o.points?[0].x == first.x - 1)
        o = PathEdit.insertPoint(o, onEdge: 1, at: Vec2(9, 9))
        #expect(o.points?.count == 5)
        #expect(o.points?[2].x == 9)
        o = try #require(PathEdit.deletePoint(o, index: 2))
        #expect(o.points?.count == 4)
        o = try #require(PathEdit.deletePoint(o, index: 0))
        #expect(o.points?.count == 3)
        // An outline keeps at least three points; a line keeps two.
        #expect(PathEdit.deletePoint(o, index: 0) == nil)
        let line = DesignObject.wall(Factory.wall([PathPoint(x: 0, y: 0), PathPoint(x: 5, y: 0)]))
        #expect(PathEdit.deletePoint(line, index: 1) == nil)
        #expect(PathEdit.edgeCount(line) == 1)
        #expect(PathEdit.edgeCount(o) == 3)
    }

    @Test func bulgeThroughAPointMakesTheArcPassThroughIt() throws {
        let p0 = Vec2(0, 0), p1 = Vec2(10, 0)
        for m in [Vec2(5, 2), Vec2(5, -3), Vec2(5, 5)] {
            let b = PathEdit.bulge(from: p0, to: p1, through: m)
            var o = DesignObject.wall(Factory.wall([PathPoint(x: 0, y: 0), PathPoint(x: 10, y: 0)]))
            o = PathEdit.setBulge(o, edge: 0, b)
            let mid = try #require(PathEdit.edgeMidpoint(o, edge: 0))
            #expect(abs(mid.x - m.x) < 0.05 && abs(mid.y - m.y) < 0.05, "through \(m): got \(mid)")
        }
        // A point on the chord straightens the edge.
        let o = PathEdit.setBulge(square(), edge: 0, PathEdit.bulge(from: p0, to: p1, through: Vec2(5, 0)))
        #expect(o.points?[0].b == nil)
    }

    @Test func insertingOnAnArcKeepsTheCurve() throws {
        var o = DesignObject.wall(Factory.wall([PathPoint(x: 0, y: 0), PathPoint(x: 10, y: 0)]))
        o = PathEdit.setBulge(o, edge: 0, PathEdit.bulge(from: Vec2(0, 0), to: Vec2(10, 0), through: Vec2(5, 5)))
        let before = PathMath.tessellate(try #require(o.points), closed: false)
        o = PathEdit.insertPoint(o, onEdge: 0, at: Vec2(2, 4.5))
        let pts = try #require(o.points)
        #expect(pts.count == 3)
        // The new point sits on the original semicircle (center (5, 0), radius 5).
        #expect(abs(hypot(pts[1].x - 5, pts[1].y) - 5) < 1e-6)
        let after = PathMath.tessellate(pts, closed: false)
        for p in after { #expect(abs(hypot(p.x - 5, p.y) - 5) < 0.01) }
        #expect(before.count > 2)
    }

    @Test func houseOpeningsAndRoofEdgesFollowTheirEdges() throws {
        var h = Factory.house(Factory.rect(cx: 0, cy: 0, width: 10, depth: 8))
        var door = Factory.opening(kind: "door", edge: 0, offset: 7)
        door.id = "door"
        var window = Factory.opening(kind: "window", edge: 2, offset: 3)
        window.id = "window"
        h.openings = [door, window]
        h.roof.gableEdges = [0, 2]
        h.roof.shedEdge = 3
        let pts = h.points
        // Split edge 0 at 4 m: the door at 7 m moves to the new second half at 3 m.
        let mid = Vec2(pts[0].x + (pts[1].x - pts[0].x) * 0.4, pts[0].y + (pts[1].y - pts[0].y) * 0.4)
        guard case .house(let h2) = PathEdit.insertPoint(.house(h), onEdge: 0, at: mid) else { Issue.record("not a house"); return }
        let d2 = try #require(h2.openings.first { $0.id == "door" })
        #expect(d2.edge == 1 && abs(d2.offset - 3) < 1e-9)
        #expect(h2.openings.first { $0.id == "window" }?.edge == 3)
        #expect(h2.roof.gableEdges == [0, 1, 3])
        #expect(h2.roof.shedEdge == 4)
        // Deleting that point merges the halves again and puts things back.
        guard case .house(let h3)? = PathEdit.deletePoint(.house(h2), index: 1) else { Issue.record("not a house"); return }
        let d3 = try #require(h3.openings.first { $0.id == "door" })
        #expect(d3.edge == 0 && abs(d3.offset - 7) < 1e-9)
        #expect(h3.openings.first { $0.id == "window" }?.edge == 2)
        #expect(h3.roof.gableEdges == [0, 2])
        #expect(h3.roof.shedEdge == 3)
    }
}
