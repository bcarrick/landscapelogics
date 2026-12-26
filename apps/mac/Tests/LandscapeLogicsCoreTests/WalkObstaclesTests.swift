import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct WalkObstaclesTests {
    func sample() throws -> WalkObstacles {
        let p = try Project.decode(try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/Sample-Backyard.landscapelogics.json", withExtension: nil)!))
        return WalkObstacles(p)
    }

    @Test func houseAndFenceBlockButSeatWallAndGateDoNot() throws {
        let o = try sample()
        #expect(o.blocked(Vec2(-4, 9)))          // inside the house
        #expect(o.blocked(Vec2(1.1, 3)))         // against the house wall
        #expect(!o.blocked(Vec2(0, 3)))          // in the house's corner notch
        #expect(o.blocked(Vec2(-12, -5)))        // on the fence
        #expect(!o.blocked(Vec2(-4.5, -7.7)))    // 18 in seat wall can be stepped over
        #expect(!o.blocked(Vec2(12, -12.1)))     // the gate, 52.1 m along the fence
        #expect(o.blocked(Vec2(12, -5)))         // the fence beside it
    }

    @Test func movesSlideAlongWallsAndNeverTrapAWalker() throws {
        let o = try sample()
        // Walking diagonally into the west fence slides north along it.
        #expect(o.resolve(from: Vec2(-11.5, -5), to: Vec2(-12.2, -4.5)) == Vec2(-11.5, -4.5))
        // A clear step goes through unchanged.
        #expect(o.resolve(from: Vec2(0, -10), to: Vec2(0.5, -10)) == Vec2(0.5, -10))
        // Someone dropped inside the house can still walk out.
        #expect(o.resolve(from: Vec2(-4, 9), to: Vec2(-4, 9.5)) == Vec2(-4, 9.5))
        // Entering walk mode inside the house moves the walker just outside it.
        let out = o.nearestClear(Vec2(-4, 5.5))
        #expect(!o.blocked(out))
        #expect(hypot(out.x + 4, out.y - 5.5) < 1.5)
        #expect(o.nearestClear(Vec2(0, -10)) == Vec2(0, -10))
    }

    @Test func roofOnlyAndHiddenObjectsAreIgnored() {
        var p = Project.new()
        var h = Factory.house([PathPoint(x: 0, y: 0), PathPoint(x: 4, y: 0), PathPoint(x: 4, y: 4), PathPoint(x: 0, y: 4)])
        h.roofOnly = true
        p.objects = [.house(h)]
        #expect(WalkObstacles(p).isEmpty)
        h.roofOnly = false
        h.hidden = true
        p.objects = [.house(h)]
        #expect(WalkObstacles(p).isEmpty)
    }
}
