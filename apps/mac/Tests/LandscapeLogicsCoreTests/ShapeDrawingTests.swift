import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct ShapeDrawingTests {
    @Test func aCircleIsExact() {
        let c = PathMath.circle(cx: 2, cy: -1, r: 3)
        #expect(c.count == 4)
        #expect(abs(PathOps.area(c) - .pi * 9) < 1e-9)
        #expect(PathOps.signedArea(c) > 0, "counter-clockwise, as the web app draws it")
        // The outline really is round: every flattened point is 3 from the centre.
        for v in PathMath.tessellate(c, closed: true) { #expect(abs(hypot(v.x - 2, v.y + 1) - 3) < 1e-9) }
    }

    @Test func reversingKeepsTheShapeAndFlipsTheWinding() {
        let shapes = [PathMath.circle(cx: 0, cy: 0, r: 2),
                      [PathPoint(x: 0, y: 0, b: 0.3), PathPoint(x: 4, y: 0), PathPoint(x: 4, y: 3, b: -0.2), PathPoint(x: 0, y: 3)]]
        for s in shapes {
            let r = PathMath.reversed(s)
            #expect(abs(PathOps.signedArea(r) + PathOps.signedArea(s)) < 1e-9)
            // Same outline: every point of the reversed path's flattening lies on the original's.
            let a = PathMath.tessellate(s, closed: true), b = PathMath.tessellate(r, closed: true)
            #expect(a.count == b.count)
            for v in b { #expect(a.contains { hypot($0.x - v.x, $0.y - v.y) < 1e-9 }) }
        }
    }

    @Test func freehandStrokesAreThinned() {
        let line = (0...50).map { Vec2(Double($0) * 0.1, 0.001 * sin(Double($0))) }
        #expect(PathMath.simplify(line, tol: 0.05).count == 2, "a wobbly straight stroke becomes one segment")
        let corner = [Vec2(0, 0), Vec2(1, 0), Vec2(2, 0), Vec2(2, 1), Vec2(2, 2)]
        #expect(PathMath.simplify(corner, tol: 0.05) == [Vec2(0, 0), Vec2(2, 0), Vec2(2, 2)])
    }

    @Test func curvesPassThroughTheClickedPoints() {
        let clicks = [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)]
        let spline = PathMath.catmullRom(clicks, closed: true)
        #expect(spline.count == 32)
        for (i, c) in clicks.enumerated() { #expect(spline[i * 8] == c) }
        let curve = PathMath.curve(through: clicks)
        #expect(curve.count > clicks.count && curve.count <= 32)
        #expect(curve.first == clicks.first)
    }
}

@Suite struct CutHoleTests {
    @Test func holesGoInShapesThatTakeThem() {
        let patio = DesignObject.hardscape(Factory.hardscape(Factory.rect(cx: 0, cy: 0, width: 10, depth: 10), kind: .patio))
        let hole = PathMath.reversed(PathMath.circle(cx: 0, cy: 0, r: 1))
        let cut = patio.withHole(hole)
        guard case .hardscape(let h) = cut else { Issue.record("no hardscape"); return }
        #expect(h.holes.count == 1)
        #expect(abs(PathOps.area(h.points, holes: h.holes) - (100 - .pi)) < 1e-9, "the round hole comes off the area exactly")
        #expect(DesignObject.plant(Factory.plant("acer-rubrum", x: 0, y: 0)).withHole(hole) == nil)
    }
}
