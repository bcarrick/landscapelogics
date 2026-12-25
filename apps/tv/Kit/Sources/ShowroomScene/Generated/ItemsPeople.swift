// Copied from apps/mac/Sources/GroundworkApp/Items/ItemsPeople.swift by apps/tv/scripts/sync-scene.mjs. Don't edit it here.

// Stylized low-poly people for scale, facing +z (port of src/items/build/people.ts), and
// low-poly animals (port of src/items/build/animals.ts).

import Foundation

extension ItemLib {
    struct FigOpts {
        var h: Double
        var female = false
        var child = false
        var pose = "stand"
        var x = 0.0
        /// Arm reach toward +x / -x (couple holding hands).
        var reach = 0.0
    }

    struct FigMats { var skin: Mat, top: Mat, bottom: Mat, hair: Mat, shoes: Mat }

    static func limb(_ k: Kit, _ m: Mat, _ a: V3, _ b: V3, _ r0: Double, _ r1: Double) {
        k.rod(m, r0, a, b, 8, r1)
        k.sphere(m, r1, b, 8)
    }

    static func figure(_ k: Kit, _ M: FigMats, _ o: FigOpts) {
        let u = o.h / 1.75
        let x0 = o.x
        let head = o.child ? 1.18 : 1
        let sw = (o.female ? 0.17 : 0.2) * u
        let hw = (o.female ? 0.105 : 0.1) * u
        let sit = o.pose == "sit", walk = o.pose == "walk"
        func P(_ x: Double, _ y: Double, _ z: Double) -> V3 { [x0 + x * u, y * u, z * u] }
        let hipY = sit ? 0.5 / u : 0.92
        let torsoBot = hipY - 0.04
        let shoulderY = torsoBot + 0.57
        for s in [-1.0, 1] {
            var hip = P(s * hw / u, hipY, 0)
            let knee: V3, ankle: V3
            if sit {
                hip = [x0 + s * hw, 0.5, 0.0]
                knee = [x0 + s * hw, 0.5, 0.45]
                ankle = [x0 + s * hw, 0.08, 0.47]
            } else if walk {
                let a = s * 0.32
                knee = P(s * hw / u, hipY - 0.42 * cos(a), 0.42 * sin(a))
                let b = a + (s > 0 ? 0 : -0.25)
                ankle = [knee.x, knee.y - 0.42 * u * cos(b), knee.z + 0.42 * u * sin(b)]
            } else {
                knee = P(s * hw / u, 0.5, 0.01)
                ankle = P(s * hw / u, 0.085, 0)
            }
            limb(k, M.bottom, hip, knee, 0.07 * u, 0.052 * u)
            limb(k, o.female && !sit ? M.skin : M.bottom, knee, ankle, 0.05 * u, 0.038 * u)
            k.rbox(M.shoes, [0.09 * u, 0.07 * u, 0.25 * u], 0.02 * u, [ankle.x, 0.035 * u, ankle.z + 0.06 * u], nil, 1)
        }
        let pz = sit ? -0.02 : 0
        k.sphere(M.bottom, 1, [x0, (hipY + 0.01) * u, pz], 12, [0.17 * u, 0.12 * u, 0.11 * u])
        let tg = G.cylinder(sw * 0.98, (o.female ? 0.13 : 0.15) * u, (shoulderY - torsoBot) * u, 12)
        k.geo(M.top, tg, [x0, (shoulderY + torsoBot) / 2 * u, pz], nil, [1, 1, 0.55])
        k.sphere(M.top, 1, [x0, shoulderY * u, pz], 12, [sw, 0.06 * u, 0.11 * u])
        if o.female && !sit { k.cone(M.bottom, 0.15 * u, 0.24 * u, 0.42 * u, [x0, 0.78 * u, 0], 14) }
        for s in [-1.0, 1] {
            let sh = P(s * (sw / u - 0.02), shoulderY - 0.03, pz / u)
            let el: V3, wr: V3
            if sit {
                el = [x0 + s * 0.22 * u, 0.75, 0.12]
                wr = [x0 + s * 0.17 * u, 0.6, 0.36]
            } else if walk {
                let a = -s * 0.35
                el = [sh.x + s * 0.03 * u, sh.y - 0.28 * u * cos(a), sh.z + 0.28 * u * sin(a)]
                wr = [el.x + s * 0.01 * u, el.y - 0.26 * u * cos(a * 1.4), el.z + 0.26 * u * sin(a * 1.4)]
            } else {
                let reach = o.reach != 0 && (o.reach > 0 ? 1.0 : -1.0) == s ? abs(o.reach) : 0
                el = [sh.x + s * (0.05 + reach * 0.4) * u, sh.y - 0.28 * u, sh.z + 0.01]
                wr = [el.x + s * (0.02 + reach * 0.6) * u, el.y - 0.26 * u * (1 - reach * 0.3), el.z + 0.04 * u]
            }
            limb(k, M.top, sh, el, 0.048 * u, 0.04 * u)
            limb(k, M.skin, el, wr, 0.04 * u, 0.032 * u)
            k.sphere(M.skin, 0.042 * u, [wr.x, wr.y - 0.04 * u, wr.z], 8)
        }
        let neckY = shoulderY + 0.03
        k.rod(M.skin, 0.045 * u, P(0, neckY, pz / u), P(0, neckY + 0.09, pz / u), 8)
        let hr = 0.105 * u * head
        let hy = neckY * u + 0.06 * u + hr
        k.sphere(M.skin, hr, [x0, hy, pz + 0.01 * u], 14, [0.9, 1.1, 1])
        k.sphere(M.hair, hr * 1.04, [x0, hy + hr * 0.12, pz - hr * 0.12], 14, [0.92, 1.0, 1.0])
        if o.female { k.sphere(M.hair, hr * 0.7, [x0, hy - hr * 0.6, pz - hr * 0.7], 10, [1, 1.4, 0.8]) }
    }

