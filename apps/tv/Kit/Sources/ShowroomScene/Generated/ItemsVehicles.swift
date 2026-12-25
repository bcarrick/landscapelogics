// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsVehicles.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Vehicles: low-poly but proportioned cars and yard machines, front toward +z
// (port of src/items/build/vehicles.ts).

import Foundation

extension ItemLib {
    struct CarSpec {
        var W: Double, wb: Double, R: Double, bottom: Double
        /// Body outline from rear-bottom, over the top, to front-bottom (z, y).
        var lower: [P2]
        var cabin: [P2]
        var roof: [P2]
        var pillars: [(P2, P2)]
        var front: P2, rear: P2
        var bed: (z0: Double, z1: Double, floor: Double, top: Double)?
    }

    static var TRIM: Mat { plastic("#1b1b1b", 0.7) }

    static func wheel(_ k: Kit, _ x: Double, _ z: Double, _ R: Double, _ w: Double) {
        let prof: [P2] = [[R * 0.62, -w / 2], [R * 0.9, -w / 2 - 0.005], [R, -w / 2 + 0.03], [R, w / 2 - 0.03], [R * 0.9, w / 2 + 0.005], [R * 0.62, w / 2]]
        let g = latheGeo(prof, 18).rotatedZ(PI / 2)
        k.geo(rubber("#1a1a1a"), g, [x, R, z])
        k.cyl(metal("#b9bdc0", 0.35, 0.85), R * 0.63, w * 0.9, [x, R, z], 16, [0, 0, PI / 2])
        k.cyl(metal("#7d8184", 0.4, 0.8), R * 0.2, w * 0.95, [x, R, z], 10, [0, 0, PI / 2])
    }

    static func car(_ k: Kit, _ paint: Mat, _ s: CarSpec) {
        let b = 0.05
        let sh = PShape()
        sh.moveTo(s.lower[0].x, s.lower[0].y)
        for p in s.lower.dropFirst() { sh.lineTo(p.x, p.y) }
        let arch = s.R + 0.07 + b
        let th = asin(max(-0.99, (s.bottom - s.R) / arch))
        sh.lineTo(s.wb + arch * cos(th), s.bottom)
        sh.absarc(s.wb, s.R, arch, th, PI - th, false)
        sh.lineTo(-s.wb + arch * cos(th), s.bottom)
        sh.absarc(-s.wb, s.R, arch, th, PI - th, false)
        sh.closePath()
        k.geo(paint, extrudeSide(sh, s.W, bev(b, b, 3)))
        k.geo(darkGlass(), extrudeSide(polyShape(s.cabin), s.W - 0.24, bev(0.04, 0.04, 2)))
        k.geo(paint, extrudeSide(polyShape(s.roof), s.W - 0.28, bev(0.025, 0.025, 2)))
        let px = (s.W - 0.24) / 2 + 0.005
        for sx in [-1.0, 1] {
            for (a, c) in s.pillars { k.board(paint, [sx * px, a.y, a.x], [sx * px, c.y, c.x], 0.035, 0.07, [1, 0, 0]) }
        }
        let (fz, fy) = (s.front.x, s.front.y)
        let (rz, ry) = (s.rear.x, s.rear.y)
        for sx in [-1.0, 1] {
            k.box(plastic("#f2f2ea", 0.15), [0.32, 0.09, 0.06], [sx * (s.W / 2 - 0.24), fy, fz])
            k.box(plastic("#9e1b1b", 0.25), [0.3, 0.09, 0.05], [sx * (s.W / 2 - 0.22), ry, rz])
            k.box(TRIM, [0.04, 0.08, 0.16], [sx * (s.W / 2 - 0.02), s.cabin[1].y + 0.06, s.cabin[1].x - 0.12])
        }
        k.box(TRIM, [s.W * 0.42, 0.14, 0.04], [0, fy - 0.12, fz + 0.005])
        let wx = s.W / 2 - 0.13
        for sx in [-1.0, 1] { for z in [s.wb, -s.wb] { wheel(k, sx * wx, z, s.R, 0.23) } }
        if let bed = s.bed {
            let len = bed.z1 - bed.z0
            k.blk(TRIM, [s.W - 0.16, 0.02, len], [0, bed.floor, (bed.z0 + bed.z1) / 2])
            for sx in [-1.0, 1] { k.rblk(paint, [0.07, bed.top - bed.floor, len], 0.015, [sx * (s.W / 2 - 0.035), bed.floor, (bed.z0 + bed.z1) / 2]) }
            k.rblk(paint, [s.W, bed.top - bed.floor + 0.05, 0.07], 0.015, [0, bed.floor - 0.05, bed.z0 + 0.035])
            k.rblk(paint, [s.W - 0.1, bed.top - bed.floor, 0.06], 0.015, [0, bed.floor, bed.z1 - 0.03])
        }
    }

