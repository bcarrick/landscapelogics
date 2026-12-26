import Foundation
import Testing
@testable import LandscapeLogicsCore

/// The web app's snapping order and weights (snapPoint in src/app/hittest.ts).
@Suite struct SnappingTests {
    let patio = DesignObject.hardscape(Factory.hardscape([PathPoint(x: 0, y: 0), PathPoint(x: 4, y: 0), PathPoint(x: 4, y: 3), PathPoint(x: 0, y: 3)], kind: .patio))
    let plant = DesignObject.plant(Factory.plant("acer-rubrum", x: 10, y: 10))

    @Test func cornersComeFirst() {
        let s = Snapper([patio])
        #expect(s.snap(Vec2(4.1, 0.1), tol: 0.3, grid: 0.5) == SnapResult(p: Vec2(4, 0), kind: .endpoint))
        // A corner beats a nearer edge point.
        #expect(s.snap(Vec2(3.85, 0.02), tol: 0.3, grid: 0.5).kind == .endpoint)
        #expect(s.snap(Vec2(5, 5), tol: 0.3, grid: 0.5, extra: [Vec2(5.1, 5.1)]) == SnapResult(p: Vec2(5.1, 5.1), kind: .endpoint), "the shape being drawn")
    }

    @Test func thenMidpointsAndCenters() {
        let s = Snapper([patio, plant])
        #expect(s.snap(Vec2(2.05, 0.1), tol: 0.3, grid: 0.5) == SnapResult(p: Vec2(2, 0), kind: .midpoint))
        #expect(s.snap(Vec2(10.1, 9.9), tol: 0.3, grid: 0.5) == SnapResult(p: Vec2(10, 10), kind: .center))
    }

    @Test func thenTheAngleLock() {
        let s = Snapper([])
        // 2° off 45° locks to 45°, with the length on the grid.
        let a = s.snap(Vec2(3 * cos(.pi / 4 + 0.035), 3 * sin(.pi / 4 + 0.035)), tol: 0.3, grid: 0.5, from: Vec2(0, 0))
        #expect(a.kind == .angle && a.ref == Vec2(0, 0) && abs(a.p.x - a.p.y) < 1e-9 && abs(hypot(a.p.x, a.p.y) - 3) < 1e-9)
        // 10° off doesn't lock without Shift; with Shift it rounds to 15° steps.
        #expect(s.snap(Vec2(3 * cos(0.175), 3 * sin(0.175)), tol: 0.3, grid: 0.5, from: Vec2(0, 0)).kind == .grid)
        let shifted = s.snap(Vec2(3 * cos(0.175), 3 * sin(0.175)), tol: 0.3, grid: 0, from: Vec2(0, 0), shift: true)
        #expect(shifted.kind == .angle && abs(atan2(shifted.p.y, shifted.p.x) - .pi / 12) < 1e-9)
    }

    @Test func thenEdgesGuidesAndTheGrid() {
        let guide = Guides.make(Vec2(-20, 8), Vec2(-19, 8))
        let s = Snapper([patio, guide])
        let e = s.snap(Vec2(1.2, 3.1), tol: 0.3, grid: 0.5)
        #expect(e.kind == .edge && abs(e.p.x - 1.2) < 1e-9 && abs(e.p.y - 3) < 1e-9)
        let g = s.snap(Vec2(30, 8.1), tol: 0.3, grid: 0.5)
        #expect(g.kind == .guide && abs(g.p.y - 8) < 1e-9 && abs(g.p.x - 30) < 1e-9, "far past where the guide was drawn")
        #expect(s.snap(Vec2(6.2, 6.3), tol: 0.3, grid: 0.5) == SnapResult(p: Vec2(6, 6.5), kind: .grid))
        #expect(s.snap(Vec2(6.2, 6.3), tol: 0.3, grid: 0) == SnapResult(p: Vec2(6.2, 6.3), kind: nil))
    }

    @Test func theMovedObjectAndHiddenOnesAreSkipped() {
        var hidden = plant
        if case .plant(var p) = hidden { p.hidden = true; hidden = .plant(p) }
        #expect(Snapper([hidden]).snap(Vec2(10.1, 10), tol: 0.3, grid: 0).kind == nil)
        #expect(Snapper([patio]).snap(Vec2(4.1, 0.1), tol: 0.3, grid: 0, excludeId: patio.id).kind == nil)
    }
}