    static func figMats(_ c: ColorFn) -> FigMats {
        FigMats(skin: skin(c("skin")), top: fabric(c("top")), bottom: fabric(c("bottom")), hair: matte(c("hair")), shoes: matte("#2b2622"))
    }

    static func person(_ o: FigOpts) -> ItemBuilder {
        { k, c, _ in
            k.recenter = true
            figure(k, figMats(c), o)
        }
    }

    static func couple(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let m = figMats(c)
        figure(k, m, FigOpts(h: 1.78, x: -0.28, reach: 0.25))
        var m2 = m
        m2.top = fabric(c("top2"))
        m2.bottom = fabric(c("bottom2"))
        figure(k, m2, FigOpts(h: 1.65, female: true, x: 0.28, reach: -0.25))
    }

    static let people: [String: ItemBuilder] = [
        "person-standing": person(FigOpts(h: 1.78)),
        "person-standing-woman": person(FigOpts(h: 1.65, female: true)),
        "person-walking": person(FigOpts(h: 1.75, pose: "walk")),
        "person-sitting": person(FigOpts(h: 1.75, pose: "sit")),
        "child-standing": person(FigOpts(h: 1.15, child: true)),
        "couple": couple,
    ]

    // MARK: - Animals

    static var EYE: Mat { matte("#141414") }

    static func animalLegs(_ k: Kit, _ m: Mat, _ xs: Double, _ zs: [Double], _ top: Double, _ r: Double) {
        for sx in [-1.0, 1] {
            for z in zs {
                k.rod(m, r, [sx * xs, top, z], [sx * xs, r, z], 8, r * 0.8)
                k.sphere(m, r * 1.05, [sx * xs, r * 0.9, z + r * 0.4], 8, [1, 0.7, 1.3])
            }
        }
    }

