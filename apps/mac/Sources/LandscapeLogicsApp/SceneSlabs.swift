// Hardscape slabs (holes, coping), planters (mitered walls, cap, fill, curb), decks (boards,
// picture frame, fascia, skirt or framing) and mitered wall runs. Built at absolute heights.

import AppKit
import LandscapeLogicsCore
import RealityKit

extension SceneBuilder {
    // MARK: - Hardscape

    func hardscapeSlab(_ h: HardscapeObj) -> Entity {
        let e = Entity()
        let pr = PreparedShape(points: h.points, holes: h.holes)
        guard pr.outer.count >= 3 else { return e }
        let t = site.terrain
        let follow = h.followTerrain && !t.isFlat
        let level = site.hardscapeTop(h)
        let lift = max(0.012, h.height)
        let displacement = surfaceDisplacement(h.surface)
        let top: Mesh.HeightFn = { x, y in
            let underlying = follow ? t.heightAt(x, y) + lift : level
            return underlying + (displacement?(x, y) ?? 0)
        }
        let thick = max(0.05, h.thickness)
        let bottom: Mesh.HeightFn = { x, y in min(top(x, y) - thick, t.heightAt(x, y) - 0.04) }
        let edge = displacement != nil ? 0.09 : 0
        let conform: TerrainField? = follow ? t : nil
        let shapes = WaterCutouts(site.project).subtract(from: Shape2D(outer: pr.outer, holes: pr.holes))
        if let m = Mesh.slab(shapes, top: top, bottom: bottom, maxEdge: edge, terrain: conform) { e.addChild(model(m, material(h.surface))) }
        if h.coping.enabled, h.coping.width > 0.005 {
            let c = h.coping
            let band = Mesh.band(pr.outer, inner: c.width, outer: max(0, c.lip))
            let ctop: Mesh.HeightFn = { top($0, $1) + c.raise }
            let cbot: Mesh.HeightFn = { x, y in min(top(x, y) + c.raise - 0.05, t.heightAt(x, y) - 0.02) }
            if let m = Mesh.slab(band, top: ctop, bottom: cbot, maxEdge: edge, terrain: conform) { e.addChild(model(m, material(c.material))) }
        }
        return e
    }

    // MARK: - Planters

    func planterSlab(_ p: PlanterObj) -> Entity {
        let e = Entity()
        let pr = PreparedShape(points: p.points, holes: p.holes)
        guard pr.outer.count >= 3 else { return e }
        let t = site.terrain
        let follow = p.followTerrain && p.height >= 0 && !t.isFlat
        let level = site.planterTop(p)
        let top: Mesh.HeightFn = follow ? { t.heightAt($0, $1) + p.height } : { _, _ in level }
        let bottom: Mesh.HeightFn = { x, y in min(top(x, y) - 0.3, t.heightAt(x, y) - 0.4) }
        let conform: TerrainField? = follow ? t : nil
        let wall = Mesh.band(pr.outer, inner: p.wallThickness)
        if let m = Mesh.slab(wall, top: top, bottom: bottom, terrain: conform) { e.addChild(model(m, material(p.wall))) }
        let inner = Polygon.group(Offset.polygon(pr.outer, by: -p.wallThickness))
        let fillTop: Mesh.HeightFn = { top($0, $1) - p.fillDepth }
        if let m = Mesh.slab(inner, top: fillTop, bottom: { fillTop($0, $1) - 0.05 }, terrain: conform) { e.addChild(model(m, material(p.fill))) }
        if p.cap.enabled {
            let cap = Mesh.band(pr.outer, inner: p.wallThickness + p.cap.overhang, outer: p.cap.overhang)
            if let m = Mesh.slab(cap, top: { top($0, $1) + 0.05 }, bottom: top, bottomFace: true, terrain: conform) { e.addChild(model(m, material(p.cap.material))) }
        }
        if p.curb.enabled {
            let c = p.curb
            let ring: [Shape2D] = c.inside ? Mesh.band(pr.outer, inner: c.width) : Mesh.band(Offset.polygon(pr.outer, by: c.width).max { Polygon.area($0) < Polygon.area($1) } ?? pr.outer, inner: c.width)
            let ctop: Mesh.HeightFn = { t.heightAt($0, $1) + c.height - c.sunken }
            if let m = Mesh.slab(ring, top: ctop, bottom: { t.heightAt($0, $1) - 0.2 }, terrain: t) { e.addChild(model(m, material(c.material))) }
        }
        return e
    }

    // MARK: - Decks

