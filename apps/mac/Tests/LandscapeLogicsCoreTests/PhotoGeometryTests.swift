import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct PhotoGeometryTests {
    // A Street View-like camera 2.5 m up, 40 m south of the origin, looking north and a little down.
    let cam = PhotoCamera(eye: SIMD3(0, 2.5, 40), target: SIMD3(0, 1, 20), hfov: 50, width: 640, height: 640)

    @Test func projectsWhatItsRaysPointAt() throws {
        for (px, py) in [(320.0, 320.0), (10.0, 600.0), (500.0, 380.0), (633.0, 5.0)] {
            let p = cam.eye + cam.ray(px, py) * 25
            let q = try #require(cam.project(p))
            #expect(abs(q.x - px) < 1e-6 && abs(q.y - py) < 1e-6)
        }
        #expect(cam.project(SIMD3(0, 2.5, 60)) == nil) // behind the camera
    }

    @Test func findsTheGroundUnderAPixel() throws {
        // Flat ground at 0: a plan point at (3, -5) on the ground projects to a pixel that leads back to it.
        let q = try #require(cam.project(planX: 3, planY: -5, h: 0))
        let hit = try #require(cam.ground(q.x, q.y, heightAt: { _, _ in 0 }))
        #expect(abs(hit.x - 3) < 0.01 && abs(hit.y - (-5)) < 0.01)
        // On a slope rising to the north, the ray meets the ground sooner.
        let slope = { (_: Double, y: Double) in max(0, y + 20) * 0.05 }
        let s = try #require(cam.ground(q.x, q.y, heightAt: slope))
        #expect(s.distance < hit.distance)
        #expect(abs(s.h - slope(s.x, s.y)) < 0.01)
        // Sky doesn't hit.
        #expect(cam.ground(320, 0, heightAt: { _, _ in 0 }) == nil)
    }

    @Test func squarePhotosKeepTheirFieldOfView() {
        #expect(abs(cam.vfov - 50) < 1e-9)
        let wide = PhotoCamera(eye: .zero, target: SIMD3(0, 0, -1), hfov: 60, width: 1280, height: 800)
        #expect(wide.vfov < 60)
    }
}
