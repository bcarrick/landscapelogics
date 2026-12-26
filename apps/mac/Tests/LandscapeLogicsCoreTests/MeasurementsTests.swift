import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct MeasurementsTests {
    @Test func storedAsTheWebAppStoresThem() throws {
        let m = Measurements.make(SIMD3(0, 0, 1), SIMD3(3, 4, 2))
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as? [String: Any])
        #expect(json["type"] as? String == "measure" && json["show3d"] as? Bool == true && (json["id"] as? String)?.hasPrefix("ms") == true)
        #expect((json["b"] as? [String: Double]) == ["x": 3, "y": 4, "z": 2])
        let ends = try #require(Measurements.ends(m))
        #expect(abs(ends.run - 5) < 1e-12 && abs(ends.rise - 1) < 1e-12 && abs(ends.length - sqrt(26)) < 1e-12)
        let moved = try #require(Measurements.ends(m.translated(dx: 1, dy: 1)))
        #expect(moved.a == SIMD3(1, 1, 1) && moved.b == SIMD3(4, 5, 2), "moving keeps the heights")
    }

    @Test func clicksInThe3DViewLandOnTheSurface() throws {
        var p = Project.new()
        let deck = Factory.deck(Factory.rect(cx: 0, cy: 0, width: 4, depth: 4))
        p.objects.append(.deck(deck))
        let site = SiteModel(p)
        let top = site.surfaceAt(0, 0)
        // Looking straight down from 10 m up at plan (0, 0): RealityKit (x, y up, z = -north).
        let hit = try #require(site.firstSurfaceHit(origin: SIMD3(0, 10, 0), direction: SIMD3(0, -1, 0)))
        #expect(abs(hit.x) < 1e-6 && abs(hit.y) < 1e-6 && abs(hit.z - top) < 1e-6)
        #expect(top > site.surfaceAt(10, 10), "the deck top, not the ground beside it")
        // A slanted ray toward plan (5, 3) on open ground.
        let ground = site.surfaceAt(5, 3)
        let from = SIMD3<Double>(0, ground + 6, 0), to = SIMD3<Double>(5, ground, -3)
        let slanted = try #require(site.firstSurfaceHit(origin: from, direction: to - from))
        #expect(hypot(slanted.x - 5, slanted.y - 3) < 0.01 && abs(slanted.z - ground) < 1e-3)
        #expect(site.firstSurfaceHit(origin: SIMD3(0, 10, 0), direction: SIMD3(0, 1, 0)) == nil, "looking at the sky")
    }
}
