// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsPots.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Pots and planters (port of src/items/build/pots.ts). Empty: a soil surface sits a few
// centimeters below the rim.

import Foundation

extension ItemLib {
    static var SOIL: Mat { soil() }

    /// Pot lathe: outer wall, rolled lip, inner wall down to the soil line.
    static func potProf(_ rb: Double, _ rt: Double, _ h: Double, _ lipR: Double, _ lipH: Double, _ wall: Double = 0.018) -> [P2] {
        [[0, 0], [rb, 0], [rb, 0], [rt, h - lipH], [rt, h - lipH], [lipR, h - lipH + 0.004], [lipR, h], [lipR, h], [rt - wall, h], [rt - wall, h], [rt - wall - 0.004, h - lipH - 0.03]]
    }

    static func roundPot(_ k: Kit, _ m: Mat, _ w: Double, _ h: Double, _ x: Double = 0, _ z: Double = 0) {
        let lipR = w / 2
        let rt = lipR * 0.9, rb = lipR * 0.68
        let lipH = max(0.03, h * 0.15)
        k.lathe(m, potProf(rb, rt, h, lipR, lipH), [x, 0, z], 28)
        k.cyl(SOIL, rt - 0.022, 0.01, [x, h - lipH - 0.035, z], 24)
    }

    static func pot(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) { roundPot(k, clay(c("pot")), def.size[0], def.size[2]) }

    static func fiberglass(_ c: String) -> Mat {
        var m = stone(c, 0.6)
        m.kind = "fiberglass"
        return m
    }

    /// Square planter from a 4-segment lathe (flat shaded).
    static func squarePlanter(_ k: Kit, _ m: Mat, _ wb: Double, _ wt: Double, _ h: Double, _ rim: Double = 0.03) {
        let s = SQRT2 / 2
        let prof: [P2] = [[0, 0], [wb * s, 0], [wt * s, h - rim], [wt * s, h - rim], [wt * s, h], [(wt - 0.05) * s, h], [(wt - 0.05) * s, h], [(wt - 0.055) * s, h - 0.06]]
        k.geo(m, flat(latheGeo(prof, 4, PI / 4)))
        k.blk(SOIL, [wt - 0.06, 0.01, wt - 0.06], [0, h - 0.065, 0])
    }

    static func tallSquare(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        squarePlanter(k, fiberglass(c("pot")), w * 0.8, w, h)
    }

    static func cube(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        squarePlanter(k, fiberglass(c("pot")), w, w, h, 0.02)
    }

    static func glazed(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let R = w / 2
        let prof: [P2] = [[0, 0], [R * 0.55, 0], [R * 0.85, h * 0.2], [R, h * 0.48], [R * 0.93, h * 0.75], [R * 0.78, h * 0.93], [R * 0.8, h], [R * 0.72, h], [R * 0.7, h * 0.92]]
        k.lathe(ceramic(c("glaze")), prof, [0, 0, 0], 32)
        k.cyl(SOIL, R * 0.7, 0.01, [0, h * 0.91, 0], 24)
    }

    static func bowl(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let R = w / 2
        let prof: [P2] = [[0, 0], [R * 0.5, 0], [R * 0.5, 0.04], [R * 0.8, h * 0.4], [R * 0.97, h * 0.85], [R, h], [R * 0.92, h], [R * 0.9, h * 0.85]]
        k.lathe(stone(c("pot"), 0.85), prof, [0, 0, 0], 32)
        k.cyl(SOIL, R * 0.88, 0.01, [0, h * 0.82, 0], 28)
    }

    static func cylTall(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let R = w / 2
        k.lathe(fiberglass(c("pot")), [[0, 0], [R * 0.96, 0], [R * 0.96, 0], [R, 0.02], [R, h], [R, h], [R - 0.03, h], [R - 0.03, h], [R - 0.035, h - 0.06]], [0, 0, 0], 32)
        k.cyl(SOIL, R - 0.035, 0.01, [0, h - 0.06, 0], 28)
    }

    static func barrel(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let R = w / 2
        let W = wood(c("wood"))
        let prof: [P2] = [[0, 0], [R * 0.9, 0], [R * 0.9, 0], [R * 0.97, h * 0.4], [R, h], [R, h], [R - 0.03, h], [R - 0.03, h], [R - 0.035, h - 0.05]]
        k.geo(W, flat(latheGeo(prof, 20)))
        let Mt = metal("#3a3a3a", 0.7, 0.6)
        k.lathe(Mt, [[R * 0.915, h * 0.12], [R * 0.935, h * 0.12], [R * 0.945, h * 0.22], [R * 0.925, h * 0.22]], [0, 0, 0], 28)
        k.lathe(Mt, [[R * 0.985, h * 0.74], [R + 0.005, h * 0.74], [R + 0.006, h * 0.84], [R * 0.99, h * 0.84]], [0, 0, 0], 28)
        k.cyl(SOIL, R - 0.035, 0.01, [0, h - 0.05, 0], 24)
    }