    func deckFull(_ d: DeckObj, stairsAndRailing: Entity) -> Entity {
        let e = Entity()
        let pr = PreparedShape(points: d.points, holes: d.holes)
        guard pr.outer.count >= 3 else { return e }
        let t = site.terrain
        let top = site.deckTop(d)
        let B = d.boards, F = d.framing
        let boardBottom = top - B.thickness
        let joistBot = boardBottom - F.joistDepth
        var field = MatRef(B.material.id)
        field.tint = B.material.tint
        field.scale = B.material.scale
        field.rot = B.angle

        // Surface: field boards, plus a picture-frame border whose boards run along each edge.
        if B.pictureFrame {
            let w = B.width + B.gap
            let inner = Polygon.group(Offset.polygon(pr.outer, by: -w))
            if let m = Mesh.slab(inner, top: { _, _ in top }, bottom: { _, _ in boardBottom }) { e.addChild(model(m, material(field))) }
            let ring = pr.outer
            for i in ring.indices {
                let a = ring[i], b = ring[(i + 1) % ring.count]
                let ai = miter(ring, i, w), bi = miter(ring, (i + 1) % ring.count, w)
                var ref = field
                ref.rot = atan2(b.y - a.y, b.x - a.x) * 180 / .pi
                if let m = Mesh.slab([Mesh.shape([a, b, bi, ai])], top: { _, _ in top + 0.001 }, bottom: { _, _ in boardBottom }) { e.addChild(model(m, material(ref))) }
            }
        } else if let m = Mesh.slab([Shape2D(outer: pr.outer, holes: pr.holes)], top: { _, _ in top }, bottom: { _, _ in boardBottom }) {
            e.addChild(model(m, material(field)))
        }
        // Fascia band around the edge.
        if d.fascia.enabled {
            let band = Polygon.group([Offset.polygon(pr.outer, by: 0.025).max { Polygon.area($0) < Polygon.area($1) } ?? pr.outer, Array(pr.outer.reversed())])
            if let m = Mesh.slab(band, top: { _, _ in top - 0.004 }, bottom: { _, _ in joistBot - 0.02 }) { e.addChild(model(m, material(d.fascia.material))) }
        }
        if d.skirt.enabled, joistBot > t.heightAt(pr.centroid.x, pr.centroid.y) {
            let band = Mesh.band(pr.outer, inner: 0.02)
            if let m = Mesh.slab(band, top: { _, _ in joistBot - 0.02 }, bottom: { t.heightAt($0, $1) - 0.05 }, maxEdge: 1) { e.addChild(model(m, material(d.skirt.material))) }
        } else {
            e.addChild(deckFraming(d, pr: pr, joistTop: boardBottom))
        }
        let rel = Entity()
        rel.position.y = Float(site.ref(d.id, d.points, holes: d.holes, mode: d.elevationMode))
        rel.addChild(stairsAndRailing)
        e.addChild(rel)
        return e
    }

    /// Joists across the boards, beams along them, and posts on footings down to the ground.
    private func deckFraming(_ d: DeckObj, pr: PreparedShape, joistTop: Double) -> Entity {
        let e = Entity()
        let F = d.framing
        let wood = material(F.material)
        let inner = Offset.polygon(pr.outer, by: -0.05).max { Polygon.area($0) < Polygon.area($1) } ?? pr.outer
        guard let box = Rect2(inner) else { return e }
        let ang = d.boards.angle * .pi / 180
        let u = Vec2(cos(ang), sin(ang)), v = Vec2(-sin(ang), cos(ang))
        let c = box.center, half = hypot(box.width, box.height) / 2 + 1
        let joistBot = joistTop - F.joistDepth
        // Joists run across the boards (along v), spaced along u.
        var s = -half
        while s <= half {
            let o = Vec2(c.x + u.x * s, c.y + u.y * s)
            if let seg = clipToPolygon(Vec2(o.x - v.x * half, o.y - v.y * half), Vec2(o.x + v.x * half, o.y + v.y * half), inner, extend: 0) {
                e.addChild(beam(seg.0, seg.1, y: (joistTop + joistBot) / 2, width: 0.038, height: F.joistDepth, wood))
            }
            s += max(0.2, F.joistSpacing)
        }
        // Rim joists.
        for i in inner.indices { e.addChild(beam(inner[i], inner[(i + 1) % inner.count], y: (joistTop + joistBot) / 2, width: 0.038, height: F.joistDepth, wood)) }
        // Beams along the boards, about every 2.4 m across, with posts.
        let beamTop = joistBot, beamBot = beamTop - F.beamDepth
        let rows = max(1, Int(ceil(projectedWidth(inner, v) / 2.4)))
        let (vmin, vmax) = projectedRange(inner, v)
        for r in 0...rows {
            let off = vmin + 0.3 + (vmax - vmin - 0.6) * Double(r) / Double(rows)
            let o = Vec2(c.x + v.x * (off - dot(c, v)), c.y + v.y * (off - dot(c, v)))
            guard let seg = clipToPolygon(Vec2(o.x - u.x * half, o.y - u.y * half), Vec2(o.x + u.x * half, o.y + u.y * half), inner, extend: 0) else { continue }
            e.addChild(beam(seg.0, seg.1, y: (beamTop + beamBot) / 2, width: 0.09, height: F.beamDepth, wood))
            let len = hypot(seg.1.x - seg.0.x, seg.1.y - seg.0.y)
            let n = max(1, Int(ceil(len / max(0.6, F.postSpacing))))
            for k in 0...n {
                let p = Vec2(seg.0.x + (seg.1.x - seg.0.x) * Double(k) / Double(n), seg.0.y + (seg.1.y - seg.0.y) * Double(k) / Double(n))
                let g = site.terrain.heightAt(p.x, p.y)
                guard beamBot - g > 0.05 else { continue }
                let post = model(Mesh.box(SIMD3(Float(F.postSize), Float(beamBot - g + 0.3), Float(F.postSize))), wood)
                post.position = SIMD3(Float(p.x), Float((beamBot + g - 0.3) / 2), Float(-p.y))
                post.orientation = simd_quatf(angle: Float(ang), axis: [0, 1, 0])
                e.addChild(post)
                let foot = model(Mesh.box(SIMD3(Float(F.postSize + 0.12), 0.12, Float(F.postSize + 0.12))), material("#9c9a94", roughness: 0.95))
                foot.position = SIMD3(Float(p.x), Float(g + 0.02), Float(-p.y))
                e.addChild(foot)
            }
        }
        return e
    }

