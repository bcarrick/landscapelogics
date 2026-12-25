// Copied from apps/mac/Sources/GroundworkApp/SceneMotion.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

import UIKit
import GroundworkCore

struct GroundworkMotion: Component {
    enum Effect: Sendable {
        case texture(SIMD2<Float>)
        case jet(center: SIMD3<Float>, direction: SIMD2<Float>)
        case steam
        case snowfall
        case holiday(String)
        case flight(radius: Float, speed: Float)
        case wing(side: Float, speed: Float)
    }

    let effect: Effect
    let origin: SIMD3<Float>
    let size: SIMD3<Float>
    let phase: Float

    init(_ effect: Effect, entity: Entity, phase: Float = 0) {
        self.effect = effect
        origin = entity.position
        size = entity.scale
        self.phase = phase
    }
}

@MainActor
final class SceneMotion {
    private var animated: [(Entity, GroundworkMotion)] = []
    private var lastTime: Double = -.infinity
    private var lastLightsOn: Bool?
    var isEmpty: Bool { animated.isEmpty }

    func bind(_ root: Entity) {
        animated.removeAll(keepingCapacity: true)
        lastTime = -.infinity
        lastLightsOn = nil
        func visit(_ entity: Entity) {
            if let effect = entity.components[GroundworkMotion.self] { animated.append((entity, effect)) }
            entity.children.forEach(visit)
        }
        visit(root)
    }

    func apply(seconds: Double, lightsOn: Bool) {
        guard seconds.isFinite, seconds != lastTime || lightsOn != lastLightsOn else { return }
        let lightsChanged = lightsOn != lastLightsOn
        lastLightsOn = lightsOn
        lastTime = seconds
        let time = Float(seconds.truncatingRemainder(dividingBy: 10800))
        for (entity, motion) in animated {
            let seed = motion.phase
            func phase(_ speed: Float) -> Float {
                let t = time * speed + seed
                return t - floor(t)
            }
            switch motion.effect {
            case .texture(let speed):
                Self.updateMaterial(entity) { material in
                    material.textureCoordinateTransform.offset = SIMD2(time * speed.x, time * speed.y)
                }
            case .jet(let origin, let direction):
                let t = phase(0.95)
                entity.position = origin + SIMD3(direction.x * t, 0.07 + 1.7 * t * (1 - t), direction.y * t)
                entity.scale = motion.size * (0.55 + 0.45 * sin(.pi * t))
            case .steam:
                let t = phase(0.45)
                entity.position = motion.origin + SIMD3(0.33 * t + 0.08 * sin(time + seed * 11), 0.82 * t, 0.08 * cos(time + seed * 8))
                entity.scale = motion.size * (0.55 + 1.8 * t)
                Self.updateMaterial(entity) { $0.blending = .transparent(opacity: .init(floatLiteral: 0.17 * sin(.pi * t))) }
            case .snowfall:
                let t = phase(0.06 + 0.04 * seed)
                entity.position = motion.origin + SIMD3(1.1 * t + 0.26 * sin(time * 1.2 + seed * 30), 8 * (1 - t), 0.40 * sin(time + seed * 7))
            case .flight(let radius, let speed):
                let angle = (time * speed + seed) * 2 * .pi
                entity.position = motion.origin + SIMD3(sin(angle) * radius, 0.26 * sin(angle * 3), cos(angle) * radius)
                entity.orientation = simd_quatf(angle: angle + .pi / 2, axis: [0, 1, 0])
            case .wing(let side, let speed):
                let angle = sin((time * speed + seed) * 2 * .pi) * 0.89 * side
                entity.orientation = simd_quatf(angle: angle, axis: [0, 0, 1])
            case .holiday(let program):
                guard lightsOn || lightsChanged else { continue }
                let t = phase(program == "twinkle" ? 1.4 : 0.72)
                let strength: Float = program == "twinkle" ? (t > 0.68 ? 4.5 : 0.30) : max(0.38, 4.5 * sin(.pi * t))
                Self.setEmission(entity, intensity: lightsOn ? strength : 0)
            }
        }
    }

