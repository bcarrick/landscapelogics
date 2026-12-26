// The camera of a photo saved view ("Photo: pano1_front"), so assistants can check a design against the real photo:
// project design points into the photo's pixels, and find the ground under a pixel of the photo (on the design's terrain).
//
// World coordinates are the 3D scene's: x east, y up, z = -north (plan y = -z). Pixels are the photo's, origin top left.

import Foundation

public struct PhotoCamera: Sendable, Equatable {
    public var eye: SIMD3<Double>
    public var target: SIMD3<Double>
    /// Horizontal field of view in degrees (a saved photo view stores the photo's own).
    public var hfov: Double
    public var width: Double
    public var height: Double

    public init(eye: SIMD3<Double>, target: SIMD3<Double>, hfov: Double, width: Double, height: Double) {
        self.eye = eye; self.target = target; self.hfov = hfov; self.width = width; self.height = height
    }

    /// The vertical field of view that frames the photo, for a renderer that takes a vertical one.
    public var vfov: Double { 2 * atan(tan(hfov / 2 * .pi / 180) * height / width) * 180 / .pi }
    public var focal: Double { width / 2 / tan(hfov / 2 * .pi / 180) }

    private static func norm(_ v: SIMD3<Double>) -> SIMD3<Double> {
        let l = (v * v).sum().squareRoot()
        return l > 0 ? v / l : v
    }

    private static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    /// Forward, right and up unit vectors (no roll, like the renderer's look-at camera).
    public var basis: (forward: SIMD3<Double>, right: SIMD3<Double>, up: SIMD3<Double>) {
        let f = Self.norm(target - eye)
        var r = Self.cross(f, SIMD3(0, 1, 0))
        if (r * r).sum() < 1e-12 { r = SIMD3(1, 0, 0) }
        r = Self.norm(r)
        return (f, r, Self.cross(r, f))
    }

    /// The unit direction through a photo pixel.
    public func ray(_ px: Double, _ py: Double) -> SIMD3<Double> {
        let (f, r, u) = basis
        return Self.norm(f * focal + r * (px - width / 2) + u * (height / 2 - py))
    }

    /// The photo pixel of a world point, or nil when it is behind the camera.
    public func project(_ p: SIMD3<Double>) -> (x: Double, y: Double)? {
        let (f, r, u) = basis
        let d = p - eye
        let z = (d * f).sum()
        guard z > 0.05 else { return nil }
        return (width / 2 + (d * r).sum() / z * focal, height / 2 - (d * u).sum() / z * focal)
    }

    /// The photo pixel of a plan point at height `h` (meters, the terrain's datum).
    public func project(planX: Double, planY: Double, h: Double) -> (x: Double, y: Double)? {
        project(SIMD3(planX, h, -planY))
    }

    public struct GroundHit: Sendable, Equatable {
        public var x: Double, y: Double, h: Double, distance: Double
    }

    /// Where the ray through a photo pixel first meets the ground, marching out to `maxDistance` meters.
    public func ground(_ px: Double, _ py: Double, heightAt: (Double, Double) -> Double, maxDistance: Double = 600) -> GroundHit? {
        let d = ray(px, py)
        func above(_ t: Double) -> Double {
            let p = eye + d * t
            return p.y - heightAt(p.x, -p.z)
        }
        guard above(0) > -0.05 else { return nil } // The camera is under the ground.
        var t0 = 0.0
        var t = 0.25
        while t <= maxDistance {
            let a = above(t)
            if a <= 0 {
                var lo = t0, hi = t
                for _ in 0..<40 {
                    let mid = (lo + hi) / 2
                    if above(mid) > 0 { lo = mid } else { hi = mid }
                }
                let p = eye + d * hi
                return GroundHit(x: p.x, y: -p.z, h: heightAt(p.x, -p.z), distance: hi)
            }
            t0 = t
            t += max(0.1, t * 0.01)
        }
        return nil
    }
}
