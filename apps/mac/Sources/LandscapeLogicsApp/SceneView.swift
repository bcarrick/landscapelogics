// The live 3D view: a RealityKit ARView (non-AR) with the orbit camera. Rebuilds the scene when
// the project changes; the sky follows time of day.

import AppKit
import LandscapeLogicsCore
import RealityKit
import SwiftUI

struct SceneView: View {
    let project: Project
    let camera: OrbitCamera
    var onSelect: ((String?) -> Void)?
    /// When set, a click picks a point on the surface (plan x, y and height) instead of selecting.
    var onSurfaceClick: ((SIMD3<Double>) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Reading the revision makes SwiftUI update the view when the camera moves.
        _ = camera.revision
        return SceneContainer(project: project, camera: camera, onSelect: onSelect, onSurfaceClick: onSurfaceClick)
            .overlay(alignment: .bottomLeading) { cameraGuide }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { camera.updateViewport($0, project: project) }
            .onChange(of: project.id) { camera.frame(project) }
    }

    private var cameraGuide: some View {
        ZStack(alignment: .bottomLeading) {
            if camera.mode != .orbit {
                Label(camera.mode.hint, systemImage: "keyboard")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.10)) }
                    .id(camera.mode)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: camera.mode)
        .padding(12)
        .allowsHitTesting(false)
    }
}

struct CameraModePicker: View {
    let camera: OrbitCamera

    var body: some View {
        Picker("Camera navigation", selection: Binding(get: { camera.mode }, set: { camera.setMode($0) })) {
            ForEach(CameraMode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .controlSize(.small)
        .labelsHidden()
        .fixedSize()
        .help("Orbit around the design, walk through it at eye level, or fly freely")
    }
}

struct SceneContainer: NSViewRepresentable {
    let project: Project
    let camera: OrbitCamera
    let onSelect: ((String?) -> Void)?
    var onSurfaceClick: ((SIMD3<Double>) -> Void)? = nil

    func makeNSView(context: Context) -> LandscapeLogicsARView {
        let v = LandscapeLogicsARView(frame: .zero)
        v.setAccessibilityLabel("3D design viewport")
        v.setAccessibilityHelp("Drag to orbit, Option-drag to pan, and pinch or scroll to zoom.")
        v.camera = camera
        return v
    }

    func updateNSView(_ v: LandscapeLogicsARView, context: Context) {
        v.camera = camera
        v.onSelect = onSelect
        v.onSurfaceClick = onSurfaceClick
        v.show(project)
        v.applyCamera()
        if camera.focusRequest != v.focusRequestSeen {
            v.focusRequestSeen = camera.focusRequest
            v.window?.makeFirstResponder(v)
        }
    }
}

/// ARView in non-AR mode with mouse, trackpad and scroll controls for the orbit camera.
final class LandscapeLogicsARView: ARView {
    var camera: OrbitCamera? {
        didSet {
            guard camera !== oldValue else { return }
            camera?.obstacles = built.map(WalkObstacles.init)
            camera?.ground = { [weak self] p in
                guard let self else { return 0 }
                return Float(self.builder.site.surfaceAt(Double(p.x), Double(-p.z), counters: false))
            }
        }
    }
    var focusRequestSeen = 0
    var onSelect: ((String?) -> Void)?
    /// Set while the 3D Measure is on: clicks pick surface points instead of selecting.
    var onSurfaceClick: ((SIMD3<Double>) -> Void)?
    private let fog = LiveFog()
    private let builder = SceneBuilder()
    private var built: Project?
    private let world = AnchorEntity(world: .zero)
    private let cameraEntity = PerspectiveCamera()
    private let motion = SceneMotion()
    private var motionTimer: Timer?
    private var skyTask: Task<Void, Never>?
    private var lastSkyKey = ""

    required init(frame: CGRect) {
        super.init(frame: frame)
        // The fog post-process passes frames through while fog is off. It has to be installed
        // before a camera entity joins the scene: RealityKit traps if it's set afterward.
        let f = fog
        let fogPass: @Sendable (ARView.PostProcessContext) -> Void = { ctx in f.process(ctx) }
        renderCallbacks.postProcess = fogPass
        scene.addAnchor(world)
        let camAnchor = AnchorEntity(world: .zero)
        camAnchor.addChild(cameraEntity)
        scene.addAnchor(camAnchor)
        cameraEntity.camera.far = 3000
        environment.background = .color(NSColor(srgbRed: 0.70, green: 0.82, blue: 0.94, alpha: 1))
        EditorRegistry.shared.views.add(self)
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("not used") }

    func show(_ project: Project) {
        guard built != project else { return }
        let skyKey = "\(project.env.time)|\(project.env.date)|\(project.env.realSun)|\(project.env.sky)|\(project.env.importedSky?.id ?? "")|\(project.site.north)|\(project.site.lat ?? 0)"
        let design = builder.update(project)
        if design.parent == nil { world.addChild(design) }
        motion.bind(design)
        if motion.isEmpty {
            motionTimer?.invalidate()
            motionTimer = nil
        } else if motionTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    self.motion.apply(seconds: ProcessInfo.processInfo.systemUptime, lightsOn: self.builder.lighting.lightsOn)
                }
            }
            motionTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        updateFog(project)
        continuePendingWork()
        built = project
        camera?.obstacles = WalkObstacles(project)
        if skyKey != lastSkyKey {
            lastSkyKey = skyKey
            let state = builder.lighting
            let (zenith, horizon, _) = state.skyColors
            environment.background = .color(zenith.mixed(with: horizon, 0.55))
            skyTask?.cancel()
            skyTask = Task { @MainActor [weak self] in
                guard let self, let env = await self.builder.sky(for: state), !Task.isCancelled else { return }
                self.environment.lighting.resource = env
                self.environment.lighting.intensityExponent = state.skyExposure
                self.environment.background = .skybox(env)
            }
        }
    }

