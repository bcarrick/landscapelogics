// The 3D view's camera: orbit around a target, pan, zoom, and animated moves between views.
// Walk and fly modes turn it into a first-person camera that looks around its own eye point.

import Foundation
import LandscapeLogicsCore
import simd

enum CameraMode: String, CaseIterable, Identifiable {
    case orbit = "Orbit"
    case walk = "Walk"
    case fly = "Fly"
    var id: String { rawValue }

    var hint: String {
        switch self {
        case .orbit: ""
        case .walk: "W A S D or arrow keys to walk · Drag to look · Shift to run · Esc to orbit"
        case .fly: "W A S D to fly · E or Space to rise · Q or C to descend · Drag to look · Shift for speed · Esc to orbit"
        }
    }
}

@MainActor
@Observable
final class OrbitCamera {
    /// Standing eye height in walk mode (meters).
    static let eyeHeight: Float = 1.65
    /// How close a walker gets to walls (meters).
    static let walkerRadius = 0.35

    private(set) var mode: CameraMode = .orbit
    /// Bumped when the 3D view should take keyboard focus (entering walk or fly).
    private(set) var focusRequest = 0
    /// Height of the walkable surface under a world point. Set by the 3D view.
    @ObservationIgnored var ground: ((SIMD3<Float>) -> Float)?
    /// Houses, walls and fences that stop a walker. Set by the 3D view.
    @ObservationIgnored var obstacles: WalkObstacles?
    var target = SIMD3<Float>(0, 1, 0)
    /// Angle around the vertical axis (radians; 0 looks north from the south).
    var yaw: Float = -0.55
    /// Angle above the horizon (radians).
    var pitch: Float = 0.55
    var distance: Float = 40
    var fov: Float = 50
    /// Bumped on every change so views can redraw.
    private(set) var revision = 0
    @ObservationIgnored private var animation: Timer?
    @ObservationIgnored private var framedProject: String?
    @ObservationIgnored private var viewportAspect: Float?
    @ObservationIgnored private var overviewPose: Renderers.Camera?

    var eye: SIMD3<Float> {
        target + SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * distance
    }

    private func changed() { revision &+= 1 }

    func jumpTo(target: SIMD3<Float>, distance: Float, yaw: Float, pitch: Float) {
        animation?.invalidate()
        mode = .orbit
        self.target = target
        self.distance = max(2, distance)
        self.yaw = yaw
        self.pitch = max(0.05, min(1.5, pitch))
        changed()
    }