    static func rectPlanter(_ k: Kit, _ m: Mat, _ w: Double, _ d: Double, _ h: Double, _ y0: Double = 0, _ t: Double = 0.03) {
        k.blk(m, [w, 0.03, d], [0, y0, 0])
        k.blk(m, [w, h, t], [0, y0, d / 2 - t / 2])
        k.blk(m, [w, h, t], [0, y0, -d / 2 + t / 2])
        k.blk(m, [t, h, d - 2 * t], [w / 2 - t / 2, y0, 0])
        k.blk(m, [t, h, d - 2 * t], [-w / 2 + t / 2, y0, 0])
        k.blk(SOIL, [w - 2 * t, 0.01, d - 2 * t], [0, y0 + h - 0.05, 0])
    }

    static func windowBox(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let m = wood(c("pot"))
        rectPlanter(k, m, w - 0.02, d - 0.02, h - 0.02, 0, 0.02)
        k.blk(m, [w, 0.02, d], [0, h - 0.02, 0])
        k.blk(m, [w - 0.1, h - 0.08, 0.01], [0, 0.04, d / 2 - 0.005])
    }

    static func trough(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        rectPlanter(k, stone(c("pot"), 0.9), def.size[0], def.size[1], def.size[2], 0, 0.04)
    }

    static func elevated(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, d, h) = (def.size[0], def.size[1], def.size[2])
        let W = wood(c("wood"))
        for sx in [-1.0, 1] { for sz in [-1.0, 1] { k.sq(W, 0.06, 0, h, sx * (w / 2 - 0.03), sz * (d / 2 - 0.03)) } }
        rectPlanter(k, W, w - 0.02, d - 0.02, 0.28, h - 0.3, 0.025)
        k.blk(W, [w - 0.1, 0.02, d - 0.1], [0, 0.15, 0])
    }

    static func urn(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let S = stone(c("stone"), 0.85)
        k.rblk(S, [0.45, 0.08, 0.45], 0.01, [0, 0, 0])
        k.blk(S, [0.32, 0.55, 0.32], [0, 0.08, 0])
        k.rblk(S, [0.42, 0.06, 0.42], 0.01, [0, 0.63, 0])
        let y = 0.69
        let R = w / 2
        let uh = h - y
        k.lathe(S, [[0, y], [0.13, y], [0.13, y + 0.04], [0.07, y + 0.08], [0.08, y + 0.15], [R * 0.7, y + uh * 0.55], [R * 0.93, y + uh * 0.88], [R, y + uh], [R * 0.9, y + uh], [R * 0.85, y + uh - 0.05]], [0, 0, 0], 28)
        k.cyl(SOIL, R * 0.85, 0.01, [0, h - 0.055, 0], 24)
    }

    static func hanging(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        let (w, h) = (def.size[0], def.size[2])
        let R = w / 2
        let L = fabric(c("liner"))
        let Mt = metal("#2b2b2b", 0.5, 0.7)
        let bh = 0.2
        var prof: [P2] = []
        for i in 0...8 {
            let t = Double(i) / 8 * (PI / 2)
            prof.append([R * sin(t), bh - bh * cos(t)])
        }
        k.lathe(L, prof, [0, 0, 0], 20)
        k.ring(Mt, R, 0.006, bh, 0, 0, 24, 4)
        k.cyl(SOIL, R - 0.01, 0.01, [0, bh - 0.025, 0], 20)
        for i in 0..<3 {
            let a = Double(i) / 3 * TAU
            k.rod(Mt, 0.003, [sin(a) * R, bh, cos(a) * R], [0, h - 0.04, 0], 4)
        }
        k.torus(Mt, 0.025, 0.005, [0, h - 0.025, 0], [0, 0, 0], 6, 12)
    }

    static func trio(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let m = clay(c("pot"))
        roundPot(k, m, 0.5, 0.45, -0.17, -0.02)
        roundPot(k, m, 0.36, 0.3, 0.27, 0.06)
        roundPot(k, m, 0.26, 0.22, 0.06, 0.22)
    }

    static let pots: [String: ItemBuilder] = [
        "pot-round-small": pot,
        "pot-round-medium": pot,
        "pot-round-large": pot,
        "planter-tall-square": tallSquare,
        "planter-cube": cube,
        "pot-glazed": glazed,
        "planter-bowl": bowl,
        "planter-cylinder-tall": cylTall,
        "barrel-planter": barrel,
        "window-box": windowBox,
        "trough-planter": trough,
        "planter-elevated": elevated,
        "urn-pedestal": urn,
        "hanging-basket": hanging,
        "pot-trio": trio,
    ]
}
