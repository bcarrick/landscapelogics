// Copied from apps/mac/Sources/GroundworkApp/SceneDetails.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Fence styles, gates, wall pillars and deck stairs. Repeated parts (pickets, balusters, slats)
// are merged into one mesh per run so long fences stay fast.

import UIKit
import GroundworkCore

extension MeshData {
    /// Adds an axis-aligned box (in a run's local frame: x along the run, y up, z across).
    mutating func addBox(center c: SIMD3<Float>, size s: SIMD3<Float>) {
        let h = s / 2
        let v = { (x: Float, y: Float, z: Float) in SIMD3<Float>(c.x + x * h.x, c.y + y * h.y, c.z + z * h.z) }
        addFan([v(-1, -1, 1), v(1, -1, 1), v(1, 1, 1), v(-1, 1, 1)], normal: [0, 0, 1])
        addFan([v(1, -1, -1), v(-1, -1, -1), v(-1, 1, -1), v(1, 1, -1)], normal: [0, 0, -1])
        addFan([v(1, -1, 1), v(1, -1, -1), v(1, 1, -1), v(1, 1, 1)], normal: [1, 0, 0])
        addFan([v(-1, -1, -1), v(-1, -1, 1), v(-1, 1, 1), v(-1, 1, -1)], normal: [-1, 0, 0])
        addFan([v(-1, 1, 1), v(1, 1, 1), v(1, 1, -1), v(-1, 1, -1)], normal: [0, 1, 0])
        addFan([v(-1, -1, -1), v(1, -1, -1), v(1, -1, 1), v(-1, -1, 1)], normal: [0, -1, 0])
    }
}

extension SceneBuilder {
    // MARK: - Fences and railings

    /// One straight fence run from a to b with its base at `base` (both ends on the ground).
    func fenceRun(_ w: WallObj, _ a: Vec2, _ b: Vec2, base: Double, drop: Double) -> Entity {
        let len = hypot(b.x - a.x, b.y - a.y)
        let e = Entity()
        guard len > 0.01 else { return e }
        let H = Float(w.height), L = Float(len)
        let style = w.fence.style
        let color = w.fence.color
        var wood = MeshData(), metal = MeshData(), clear = MeshData()
        let post = Float(max(0.05, w.fence.postSize))
        let below = Float(drop)
        // Posts.
        let nPosts = max(1, Int((len / max(0.5, w.fence.postSpacing)).rounded(.up)))
        let postMesh: Bool = !["glass"].contains(style)
        for k in 0...nPosts {
            let x = -L / 2 + L * Float(k) / Float(nPosts)
            let ph = H + 0.05 + below
            guard postMesh || k == 0 || k == nPosts else { continue }
            if style == "wrought-iron" || style == "cable" || style == "chain-link" { metal.addBox(center: [x, H + 0.05 - ph / 2, 0], size: [post, ph, post]) }
            else { wood.addBox(center: [x, H + 0.05 - ph / 2, 0], size: [post, ph, post]) }
        }
        func rails(_ ys: [Float], _ th: Float = 0.04, depth: Float = 0.04, into m: inout MeshData) { for y in ys { m.addBox(center: [0, y, 0], size: [L, th, depth]) } }
        switch style {
        case "picket":
            rails([H * 0.25, H * 0.75], into: &wood)
            var x = -L / 2 + 0.06
            while x < L / 2 - 0.03 { wood.addBox(center: [x, H * 0.48, 0.03], size: [0.07, H * 0.92, 0.02]); x += 0.14 }
        case "horizontal":
            var y: Float = 0.08
            while y < H - 0.05 { wood.addBox(center: [0, y, 0.03], size: [L, 0.13, 0.02]); y += 0.155 }
        case "split-rail":
            rails([H * 0.35, H * 0.7, H * 0.98], 0.11, depth: 0.08, into: &wood)
        case "ranch":
            rails([H * 0.3, H * 0.62, H * 0.94], 0.14, depth: 0.03, into: &wood)
        case "wrought-iron":
            rails([0.12, H - 0.08], 0.03, depth: 0.03, into: &metal)
            var x = -L / 2 + 0.06
            while x < L / 2 - 0.03 { metal.addBox(center: [x, H / 2, 0], size: [0.018, H - 0.04, 0.018]); x += 0.12 }
        case "baluster":
            rails([0.08, H - 0.04], 0.06, depth: 0.09, into: &wood)
            var x = -L / 2 + 0.07
            while x < L / 2 - 0.03 { wood.addBox(center: [x, H / 2, 0], size: [0.04, H - 0.1, 0.04]); x += 0.12 }
        case "cable":
            rails([H - 0.03], 0.06, depth: 0.09, into: &wood)
            var y: Float = 0.1
            while y < H - 0.08 { metal.addBox(center: [0, y, 0], size: [L, 0.006, 0.006]); y += 0.08 }
        case "chain-link":
            rails([H - 0.02], 0.04, depth: 0.04, into: &metal)
            clear.addBox(center: [0, H / 2, 0], size: [L, H, 0.004])
        case "glass":
            rails([H - 0.03], 0.06, depth: 0.07, into: &metal)
            clear.addBox(center: [0, H / 2 - 0.02, 0], size: [L, H - 0.1, 0.012])
        case "lattice-top":
            wood.addBox(center: [0, H * 0.4, 0], size: [L, H * 0.78, 0.025])
            rails([H * 0.8, H - 0.02], 0.04, depth: 0.05, into: &wood)
            var x = -L / 2
            while x < L / 2 { wood.addBox(center: [x, H * 0.9, 0.015], size: [0.02, H * 0.18, 0.01]); x += 0.1 }
        case "vinyl":
            wood.addBox(center: [0, H / 2, 0], size: [L, H - 0.02, 0.03])
        case "board-on-board":
            var x = -L / 2 + 0.07
            var front = true
            while x < L / 2 { wood.addBox(center: [x, H / 2, front ? 0.022 : -0.002], size: [0.14, H * 0.98, 0.02]); x += 0.11; front.toggle() }
            rails([0.2, H - 0.25], 0.09, depth: 0.04, into: &wood)
        default: // privacy
            var x = -L / 2 + 0.07
            while x < L / 2 { wood.addBox(center: [x, H / 2, 0.02], size: [0.135, H * 0.98, 0.018]); x += 0.14 }
            rails([0.2, H - 0.25], 0.09, depth: 0.04, into: &wood)
        }
        let woodMat = material(color, roughness: style == "vinyl" ? 0.4 : 0.85)
        if let m = wood.resource() { e.addChild(model(m, woodMat)) }
        if let m = metal.resource() { e.addChild(model(m, material(style == "chain-link" || style == "cable" ? "#9aa0a6" : "#222222", roughness: 0.4, metallic: 0.8))) }
        if let m = clear.resource() {
            var g = PhysicallyBasedMaterial()
            g.baseColor = .init(tint: style == "chain-link" ? NSColor(white: 0.55, alpha: 1) : NSColor(srgbRed: 0.75, green: 0.85, blue: 0.9, alpha: 1))
            g.blending = .transparent(opacity: .init(floatLiteral: style == "chain-link" ? 0.35 : 0.25))
            g.roughness = 0.1
            e.addChild(ModelEntity(mesh: m, materials: [g]))
        }
        place(e, a, b, y: base)
        return e
    }