    static func dog(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let C = matte(c("coat"))
        k.sphere(C, 1, [0, 0.46, -0.02], 14, [0.13, 0.15, 0.3])
        k.sphere(C, 1, [0, 0.48, 0.18], 12, [0.13, 0.16, 0.14])
        k.rod(C, 0.065, [0, 0.52, 0.24], [0, 0.63, 0.32], 10, 0.055)
        k.sphere(C, 0.09, [0, 0.66, 0.36], 12, [0.95, 0.95, 1.05])
        k.rbox(C, [0.08, 0.07, 0.12], 0.025, [0, 0.62, 0.46], nil, 2)
        k.sphere(EYE, 0.018, [0, 0.635, 0.52], 8)
        for s in [-1.0, 1] {
            k.sphere(matte(c("ears")), 1, [s * 0.075, 0.63, 0.34], 8, [0.02, 0.065, 0.045])
            k.sphere(EYE, 0.011, [s * 0.04, 0.69, 0.43], 6)
        }
        k.torus(plastic(c("collar"), 0.5), 0.06, 0.012, [0, 0.56, 0.27], [PI / 2 - 0.7, 0, 0], 6, 16)
        animalLegs(k, C, 0.075, [0.2, -0.22], 0.42, 0.035)
        k.tube(C, [[0, 0.5, -0.3], [0, 0.56, -0.38], [0, 0.62, -0.44]], 0.02, 8, 6)
    }

    static func dogSitting(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let C = matte(c("coat"))
        k.sphere(C, 1, [0, 0.3, -0.06], 14, [0.13, 0.2, 0.16], [-0.5, 0, 0])
        k.sphere(C, 1, [0, 0.43, 0.06], 12, [0.12, 0.15, 0.12])
        k.rod(C, 0.06, [0, 0.48, 0.08], [0, 0.6, 0.12], 10, 0.055)
        k.sphere(C, 0.09, [0, 0.64, 0.14], 12)
        k.rbox(C, [0.08, 0.07, 0.12], 0.025, [0, 0.6, 0.24], nil, 2)
        k.sphere(EYE, 0.018, [0, 0.615, 0.3], 8)
        for s in [-1.0, 1] {
            k.sphere(matte(c("ears")), 1, [s * 0.075, 0.61, 0.12], 8, [0.02, 0.065, 0.045])
            k.sphere(EYE, 0.011, [s * 0.04, 0.67, 0.21], 6)
            k.rod(C, 0.034, [s * 0.06, 0.4, 0.1], [s * 0.06, 0.035, 0.13], 8, 0.03)
            k.sphere(C, 0.036, [s * 0.06, 0.03, 0.15], 8, [1, 0.7, 1.3])
            k.sphere(C, 1, [s * 0.09, 0.13, -0.07], 10, [0.06, 0.1, 0.14])
            k.sphere(C, 0.035, [s * 0.09, 0.03, 0.06], 8, [1, 0.7, 1.4])
        }
        k.torus(plastic(c("collar"), 0.5), 0.058, 0.012, [0, 0.53, 0.1], [PI / 2 - 0.3, 0, 0], 6, 16)
        k.tube(C, [[0, 0.06, -0.2], [0.08, 0.03, -0.26], [0.16, 0.025, -0.24]], 0.018, 8, 6)
    }

    static func cat(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let C = matte(c("coat"))
        k.sphere(C, 1, [0, 0.17, 0], 12, [0.07, 0.08, 0.17])
        k.sphere(C, 0.055, [0, 0.25, 0.17], 12)
        for s in [-1.0, 1] {
            k.cone(C, 0.002, 0.022, 0.045, [s * 0.03, 0.3, 0.17], 4)
            k.sphere(EYE, 0.008, [s * 0.022, 0.26, 0.215], 6)
        }
        animalLegs(k, C, 0.04, [0.1, -0.1], 0.14, 0.017)
        k.tube(C, [[0, 0.18, -0.16], [0, 0.2, -0.24], [0, 0.28, -0.29], [0, 0.32, -0.26]], 0.014, 12, 6)
    }

    static func bird(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let B = matte(c("body")), Br = matte(c("breast"))
        k.sphere(B, 1, [0, 0.065, 0], 10, [0.035, 0.04, 0.06])
        k.sphere(Br, 1, [0, 0.06, 0.018], 10, [0.032, 0.034, 0.04])
        k.sphere(B, 0.026, [0, 0.105, 0.045], 10)
        k.cone(matte("#d8a030"), 0.0, 0.008, 0.022, [0, 0.103, 0.077], 6, [PI / 2, 0, 0])
        k.box(B, [0.03, 0.006, 0.06], [0, 0.07, -0.075], [0.35, 0, 0])
        for s in [-1.0, 1] {
            k.rod(matte("#6b4a2a"), 0.003, [s * 0.012, 0.03, 0.005], [s * 0.012, 0.0, 0.01], 4)
            k.sphere(EYE, 0.005, [s * 0.017, 0.11, 0.062], 5)
        }
    }

