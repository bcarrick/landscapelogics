// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsUtility.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Utility equipment: HVAC, bins, tanks, meters, electronics, bikes (port of src/items/build/utility.ts).

import Foundation

extension ItemLib {
    static var DK: Mat { matte("#1e1e1e") }

    static func grilleDisc(_ k: Kit, _ r: Double, _ p: V3, _ axisY: Bool) {
        let rot: V3? = axisY ? nil : [PI / 2, 0, 0]
        k.cyl(DK, r, 0.01, p, 28, rot)
        let Mt = metal("#3a3a3a", 0.6, 0.5)
        for f in [0.35, 0.65, 0.95] { k.torus(Mt, r * f, 0.005, p, axisY ? [PI / 2, 0, 0] : nil, 4, 28) }
        for i in 0..<4 {
            let a = Double(i) / 4 * PI
            let dx = cos(a) * r, dd = sin(a) * r
            if axisY { k.rod(Mt, 0.005, [p.x - dx, p.y + 0.006, p.z - dd], [p.x + dx, p.y + 0.006, p.z + dd], 4) }
            else { k.rod(Mt, 0.005, [p.x - dx, p.y - dd, p.z + 0.006], [p.x + dx, p.y + dd, p.z + 0.006], 4) }
        }
    }

    static func acUnit(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = powder(c("body"))
        k.rblk(B, [w, 0.08, d], 0.01, [0, 0, 0])
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.blk(B, [0.06, h - 0.12, 0.06], [sx * (w / 2 - 0.03), 0.08, sz * (d / 2 - 0.03)]) } }
        k.blk(DK, [w - 0.06, h - 0.16, d - 0.06], [0, 0.1, 0])
        var y = 0.14
        while y < h - 0.08 {
            k.box(B, [w - 0.08, 0.008, 0.012], [0, y, d / 2 - 0.035])
            k.box(B, [0.012, 0.008, d - 0.08], [w / 2 - 0.035, y, 0])
            k.box(B, [0.012, 0.008, d - 0.08], [-w / 2 + 0.035, y, 0])
            y += 0.035
        }
        k.rblk(B, [w, 0.04, d], 0.01, [0, h - 0.04, 0])
        grilleDisc(k, w * 0.38, [0, h + 0.002, 0], true)
        k.blk(B, [0.2, 0.3, 0.02], [w / 2 - 0.16, 0.3, -d / 2])
    }

    static func miniSplit(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = powder(c("body"))
        for s in [-1.0, 1] { k.blk(DK, [0.08, 0.08, d], [s * (w / 2 - 0.1), 0, 0]) }
        k.rblk(B, [w, h - 0.08, d - 0.04], 0.01, [0, 0.08, -0.02])
        grilleDisc(k, 0.2, [-w * 0.12, 0.08 + (h - 0.08) / 2, d / 2 - 0.04], false)
    }

    static func cart(_ k: Kit, _ B: Mat, _ x: Double, _ w: Double, _ d: Double, _ h: Double) {
        k.geo(B, frustumBoxGeo(w - 0.1, d - 0.12, w - 0.04, d - 0.05, h - 0.06), [x, 0.02, 0.01])
        k.rblk(B, [w, 0.04, d], 0.01, [x, h - 0.04, 0.0])
        k.rod(B, 0.015, [x - w / 2 + 0.04, h - 0.08, -d / 2 - 0.01], [x + w / 2 - 0.04, h - 0.08, -d / 2 - 0.01], 8)
        for s in [-1.0, 1] { k.cyl(rubber(), 0.1, 0.05, [x + s * (w / 2 - 0.05), 0.1, -d / 2 + 0.08], 16, [0, 0, PI / 2]) }
    }

    static func trashBins(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let cw = w / 2 - 0.01
        cart(k, plastic(c("trash"), 0.6), -w / 4, cw, d, h)
        cart(k, plastic(c("recycle"), 0.6), w / 4, cw, d, h)
    }

    static func trashCan(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let R = w / 2
        let Mt = metal(c("body"), 0.45, 0.8)
        var prof: [P2] = [[0, 0], [R * 0.88, 0]]
        for i in 0...6 {
            let y = lerp(0.02, h - 0.08, Double(i) / 6)
            prof.append([R * 0.9 + Double(i % 2) * 0.012, y])
        }
        prof += [[R * 0.92, h - 0.06], [0, h - 0.06]]
        k.lathe(Mt, prof, [0, 0, 0], 24)
        k.lathe(Mt, [[0, h - 0.07], [R, h - 0.07], [R, h - 0.05], [R * 0.6, h - 0.03], [0, h - 0.025]], [0, 0, 0], 24)
        k.rod(Mt, 0.01, [-0.08, h - 0.02, 0], [0.08, h - 0.02, 0], 6)
        for s in [-1.0, 1] { k.rod(Mt, 0.008, [s * 0.08, h - 0.03, 0], [s * 0.08, h - 0.015, 0], 4) }
    }

    static func rainBarrel(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let (w, h) = (def.size[0], def.size[2])
        let B = plastic(c("body"), 0.7), S = plastic("#2b2b2b", 0.8)
        let R = w / 2
        let by = 0.25
        k.blk(S, [w * 0.85, by, w * 0.85], [0, 0, 0])
        let bh = h - by
        k.lathe(B, [[0, by], [R * 0.86, by], [R * 0.95, by + bh * 0.2], [R, by + bh * 0.5], [R * 0.95, by + bh * 0.8], [R * 0.88, by + bh - 0.01], [0, by + bh - 0.01]], [0, 0, 0], 24)
        k.cyl(matte("#222222"), R * 0.4, 0.012, [0, h - 0.006, 0], 20)
        k.rod(metal("#b08d57", 0.4, 0.8), 0.012, [0, by + 0.1, R * 0.86], [0, by + 0.1, R + 0.04], 6)
        k.rod(metal("#b08d57", 0.4, 0.8), 0.008, [0, by + 0.1, R + 0.03], [0, by + 0.05, R + 0.04], 6)
    }

    static func hoseReel(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let (w, d, h) = (0.55, 0.5, 0.85)
        let F = powder(c("frame")), H = plastic(c("hose"), 0.6)
        let hx = w / 2 - 0.05
        for s in [-1.0, 1] {
            k.rod(F, 0.014, [s * hx, 0.12, -d / 2 + 0.03], [s * hx, h - 0.02, -d / 2 + 0.06], 8)
            k.rod(F, 0.014, [s * hx, 0.0, d / 2 - 0.1], [s * hx, 0.42, 0.0], 8)
            k.cyl(rubber(), 0.12, 0.04, [s * (w / 2 - 0.02), 0.12, -d / 2 + 0.12], 16, [0, 0, PI / 2])
        }
        k.rod(F, 0.014, [-hx, h - 0.02, -d / 2 + 0.06], [hx, h - 0.02, -d / 2 + 0.06], 8)
        k.cyl(F, 0.2, 0.01, [-hx + 0.04, 0.42, 0], 20, [0, 0, PI / 2])
        k.cyl(F, 0.2, 0.01, [hx - 0.04, 0.42, 0], 20, [0, 0, PI / 2])
        for i in 0..<5 { k.torus(H, 0.15, 0.022, [-hx + 0.09 + Double(i) * 0.065, 0.42, 0], [0, PI / 2, 0], 8, 20) }
    }

    static func generator(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = powder(c("body"))
        k.blk(matte("#8f8a82"), [w, 0.05, d], [0, 0, 0])
        k.rblk(B, [w - 0.06, h - 0.12, d - 0.06], 0.02, [0, 0.05, 0], nil, 2)
        k.rblk(B, [w - 0.02, 0.08, d - 0.02], 0.03, [0, h - 0.08, 0], nil, 2)
        for i in 0..<6 {
            k.box(DK, [0.004, 0.03, d - 0.2], [w / 2 - 0.03, 0.2 + Double(i) * 0.06, 0])
            k.box(DK, [0.004, 0.03, d - 0.2], [-w / 2 + 0.03, 0.2 + Double(i) * 0.06, 0])
        }
    }

    static func utilityBox(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = powder(c("body"))
        k.geo(B, frustumBoxGeo(w, d, w * 0.9, d * 0.9, h - 0.08))
        k.rblk(B, [w * 0.95, 0.08, d * 0.95], 0.03, [0, h - 0.08, 0], nil, 2)
        for i in 0..<4 { k.box(DK, [w * 0.5, 0.01, 0.004], [0, 0.15 + Double(i) * 0.025, d / 2]) }
    }

    static func electricMeter(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = powder(c("body"))
        k.rblk(B, [w, h, 0.1], 0.01, [0, 0, -d / 2 + 0.05])
        k.cyl(B, 0.095, 0.02, [0, h * 0.58, -d / 2 + 0.11], 24, [PI / 2, 0, 0])
        k.cyl(matte("#e8e8e2"), 0.075, 0.01, [0, h * 0.58, -d / 2 + 0.125], 20, [PI / 2, 0, 0])
        var mg = darkGlass("#8fa8b4")
        mg.kind = "meterglass"
        k.lathe(mg, [[0.085, 0], [0.085, 0.04], [0.07, 0.055], [0, 0.06]], [0, h * 0.58, -d / 2 + 0.12], 20, [PI / 2, 0, 0])
        k.post(metal("#8a8a8a", 0.5, 0.7), 0.02, 0, 0.01, 0, -d / 2 + 0.05)
    }

    static func propaneV(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let B = powder(c("body"))
        let R = w / 2
        k.lathe(B, [[R * 0.9, 0], [R * 0.95, 0], [R * 0.95, 0.06], [R, 0.1], [R, h - 0.3], [R * 0.85, h - 0.2], [R * 0.4, h - 0.14], [0, h - 0.13]], [0, 0, 0], 24)
        k.lathe(B, [[R * 0.6, h - 0.17], [R * 0.65, h - 0.17], [R * 0.65, h - 0.02], [R * 0.6, h - 0.02]], [0, 0, 0], 20)
        k.post(metal("#b08d57", 0.4, 0.8), 0.02, h - 0.14, h - 0.07, 0, 0, 8)
        k.cyl(metal("#3a3a3a", 0.5, 0.6), 0.03, 0.02, [0, h - 0.07, 0], 10)
    }

    static func propaneH(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = powder(c("body"))
        let R = d / 2 - 0.01
        let L = w - 2 * R
        var prof: [P2] = []
        for i in 0...6 {
            let a = Double(i) / 6 * (PI / 2)
            prof.append([R * sin(a), -L / 2 - R * cos(a) * 0.95])
        }
        for i in stride(from: 6, through: 0, by: -1) {
            let a = Double(i) / 6 * (PI / 2)
            prof.append([R * sin(a), L / 2 + R * cos(a) * 0.95])
        }
        let cy = h - 2 * R + R - 0.08
        k.lathe(B, prof, [0, cy, 0], 24, [0, 0, PI / 2])
        for s in [-1.0, 1] { k.blk(matte("#8f8a82"), [0.12, cy - R * 0.6, d * 0.7], [s * L * 0.3, 0, 0]) }
        k.lathe(B, [[0, cy + R], [0.18, cy + R - 0.01], [0.2, cy + R + 0.03], [0.17, cy + R + 0.08], [0, cy + R + 0.08]], [0, 0, 0], 20)
    }

    static func irrigation(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = plastic(c("body"), 0.5)
        k.rblk(B, [w, h, d], 0.015, [0, 0, 0], nil, 2)
        k.blk(darkGlass("#2a3a30"), [w * 0.5, h * 0.18, 0.004], [0, h * 0.6, d / 2])
        for i in 0..<3 { k.cyl(plastic("#3a3a3a"), 0.012, 0.01, [-0.05 + Double(i) * 0.05, h * 0.38, d / 2 + 0.003], 10, [PI / 2, 0, 0]) }
    }

    static func outdoorTv(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let F = powder(c("frame")), S = powder(c("stand"))
        let th = 0.84
        k.rblk(F, [w, th, 0.06], 0.01, [0, h - th, 0])
        k.blk(darkGlass("#0c0f12"), [w - 0.04, th - 0.04, 0.004], [0, h - th + 0.02, 0.03])
        k.blk(S, [0.8, 0.03, d], [0, 0, 0])
        k.blk(S, [0.1, h - th * 0.5, 0.06], [0, 0.03, -0.06])
    }

    static func rockSpeaker(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        var o = G.RockOpts()
        o.detail = 2
        o.cuts = 3
        o.lump = 0.6
        k.geo(stone(c("stone"), 0.9), rockGeo("rock-speaker", [w, d, h], o))
        k.sphere(matte("#2a2622"), 0.1, [0, h * 0.5, d / 2 - 0.05], 14, [1, 0.8, 0.4])
    }

    static func evCharger(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = powder(c("body"))
        k.blk(B, [0.2, 0.02, 0.2], [0, 0, -0.03])
        k.blk(B, [0.15, h - 0.05, 0.1], [0, 0.02, -0.06])
        k.rblk(plastic(c("panel"), 0.4), [w, 0.42, 0.12], 0.03, [0, h - 0.5, d / 2 - 0.06], nil, 2)
        k.box(glow("#36c8ff"), [0.08, 0.012, 0.004], [0, h - 0.18, d / 2 + 0.001])
        k.torus(rubber(), 0.09, 0.012, [w / 2 - 0.02, h - 0.75, 0.0], [0, PI / 2, 0], 6, 18)
    }

    static func bikeRack(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let Mt = powder(c("metal"))
        let n = 3
        for i in 0..<n {
            let x = lerp(-w / 2 + 0.03, w / 2 - 0.03, Double(i) / Double(n - 1))
            let r = d / 2 - 0.025
            var pts: [V3] = [[x, 0, -r], [x, h - r, -r]]
            for j in 1..<8 {
                let a = PI - Double(j) / 8 * PI
                pts.append([x, h - r + sin(a) * r - 0.025, cos(a) * r])
            }
            pts += [[x, h - r, r], [x, 0, r]]
            for j in 0..<(pts.count - 1) { k.rod(Mt, 0.025, pts[j], pts[j + 1], 8) }
        }
    }

    static func bicycle(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d) = (def.size[0], def.size[1])
        let F = powder(c("frame")), T = rubber(), Mt = metal("#9a9a9a", 0.35, 0.85)
        let R = 0.34
        let zr = -d / 2 + R + 0.02, zf = d / 2 - R - 0.02
        for z in [zr, zf] {
            k.torus(T, R - 0.02, 0.02, [0, R, z], [0, PI / 2, 0], 6, 28)
            k.torus(Mt, R - 0.05, 0.008, [0, R, z], [0, PI / 2, 0], 4, 28)
            k.cyl(Mt, 0.025, 0.06, [0, R, z], 8, [0, 0, PI / 2])
            for i in 0..<6 {
                let a = Double(i) / 6 * PI
                k.rod(Mt, 0.002, [0, R + cos(a) * (R - 0.05), z + sin(a) * (R - 0.05)], [0, R - cos(a) * (R - 0.05), z - sin(a) * (R - 0.05)], 3)
            }
        }
        let bb: V3 = [0, 0.3, -0.05]
        let seat: V3 = [0, 0.85, -0.2]
        let head: V3 = [0, 0.86, zf - 0.17]
        k.rod(F, 0.018, [0, R, zr], bb, 8)
        k.rod(F, 0.016, [0, R, zr], seat, 8)
        k.rod(F, 0.02, bb, seat, 8)
        k.rod(F, 0.022, bb, head, 8)
        k.rod(F, 0.02, seat, head, 8)
        k.rod(F, 0.018, head, [0, R, zf], 8)
        k.rod(Mt, 0.012, seat, [0, 0.95, -0.22], 6)
        k.rbox(matte("#1e1e1e"), [0.12, 0.05, 0.25], 0.02, [0, 0.97, -0.24])
        k.rod(Mt, 0.012, head, [0, 1.0, zf - 0.22], 6)
        k.rod(Mt, 0.012, [-w / 2 + 0.03, 1.0, zf - 0.22], [w / 2 - 0.03, 1.0, zf - 0.22], 6)
        for s in [-1.0, 1] { k.rod(T, 0.016, [s * (w / 2 - 0.11), 1.0, zf - 0.22], [s * (w / 2), 1.0, zf - 0.22], 6) }
        k.cyl(Mt, 0.09, 0.01, [0.04, bb.y, bb.z], 16, [0, 0, PI / 2])
        k.rod(Mt, 0.008, [0.06, bb.y, bb.z], [0.06, bb.y - 0.16, bb.z + 0.04], 4)
        k.rod(Mt, 0.008, [-0.06, bb.y, bb.z], [-0.06, bb.y + 0.16, bb.z - 0.04], 4)
    }

    static func deckBox(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let B = plastic(c("body"), 0.7)
        k.rblk(B, [w, h - 0.08, d], 0.015, [0, 0, 0], nil, 2)
        k.rblk(B, [w + 0.02, 0.08, d + 0.02], 0.02, [0, h - 0.08, 0], nil, 2)
        let Gr = plastic("#3b3027", 0.8)
        for i in 1..<6 { k.box(Gr, [w - 0.02, 0.006, 0.004], [0, Double(i) * ((h - 0.08) / 6), d / 2]) }
        for s in [-1.0, 1] { k.box(Gr, [0.01, 0.04, 0.14], [s * (w / 2 + 0.005), h - 0.2, 0]) }
    }

    static let utility: [String: ItemBuilder] = [
        "ac-unit": acUnit,
        "mini-split": miniSplit,
        "trash-bins": trashBins,
        "trash-can-round": trashCan,
        "rain-barrel": rainBarrel,
        "hose-reel": hoseReel,
        "generator": generator,
        "utility-box": utilityBox,
        "electric-meter": electricMeter,
        "propane-tank": propaneV,
        "propane-tank-large": propaneH,
        "irrigation-controller": irrigation,
        "outdoor-tv": outdoorTv,
        "rock-speaker": rockSpeaker,
        "ev-charger": evCharger,
        "bike-rack": bikeRack,
        "bicycle": bicycle,
        "deck-box": deckBox,
    ]
}