    /// Atmospheric fog & filmic color grade in the live view (see LiveFog).
    private func updateFog(_ project: Project) {
        let light = builder.lighting
        fog.configure(density: project.env.fogDensity(siteSpanM: max(project.site.width, project.site.depth)),
                      horizon: light.skyColors.1,
                      exposure: project.env.exposure,
                      golden: light.golden,
                      night: light.night)
    }

    private var pendingTask: Task<Void, Never>?

    /// Keeps building plants and items over the next frames until the design is complete.
    private func continuePendingWork() {
        pendingTask?.cancel()
        guard builder.hasPendingWork else { return }
        pendingTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.builder.hasPendingWork, let p = self.built {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                _ = self.builder.update(p)
            }
        }
    }

    func applyCamera() {
        guard let c = camera else { return }
        cameraEntity.camera.fieldOfViewInDegrees = c.fov
        cameraEntity.look(at: c.target, from: c.eye, relativeTo: nil)
    }

    // MARK: - Input

    override var acceptsFirstResponder: Bool { true }
    private var dragButtonIsPan = false
    private var mouseDraggedSincePress = false
    private var firstPerson: Bool { (camera?.mode ?? .orbit) != .orbit }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        mouseDraggedSincePress = false
        dragButtonIsPan = event.modifierFlags.contains(.option) || event.modifierFlags.contains(.shift)
    }

    override func mouseDragged(with event: NSEvent) {
        mouseDraggedSincePress = true
        if firstPerson { camera?.look(dx: Float(event.deltaX), dy: Float(event.deltaY)) }
        else if dragButtonIsPan { camera?.pan(dx: Float(event.deltaX), dy: Float(-event.deltaY)) }
        else { camera?.orbit(dx: Float(event.deltaX), dy: Float(event.deltaY)) }
    }

    override func mouseUp(with event: NSEvent) {
        if !mouseDraggedSincePress, !dragButtonIsPan, !firstPerson, let onSurfaceClick, let project = built {
            let point = convert(event.locationInWindow, from: nil)
            let screen = isFlipped ? point : CGPoint(x: point.x, y: bounds.height - point.y)
            if let ray = ray(through: screen), let hit = SiteModel(project).firstSurfaceHit(origin: SIMD3<Double>(ray.origin), direction: SIMD3<Double>(ray.direction)) {
                onSurfaceClick(hit)
            }
            return
        }
        guard !mouseDraggedSincePress, !dragButtonIsPan, !firstPerson,
              let onSelect, let design = world.children.first, let project = built else { return }
        let point = convert(event.locationInWindow, from: nil)
        let screen = isFlipped ? point : CGPoint(x: point.x, y: bounds.height - point.y)
        guard let ray = ray(through: screen) else { return }

        func rayDistance(_ bounds: BoundingBox) -> Float? {
            var low: Float = 0, high: Float = .infinity
            for axis in 0..<3 {
                let dir = ray.direction[axis], origin = ray.origin[axis]
                if abs(dir) < 1e-6 {
                    if origin < bounds.min[axis] || origin > bounds.max[axis] { return nil }
                    continue
                }
                let a = (bounds.min[axis] - origin) / dir, b = (bounds.max[axis] - origin) / dir
                low = max(low, min(a, b))
                high = min(high, max(a, b))
                if high < low { return nil }
            }
            return low
        }

        let ids = Set(project.objects.filter { !$0.isHidden }.map(\.id))
        var nearest: (String, Float)?
        for group in design.children where group.name == "placed" || group.name == "world" {
            for entity in group.children where ids.contains(entity.name) {
                let bounds = entity.visualBounds(relativeTo: nil)
                guard max(bounds.extents.x, bounds.extents.y, bounds.extents.z) > 0.01,
                      let distance = rayDistance(bounds), distance < (nearest?.1 ?? .infinity) else { continue }
                nearest = (entity.name, distance)
            }
        }
        onSelect(nearest?.0)
    }

    override func rightMouseDragged(with event: NSEvent) {
        if firstPerson { camera?.look(dx: Float(event.deltaX), dy: Float(event.deltaY)) }
        else { camera?.pan(dx: Float(event.deltaX), dy: Float(-event.deltaY)) }
    }

    override func otherMouseDragged(with event: NSEvent) { rightMouseDragged(with: event) }

    override func scrollWheel(with event: NSEvent) {
        if firstPerson {
            // Scroll moves forward and back; a trackpad's sideways scroll turns.
            let k: Float = event.hasPreciseScrollingDeltas ? 0.02 : 0.25
            camera?.move(forward: Float(event.scrollingDeltaY) * k * speed, right: 0, up: 0, dt: 1.0 / 60)
            if event.hasPreciseScrollingDeltas { camera?.turn(Float(-event.scrollingDeltaX) * 0.004) }
            return
        }
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            // Trackpad: two-finger scroll orbits; with Shift it pans.
            if event.modifierFlags.contains(.shift) { camera?.pan(dx: Float(event.scrollingDeltaX), dy: Float(event.scrollingDeltaY)) }
            else { camera?.orbit(dx: Float(-event.scrollingDeltaX), dy: Float(-event.scrollingDeltaY)) }
        } else {
            camera?.zoom(pow(1.0025, Float(-event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 12)))
        }
    }

    override func magnify(with event: NSEvent) {
        if firstPerson { camera?.zoomFOV(Float(1 - event.magnification)) } else { camera?.zoom(Float(1 - event.magnification)) }
    }

    // MARK: Keyboard movement

    private enum Key {
        static let w: UInt16 = 13, a: UInt16 = 0, s: UInt16 = 1, d: UInt16 = 2, q: UInt16 = 12, e: UInt16 = 14, c: UInt16 = 8
        static let space: UInt16 = 49, escape: UInt16 = 53, left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
        static let movement: Set<UInt16> = [w, a, s, d, q, e, c, space, left, right, down, up]
    }

    private var held: Set<UInt16> = []
    private var moveTimer: Timer?
    private var lastTick = Date()

    /// Meters per second (walking pace, or a brisk flight), times 3 with Shift.
    private var speed: Float {
        let base: Float = camera?.mode == .fly ? 8 : 1.5
        return NSEvent.modifierFlags.contains(.shift) ? base * 3 : base
    }

    override func keyDown(with event: NSEvent) {
        if firstPerson {
            if event.keyCode == Key.escape { stopMoving(); camera?.setMode(.orbit); return }
            if Key.movement.contains(event.keyCode), !event.modifierFlags.contains(.command) {
                held.insert(event.keyCode)
                startMoving()
                return
            }
        }
        switch event.charactersIgnoringModifiers {
        case "f":
            if let p = built { camera?.frame(p, force: true) }
        default: super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if held.remove(event.keyCode) == nil { super.keyUp(with: event) }
    }

    override func resignFirstResponder() -> Bool {
        held.removeAll()
        return super.resignFirstResponder()
    }

    private func startMoving() {
        guard moveTimer == nil else { return }
        lastTick = Date()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        moveTimer = t
    }

    private func stopMoving() {
        moveTimer?.invalidate()
        moveTimer = nil
        held.removeAll()
    }

    private func tick() {
        let now = Date()
        let dt = Float(min(0.1, now.timeIntervalSince(lastTick)))
        lastTick = now
        guard let camera, camera.mode != .orbit else { stopMoving(); return }
        // Keep ticking after the keys come up until walk mode has settled to standing height.
        guard !held.isEmpty || camera.walkHeightError > 0.005 else { stopMoving(); return }
        step(camera, dt: dt)
    }

    private func step(_ camera: OrbitCamera, dt: Float) {
        func axis(_ plus: [UInt16], _ minus: [UInt16]) -> Float {
            (plus.contains { held.contains($0) } ? 1 : 0) - (minus.contains { held.contains($0) } ? 1 : 0)
        }
        let v = speed * dt
        let fwd = axis([Key.w, Key.up], [Key.s, Key.down])
        let side = axis([Key.d], [Key.a])
        let up = camera.mode == .fly ? axis([Key.e, Key.space], [Key.q, Key.c]) : 0
        let turnAxis = axis([Key.right], [Key.left])
        if turnAxis != 0 { camera.turn(turnAxis * 1.6 * dt) }
        camera.move(forward: fwd * v, right: side * v, up: up * v, dt: dt)
    }

    /// Debug: simulates holding keys for a number of frames.
    func simulate(keys: Set<UInt16>, frames: Int) {
        guard let camera else { return }
        held = keys
        for _ in 0..<frames { step(camera, dt: 1.0 / 60) }
        held.removeAll()
    }

    static let debugForwardKey = Key.w
    static let debugUpKey = Key.e

    /// The current frame as an image (for debug snapshots).
    func snapshotImage() async -> NSImage? {
        await withCheckedContinuation { cont in snapshot(saveToHDR: false) { cont.resume(returning: $0) } }
    }
}
