import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct PathPlacementTests {
    @Test func gatesGoInAtTheClickedDistanceAlongTheWall() throws {
        let fence = DesignObject.wall(Factory.wall([PathPoint(x: 0, y: 0), PathPoint(x: 10, y: 0), PathPoint(x: 10, y: 10)], kind: .fence))
        let (id, placed) = try #require(PathPlacement.gate(at: Vec2(4, 0.2), in: [fence], tol: 0.2))
        #expect(id == fence.id)
        guard case .wall(let w) = placed else { Issue.record("not a wall"); return }
        #expect(w.gates.count == 1 && abs(w.gates[0].position - 4) < 1e-9 && abs(w.gates[0].width - 4 * FT) < 1e-12 && w.gates[0].style == "single")
        guard case .wall(let w2)? = PathPlacement.gate(at: Vec2(10.1, 3), in: [fence], tol: 0.2)?.object else { Issue.record("no gate"); return }
        #expect(abs(w2.gates[0].position - 13) < 1e-9, "10 along the first side, then 3 up the second")
        #expect(PathPlacement.gate(at: Vec2(5, 4), in: [fence], tol: 0.2) == nil, "too far from any wall")
    }

    @Test func distanceAlongFollowsArcs() {
        // A half circle of radius 5 from (-5, 0) over the top to (5, 0).
        let arc = [PathPoint(x: 5, y: 0, b: 1), PathPoint(x: -5, y: 0)]
        let top = PathMath.closest(Vec2(0, 5.2), on: arc, closed: false)!
        #expect(abs(top.d - 0.2) < 1e-3)
        #expect(abs(PathMath.distanceAlong(Vec2(0, 5.2), on: arc, closed: false)! - .pi * 5 / 2) < 1e-2)
    }

    @Test func deckStairsGoOnTheNearestEdge() throws {
        let deck = DesignObject.deck(Factory.deck(Factory.rect(cx: 0, cy: 0, width: 6, depth: 4)))
        guard case .deck(let original) = deck else { return }
        let (_, placed) = try #require(PathPlacement.deckStair(at: Vec2(1, -2.1), in: [deck], tol: 0.2))
        guard case .deck(let d) = placed else { Issue.record("not a deck"); return }
        let s = try #require(d.stairs.first)
        let a = original.points[s.edge].vec, b = original.points[(s.edge + 1) % original.points.count].vec
        #expect(abs(a.y + 2) < 1e-9 && abs(b.y + 2) < 1e-9, "on the south edge")
        let along = Vec2(a.x + (b.x - a.x) * s.offset / hypot(b.x - a.x, b.y - a.y), -2)
        #expect(abs(along.x - 1) < 1e-9, "at the clicked spot")
        #expect(s.railing && abs(s.width - 4 * FT) < 1e-12)
    }

    @Test func stairsFaceTheWayYouDrag() {
        guard case .stairs(let s) = PathPlacement.stairs(from: Vec2(1, 1), to: Vec2(1, 4)) else { Issue.record("no stairs"); return }
        #expect(s.x == 1 && s.y == 1 && abs(s.rotation - .pi / 2) < 1e-12)
        guard case .stairs(let c) = PathPlacement.stairs(from: Vec2(0, 0), to: Vec2(0, 0.05)) else { return }
        #expect(abs(c.rotation + .pi / 2) < 1e-12, "a click faces south")
    }
}