    static func sedan(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        car(k, carPaint(c("body")), CarSpec(
            W: 1.85, wb: 1.4, R: 0.33, bottom: 0.25,
            lower: [[-2.3, 0.3], [-2.32, 0.55], [-2.26, 0.84], [-2.02, 0.95], [-1.2, 0.97], [1.0, 0.95], [2.04, 0.8], [2.28, 0.68], [2.3, 0.4], [2.22, 0.25]],
            cabin: [[-1.24, 0.94], [1.02, 0.93], [0.3, 1.36], [-0.74, 1.35]],
            roof: [[-0.72, 1.33], [0.28, 1.34], [0.26, 1.395], [-0.7, 1.395]],
            pillars: [([0.99, 0.95], [0.3, 1.36]), ([-0.14, 0.95], [-0.18, 1.36]), ([-1.2, 0.95], [-0.74, 1.35])],
            front: [2.3, 0.7], rear: [-2.33, 0.82]))
    }

    static func compact(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        car(k, carPaint(c("body")), CarSpec(
            W: 1.75, wb: 1.28, R: 0.31, bottom: 0.24,
            lower: [[-1.98, 0.3], [-2.0, 0.55], [-1.98, 0.9], [-1.86, 0.98], [0.8, 0.96], [1.8, 0.8], [2.0, 0.66], [2.02, 0.4], [1.95, 0.24]],
            cabin: [[-1.86, 0.95], [0.82, 0.94], [0.1, 1.4], [-1.66, 1.4]],
            roof: [[-1.66, 1.37], [0.08, 1.38], [0.06, 1.44], [-1.65, 1.44]],
            pillars: [([0.8, 0.96], [0.1, 1.4]), ([-0.4, 0.96], [-0.44, 1.4]), ([-1.84, 0.96], [-1.66, 1.4])],
            front: [2.02, 0.68], rear: [-2.02, 0.86]))
    }

    static func suv(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        car(k, carPaint(c("body")), CarSpec(
            W: 1.95, wb: 1.45, R: 0.38, bottom: 0.3,
            lower: [[-2.38, 0.38], [-2.42, 0.7], [-2.4, 1.08], [-2.3, 1.12], [1.1, 1.12], [2.1, 1.02], [2.38, 0.9], [2.42, 0.5], [2.3, 0.3]],
            cabin: [[-2.32, 1.1], [1.12, 1.1], [0.55, 1.66], [-2.22, 1.68]],
            roof: [[-2.2, 1.66], [0.52, 1.64], [0.5, 1.71], [-2.18, 1.71]],
            pillars: [([1.1, 1.12], [0.55, 1.66]), ([-0.15, 1.12], [-0.17, 1.66]), ([-1.3, 1.12], [-1.3, 1.67]), ([-2.3, 1.12], [-2.22, 1.68])],
            front: [2.42, 0.92], rear: [-2.44, 1.0]))
    }

    static func minivan(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        car(k, carPaint(c("body")), CarSpec(
            W: 1.98, wb: 1.52, R: 0.35, bottom: 0.26,
            lower: [[-2.5, 0.32], [-2.53, 0.6], [-2.5, 0.98], [-2.4, 1.02], [1.0, 1.0], [2.25, 0.86], [2.5, 0.72], [2.53, 0.42], [2.42, 0.26]],
            cabin: [[-2.44, 1.0], [1.05, 0.98], [0.15, 1.66], [-2.32, 1.68]],
            roof: [[-2.3, 1.66], [0.12, 1.64], [0.1, 1.71], [-2.28, 1.71]],
            pillars: [([1.02, 0.99], [0.15, 1.66]), ([-0.3, 1.0], [-0.32, 1.67]), ([-1.4, 1.0], [-1.4, 1.67]), ([-2.4, 1.0], [-2.32, 1.68])],
            front: [2.52, 0.74], rear: [-2.55, 0.95]))
    }

    static func pickup(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        car(k, carPaint(c("body")), CarSpec(
            W: 2.0, wb: 1.75, R: 0.4, bottom: 0.34,
            lower: [[-2.82, 0.42], [-2.84, 0.72], [-2.7, 0.75], [-0.62, 0.75], [-0.62, 1.15], [0.95, 1.18], [2.4, 1.1], [2.8, 1.0], [2.84, 0.55], [2.7, 0.34]],
            cabin: [[-0.6, 1.15], [0.98, 1.15], [0.35, 1.78], [-0.55, 1.79]],
            roof: [[-0.55, 1.77], [0.33, 1.76], [0.31, 1.84], [-0.54, 1.84]],
            pillars: [([0.96, 1.16], [0.35, 1.78]), ([0.0, 1.16], [-0.02, 1.78]), ([-0.58, 1.16], [-0.55, 1.79])],
            front: [2.84, 1.0], rear: [-2.86, 1.0],
            bed: (z0: -2.88, z1: -0.6, floor: 0.72, top: 1.18)))
    }

