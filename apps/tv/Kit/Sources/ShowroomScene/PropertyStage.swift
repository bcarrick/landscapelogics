// The 3D property: one live scene for the viewer, and still renders for the gallery. Built by the Mac's SceneBuilder.

import GroundworkCore
import Metal
import CoreImage
import CoreImage.CIFilterBuiltins
import SceneKit
import UIKit
import simd

/// Where the viewer stands. 3D coordinates are (x, height, -y) in meters, as in saved views.
public struct StageCamera: Equatable, Sendable {
    public var eye: SIMD3<Float>
    public var target: SIMD3<Float>
    public var fov: Float

    public init(eye: SIMD3<Float>, target: SIMD3<Float>, fov: Float = 50) { self.eye = eye; self.target = target; self.fov = fov }

    /// A view saved on the Mac or the web.
    public init?(_ c: SavedCamera) {
        guard c.position.count == 3, c.target.count == 3 else { return nil }
        self.init(eye: SIMD3(c.position.map(Float.init)), target: SIMD3(c.target.map(Float.init)), fov: Float(c.fov))
    }

    /// The whole site from the south-west, the Mac's default view.
    public static func overview(_ p: Project) -> StageCamera { orbit(p, yaw: -0.574, pitch: 0.55, reach: 1.18) }

    /// A view that keeps the property's center in frame. `reach` is in site widths.
    public static func orbit(_ p: Project, yaw: Float, pitch: Float, reach: Float, fov: Float = 50) -> StageCamera {
        let s = p.site
        let c = SIMD3<Float>(Float(s.x + s.width / 2), 0, Float(-(s.y + s.depth / 2)))
        let d = Float(max(s.width, s.depth)) * reach
        return StageCamera(eye: c + SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * d, target: c + SIMD3(0, -1, 0), fov: fov)
    }

    /// The pictures made for a new design when the project has no saved views.
    public static func standardViews(_ p: Project) -> [(name: String, camera: StageCamera)] {
        [("Overview", .overview(p)),
         ("From the south-east", .orbit(p, yaw: 0.7, pitch: 0.34, reach: 0.86)),
         ("From above", .orbit(p, yaw: 0, pitch: 1.25, reach: 1.05))]
    }
}

@MainActor
public final class PropertyStage {
    public let scene = SCNScene()
    public let cameraNode = SCNNode()
    private let builder = SceneBuilder()
    private let motion = SceneMotion()
    private var root: Entity?
    private var skyKey = ""
    public private(set) var project: Project?

    public init() {
        let cam = SCNCamera()
        cam.zNear = 0.08
        cam.zFar = 3000
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.bloomIntensity = 0.12
        cam.bloomThreshold = 1.1
        cam.saturation = 1.06
        cam.exposureOffset = 0.35
        cameraNode.camera = cam
        scene.rootNode.addChildNode(cameraNode)
    }

    /// Builds the design in short slices so the remote keeps working while a large property fills in.
    public func show(_ p: Project) async {
        builder.placedBudget = 0.03
        repeat {
            let built = builder.update(p)
            if root !== built {
                root?.node.removeFromParentNode()
                scene.rootNode.addChildNode(built.node)
                root = built
            }
            await Task.yield()
            if Task.isCancelled { return }
        } while builder.hasPendingWork
        project = p
        motion.bind(root ?? Entity())
        await applySky()
    }

    /// The same design after sunset, with its fixtures, fire features and the house's windows lit. Only for looking: the design isn't changed.
    public static func evening(_ p: Project) -> Project {
        var p = p
        p.env.time = 20
        p.env.lightsAuto = true
        p.env.fireOn = true
        p.objects = p.objects.map { o in
            guard case .house(var h) = o else { return o }
            h.interiorLights = true
            return .house(h)
        }
        return p
    }

    /// SceneKit's units run darker than RealityKit's, most of all with a low sun, so daylight is lifted here.
    private func balanceSun() {
        let state = builder.lighting
        guard state.sunElevationDeg > 0 else { return }
        let lift = 1.6 / CGFloat(max(0.55, sin(state.sunElevationDeg * .pi / 180)).squareRoot())
        root?.node.enumerateHierarchy { node, _ in
            if let l = node.light, l.type == .directional, l.name != "balanced" { l.intensity *= lift; l.name = "balanced" }
        }
    }