    private func dot(_ a: Vec2, _ b: Vec2) -> Double { a.x * b.x + a.y * b.y }
    private func projectedRange(_ pts: [Vec2], _ dir: Vec2) -> (Double, Double) {
        let d = pts.map { dot($0, dir) }
        return (d.min() ?? 0, d.max() ?? 0)
    }
    private func projectedWidth(_ pts: [Vec2], _ dir: Vec2) -> Double { let r = projectedRange(pts, dir); return r.1 - r.0 }

    /// Vertex i of a counter-clockwise ring moved inward by w along the miter.
    private func miter(_ ring: [Vec2], _ i: Int, _ w: Double) -> Vec2 {
        let p = ring[(i - 1 + ring.count) % ring.count], c = ring[i], n = ring[(i + 1) % ring.count]
        func left(_ a: Vec2, _ b: Vec2) -> Vec2 { let l = max(1e-9, hypot(b.x - a.x, b.y - a.y)); return Vec2(-(b.y - a.y) / l, (b.x - a.x) / l) }
        let n1 = left(p, c), n2 = left(c, n)
        var m = Vec2(n1.x + n2.x, n1.y + n2.y)
        let ml = hypot(m.x, m.y)
        guard ml > 1e-6 else { return Vec2(c.x + n1.x * w, c.y + n1.y * w) }
        m = Vec2(m.x / ml, m.y / ml)
        let k = w / max(0.25, m.x * n1.x + m.y * n1.y)
        return Vec2(c.x + m.x * k, c.y + m.y * k)
    }

    // MARK: - Walls with mitered corners

    /// A level wall (or any wall on flat ground) as one continuous outline with mitered corners.
    func mitredWall(_ w: WallObj, pts: [Vec2], mat: PhysicallyBasedMaterial) -> Entity? {
        guard w.kind == .wall || w.kind == .retaining, pts.count >= 2 else { return nil }
        guard w.follow == "level" || site.terrain.isFlat else { return nil }
        let base = site.wallBaseAt(w, pts[0].x, pts[0].y)
        let align: Offset.StrokeAlign = w.align == "left" ? .left : w.align == "right" ? .right : .center
        let body = Polygon.group(Offset.stroke(pts, closed: w.closed, width: w.thickness, align: align))
        guard !body.isEmpty else { return nil }
        let e = Entity()
        let t = site.terrain
        if let m = Mesh.slab(body, top: { _, _ in base + w.height }, bottom: { x, y in min(base - 0.3, t.heightAt(x, y) - 0.3) }) { e.addChild(model(m, mat)) }
        if w.cap.enabled {
            let cap = Polygon.group(Offset.stroke(pts, closed: w.closed, width: w.thickness + 2 * w.cap.overhang, align: align))
            if let m = Mesh.slab(cap, top: { _, _ in base + w.height + w.cap.height }, bottom: { _, _ in base + w.height }, bottomFace: true) {
                e.addChild(model(m, material(w.cap.material)))
            }
        }
        return e
    }
}