    static func golfCart(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = plastic(c("body"), 0.35), R = plastic(c("roof"), 0.5), S = fabric(c("seat")), Mt = metal("#2b2b2b", 0.5, 0.6)
        let zf = d / 2
        let wr = 0.22
        for sx in [-1.0, 1] { for z in [zf - 0.45, -d / 2 + 0.45] { wheel(k, sx * (w / 2 - 0.1), z, wr, 0.18) } }
        k.blk(Mt, [w - 0.3, 0.12, d - 0.3], [0, 0.22, 0])
        k.rblk(B, [w - 0.06, 0.55, 0.6], 0.08, [0, 0.25, zf - 0.32], nil, 2)
        k.rblk(B, [w - 0.06, 0.45, 0.85], 0.05, [0, 0.28, -d / 2 + 0.45], nil, 2)
        k.cushion(S, [w - 0.2, 0.12, 0.5], [0, 0.79, -0.18])
        k.cushion(S, [w - 0.2, 0.4, 0.1], [0, 1.0, -0.45], [-0.15, 0, 0])
        k.rod(Mt, 0.015, [0, 0.7, zf - 0.55], [0, 1.0, zf - 0.75], 8)
        k.torus(Mt, 0.17, 0.015, [0, 1.02, zf - 0.78], [-0.9, 0, 0], 6, 18)
        for sx in [-1.0, 1] {
            k.rod(Mt, 0.02, [sx * (w / 2 - 0.12), 0.75, zf - 0.55], [sx * (w / 2 - 0.12), h - 0.06, zf - 0.75], 8)
            k.rod(Mt, 0.02, [sx * (w / 2 - 0.12), 0.7, -0.5], [sx * (w / 2 - 0.12), h - 0.06, -0.55], 8)
        }
        k.rblk(R, [w, 0.06, d - 0.75], 0.02, [0, h - 0.06, -0.12])
        k.box(darkGlass("#5f7480"), [w - 0.2, 0.45, 0.01], [0, h - 0.3, zf - 0.74], [0.3, 0, 0])
    }

    static func ridingMower(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d) = (def.size[0], def.size[1])
        let B = plastic(c("body"), 0.35), S = plastic("#1b1b1b", 0.6), Mt = metal("#2b2b2b", 0.5, 0.6)
        let zf = d / 2
        for sx in [-1.0, 1] {
            wheel(k, sx * 0.38, -d / 2 + 0.3, 0.3, 0.2)
            wheel(k, sx * 0.32, zf - 0.22, 0.18, 0.13)
        }
        k.blk(Mt, [w, 0.14, 0.62], [0, 0.07, 0.05])
        k.blk(Mt, [0.62, 0.12, d - 0.4], [0, 0.22, 0.0])
        k.rblk(B, [0.6, 0.32, 0.65], 0.08, [0, 0.3, zf - 0.38], [0.08, 0, 0], 2)
        k.rblk(B, [0.75, 0.2, 0.7], 0.04, [0, 0.36, -0.3], nil, 2)
        for sx in [-1.0, 1] { k.rblk(B, [0.18, 0.2, 0.45], 0.05, [sx * 0.37, 0.42, -d / 2 + 0.3], nil, 2) }
        k.cushion(S, [0.46, 0.08, 0.42], [0, 0.62, -0.32])
        k.cushion(S, [0.46, 0.38, 0.08], [0, 0.82, -0.53], [-0.15, 0, 0])
        k.rod(Mt, 0.015, [0, 0.62, 0.15], [0, 0.88, 0.0], 8)
        k.torus(Mt, 0.15, 0.014, [0, 0.9, 0.0], [-1.0, 0, 0], 6, 18)
    }

    static func pushMower(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = plastic(c("body"), 0.4), Mt = metal("#2b2b2b", 0.5, 0.6)
        let zf = d / 2
        let deckZ = zf - 0.3
        for sx in [-1.0, 1] { for z in [deckZ + 0.2, deckZ - 0.2] { k.cyl(rubber(), 0.1, 0.05, [sx * (w / 2 - 0.025), 0.1, z], 14, [0, 0, PI / 2]) } }
        k.rblk(B, [w - 0.1, 0.12, 0.58], 0.04, [0, 0.06, deckZ], nil, 2)
        k.post(Mt, 0.13, 0.18, 0.3, 0, deckZ + 0.03, 16)
        k.cyl(B, 0.1, 0.06, [0, 0.33, deckZ + 0.03], 16)
        k.rblk(fabric("#3a3a3a"), [0.34, 0.25, 0.32], 0.05, [0, 0.12, deckZ - 0.42], nil, 2)
        for sx in [-1.0, 1] { k.rod(Mt, 0.012, [sx * 0.2, 0.2, deckZ - 0.25], [sx * 0.22, h - 0.02, -zf + 0.02], 6) }
        k.rod(Mt, 0.014, [-0.22, h - 0.02, -zf + 0.02], [0.22, h - 0.02, -zf + 0.02], 8)
    }

    static let vehicles: [String: ItemBuilder] = [
        "car-sedan": sedan,
        "car-compact": compact,
        "car-suv": suv,
        "minivan": minivan,
        "pickup-truck": pickup,
        "golf-cart": golfCart,
        "riding-mower": ridingMower,
        "push-mower": pushMower,
    ]
}