    /// The sky as a light source: its blue is toned down, or shaded stone and grass turn blue.
    private static func fill(_ sky: CGImage) -> Any {
        let ci = CIImage(cgImage: sky).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.45])
        return CIContext(options: nil).createCGImage(ci, from: ci.extent) ?? sky
    }

    private func applySky() async {
        balanceSun()
        let state = builder.lighting
        guard state.skyKey != skyKey, let sky = await builder.sky(for: state) else { return }
        skyKey = state.skyKey
        scene.background.contents = sky.image
        scene.lightingEnvironment.contents = Self.fill(sky.image)
        // A TV in a lit room swallows a true night, so dusk keeps enough sky light to read the planting.
        scene.lightingEnvironment.intensity = CGFloat(pow(2, state.skyExposure)) * 1.3 * CGFloat(1 + 2.6 * state.night)
        cameraNode.camera?.exposureOffset = 0.35 + 0.9 * CGFloat(state.night)
        let (_, horizon, _) = state.skyColors
        scene.fogColor = horizon
        scene.fogStartDistance = 160
        scene.fogEndDistance = 900
    }

    public var camera: StageCamera = .init(eye: [0, 20, 30], target: .zero) {
        didSet {
            cameraNode.camera?.fieldOfView = CGFloat(camera.fov)
            cameraNode.simdPosition = camera.eye
            let d = simd_normalize(camera.target - camera.eye)
            cameraNode.simdLook(at: camera.target, up: abs(d.y) > 0.995 ? [0, 0, -1] : [0, 1, 0], localFront: [0, 0, -1])
        }
    }

    /// Water, flames, grass and wildlife at a moment.
    public func animate(seconds: Double) { motion.apply(seconds: seconds, lightsOn: builder.lighting.lightsOn) }

    /// Height of the ground or paving under a 3D point, for walking.
    public func ground(at p: SIMD3<Float>) -> Float { Float(builder.site.surfaceAt(Double(p.x), Double(-p.z), excluding: nil)) }

    /// A picture of the property as it is now.
    public func snapshot(size: CGSize) throws -> CGImage {
        guard let device = MTLCreateSystemDefaultDevice() else { throw SceneRenderError.noImage }
        let r = SCNRenderer(device: device, options: nil)
        r.scene = scene
        r.pointOfView = cameraNode
        let image = r.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        guard let cg = image.cgImage else { throw SceneRenderError.noImage }
        return cg
    }
}

public struct PlanOptions: Equatable, Sendable {
    public var showAerial = true
    public var showDimensions = false
    public var showLabels = false
    public var showPlantTags = false
    public var hiddenTypes: Set<String> = []
    /// White paper without a grid, for pages and the phone.
    public var print = false
    public init() {}
}

/// Still pictures of a project. Safe to call off the main actor for plans.
public enum PropertyImages {
    public static func plan(_ p: Project, size: CGSize, options: PlanOptions = PlanOptions(), fit: Rect2? = nil, ruler: Bool = false, sharpness: CGFloat = 1) -> CGImage? {
        // Text and lines keep the size they have at `size`; more sharpness only adds pixels.
        let c = PlanCanvas(p, size: size, fit: fit)
        c.printMode = options.print
        c.showsWorkspaceGuides = !options.print && !ruler
        c.showBackground = options.showAerial
        c.showDims = options.showDimensions
        c.showLabels = options.showLabels
        c.plantTags = options.showPlantTags
        c.spacesLabels = sharpness > 1
        c.hidden2dTypes = options.hiddenTypes
        return c.image(ruler: ruler, sharpness: sharpness)
    }

    @MainActor
    public static func scene(_ p: Project, size: CGSize, camera: StageCamera? = nil) async throws -> CGImage {
        let stage = PropertyStage()
        await stage.show(p)
        stage.camera = camera ?? .overview(p)
        stage.animate(seconds: 0)
        return try stage.snapshot(size: size)
    }

    /// A material's surface, tiled as in the 3D view.
    public static func swatch(_ materialID: String) -> CGImage? { MaterialGenerator.groundMaps(for: materialID, varied: false, snow: 0)?.albedo }

    /// One plant or catalog item on a neutral ground, for the catalog.
    @MainActor
    public static func catalogObject(plant: String? = nil, item: String? = nil, size: CGSize) async throws -> CGImage {
        var p = Project.new()
        p.site.x = -30; p.site.y = -30; p.site.width = 60; p.site.depth = 60
        p.background = nil
        p.env.time = 10.5
        p.env.surroundings = "none"
        var reach: Float = 2, height: Float = 1
        if let plant, let def = Catalog.shared.plant(plant) {
            var o = Factory.plant(plant, x: 0, y: 0)
            o.seed = 7; o.rotation = 0.4
            p.objects = [.plant(o)]
            height = Float(def.height); reach = Float(max(def.height, def.spread))
        } else if let item, let def = Catalog.shared.item(item), def.size.count == 3 {
            p.objects = [.item(Factory.item(item, x: 0, y: 0, rotation: 0.3))]
            height = Float(def.size[2]); reach = Float(def.size.max() ?? 1)
        }
        reach = max(0.5, reach)
        let c = StageCamera(eye: [reach * 0.75, height * 0.5 + reach * 0.75, reach * 1.55], target: [0, height * 0.46, 0], fov: 40)
        return try await scene(p, size: size, camera: c)
    }
}