    static func deer(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let C = matte(c("coat")), A = matte(c("antlers"))
        k.sphere(C, 1, [0, 0.98, -0.02], 14, [0.16, 0.2, 0.5])
        animalLegs(k, C, 0.09, [0.36, -0.38], 0.92, 0.03)
        k.rod(C, 0.08, [0, 1.05, 0.38], [0, 1.38, 0.55], 10, 0.06)
        k.sphere(C, 1, [0, 1.42, 0.63], 12, [0.075, 0.08, 0.14], [0.35, 0, 0])
        k.sphere(EYE, 0.02, [0, 1.36, 0.76], 8)
        for s in [-1.0, 1] {
            k.sphere(C, 1, [s * 0.09, 1.5, 0.56], 8, [0.06, 0.025, 0.03], [0, 0, s * 0.4])
            k.rod(A, 0.012, [s * 0.04, 1.48, 0.6], [s * 0.14, 1.65, 0.55], 6, 0.008)
            k.rod(A, 0.01, [s * 0.1, 1.58, 0.57], [s * 0.08, 1.68, 0.66], 6, 0.006)
            k.rod(A, 0.01, [s * 0.14, 1.65, 0.55], [s * 0.2, 1.74, 0.5], 6, 0.006)
        }
        k.sphere(matte("#efe9de"), 0.05, [0, 1.06, -0.5], 8, [1, 1.2, 0.6])
    }

    static func chicken(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let F = matte(c("feathers"))
        k.sphere(F, 1, [0, 0.22, 0], 12, [0.1, 0.11, 0.15])
        k.sphere(F, 1, [0, 0.3, -0.13], 10, [0.06, 0.1, 0.05], [-0.6, 0, 0])
        k.sphere(F, 0.055, [0, 0.36, 0.11], 10)
        k.box(plastic("#c0392b", 0.6), [0.012, 0.04, 0.06], [0, 0.42, 0.11])
        k.sphere(plastic("#c0392b", 0.6), 0.014, [0, 0.31, 0.15], 6, [0.8, 1.5, 0.8])
        k.cone(matte("#e0a030"), 0.0, 0.014, 0.035, [0, 0.355, 0.17], 6, [PI / 2, 0, 0])
        for s in [-1.0, 1] {
            k.rod(matte("#e0a030"), 0.008, [s * 0.04, 0.13, 0.0], [s * 0.04, 0.0, 0.02], 5)
            k.sphere(EYE, 0.008, [s * 0.035, 0.375, 0.14], 5)
        }
    }

    static func rabbit(_ k: Kit, _ c: ColorFn, _ def: ItemSpec) {
        k.recenter = true
        let F = matte(c("fur"))
        k.sphere(F, 1, [0, 0.09, -0.02], 12, [0.07, 0.085, 0.12])
        k.sphere(F, 0.05, [0, 0.16, 0.09], 10)
        for s in [-1.0, 1] {
            k.sphere(F, 1, [s * 0.02, 0.24, 0.07], 8, [0.015, 0.065, 0.025], [-0.15, 0, s * 0.15])
            k.sphere(EYE, 0.008, [s * 0.03, 0.175, 0.125], 5)
            k.sphere(F, 1, [s * 0.045, 0.025, 0.06], 8, [0.018, 0.022, 0.04])
        }
        k.sphere(matte("#f2efe8"), 0.025, [0, 0.11, -0.14], 8)
    }

    static let animals: [String: ItemBuilder] = [
        "dog": dog,
        "dog-sitting": dogSitting,
        "cat": cat,
        "bird": bird,
        "deer": deer,
        "chicken": chicken,
        "rabbit": rabbit,
    ]
}