    /// Level direction the camera faces.
    var heading: SIMD3<Float> { SIMD3(-sin(yaw), 0, -cos(yaw)) }
    /// Level direction to the camera's right.
    var rightVector: SIMD3<Float> { SIMD3(cos(yaw), 0, -sin(yaw)) }
    /// Direction the camera looks, including pitch.
    var lookDirection: SIMD3<Float> { -SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) }

    // MARK: - Walk and fly

    func setMode(_ m: CameraMode) {
        guard m != mode else { return }
        animation?.invalidate()
        let old = mode
        let e = eye
        mode = m
        switch m {
        case .walk:
            // Stand where the orbit was centered (or under the flyer), looking the same way, level.
            var p = old == .orbit ? target : e
            if let ob = obstacles {
                let c = ob.nearestClear(Vec2(Double(p.x), Double(-p.z)), radius: Self.walkerRadius)
                p.x = Float(c.x)
                p.z = Float(-c.y)
            }
            p.y = (ground?(p) ?? 0) + Self.eyeHeight
            place(eye: p, yaw: yaw, pitch: 0.05)
            focusRequest &+= 1
        case .fly:
            place(eye: e, yaw: yaw, pitch: pitch)
            focusRequest &+= 1
        case .orbit:
            // Orbit a point on the ground a few meters ahead.
            var t = e + heading * 8
            t.y = ground?(t) ?? 0
            set(eye: e.y - t.y < 1 ? SIMD3(e.x, t.y + 3, e.z) : e, target: t)
        }
        changed()
    }

    /// Puts a first-person eye at `e`, keeping the target a meter ahead.
    private func place(eye e: SIMD3<Float>, yaw y: Float, pitch p: Float) {
        yaw = y
        pitch = p
        distance = 1
        target = e - SIMD3(cos(p) * sin(y), sin(p), cos(p) * cos(y)) * distance
    }

    /// Turns the first-person camera (mouse deltas in points).
    func look(dx: Float, dy: Float) {
        animation?.invalidate()
        place(eye: eye, yaw: yaw - dx * 0.004, pitch: max(-1.45, min(1.45, pitch + dy * 0.004)))
        changed()
    }

    /// Turns by an angle in radians (positive turns right).
    func turn(_ radians: Float) {
        place(eye: eye, yaw: yaw - radians, pitch: pitch)
        changed()
    }

    /// Moves the first-person camera. Walking stays level and eases to standing height over the
    /// surface underfoot; flying moves along the view and stays above the ground.
    func move(forward f: Float, right r: Float, up u: Float, dt: Float) {
        animation?.invalidate()
        var e = eye
        if mode == .fly {
            e += lookDirection * f + rightVector * r + SIMD3(0, u, 0)
            if let g = ground?(e) { e.y = max(e.y, g + 0.3) }
        } else {
            let from = e
            e += heading * f + rightVector * r
            if let ob = obstacles {
                let to = ob.resolve(from: Vec2(Double(from.x), Double(-from.z)), to: Vec2(Double(e.x), Double(-e.z)), radius: Self.walkerRadius)
                e.x = Float(to.x)
                e.z = Float(-to.y)
            }
            if let g = ground?(e) { e.y += (g + Self.eyeHeight - e.y) * min(1, dt * 10) }
        }
        place(eye: e, yaw: yaw, pitch: pitch)
        changed()
    }

    /// How far walk mode still has to ease to reach standing height.
    var walkHeightError: Float {
        guard mode == .walk, let g = ground?(eye) else { return 0 }
        return abs(g + Self.eyeHeight - eye.y)
    }

    func zoomFOV(_ factor: Float) {
        fov = max(20, min(100, fov * factor))
        changed()
    }

    func updateViewport(_ size: CGSize, project: Project) {
        guard size.width > 0, size.height > 0 else { return }
        let aspect = Float(size.width / size.height)
        guard viewportAspect != aspect || framedProject != project.id else { return }
        let followsOverview = overviewPose.map { overview in
            mode == .orbit && fov == overview.fov && target == overview.target &&
                simd_distance(eye, overview.eye) < max(0.01, distance * 0.0001)
        } ?? false
        viewportAspect = aspect
        frame(project, force: followsOverview)
    }

    /// Frames the whole site from the south-west, once per project (or when forced).
    func frame(_ p: Project, force: Bool = false, animated: Bool = false) {
        guard force || framedProject != p.id else { return }
        framedProject = p.id
        if !force, let id = p.initialCameraID, let camera = p.savedCameras.first(where: { $0.id == id }),
           camera.position.count == 3, camera.target.count == 3 {
            overviewPose = nil
            mode = .orbit
            set(eye: SIMD3(camera.position.map(Float.init)), target: SIMD3(camera.target.map(Float.init)), fov: Float(camera.fov))
            return
        }
        let animateOverview = animated && mode == .orbit
        mode = .orbit
        var cam = Renderers.Camera.overview(p)
        if let viewportAspect {
            cam.eye = fittingEye(for: p, camera: cam, aspect: viewportAspect)
        }
        overviewPose = cam
        if animateOverview {
            animate(to: cam.eye, target: cam.target, fov: cam.fov, duration: 0.36)
        } else {
            set(eye: cam.eye, target: cam.target, fov: cam.fov)
        }
    }

    /// Fits the site corners in the camera's horizontal and vertical fields of view.
    private func fittingEye(for project: Project, camera: Renderers.Camera, aspect: Float) -> SIMD3<Float> {
        let site = project.site
        guard site.width > 0, site.depth > 0, aspect.isFinite, aspect > 0 else { return camera.eye }
        let forward = simd_normalize(camera.target - camera.eye)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let vertical = tan(camera.fov * .pi / 360) * 0.86
        let horizontal = vertical * aspect
        var distance = simd_distance(camera.eye, camera.target)
        for x in [site.x, site.x + site.width] {
            for y in [site.y, site.y + site.depth] {
                let corner = SIMD3<Float>(Float(x), Float(project.terrain.base), Float(-y))
                let offset = corner - camera.target
                let depth = simd_dot(offset, forward)
                let required = max(abs(simd_dot(offset, right)) / horizontal,
                                   abs(simd_dot(offset, up)) / vertical) - depth
                distance = max(distance, required)
            }
        }
        return camera.target - forward * distance
    }

    func set(eye: SIMD3<Float>, target t: SIMD3<Float>, fov f: Float? = nil) {
        animation?.invalidate()
        target = t
        let d = eye - t
        distance = max(0.5, simd_length(d))
        pitch = asin(max(-0.999, min(0.999, d.y / distance)))
        yaw = atan2(d.x, d.z)
        if let f { fov = f }
        changed()
    }

    func orbit(dx: Float, dy: Float) {
        animation?.invalidate()
        yaw -= dx * 0.008
        pitch = max(-0.05, min(1.52, pitch + dy * 0.008))
        changed()
    }

    func pan(dx: Float, dy: Float) {
        animation?.invalidate()
        let k = distance * 0.0016
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        let forward = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
        target += (-right * dx + forward * dy) * k
        changed()
    }

    func zoom(_ factor: Float) {
        animation?.invalidate()
        distance = max(1, min(1500, distance * factor))
        changed()
    }

    /// Glides to a view (eased), like the web app's camera transitions.
    func animate(to eye: SIMD3<Float>, target t: SIMD3<Float>, fov f: Float, duration: Double = 0.9) {
        animation?.invalidate()
        let fromEye = self.eye, fromTarget = target, fromFov = fov
        let start = Date()
        animation = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let k = Float(min(1, Date().timeIntervalSince(start) / duration))
                let e = k < 0.5 ? 2 * k * k : 1 - pow(-2 * k + 2, 2) / 2
                let anim = self.animation
                self.animation = nil
                self.set(eye: fromEye + (eye - fromEye) * e, target: fromTarget + (t - fromTarget) * e, fov: fromFov + (f - fromFov) * e)
                self.animation = anim
                if k >= 1 { timer.invalidate(); self.animation = nil }
            }
        }
    }

    var renderCamera: Renderers.Camera { Renderers.Camera(eye: eye, target: target, fov: fov) }
}
