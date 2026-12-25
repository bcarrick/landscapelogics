// Copied from apps/mac/Sources/GroundworkApp/SceneStringLights.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

import UIKit
import GroundworkCore

extension SceneBuilder {
    func stringLights(_ raw: JSONValue) -> Entity {
        let root = Entity()
        let points = Markup.points(raw)
        guard points.count >= 2 else { return root }
        let heights: [Double]
        if case .array(let values)? = raw["heights"] { heights = values.map { $0.doubleValue ?? 2.44 } }
        else { heights = [] }
        let spacing = max(0.15, min(4, raw["spacing"]?.doubleValue ?? 0.6))
        let sag = max(0, min(6, raw["sag"]?.doubleValue ?? 0.3))
        let style = raw["bulb"]?.stringValue ?? "globe"
        let isHoliday = style == "holiday"
        let hanging = style == "icicle"
        let lampColor = raw["color"]?.stringValue ?? "#ffd59a"
        let palette = isHoliday ? ["#ff6352", "#fddc47", "#48c475", "#558dff"] : [lampColor]
        let bulbMesh = MeshResource.generateSphere(radius: isHoliday ? 0.028 : 0.036)
        var wire = MeshData()
        let bulbs: [PhysicallyBasedMaterial] = palette.map { color in
            var lamp = material(color, roughness: 0.34)
            lamp.emissiveColor = .init(color: NSColor(hex: color))
            lamp.emissiveIntensity = lighting.lightsOn ? 4.5 : 0
            return lamp
        }

        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let length = hypot(a.x - b.x, a.y - b.y)
            guard length > 0.03 else { continue }
            let heightA = site.surfaceAt(a.x, a.y) + (heights.indices.contains(i) ? heights[i] : 2.44)
            let heightB = site.surfaceAt(b.x, b.y) + (heights.indices.contains(i + 1) ? heights[i + 1] : 2.44)
            func point(_ t: Double) -> SIMD3<Float> {
                Mesh.p3(Vec2(a.x * (1 - t) + b.x * t, a.y * (1 - t) + b.y * t),
                        heightA * (1 - t) + heightB * t - 4 * sag * t * (1 - t))
            }
            let side = SIMD3<Float>(Float((b.y - a.y) / length), 0, Float((b.x - a.x) / length)) * 0.007
            let up = SIMD3<Float>(0, 0.007, 0)
            let segments = min(160, max(4, Int(ceil(length / 0.20))))
            for segment in 0..<segments {
                let l = point(Double(segment) / Double(segments)), r = point(Double(segment + 1) / Double(segments))
                wire.addFace([l - side, r - side, r + side, l + side], center: l, doubleSided: true)
                wire.addFace([l - up, r - up, r + up, l + up], center: l, doubleSided: true)
            }
            let count = min(300, max(1, Int(floor(length / spacing))))
            for n in 0..<count {
                let m = ModelEntity(mesh: bulbMesh, materials: [bulbs[(i + n) % bulbs.count]])
                m.position = point((Double(n) + 0.5) / Double(count)) - SIMD3<Float>(0, hanging ? 0.09 : 0.035, 0)
                if hanging { m.scale = [0.50, 2.2, 0.50] }
                else if isHoliday { m.scale = [0.83, 1.36, 0.83] }
                if let program = raw["program"]?.stringValue, ["chase", "twinkle"].contains(program) {
                    m.components.set(GroundworkMotion(.holiday(program), entity: m, phase: Float(i * 3 + n) * 0.14))
                }
                root.addChild(m)
            }
        }
        if let cable = wire.resource() { root.addChild(model(cable, material("#34382d"), shadows: false)) }
        return root
    }
}