    /// Gates along a wall or fence path, drawn as framed panels a little proud of the fence.
    func gates(_ w: WallObj, pts: [Vec2]) -> Entity {
        let root = Entity()
        guard !w.gates.isEmpty, pts.count >= 2 else { return root }
        let segs = w.closed ? pts.count : pts.count - 1
        var lengths: [Double] = []
        for i in 0..<segs { let a = pts[i], b = pts[(i + 1) % pts.count]; lengths.append(hypot(b.x - a.x, b.y - a.y)) }
        for g in w.gates {
            var d = g.position
            for i in 0..<segs {
                if d > lengths[i] && i < segs - 1 { d -= lengths[i]; continue }
                let a = pts[i], b = pts[(i + 1) % pts.count]
                let u = Vec2((b.x - a.x) / max(1e-9, lengths[i]), (b.y - a.y) / max(1e-9, lengths[i]))
                let c = Vec2(a.x + u.x * d, a.y + u.y * d)
                let l = Vec2(c.x - u.x * g.width / 2, c.y - u.y * g.width / 2), r = Vec2(c.x + u.x * g.width / 2, c.y + u.y * g.width / 2)
                var m = MeshData()
                let W = Float(g.width), H = Float(w.height * 0.95)
                let leaves = g.style == "double" ? 2 : 1
                for k in 0..<leaves {
                    let lw = W / Float(leaves), cx = -W / 2 + lw * (Float(k) + 0.5)
                    m.addBox(center: [cx, 0.1, 0.06], size: [lw - 0.02, 0.06, 0.04])
                    m.addBox(center: [cx, H - 0.05, 0.06], size: [lw - 0.02, 0.06, 0.04])
                    m.addBox(center: [cx - lw / 2 + 0.04, H / 2, 0.06], size: [0.06, H, 0.04])
                    m.addBox(center: [cx + lw / 2 - 0.04, H / 2, 0.06], size: [0.06, H, 0.04])
                    var x = cx - lw / 2 + 0.12
                    while x < cx + lw / 2 - 0.08 { m.addBox(center: [x, H / 2, 0.065], size: [0.09, H - 0.12, 0.02]); x += 0.11 }
                }
                if let mesh = m.resource() {
                    let gate = model(mesh, material(NSColor(hex: w.fence.color).mixed(with: .black, 0.18).hexString, roughness: 0.8))
                    place(gate, l, r, y: site.wallBaseAt(w, c.x, c.y))
                    root.addChild(gate)
                }
                break
            }
        }
        return root
    }