    static func setEmission(_ entity: Entity, intensity: Float) {
        updateMaterial(entity) { $0.emissiveIntensity = intensity }
    }

    private static func updateMaterial(_ entity: Entity, _ change: (inout PhysicallyBasedMaterial) -> Void) {
        guard var model = entity.components[ModelComponent.self], var material = model.materials.first as? PhysicallyBasedMaterial else { return }
        change(&material)
        model.materials[0] = material
        entity.components[ModelComponent.self] = model
    }
}

extension SceneBuilder {
    func fallingSnow(_ project: Project) -> Entity? {
        let density = project.env.fallingSnow ?? 0
        guard project.env.season == "winter", density > 0 else { return nil }
        let root = Entity()
        var rng = SeededRandom(seed: project.id + "snowfall")
        let ball = MeshResource.generateSphere(radius: 0.026)
        let white = material("#eef5ff", roughness: 0.87)
        let siteBounds = project.site
        let center = Vec2(siteBounds.x + siteBounds.width / 2, siteBounds.y + siteBounds.depth / 2)
        let radius = min(30, max(6, min(siteBounds.width, siteBounds.depth) / 2))
        for _ in 0..<Int(min(1, density) * 240) {
            let x = center.x + rng.range(-radius, radius), y = center.y + rng.range(-radius, radius)
            let flake = ModelEntity(mesh: ball, materials: [white])
            flake.position = Mesh.p3(Vec2(x, y), site.terrain.heightAt(x, y) + 0.1)
            flake.scale *= Float(rng.range(0.45, 1.3))
            flake.components.set(GroundworkMotion(.snowfall, entity: flake, phase: Float(rng.next())))
            root.addChild(flake)
        }
        return root
    }
}


extension SceneBuilder {
    func animatedWildlife(_ project: Project) -> Entity? {
        guard let style = project.env.wildlife, style != "none" else { return nil }
        let root = Entity()
        let s = project.site
        var rng = SeededRandom(seed: project.id + "wildlife")
        for i in 0..<8 {
            let bird = style == "birds" || (style == "mixed" && i % 2 == 0)
            let x = s.x + s.width * rng.range(0.22, 0.78)
            let y = s.y + s.depth * rng.range(0.22, 0.78)
            let wingSpan: Float = bird ? 0.25 : 0.065
            let body = model(.generateSphere(radius: wingSpan * 0.18), material(bird ? "#403b36" : "#4c3026"), shadows: false)
            body.scale = [1, 0.85, 3.1]
            let creature = Entity()
            creature.position = Mesh.p3(Vec2(x, y), site.terrain.heightAt(x, y) + (bird ? 3.8 : 0.85))
            creature.components.set(GroundworkMotion(.flight(radius: bird ? 5 : 0.9, speed: bird ? 0.14 : 0.25), entity: creature, phase: Float(rng.next())))
            creature.addChild(body)
            let phase = Float(rng.next())
            for side: Float in [-1, 1] {
                let polygon: [SIMD3<Float>] = [
                    [0, 0, -wingSpan * 0.18], [side * wingSpan * 0.90, 0, -wingSpan * 0.12],
                    [side * wingSpan, 0, wingSpan * 0.35], [side * wingSpan * 0.28, 0, wingSpan * 0.40],
                    [0, 0, wingSpan * 0.12]
                ]
                var shape = MeshData()
                shape.addFan(polygon, normal: [0, 1, 0])
                shape.addFan(polygon.reversed(), normal: [0, -1, 0])
                guard let mesh = shape.resource() else { continue }
                let wing = model(mesh, material(bird ? "#827770" : i % 2 == 0 ? "#dc8d38" : "#d5d9a5"), shadows: false)
                wing.components.set(GroundworkMotion(.wing(side: side, speed: bird ? 4 : 9), entity: wing, phase: phase))
                creature.addChild(wing)
            }
            root.addChild(creature)
        }
        return root
    }
}
