// Copied from apps/mac/Sources/GroundworkApp/SceneMeasure.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Saved 3D measurements in the 3D view, as the web app builds them (buildMeasure in src/three/builders/misc.ts):
// an orange line between the points with a dot at each end, dashed blue legs across and up (the run and the rise),
// and a label with the length, rise (↕) and run (↔) that always faces the camera.

import UIKit
import GroundworkCore

extension SceneBuilder {
    func measurement(_ m: Measurements.Ends, units: Units) -> Entity {
        let e = Entity()
        // RealityKit: x east, y up, z = -north.
        func world(_ p: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(p.x), Float(p.z), Float(-p.y)) }
        let a = world(m.a), b = world(m.b), c = SIMD3(b.x, a.y, b.z)
        let orange = UnlitMaterial(color: NSColor(srgbRed: 232 / 255, green: 89 / 255, blue: 12 / 255, alpha: 1))
        let blue = UnlitMaterial(color: NSColor(srgbRed: 28 / 255, green: 126 / 255, blue: 214 / 255, alpha: 1))

        func bar(_ from: SIMD3<Float>, _ to: SIMD3<Float>, thickness: Float, _ mat: UnlitMaterial) -> ModelEntity? {
            let v = to - from, len = simd_length(v)
            guard len > 1e-4 else { return nil }
            let bar = ModelEntity(mesh: .generateBox(size: SIMD3(thickness, len, thickness)), materials: [mat])
            bar.position = (from + to) / 2
            bar.orientation = simd_quatf(from: SIMD3(0, 1, 0), to: v / len)
            return bar
        }
        if let line = bar(a, b, thickness: 0.025, orange) { e.addChild(line) }
        // Dashed legs: 0.1 m dashes, 0.06 m gaps.
        for (from, to) in [(a, c), (c, b)] {
            let v = to - from, len = simd_length(v)
            guard len > 1e-3 else { continue }
            var t: Float = 0
            while t < len {
                let end = min(t + 0.1, len)
                if let dash = bar(from + v * (t / len), from + v * (end / len), thickness: 0.015, blue) { e.addChild(dash) }
                t = end + 0.06
            }
        }
        for p in [a, b] {
            let dot = ModelEntity(mesh: .generateSphere(radius: 0.05), materials: [orange])
            dot.position = p
            e.addChild(dot)
        }
        let text = "\(LengthFormat.format(m.length, units: units))\n↕ \(LengthFormat.format(m.rise, units: units))  ↔ \(LengthFormat.format(m.run, units: units))"
        let label = Entity()
        label.position = (a + b) / 2 + SIMD3(0, 0.3, 0)
        label.components.set(BillboardComponent())
        let mesh = MeshResource.generateText(text, extrusionDepth: 0.002, font: .systemFont(ofSize: 0.3, weight: .semibold), alignment: .center)
        let words = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .white)])
        let box = mesh.bounds
        words.position = SIMD3(-box.center.x, -box.center.y, 0.004)
        let pad: Float = 0.08
        let back = ModelEntity(mesh: .generatePlane(width: box.extents.x + 2 * pad, height: box.extents.y + 2 * pad, cornerRadius: 0.05),
                               materials: [UnlitMaterial(color: NSColor(srgbRed: 20 / 255, green: 30 / 255, blue: 40 / 255, alpha: 0.85))])
        label.addChild(back)
        label.addChild(words)
        e.addChild(label)
        return e
    }
}
