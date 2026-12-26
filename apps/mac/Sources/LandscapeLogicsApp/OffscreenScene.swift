// A loaded scene for offscreen rendering: build once, then render many frames with a moving
// camera (photos, video) and optional relighting for a different time of day.

import AppKit
import LandscapeLogicsCore
import Metal
import RealityKit

@MainActor
final class OffscreenScene {
    let builder = SceneBuilder()
    let renderer: RealityRenderer
    let size: CGSize
    private let world = Entity()
    private let motion = SceneMotion()
    private var design: Entity
    private let camEntity = PerspectiveCamera()
    private let texture: MTLTexture
    private let output: RealityRenderer.CameraOutput
    private var project: Project
    private var skyKey = ""
    private var skyDome: Entity?
    private var cameraPosition: SIMD3<Float> = .zero
    private let transparent: Bool

    /// With `replacing`, renders that entity (in plan-aligned world space) under the project's
    /// sky and sun instead of the project's own design. Used to check exported models.
    init(_ project: Project, size: CGSize, replacing custom: Entity? = nil, transparent: Bool = false) async throws {
        self.transparent = transparent
        guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError.noDevice }
        self.project = project
        self.size = size
        renderer = try RealityRenderer()
        let built = builder.build(project)
        if let custom {
            design = custom
            if let lights = built.children.first(where: { $0.name == "lights" }) { custom.addChild(lights) }
        } else {
            design = built
        }
        world.addChild(design)
        motion.bind(design)
        renderer.entities.append(world)
        camEntity.camera.far = 3000
        renderer.entities.append(camEntity)
        renderer.activeCamera = camEntity
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: Int(size.width), height: Int(size.height), mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let t = device.makeTexture(descriptor: desc) else { throw RenderError.noTexture }
        texture = t
        output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: t))
        await applySky()
    }

    private func applySky() async {
        let state = builder.lighting
        let key = state.skyKey
        guard key != skyKey else { return }
        skyKey = key
        let (zenith, horizon, _) = state.skyColors
        renderer.cameraSettings.colorBackground = .color(transparent ? NSColor.clear.cgColor : zenith.mixed(with: horizon, 0.55).cgColor)
        skyDome?.removeFromParent()
        if !transparent, let dome = SceneSky.dome(state) {
            dome.position = cameraPosition
            world.addChild(dome)
            skyDome = dome
        }
        guard let env = await builder.sky(for: state) else { return }
        world.components.set(ImageBasedLightComponent(source: .single(env), intensityExponent: state.skyExposure))
        func receive(_ e: Entity) {
            if e.components.has(ModelComponent.self) { e.components.set(ImageBasedLightReceiverComponent(imageBasedLight: world)) }
            e.children.forEach(receive)
        }
        receive(world)
        renderer.lighting.resource = env
        renderer.lighting.intensityExponent = state.skyExposure
    }

    /// Changes the time of day (sun, sky, night lights) without rebuilding the design.
    func setTime(_ hour: Double) async {
        guard abs(hour - project.env.time) > 0.01 else { return }
        project.env.time = hour
        design.children.first { $0.name == "lights" }?.removeFromParent()
        design.addChild(builder.relight(project))
        await applySky()
    }

    func setCamera(_ c: Renderers.Camera, up: SIMD3<Float> = [0, 1, 0]) {
        cameraPosition = c.eye
        skyDome?.position = c.eye
        camEntity.camera.fieldOfViewInDegrees = c.fov
        camEntity.look(at: c.target, from: c.eye, upVector: up, relativeTo: nil)
    }

    /// Renders a frame. `settle` extra frames let materials and shadows finish loading.
    func render(settle: Int = 1, seconds: Double = 0) async throws -> CGImage {
        motion.apply(seconds: seconds, lightsOn: builder.lighting.lightsOn)
        for _ in 0..<max(1, settle) {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                do {
                    try renderer.updateAndRender(deltaTime: 1.0 / 60, cameraOutput: output, whenScheduled: { _ in }, onComplete: { _ in cont.resume() })
                } catch { cont.resume(throwing: error) }
            }
        }
        return try Renderers.cgImage(from: texture)
    }
}