    /// Pillars along a wall at the ends, corners and every `spacing`.
    func pillars(_ w: WallObj, pts: [Vec2]) -> Entity {
        let root = Entity()
        guard w.pillars.enabled, pts.count >= 2 else { return root }
        var spots: [Vec2] = []
        let segs = w.closed ? pts.count : pts.count - 1
        for i in 0..<segs {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let len = hypot(b.x - a.x, b.y - a.y)
            let n = max(1, Int((len / max(0.5, w.pillars.spacing)).rounded(.up)))
            for k in 0..<n { spots.append(Vec2(a.x + (b.x - a.x) * Double(k) / Double(n), a.y + (b.y - a.y) * Double(k) / Double(n))) }
        }
        if !w.closed, let last = pts.last { spots.append(last) }
        let mat = material(w.pillars.material)
        let capMat = material(w.cap.material)
        for p in spots {
            let base = site.wallBaseAt(w, p.x, p.y)
            let h = w.height + w.pillars.extra + 0.3
            let mesh: MeshResource = w.pillars.round ? .generateCylinder(height: Float(h), radius: Float(w.pillars.width / 2)) : Mesh.box(SIMD3(Float(w.pillars.width), Float(h), Float(w.pillars.width)))
            let pil = model(mesh, mat)
            pil.position = SIMD3(Float(p.x), Float(base - 0.3 + h / 2), Float(-p.y))
            root.addChild(pil)
            let top = Float(base + w.height + w.pillars.extra)
            switch w.pillars.cap {
            case "none": break
            case "ball":
                let ball = model(.generateSphere(radius: Float(w.pillars.width * 0.35)), capMat)
                ball.position = SIMD3(Float(p.x), top + Float(w.pillars.width * 0.35), Float(-p.y))
                root.addChild(ball)
            case "pyramid":
                let cone = model(.generateCone(height: Float(w.pillars.width * 0.5), radius: Float(w.pillars.width * 0.62)), capMat)
                cone.position = SIMD3(Float(p.x), top + Float(w.pillars.width * 0.25), Float(-p.y))
                root.addChild(cone)
            case "light":
                let lamp = model(Mesh.box(SIMD3(Float(w.pillars.width * 0.5), Float(w.pillars.width * 0.6), Float(w.pillars.width * 0.5))), material("#2a2a2a", roughness: 0.4, metallic: 0.6))
                lamp.position = SIMD3(Float(p.x), top + Float(w.pillars.width * 0.3), Float(-p.y))
                root.addChild(lamp)
            default:
                let cap = model(Mesh.box(SIMD3(Float(w.pillars.width + 0.06), 0.06, Float(w.pillars.width + 0.06))), capMat)
                cap.position = SIMD3(Float(p.x), top + 0.03, Float(-p.y))
                root.addChild(cap)
            }
        }
        return root
    }

    // MARK: - Deck stairs

    func deckStairs(_ d: DeckObj, outline: [Vec2], groundRef: Double) -> Entity {
        let root = Entity()
        let n = d.points.count
        guard n >= 3 else { return root }
        let ccw = Polygon.signedArea(d.points.map(\.vec)) >= 0
        let boards = material(d.boards.material)
        for st in d.stairs where st.edge >= 0 && st.edge < n {
            let a = d.points[st.edge].vec, b = d.points[(st.edge + 1) % n].vec
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 0.3 else { continue }
            let u = Vec2((b.x - a.x) / len, (b.y - a.y) / len)
            let out = ccw ? Vec2(u.y, -u.x) : Vec2(-u.y, u.x)
            let c = Vec2(a.x + u.x * st.offset, a.y + u.y * st.offset)
            // Rise from the ground at the stair foot to the deck surface (relative to the deck's ground reference).
            let rise = d.height
            let steps = max(1, Int((rise / 0.18).rounded()))
            let riser = rise / Double(steps), tread = 0.28
            var m = MeshData()
            for k in 0..<steps {
                let top = Float(rise - riser * Double(k + 1))
                guard top > 0.005 else { continue }
                let dist = tread * (Double(k) + 0.5)
                let p = Vec2(c.x + out.x * dist, c.y + out.y * dist)
                _ = p
                m.addBox(center: [0, top / 2, Float(dist)], size: [Float(st.width), top, Float(tread)])
            }
            if let mesh = m.resource() {
                let e = model(mesh, boards)
                // Local frame: x along the deck edge, z pointing away from the deck.
                e.position = SIMD3(Float(c.x), 0, Float(-c.y))
                e.orientation = simd_quatf(angle: Float(atan2(u.y, u.x)), axis: [0, 1, 0]) * simd_quatf(angle: ccw ? 0 : .pi, axis: [0, 1, 0])
                root.addChild(e)
            }
        }
        return root
    }
}
