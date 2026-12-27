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

    @Test func smoothPenSnapsWobblyStraightLinesAndFitsArcs() {
        // Wobbly straight line snaps to 2 endpoints with no bulge.
        let straight = (0...40).map { i -> Vec2 in
            let t = Double(i) / 40.0
            return Vec2(t * 8.0, 0.03 * sin(Double(i) * 1.7))
        }
        let straightFit = PathMath.fitFreehand(straight, closed: false, tol: 0.14)
        #expect(straightFit.count == 2)
        #expect(straightFit[0].b == nil)

        // Smooth C-curve fits into one circular arc staying close to the true radius.
        let r = 5.0
        let arcStroke = (0...50).map { i -> Vec2 in
            let a = Double(i) / 50.0 * (Double.pi * 0.6)
            let jitter = (i == 0 || i == 50) ? 0.0 : 0.025 * sin(Double(i) * 3.1)
            return Vec2((r + jitter) * cos(a), (r + jitter) * sin(a))
        }
        let arcFit = PathMath.fitFreehand(arcStroke, closed: false, tol: 0.14)
        #expect(arcFit.count == 2)
        #expect(abs(arcFit[0].b ?? 0) > 0.3)
        for v in PathMath.tessellate(arcFit, closed: false) {
            #expect(abs(hypot(v.x, v.y) - r) < 0.12)
        }
    }

    @Test func smoothPenFitsSCurveWalkwayRibbonAndOrganicMulchBed() {
        // S-curve centerline produces opposite-signed arcs and expands to a clean uniform-width walkway.
        let sCurve = (0...50).map { i -> Vec2 in
            let t = Double(i) / 50.0
            return Vec2(t * 10.0, 1.5 * sin(t * Double.pi))
        }
        let centerline = PathMath.fitFreehand(sCurve, closed: false, tol: 0.14)
        let walk = PathMath.ribbon(along: centerline, width: 1.22, fitTol: 0.04)
        #expect(walk.count >= 4 && walk.count <= 14)
        let walkArea = PathOps.area(walk)
        #expect(walkArea > 11.5 && walkArea < 15.0)

        // Closed organic mulch bed stays compact and accurate in area.
        let bedStroke = (0...80).map { i -> Vec2 in
            let a = Double(i) / 80.0 * Double.pi * 2
            return Vec2((3.5 + 0.5 * cos(2 * a)) * cos(a), (2.2 + 0.3 * sin(a)) * sin(a))
        }
        #expect(PathMath.isClosedFreehandLoop(bedStroke, seamTol: 0.7))
        let bed = PathMath.fitFreehand(bedStroke, closed: true, tol: 0.14)
        #expect(bed.count >= 4 && bed.count <= 14)
        let bedArea = PathOps.area(bed)
        #expect(bedArea > 20 && bedArea < 29)

        // Open C-curve drawn for a closed bed closes cleanly with a straight back edge.
        let openBed = (0...30).map { i -> Vec2 in
            let t = Double(i) / 30.0
            return Vec2(t * 6.0, 1.8 * sin(t * Double.pi))
        }
        let closedBed = PathMath.fitFreehand(openBed, closed: true, tol: 0.14)
        #expect(closedBed.count >= 3 && closedBed.count <= 6)
        #expect(PathOps.area(closedBed) > 5)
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
